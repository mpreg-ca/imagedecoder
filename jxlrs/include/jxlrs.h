/* C ABI over jxl-rs (jxlrs/src/lib.rs). One decoder per handle, not shared
 * between threads. Every call but jxlrs_new and jxlrs_free returns
 * JXLRS_ERROR on failure, with jxlrs_error saying why; a panic inside jxl-rs
 * is one, and leaves the handle failed until jxlrs_reset. */
#pragma once

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct JxlRsDecoder JxlRsDecoder;

enum {
  JXLRS_ERROR = -1,
  JXLRS_NEED_MORE_INPUT = 0,
  JXLRS_BASIC_INFO = 1,
  JXLRS_FRAME_HEADER = 2,
  /* A frame finished and another follows. */
  JXLRS_FRAME_COMPLETE = 3,
  /* The last frame finished. */
  JXLRS_LAST_FRAME_COMPLETE = 4,
  JXLRS_COMPLETE = 5,
};

enum {
  JXLRS_TRANSFER_OTHER = 0,
  JXLRS_TRANSFER_LINEAR = 1,
  JXLRS_TRANSFER_PQ = 2,
  JXLRS_TRANSFER_HLG = 3,
};

enum {
  JXLRS_PRIMARIES_OTHER = 0,
  JXLRS_PRIMARIES_SRGB = 1,
  JXLRS_PRIMARIES_BT2100 = 2,
  JXLRS_PRIMARIES_P3 = 3,
};

typedef struct {
  /* Oriented, and after any crop and downsampling set. */
  uint32_t width;
  uint32_t height;
  uint32_t bits_per_sample;
  uint32_t float_samples;
  uint32_t gray;
  uint32_t alpha;
  uint32_t animated;
  uint32_t tps_numerator;
  uint32_t tps_denominator;
  uint32_t num_loops;
  /* Exif values, 1-8: already applied to the pixels. */
  uint32_t orientation;
} JxlRsBasicInfo;

/* Where a frame is drawn: `rows` rows of `row_bytes`, `stride` apart. */
typedef struct {
  uint8_t *data;
  size_t stride;
  size_t row_bytes;
  size_t rows;
} JxlRsOutput;

/* Up to `threads` threads (from one pool for the process); 1 or 0 decodes on
 * the caller's. A file whose image, or any frame, holds more than
 * `sample_limit` samples (pixels x channels) is an error; 0 sets none. */
JxlRsDecoder *jxlrs_new(uint32_t threads, uint64_t sample_limit);
void jxlrs_free(JxlRsDecoder *dec);
/* Back to the start of a file: process() wants its bytes from the first. */
int jxlrs_reset(JxlRsDecoder *dec);
const char *jxlrs_error(const JxlRsDecoder *dec);

/* Reads from the `size` bytes at `data` and returns the next event; *consumed
 * says how many it took. The rest, and any more, go to the next call. `out`
 * (null for none) is drawn into between a frame header and its completion. */
int jxlrs_process(JxlRsDecoder *dec, const uint8_t *data, size_t size,
                  size_t *consumed, const JxlRsOutput *out);
/* Draws what the input so far gives into `out`: 1 if any pixel changed. */
int jxlrs_flush(JxlRsDecoder *dec, const JxlRsOutput *out);

/* After JXLRS_BASIC_INFO. */
int jxlrs_basic_info(const JxlRsDecoder *dec, JxlRsBasicInfo *info);
/* Interleaved: 1 gray, 2 gray+alpha, 3 RGB, 4 RGBA; 8 or 16 bits. Before the
 * first frame header. Alpha comes out straight. */
int jxlrs_set_format(JxlRsDecoder *dec, uint32_t channels, uint32_t bits);
/* 0-3: shrinks the output by 2^shift. Before the first frame header. */
int jxlrs_set_downsampling(JxlRsDecoder *dec, uint32_t shift);
/* In full-size oriented pixels; the origin a multiple of 2^shift, unoriented.
 * Before the first frame header. */
int jxlrs_set_crop(JxlRsDecoder *dec, uint32_t x, uint32_t y, uint32_t width,
                   uint32_t height);

/* The profile pixels come out in, once the format is set: valid until the
 * next call on `dec`. */
int jxlrs_output_icc(JxlRsDecoder *dec, const uint8_t **data, size_t *size);
int jxlrs_output_transfer(const JxlRsDecoder *dec);
int jxlrs_output_primaries(const JxlRsDecoder *dec);

/* The first Exif box's TIFF data, once the decoder has read past the box:
 * empty for none, one not yet read, or one past 64 MiB. Valid until the next
 * call on `dec`. */
int jxlrs_exif(JxlRsDecoder *dec, const uint8_t **data, size_t *size);

/* The current frame's duration in milliseconds, after JXLRS_FRAME_HEADER. */
double jxlrs_frame_duration_ms(const JxlRsDecoder *dec);

#ifdef __cplusplus
}
#endif
