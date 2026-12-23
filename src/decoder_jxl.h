#pragma once

#include "decoder_base.h"

#include <string.h>

#include <jxlrs.h>

namespace imagedecoder {

class JpegXlDecoder : public BaseDecoder {
public:
  JpegXlDecoder();
  ~JpegXlDecoder() override;

  bool read_header() override;
  StepResult decode_impl(const DecodeOptions &opts) override;

  uint32_t frame_count() const override { return m_frame_count; }
  uint32_t loop_count() const override {
    return m_basic.animated ? m_basic.num_loops : 0;
  }
  cmsHPROFILE get_color_profile() override { return m_src_profile; }
  std::string get_name() override { return "JXL"; }
  std::vector<uint8_t> exif_data() override { return m_exif; }

  HdrKind hdr_kind() const override { return m_hdr_kind; }
  float hdr_headroom() const override { return m_hdr_headroom; }
  int hdr_primaries() const override { return m_primaries; }

  static bool is_jxl(const uint8_t *data) {
    static const uint8_t kContainer[12] = {0,   0,   0,    0x0c, 'J',  'X',
                                           'L', ' ', 0x0d, 0x0a, 0x87, 0x0a};
    return (data[0] == 0xff && data[1] == 0x0a) ||
           memcmp(data, kContainer, 12) == 0;
  }

protected:
  void restart() override;
  void rewind_codec() override;
  InvalidRect begin_region(const InvalidRect &want) override;
  uint32_t begin_scale(uint32_t sample, uint32_t aligned,
                       const InvalidRect &want) override;

private:
  void create();
  void close();
  // Next event; input taken from m_source and output drawn into `out`.
  int process(const JxlRsOutput *out);
  // Until the decoder has the basic info again: false wanting more input.
  bool reach_basic_info();
  void read_basic_info();
  void read_colour();
  void read_exif();
  JxlRsOutput output();
  void present(const DecodeOptions &opts);

  JxlRsDecoder *m_dec = nullptr;
  JxlRsBasicInfo m_basic = {};
  // Since the last reset: the decoder passed its basic info (and has the
  // format), and has the region's crop and shift.
  bool m_dec_info = false;
  bool m_configured = false;
  bool m_in_frame = false;
  // A whole file not sampled: frames are drawn straight into m_buffer.
  bool m_direct = false;
  bool m_complete = false;
  bool m_last_frame = false;
  bool m_advance_frame = false;
  size_t m_last_consumed = 0;
  std::vector<uint8_t> m_raw;

  uint32_t m_frame_count = 1;
  size_t m_row_stride = 0;
  SrgbTransform m_srgb;

  HdrKind m_hdr_kind = HdrKind::None;
  float m_hdr_headroom = 0.0f;
  int m_primaries = CICP_PRIMARIES_BT709;

  cmsHPROFILE m_src_profile = nullptr;
  std::vector<uint8_t> m_exif;
};

} // namespace imagedecoder
