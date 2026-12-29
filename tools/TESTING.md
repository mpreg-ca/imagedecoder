# Testing

CI runs `run-tests.sh` and the `stream` and `region` checks on Linux, and the
WebAssembly smoke test. The sanitizer and fuzzing runs are by hand. To verify a
change, run the whole suite below from the repo root; every step must exit 0.

## Dependencies

- The superbuild: `cmake -S . -B build -G Ninja && cmake --build build`
  (gives `build/fakeroot`, with the CLI at `build/fakeroot/bin/imagedecoder-cli`).
  Built from source, it needs Rust 1.89+ (cargo) for jxl-rs; see the README
  for cross targets.
- clang (with libFuzzer and the ASan/UBSan runtimes), a C compiler, `bc`,
  GNU `time` at `/usr/bin/time`.
- Corpus encoders: ImageMagick 7 (`magick`, with PNG, TIFF, JP2, WebP and APNG
  support), `cjpeg` (libjpeg-turbo), `exiftool`, `cwebp`, `img2webp`, `avifenc`,
  `cjxl`, and optionally `heif-enc` (without it the corpus has no HEIF).
- Python 3 (`run-tests.sh` writes hand-made APNG and Exif files).
- Android: the Android SDK and `javap`. WebAssembly: emsdk and Node.

## Corpus

`tools/make-corpus.sh <dir>` generates every image the checks use, so no
local test images are needed:

- **PNG:** RGBA, RGB, LA and L at 8 and 16 bits, each also Adam7; palette, 2-bit
  gray, ICC (RGB and gray), and a 1501x2203 page, plain and Adam7.
- **JPEG:** RGB, 4:2:0, 4:2:2, 4:4:0, 4:4:4, gray, progressive, ICC, CMYK, YCCK,
  and pages.
- **WebP:** lossy and lossless in each layout; a page.
- **AVIF:** each layout, 10-bit 4:4:4, ICC, PQ, HLG; a page.
- **JPEG XL:** VarDCT and modular in each layout, JPEG recompression, ICC, PQ;
  pages, plain and progressive.
- **TIFF:** RGBA, 16-bit, gray, ICC; tiled and stripped pages.
- **JPEG 2000:** RGBA, RGB, gray; a page.
- **Animations:** GIF (with a smaller transparent frame), APNG, WebP, AVIF and
  JPEG XL.
- **HEIF:** an RGBA image and a page, if `heif-enc` is installed.

The ICC profiles come from `tools/make-icc.c` (lcms2): RGB with red and blue
swapped, and gray at gamma 1.0, so a missed transform shows in the pixels.

The corpus has no gain maps or CMYK ICC profiles;
[test-images](https://github.com/wwww-wwww/test-images) `generate.py` and `generate_hdr.py` cover
those.

## Whole suite

```sh
X=build/fakeroot/bin/imagedecoder-cli
C=build/corpus; [ -d $C ] || sh tools/make-corpus.sh $C
sh tools/run-tests.sh $X
$X stream $C/*.*
$X region --rgba8 $C/*.*
for s in 2 3 8; do $X region --rgba8 --sample $s $C/*.*; done
sh tools/sanitize.sh
sh tools/fuzz.sh -max_total_time=300
```

For Android or WASM changes, also run:

```sh
(cd android && ./gradlew :library:assembleRelease) && sh tools/check-jni.sh
node wasm/smoke-test.mjs build-wasm/fakeroot/wasm/imagedecoder.js $C/*.*
```

| Check | What it verifies |
| --- | --- |
| `tools/run-tests.sh [cli]` | Builds its own small corpus. Checks that every format decodes in all three output modes, that streaming in pieces matches decoding whole, that animation frames arrive one at a time and composited, and that Exif orientation moves the pixels. |
| `cli stream [--chunk N]` | Decoding in pushes of N bytes (default 997) gives the same pixels and frames as decoding whole. |
| `cli region --rgba8` | Random regions match crops of the whole frame, and a plain `decode()` afterwards still gives the whole frame. |
| `cli region --rgba8 --sample N` | Sampled regions match a box filter, or the nearest pixels, of the whole frame. Grid-aligned regions are exact crops of the whole image sampled. |
| `cli frames` | Prints each frame's duration and hash, for a manual look. |
| `tools/sanitize.sh [image]...` | Builds the CLI with ASan and UBSan (leak checking on), then runs `run-tests.sh` and the stream and region checks with it. Without arguments it uses the corpus. |
| `tools/fuzz.sh [libFuzzer args]` | Runs libFuzzer with ASan and UBSan over `tools/fuzz.cpp`, which takes each input through a header read, a whole decode, a 509-byte streamed decode, a region and sampled regions. Seeds are the corpus's small files. |
| `tools/check-jni.sh` | Every Kotlin `native` method is exported by the newest `.so`, and the JNI constructor signatures match the compiled classes. |
| `wasm/smoke-test.mjs <module.js> <image>...` | Each file decodes the same whole as streamed in 509-byte pushes; repeated failed calls leave the module working. |

The `region` and `stream` checks compare imagedecoder against its own whole
decode. Only the encoders' inputs tie the results to independent decoders.

Sanitizers and fuzzing instrument `src/` only: the dependencies come
uninstrumented from `build/fakeroot`. A fuzz crash is saved as
`build/fuzz/crash-*`; replay it with `build/fuzz/fuzz <file>`. Add the file to
`build/fuzz/seeds` once it's fixed.

## Benchmarks

```sh
sh tools/bench.sh <ref>... wt [-- image...]
```

This builds `tools/bench.cpp` once for each git ref (`wt` is the working tree)
and times decodes of:
- a flat 3413x4800 page;
- a noise 3413x4800 page;
- the given images, or the corpus pages if none are given.

Each file is decoded in four ways: 19 full-width bands at sample 1 and 8, and
whole at sample 1 and 8.

- **Time:** the best of 3 runs.
- **Memory:** peak RSS minus the peak of a run that only loads the file.

To check a change, compare it against its parent, e.g. `sh tools/bench.sh HEAD wt`.
A regression is a time or memory increase beyond run-to-run noise, which is
about 5% for time and 0.5 MB for memory.
