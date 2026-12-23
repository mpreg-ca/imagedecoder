// JPEG XL through jxl-rs's C ABI (jxlrs/).
#include "decoder_jxl.h"

#include <algorithm>

namespace imagedecoder {

JpegXlDecoder::JpegXlDecoder() { create(); }

JpegXlDecoder::~JpegXlDecoder() { close(); }

bool JpegXlDecoder::read_header() {
  if (m_has_info) {
    return true;
  }
  return reach_basic_info();
}

int JpegXlDecoder::process(const JxlRsOutput *out) {
  size_t consumed = 0;
  const int ev =
      jxlrs_process(m_dec, m_source.data() + m_source.consumed,
                    m_source.available(), &consumed, out);
  m_source.consumed += std::min(consumed, m_source.available());
  m_last_consumed = consumed;
  if (ev == JXLRS_ERROR) {
    throw std::runtime_error(std::string("Corrupt JXL: ") + jxlrs_error(m_dec));
  }
  return ev;
}

// After a reset the decoder reads the header again, unseen: what it says is
// already known. The format goes back on it each time.
bool JpegXlDecoder::reach_basic_info() {
  while (!m_dec_info) {
    const int ev = process(nullptr);
    if (ev == JXLRS_BASIC_INFO) {
      if (!m_has_info) {
        read_basic_info();
      }
      if (jxlrs_set_format(m_dec, info.components, info.bits) != 0) {
        throw std::runtime_error(std::string("JXL output format: ") +
                                 jxlrs_error(m_dec));
      }
      if (!m_has_info) {
        read_colour();
        read_exif();
        m_has_info = true;
      }
      m_dec_info = true;
      break;
    }
    if (ev == JXLRS_NEED_MORE_INPUT) {
      if (m_last_consumed > 0 && m_source.available() > 0) {
        continue;
      }
      if (m_source.complete()) {
        throw std::runtime_error("Truncated JXL: no header");
      }
      return false;
    }
    throw std::runtime_error("Invalid JXL");
  }
  return true;
}

JxlRsOutput JpegXlDecoder::output() {
  const size_t raw_stride = row_bytes(info);
  const uint32_t h = info.original_height;
  if (m_direct) {
    // decode() compacts or turns a finished frame; each frame draws it all.
    m_buffer.resize(m_row_stride * h);
    return {m_buffer.data(), m_row_stride, raw_stride, h};
  }
  return {m_raw.data(), raw_stride, raw_stride, h};
}

BaseDecoder::StepResult JpegXlDecoder::decode_impl(const DecodeOptions &opts) {
  if (!read_header()) {
    return {};
  }
  if (m_complete) {
    return {true, 0, {}};
  }
  if (!reach_basic_info()) {
    return {};
  }

  if (!m_configured) {
    if (m_region.width > 0) {
      uint32_t shift = 0;
      while ((1u << shift) < m_scale) {
        shift++;
      }
      // The shift first: the crop's origin is checked against it.
      if ((shift && jxlrs_set_downsampling(m_dec, shift) != 0) ||
          jxlrs_set_crop(m_dec, m_region.x, m_region.y, m_region.width,
                         m_region.height) != 0) {
        throw std::runtime_error(std::string("JXL region: ") +
                                 jxlrs_error(m_dec));
      }
      JxlRsBasicInfo made = {};
      if (jxlrs_basic_info(m_dec, &made) != 0 ||
          made.width != info.original_width ||
          made.height != info.original_height) {
        throw std::logic_error("JXL region is not the size laid out");
      }
    }
    m_configured = true;
  }

  const uint32_t h = info.original_height;
  if (m_row_stride == 0) {
    const size_t stride = layout_stride(info, opts);
    const size_t bytes = checked_buffer_bytes(stride, h);
    m_srgb = SrgbTransform(info, m_src_profile, opts.srgb_output);
    // A whole file shows no partial frames, so nothing is drawn over twice:
    // converting in place is safe. Sampled, present() hands rows on instead.
    m_direct = m_source.complete() && !sampling_rows();
    if (m_direct) {
      std::vector<uint8_t>().swap(m_raw);
      m_buffer.assign(bytes, 0);
    } else {
      m_raw.assign(checked_buffer_bytes(row_bytes(info), h), 0);
      if (sampling_rows()) {
        m_buffer.clear();
      } else {
        m_buffer.assign(bytes, 0);
      }
    }
    m_row_stride = stride;
  }

  for (;;) {
    JxlRsOutput out = output();
    const int ev = process(&out);

    if (ev == JXLRS_FRAME_HEADER) {
      // A new frame's partial draws carry its own index, not the last one's.
      if (m_advance_frame) {
        m_advance_frame = false;
        m_frame++;
      }
      m_in_frame = true;
      // A header that arrived alone came without cjxl's Exif box.
      if (m_frame == 0 && m_exif.empty()) {
        read_exif();
      }
      if (m_basic.animated) {
        const double ms = jxlrs_frame_duration_ms(m_dec);
        m_duration_ms = ms >= MAX_FRAME_DURATION_MS ? MAX_FRAME_DURATION_MS
                        : ms > 0                    ? (uint32_t)ms
                                                    : 0;
      }
      continue;
    }

    if (ev == JXLRS_FRAME_COMPLETE || ev == JXLRS_LAST_FRAME_COMPLETE) {
      m_in_frame = false;
      m_last_frame = ev == JXLRS_LAST_FRAME_COMPLETE;
      present(opts);
      break;
    }

    if (ev == JXLRS_COMPLETE) {
      m_complete = true;
      return {true, 0, {}};
    }

    if (ev == JXLRS_NEED_MORE_INPUT) {
      if (m_last_consumed > 0 && m_source.available() > 0) {
        continue;
      }
      if (m_source.complete()) {
        throw std::runtime_error("Truncated JXL");
      }
      // A region wants the finished frame only.
      if (m_in_frame && !m_direct && m_region.width == 0) {
        const int changed = jxlrs_flush(m_dec, &out);
        if (changed < 0) {
          throw std::runtime_error(std::string("Corrupt JXL: ") +
                                   jxlrs_error(m_dec));
        }
        if (changed) {
          present(opts);
          return {false, 0,
                  InvalidRect{0, 0, info.original_width, info.original_height},
                  m_row_stride};
        }
      }
      return {};
    }
    // JXLRS_BASIC_INFO comes once per reset, before any of this.
  }

  if (m_advance_frame) {
    m_advance_frame = false;
    m_frame++;
  }
  if (m_frame >= MAX_FRAMES ||
      (uint64_t)(m_frame + 1) * m_basic.width * m_basic.height >
          MAX_ANIMATION_PIXELS) {
    throw std::runtime_error("Image has too many frames");
  }

  // Exact at the last frame; before it, at least one more.
  const bool last = !m_basic.animated || m_last_frame;
  m_frame_count = last ? m_frame + 1 : std::max(m_frame_count, m_frame + 2);

  if (last) {
    m_complete = true;
    std::vector<uint8_t>().swap(m_raw); // Done with; a rewind remakes it.
    return {true, m_row_stride, {}};
  }
  m_advance_frame = true;
  return {false, m_row_stride, {}};
}

void JpegXlDecoder::present(const DecodeOptions &opts) {
  const size_t raw_stride = row_bytes(info);
  const uint32_t h = info.original_height;
  if (sampling_rows()) {
    emit_frame(m_raw.data(), raw_stride, info, opts, &m_srgb, h);
    return;
  }
  if (!m_direct) {
    // m_raw is drawn over as more arrives: converted from a copy.
    m_buffer.resize(m_row_stride * h);
    if (raw_stride == m_row_stride) {
      memcpy(m_buffer.data(), m_raw.data(), raw_stride * h);
    } else {
      for (uint32_t y = 0; y < h; y++) {
        memcpy(m_buffer.data() + m_row_stride * y,
               m_raw.data() + raw_stride * y, raw_stride);
      }
    }
  }
  m_srgb.apply(m_buffer.data(), m_row_stride, 0, h);
  finish_layout(m_buffer.data(), m_row_stride, info, opts, 0, h);
}

// jxl-rs shrinks by 2, 4 or 8 itself. It checks the crop's origin against
// that before orienting, so a turned image keeps to full size.
uint32_t JpegXlDecoder::begin_scale(uint32_t sample, uint32_t aligned,
                                    const InvalidRect &want) {
  (void)sample;
  (void)want;
  m_scale = m_basic.orientation == 1 ? std::min(aligned, 8u) : 1;
  return m_scale;
}

InvalidRect JpegXlDecoder::begin_region(const InvalidRect &want) {
  // Stored is what jxl-rs reports: already oriented. Widened back to the
  // shrunk grid, where the crop has to start.
  const uint32_t f = m_scale;
  const uint32_t x = want.x / f * f;
  const uint32_t y = want.y / f * f;
  m_region = {x, y, want.x + want.width - x, want.y + want.height - y};
  return m_region;
}

// A reset keeps the decoder's buffers; the file is read from the top again,
// its header unseen.
void JpegXlDecoder::rewind_codec() {
  if (!m_dec || jxlrs_reset(m_dec) != 0) {
    restart();
    return;
  }
  m_source.consumed = 0;
  m_dec_info = false;
  m_configured = false;
  m_in_frame = false;
  m_direct = false;
  m_complete = false;
  m_last_frame = false;
  m_advance_frame = false;
  // Reallocated; freed now, as a decoder may sit idle after a rewind.
  m_row_stride = 0;
  std::vector<uint8_t>().swap(m_raw);
  std::vector<uint8_t>().swap(m_buffer);
}

void JpegXlDecoder::restart() {
  close();
  m_basic = JxlRsBasicInfo{};
  m_has_info = false;
  m_dec_info = false;
  m_configured = false;
  m_in_frame = false;
  m_direct = false;
  m_complete = false;
  m_last_frame = false;
  m_advance_frame = false;
  m_frame_count = 1;
  m_hdr_kind = HdrKind::None;
  m_hdr_headroom = 0.0f;
  m_primaries = CICP_PRIMARIES_BT709;
  m_frame = 0;
  m_duration_ms = 0;
  m_row_stride = 0;
  m_srgb = SrgbTransform();
  m_raw.clear();
  m_buffer.clear();
  m_exif.clear();
  m_source.consumed = 0;
  create();
}

void JpegXlDecoder::create() {
  // jxl-rs threads come from one pool, whose size the first decoder sets.
  // check_dimensions' limit at four channels; jxl-rs also applies it to
  // frames never shown.
  m_dec = jxlrs_new(MAX_DECODE_THREADS, MAX_IMAGE_PIXELS * 4);
  if (!m_dec) {
    throw std::runtime_error("Failed to create JXL decoder");
  }
}

void JpegXlDecoder::close() {
  if (m_dec) {
    jxlrs_free(m_dec);
    m_dec = nullptr;
  }
  if (m_src_profile) {
    cmsCloseProfile(m_src_profile);
    m_src_profile = nullptr;
  }
}

void JpegXlDecoder::read_basic_info() {
  if (jxlrs_basic_info(m_dec, &m_basic) != 0) {
    throw std::runtime_error("Invalid JXL: no basic info");
  }

  check_dimensions(m_basic.width, m_basic.height);

  const bool alpha = m_basic.alpha != 0;
  const bool gray = m_basic.gray != 0;
  const uint32_t bits = m_basic.bits_per_sample > 8 ? 16 : 8;

  // The header says animated, not how many frames: at least 2 until counted.
  if (m_basic.animated) {
    m_frame_count = 2;
  }

  info = {
      .width = m_basic.width,
      .height = m_basic.height,
      .original_width = m_basic.width,
      .original_height = m_basic.height,
      .components = gray ? (alpha ? 2u : 1u) : (alpha ? 4u : 3u),
      .has_alpha = alpha,
      .color = gray ? ColorFamily::Gray : ColorFamily::RGB,
      .sample_type = SampleType::Integer,
      .bits = bits,
  };
}

// By the first frame header: cjxl writes the box between the codestream's
// header and its frames. One after the last frame isn't waited for.
void JpegXlDecoder::read_exif() {
  const uint8_t *data = nullptr;
  size_t size = 0;
  if (jxlrs_exif(m_dec, &data, &size) == 0 && data && size > 0) {
    m_exif.assign(data, data + size);
  }
}

void JpegXlDecoder::read_colour() {
  const uint8_t *icc = nullptr;
  size_t icc_size = 0;
  if (jxlrs_output_icc(m_dec, &icc, &icc_size) == 0 && icc && icc_size > 0 &&
      icc_size < (size_t)64 * 1024 * 1024) {
    m_src_profile = cmsOpenProfileFromMem(icc, (cmsUInt32Number)icc_size);
    // The data decides the output; a profile of the wrong family is dropped.
    const cmsColorSpaceSignature want =
        info.color == ColorFamily::Gray ? cmsSigGrayData : cmsSigRgbData;
    if (m_src_profile && cmsGetColorSpace(m_src_profile) != want) {
      cmsCloseProfile(m_src_profile);
      m_src_profile = nullptr;
    }
  }

  switch (jxlrs_output_transfer(m_dec)) {
  case JXLRS_TRANSFER_PQ:
    m_hdr_kind = HdrKind::PQ;
    break;
  case JXLRS_TRANSFER_HLG:
    m_hdr_kind = HdrKind::HLG;
    break;
  case JXLRS_TRANSFER_LINEAR:
    if (info.bits > 8) {
      m_hdr_kind = HdrKind::Linear;
    }
    break;
  default:
    break;
  }

  switch (jxlrs_output_primaries(m_dec)) {
  case JXLRS_PRIMARIES_BT2100:
    m_primaries = CICP_PRIMARIES_BT2020;
    break;
  case JXLRS_PRIMARIES_P3:
    m_primaries = CICP_PRIMARIES_P3;
    break;
  default:
    m_primaries = CICP_PRIMARIES_BT709;
    break;
  }

  m_hdr_headroom = hdr_headroom_for(m_hdr_kind, 0.0f);
}

} // namespace imagedecoder
