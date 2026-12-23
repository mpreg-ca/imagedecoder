//! C ABI over jxl-rs for src/decoder_jxl.cpp; see include/jxlrs.h.

use std::ffi::{CString, c_char};
use std::io::Read;
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::sync::OnceLock;

use jxl::api::{
    AlphaMode, Endianness, Event, ExtraChannel, JxlAuxBoxType, JxlColorEncoding, JxlColorProfile,
    JxlColorType, JxlDataFormat, JxlDecoder, JxlDecoderOptions, JxlOutputBuffer, JxlParallelRunner,
    JxlParallelRunnerFun, JxlPixelFormat, JxlPrimaries, JxlTransferFunction,
};
use jxl::image::Rect;
use rayon::iter::{IntoParallelIterator, ParallelIterator};

const ERROR: i32 = -1;
const NEED_MORE_INPUT: i32 = 0;
const BASIC_INFO: i32 = 1;
const FRAME_HEADER: i32 = 2;
const FRAME_COMPLETE: i32 = 3;
const LAST_FRAME_COMPLETE: i32 = 4;
const COMPLETE: i32 = 5;

// Past any real Exif block; bounds a Brotli-compressed box's expansion.
const MAX_EXIF_BYTES: usize = 64 << 20;

#[repr(C)]
pub struct JxlRsBasicInfo {
    width: u32,
    height: u32,
    bits_per_sample: u32,
    float_samples: u32,
    gray: u32,
    alpha: u32,
    animated: u32,
    tps_numerator: u32,
    tps_denominator: u32,
    num_loops: u32,
    orientation: u32,
}

#[repr(C)]
pub struct JxlRsOutput {
    data: *mut u8,
    stride: usize,
    row_bytes: usize,
    rows: usize,
}

pub struct JxlRsDecoder {
    dec: JxlDecoder,
    threads: usize,
    sample_limit: Option<usize>,
    error: CString,
    // A panic leaves `dec` mid-call, so nothing but a reset may use it.
    failed: bool,
    icc: Vec<u8>,
    exif: Vec<u8>,
}

// One pool for every decoder: threads per decoder would multiply with them.
// None if its threads could not be started (a WebAssembly page past its
// pthread pool): every decoder then runs on the caller's thread.
fn pool(threads: usize) -> Option<&'static rayon::ThreadPool> {
    static POOL: OnceLock<Option<rayon::ThreadPool>> = OnceLock::new();
    POOL.get_or_init(|| {
        rayon::ThreadPoolBuilder::new()
            .num_threads(threads)
            .thread_name(|i| format!("jxlrs-{i}"))
            .build()
            .ok()
    })
    .as_ref()
}

struct Runner(&'static rayon::ThreadPool, usize);

impl JxlParallelRunner for Runner {
    fn run(&mut self, num: usize, fun: &JxlParallelRunnerFun) -> jxl::error::Result<()> {
        self.0
            .install(|| (0..num).into_par_iter().try_for_each(fun))
    }

    fn num_threads(&self) -> usize {
        self.1
    }
}

fn options(sample_limit: Option<usize>) -> JxlDecoderOptions {
    let mut o = JxlDecoderOptions::default();
    // Straight alpha is what every output layout holds.
    o.alpha_mode = AlphaMode::Unpremultiplied;
    o.sample_limit = sample_limit;
    // Kept as the decoder reads past them. close_input() is never called, so
    // one after the last frame is never waited for.
    o.request_aux_boxes = vec![JxlAuxBoxType::EXIF];
    o
}

impl JxlRsDecoder {
    fn runner(&self) -> Option<Runner> {
        if self.threads > 1 {
            pool(self.threads).map(|p| Runner(p, p.current_num_threads()))
        } else {
            None
        }
    }

    fn fail(&mut self, msg: impl std::fmt::Display) -> i32 {
        self.error = CString::new(msg.to_string().replace('\0', " ")).unwrap_or_default();
        ERROR
    }
}

/// Runs `f` on the decoder, turning errors and panics into ERROR.
///
/// # Safety
/// `dec` is null or from `jxlrs_new`, not freed, and not in use elsewhere.
unsafe fn with(dec: *mut JxlRsDecoder, f: impl FnOnce(&mut JxlRsDecoder) -> i32) -> i32 {
    // SAFETY: per the caller's promise.
    let Some(d) = (unsafe { dec.as_mut() }) else {
        return ERROR;
    };
    if d.failed {
        return ERROR;
    }
    match catch_unwind(AssertUnwindSafe(|| f(&mut *d))) {
        Ok(r) => r,
        Err(p) => {
            d.failed = true;
            let msg = p
                .downcast_ref::<&str>()
                .map(|s| s.to_string())
                .or_else(|| p.downcast_ref::<String>().cloned())
                .unwrap_or_else(|| "panic".into());
            d.fail(format!("jxl-rs panicked: {msg}"))
        }
    }
}

/// # Safety
/// `out` is null, or describes memory valid for writes as JxlRsOutput says,
/// untouched until the returned buffer is dropped.
unsafe fn output_buffer<'a>(out: *const JxlRsOutput) -> Option<JxlOutputBuffer<'a>> {
    // SAFETY: per the caller's promise.
    let o = unsafe { out.as_ref() }?;
    if o.data.is_null() || o.rows == 0 || o.row_bytes == 0 || o.stride < o.row_bytes {
        return None;
    }
    // SAFETY: the caller hands over rows..stride of `data` for the call.
    Some(unsafe { JxlOutputBuffer::new_from_ptr(o.data, o.rows, o.row_bytes, o.stride) })
}

#[unsafe(no_mangle)]
pub extern "C" fn jxlrs_new(threads: u32, sample_limit: u64) -> *mut JxlRsDecoder {
    catch_unwind(|| {
        let sample_limit = match sample_limit {
            0 => None,
            n => Some(usize::try_from(n).unwrap_or(usize::MAX)),
        };
        Box::into_raw(Box::new(JxlRsDecoder {
            dec: JxlDecoder::new(options(sample_limit)),
            threads: threads.max(1) as usize,
            sample_limit,
            error: CString::default(),
            failed: false,
            icc: Vec::new(),
            exif: Vec::new(),
        }))
    })
    .unwrap_or(std::ptr::null_mut())
}

/// # Safety
/// `dec` is null or from `jxlrs_new`, and not used after.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn jxlrs_free(dec: *mut JxlRsDecoder) {
    if !dec.is_null() {
        // SAFETY: from Box::into_raw in jxlrs_new.
        let _ = catch_unwind(AssertUnwindSafe(|| drop(unsafe { Box::from_raw(dec) })));
    }
}

/// # Safety
/// See `with`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn jxlrs_reset(dec: *mut JxlRsDecoder) -> i32 {
    // SAFETY: per the caller's promise.
    let Some(d) = (unsafe { dec.as_mut() }) else {
        return ERROR;
    };
    match catch_unwind(AssertUnwindSafe(|| d.dec.reset())) {
        Ok(()) => {
            d.failed = false;
            0
        }
        Err(_) => {
            // A decoder that panicked mid-reset is replaced whole.
            d.dec = JxlDecoder::new(options(d.sample_limit));
            d.failed = false;
            0
        }
    }
}

/// # Safety
/// `dec` is null or from `jxlrs_new`; the string lives until the next call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn jxlrs_error(dec: *const JxlRsDecoder) -> *const c_char {
    // SAFETY: per the caller's promise.
    match unsafe { dec.as_ref() } {
        Some(d) => d.error.as_ptr(),
        None => c"no decoder".as_ptr(),
    }
}

/// # Safety
/// See `with` and `output_buffer`; `data` is valid for `size` bytes reads,
/// `consumed` for a write.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn jxlrs_process(
    dec: *mut JxlRsDecoder,
    data: *const u8,
    size: usize,
    consumed: *mut usize,
    out: *const JxlRsOutput,
) -> i32 {
    // SAFETY: per the caller's promise.
    unsafe {
        with(dec, |d| {
            let input: &[u8] = if data.is_null() || size == 0 {
                &[]
            } else {
                std::slice::from_raw_parts(data, size)
            };
            let mut rest = input;
            let mut bufs: Vec<JxlOutputBuffer> = output_buffer(out).into_iter().collect();
            let mut runner = d.runner();
            let r = d.dec.process(
                &mut rest,
                if bufs.is_empty() {
                    None
                } else {
                    Some(&mut bufs[..])
                },
                runner.as_mut().map(|r| r as &mut dyn JxlParallelRunner),
            );
            if let Some(c) = consumed.as_mut() {
                *c = input.len() - rest.len();
            }
            match r {
                Ok(Event::NeedMoreInput { .. }) => NEED_MORE_INPUT,
                Ok(Event::BasicInfo) => BASIC_INFO,
                Ok(Event::FrameHeader) => FRAME_HEADER,
                Ok(Event::FrameComplete { has_more_frames }) => {
                    if has_more_frames {
                        FRAME_COMPLETE
                    } else {
                        LAST_FRAME_COMPLETE
                    }
                }
                Ok(Event::Complete) => COMPLETE,
                Err(e) => d.fail(e),
            }
        })
    }
}

/// # Safety
/// See `with` and `output_buffer`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn jxlrs_flush(dec: *mut JxlRsDecoder, out: *const JxlRsOutput) -> i32 {
    // SAFETY: per the caller's promise.
    unsafe {
        with(dec, |d| {
            let Some(buf) = output_buffer(out) else {
                return 0;
            };
            let mut bufs = [buf];
            let mut runner = d.runner();
            match d.dec.flush_pixels(
                &mut bufs,
                runner.as_mut().map(|r| r as &mut dyn JxlParallelRunner),
            ) {
                Ok(changed) => changed as i32,
                Err(e) => d.fail(e),
            }
        })
    }
}

/// # Safety
/// See `with`; `info` is valid for a write.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn jxlrs_basic_info(
    dec: *const JxlRsDecoder,
    info: *mut JxlRsBasicInfo,
) -> i32 {
    // SAFETY: per the caller's promise; nothing here writes through `dec`.
    unsafe {
        with(dec as *mut JxlRsDecoder, |d| {
            let Some(b) = d.dec.basic_info() else {
                return d.fail("no basic info yet");
            };
            let Some(fmt) = d.dec.current_pixel_format() else {
                return d.fail("no pixel format yet");
            };
            let Some(out) = info.as_mut() else {
                return ERROR;
            };
            let anim = b.animation.as_ref();
            *out = JxlRsBasicInfo {
                width: b.size.0 as u32,
                height: b.size.1 as u32,
                bits_per_sample: b.bit_depth.bits_per_sample(),
                float_samples: matches!(b.bit_depth, jxl::api::JxlBitDepth::Float { .. }) as u32,
                gray: fmt.color_type.is_grayscale() as u32,
                alpha: b
                    .extra_channels
                    .iter()
                    .any(|c| c.ec_type == ExtraChannel::Alpha) as u32,
                animated: anim.is_some() as u32,
                tps_numerator: anim.map_or(0, |a| a.tps_numerator),
                tps_denominator: anim.map_or(0, |a| a.tps_denominator),
                num_loops: anim.map_or(0, |a| a.num_loops),
                orientation: b.orientation as u32,
            };
            0
        })
    }
}

/// # Safety
/// See `with`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn jxlrs_set_format(dec: *mut JxlRsDecoder, channels: u32, bits: u32) -> i32 {
    // SAFETY: per the caller's promise.
    unsafe {
        with(dec, |d| {
            let color_type = match channels {
                1 => JxlColorType::Grayscale,
                2 => JxlColorType::GrayscaleAlpha,
                3 => JxlColorType::Rgb,
                4 => JxlColorType::Rgba,
                _ => return d.fail("bad channel count"),
            };
            let data = match bits {
                8 => JxlDataFormat::U8 { bit_depth: 8 },
                16 => JxlDataFormat::U16 {
                    endianness: Endianness::native(),
                    bit_depth: 16,
                },
                _ => return d.fail("bad bit depth"),
            };
            let Some(b) = d.dec.basic_info() else {
                return d.fail("no basic info yet");
            };
            // Interleaved alpha is the main alpha channel; the rest are dropped.
            let extra = vec![None; b.extra_channels.len()];
            match d.dec.set_pixel_format(JxlPixelFormat {
                color_type,
                color_data_format: Some(data),
                extra_channel_format: extra,
            }) {
                Ok(()) => 0,
                Err(e) => d.fail(e),
            }
        })
    }
}

/// # Safety
/// See `with`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn jxlrs_set_downsampling(dec: *mut JxlRsDecoder, shift: u32) -> i32 {
    // SAFETY: per the caller's promise.
    unsafe {
        with(dec, |d| {
            match d.dec.set_downsampling_shift(shift.min(255) as u8) {
                Ok(()) => 0,
                Err(e) => d.fail(e),
            }
        })
    }
}

/// # Safety
/// See `with`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn jxlrs_set_crop(
    dec: *mut JxlRsDecoder,
    x: u32,
    y: u32,
    width: u32,
    height: u32,
) -> i32 {
    // SAFETY: per the caller's promise.
    unsafe {
        with(dec, |d| {
            match d.dec.set_crop_region(Some(Rect {
                origin: (x as usize, y as usize),
                size: (width as usize, height as usize),
            })) {
                Ok(()) => 0,
                Err(e) => d.fail(e),
            }
        })
    }
}

/// # Safety
/// See `with`; `data` and `size` are valid for writes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn jxlrs_output_icc(
    dec: *mut JxlRsDecoder,
    data: *mut *const u8,
    size: *mut usize,
) -> i32 {
    // SAFETY: per the caller's promise.
    unsafe {
        with(dec, |d| {
            let Some(p) = d.dec.output_color_profile() else {
                return d.fail("no output profile yet");
            };
            let target = d
                .dec
                .basic_info()
                .map_or(255.0, |b| b.tone_mapping.intensity_target);
            let Some(icc) = p.try_as_icc(target) else {
                return d.fail("output profile has no ICC form");
            };
            d.icc = icc.into_owned();
            if let (Some(dp), Some(sp)) = (data.as_mut(), size.as_mut()) {
                *dp = d.icc.as_ptr();
                *sp = d.icc.len();
            }
            0
        })
    }
}

/// # Safety
/// See `with`; `data` and `size` are valid for writes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn jxlrs_exif(
    dec: *mut JxlRsDecoder,
    data: *mut *const u8,
    size: *mut usize,
) -> i32 {
    // SAFETY: per the caller's promise.
    unsafe {
        with(dec, |d| {
            d.exif.clear();
            if let Some(b) = d.dec.aux_boxes(JxlAuxBoxType::EXIF).first() {
                let raw = b.raw_data();
                let block = if b.is_compressed() {
                    let mut out = Vec::new();
                    let r = brotli_decompressor::Decompressor::new(raw, 4096)
                        .take(MAX_EXIF_BYTES as u64 + 1)
                        .read_to_end(&mut out);
                    if r.is_err() || out.len() > MAX_EXIF_BYTES {
                        out.clear();
                    }
                    out
                } else if raw.len() <= MAX_EXIF_BYTES {
                    raw.to_vec()
                } else {
                    Vec::new()
                };
                // A big-endian offset to the TIFF header, then the block.
                if let Some((head, rest)) = block.split_first_chunk::<4>() {
                    let offset = u32::from_be_bytes(*head) as usize;
                    if offset < rest.len() {
                        d.exif = rest[offset..].to_vec();
                    }
                }
            }
            if let (Some(dp), Some(sp)) = (data.as_mut(), size.as_mut()) {
                *dp = d.exif.as_ptr();
                *sp = d.exif.len();
            }
            0
        })
    }
}

fn output_encoding(d: &JxlRsDecoder) -> Option<&JxlColorEncoding> {
    match d.dec.output_color_profile()? {
        JxlColorProfile::Simple(e) => Some(e),
        JxlColorProfile::Icc(_) => None,
    }
}

/// # Safety
/// See `with`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn jxlrs_output_transfer(dec: *const JxlRsDecoder) -> i32 {
    // SAFETY: per the caller's promise; nothing here writes through `dec`.
    unsafe {
        with(dec as *mut JxlRsDecoder, |d| {
            let tf = match output_encoding(d) {
                Some(JxlColorEncoding::RgbColorSpace {
                    transfer_function, ..
                })
                | Some(JxlColorEncoding::GrayscaleColorSpace {
                    transfer_function, ..
                }) => transfer_function,
                _ => return 0,
            };
            match tf {
                JxlTransferFunction::Linear => 1,
                JxlTransferFunction::PQ => 2,
                JxlTransferFunction::HLG => 3,
                _ => 0,
            }
        })
    }
}

/// # Safety
/// See `with`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn jxlrs_output_primaries(dec: *const JxlRsDecoder) -> i32 {
    // SAFETY: per the caller's promise; nothing here writes through `dec`.
    unsafe {
        with(dec as *mut JxlRsDecoder, |d| match output_encoding(d) {
            Some(JxlColorEncoding::RgbColorSpace { primaries, .. }) => match primaries {
                JxlPrimaries::SRGB => 1,
                JxlPrimaries::BT2100 => 2,
                JxlPrimaries::P3 => 3,
                _ => 0,
            },
            _ => 0,
        })
    }
}

/// # Safety
/// `dec` is null or from `jxlrs_new`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn jxlrs_frame_duration_ms(dec: *const JxlRsDecoder) -> f64 {
    // SAFETY: per the caller's promise.
    let Some(d) = (unsafe { dec.as_ref() }) else {
        return 0.0;
    };
    if d.failed {
        return 0.0;
    }
    catch_unwind(AssertUnwindSafe(|| {
        d.dec.frame_header().and_then(|h| h.duration).unwrap_or(0.0)
    }))
    .unwrap_or(0.0)
}
