// bench <load|bands|whole> <file> <sample> <reps>: best wall time (ms) of a decode,
// 19 full-width bands for `bands`. Built and run by tools/bench.sh.
#include "decoder_factory.h"
#include <chrono>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <iterator>
#include <vector>
using namespace imagedecoder;
int main(int argc, char **argv) {
  const char *mode = argv[1];
  std::ifstream f(argv[2], std::ios::binary);
  std::vector<uint8_t> data((std::istreambuf_iterator<char>(f)), {});
  const uint32_t s = atoi(argv[3]); const int reps = atoi(argv[4]);
  DecodeOptions o; o.output_mode = OutputMode::Rgba8;
  double best = 1e30;
  for (int i = 0; i < reps; i++) {
    auto dec = create_decoder(data.data(), data.size()); dec->set_data(data.data(), data.size());
    dec->read_header();
    if (!strcmp(mode, "load")) { best = 0; continue; }
    const uint32_t W = dec->info.width, H = dec->info.height;
    auto t0 = std::chrono::steady_clock::now();
    if (!strcmp(mode, "whole")) {
      dec->decode_region(o, nullptr, s);
    } else {
      const uint32_t band = (H + 18) / 19;
      for (uint32_t y = 0; y < H; y += band) {
        InvalidRect r{0, y, W, std::min(band, H - y)};
        dec->decode_region(o, &r, s);
      }
    }
    best = std::min(best, std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t0).count());
  }
  printf("%.1f\n", best);
}
