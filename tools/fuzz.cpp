// libFuzzer target: header, whole decode, a streamed decode, a region and a
// sampled region of one input. Built by tools/fuzz.sh.
#include "decoder_factory.h"
#include <algorithm>
using namespace imagedecoder;

static void run(const uint8_t *data, size_t size, bool stream) {
  auto dec = create_decoder(data, size);
  if (!dec) return;
  DecodeOptions o; o.output_mode = OutputMode::Rgba8;
  try {
    if (stream) {
      // 509-byte pushes, a decode after each, then decode until done.
      size_t at = 0;
      for (int stalled = 0; stalled < 8;) {
        if (at < size) {
          const size_t n = std::min<size_t>(509, size - at);
          dec->push_data(data + at, n);
          if ((at += n) == size) dec->mark_complete();
        }
        const DecodeProgress p = dec->decode(o);
        if (p.complete) break;
        if (at == size && !p.changed) stalled++;
      }
      return;
    }
    dec->set_data(data, size);
    if (!dec->read_header()) return;
    // Bound memory: libFuzzer's default rss limit is 2 GB.
    if (uint64_t(dec->info.width) * dec->info.height > (1u << 22)) return;
    const uint32_t w = dec->info.width, h = dec->info.height;
    dec->decode_region(o, nullptr, 1);
    InvalidRect r{w / 4, h / 3, std::max(1u, w / 2), std::max(1u, h / 3)};
    dec->decode_region(o, &r, 1);
    dec->decode_region(o, &r, 3);
    dec->decode_region(o, nullptr, 8);
  } catch (const std::exception &) {
  }
}

extern "C" int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size) {
  run(data, size, false);
  run(data, size, true);
  return 0;
}
