#!/bin/sh
# Generates a corpus covering each decoder's paths: every channel layout per
# format, ICC and HDR variants, animations, and 1501x2203 pages for region and
# sampling checks.
#
#   tools/make-corpus.sh <dir>
# Needs ImageMagick, cjpeg, exiftool, cwebp, img2webp, avifenc, cjxl, a C compiler
# and build/fakeroot (for lcms2). heif-enc if present, else no HEIF.
set -eu
F=$(realpath ${FAKEROOT:-build/fakeroot}); TOOLS=$(realpath "$(dirname "$0")")
D=$1; mkdir -p "$D"; cd "$D"
cc -I"$F/include" "$TOOLS/make-icc.c" -o make-icc -L"$F/lib" -llcms2 -lm -lpthread && mkdir -p icc && ./make-icc icc && rm make-icc
q() { "$@" >/dev/null 2>&1 || { echo "failed: $*" >&2; exit 1; }; }
icc() { q exiftool -overwrite_original "-icc_profile<=icc/$1" "$2"; }

# Sources: RGBA with a transparent ramp, at 301x197 (odd, for edge MCUs and
# subsampled chroma) and as a page.
for s in 301x197:src page:page; do
  g=${s%%:*}; n=${s#*:}; [ $g = page ] && g=1501x2203
  magick -size $g plasma: -seed 2 \( -size $g gradient:white-black \) -alpha off \
    -compose CopyOpacity -composite PNG32:$n.png
  magick $n.png -alpha off PNG24:${n}_rgb.png
  magick $n.png -colorspace Gray PNG:${n}_la.png
  magick $n.png -alpha off -colorspace Gray PNG:${n}_l.png
  magick ${n}_rgb.png $n.ppm  # cjpeg reads no PNG
done

# PNG: 8/16-bit, every layout, Adam7, palette, low bit depth, ICC, APNG.
for l in "" _rgb _la _l; do
  cp src$l.png png8$l.png
  magick src$l.png -define png:bit-depth=16 png16$l.png
  magick src$l.png -interlace PNG png8$l.adam7.png
  magick src$l.png -define png:bit-depth=16 -interlace PNG png16$l.adam7.png
done
magick src_rgb.png -colors 60 PNG8:png_pal.png
magick src_l.png -depth 2 png_gray2.png
magick src.png -profile icc/gbr.icc png_gbr.png
magick src_l.png -profile icc/gray10.icc png_gray10.png
magick src_rgb.png -profile icc/gbr.icc -define png:bit-depth=16 -interlace PNG png16_gbr.adam7.png
cp page.png png_page.png; magick page_rgb.png -interlace PNG png_page.adam7.png

# JPEG: RGB, every subsampling, gray, progressive, ICC, CMYK/YCCK.
cjpeg -rgb -outfile jpg_rgb.jpg src.ppm
for ss in 2x2:420 2x1:422 1x2:440 1x1:444; do cjpeg -sample ${ss%%:*} -outfile jpg_${ss#*:}.jpg src.ppm; done
cjpeg -grayscale -outfile jpg_l.jpg src.ppm
cjpeg -progressive -outfile jpg_prog.jpg src.ppm
cp jpg_444.jpg jpg_gbr.jpg; icc gbr.icc jpg_gbr.jpg
cp jpg_l.jpg jpg_gray10.jpg; icc gray10.icc jpg_gray10.jpg
magick src_rgb.png -colorspace CMYK jpg_ycck.jpg
magick src_rgb.png -colorspace CMYK -define jpeg:colorspace=CMYK jpg_cmyk.jpg
cjpeg -outfile jpg_page.jpg page.ppm; cjpeg -progressive -outfile jpg_page.prog.jpg page.ppm

# WebP: lossy and lossless, every layout, animation.
for l in "" _rgb _la _l; do
  q cwebp src$l.png -o webp$l.webp; q cwebp -lossless src$l.png -o webp$l.lossless.webp
done
q cwebp -q 90 page_rgb.png -o webp_page.webp

# AVIF: every layout, 4:2:0 and 4:4:4, 10-bit, ICC, PQ, HLG, sequence.
for l in "" _rgb; do q avifenc -q 80 src$l.png avif$l.avif; done
for l in _la _l; do q avifenc -q 80 -y 400 src$l.png avif$l.avif; done
q avifenc -y 444 -d 10 src_rgb.png avif_444_10.avif
q avifenc --icc icc/gbr.icc src_rgb.png avif_gbr.avif
magick src_rgb.png -define png:bit-depth=16 src16.png
q avifenc -d 10 --cicp 9/16/9 src16.png avif_pq.avif
q avifenc -d 10 --cicp 9/18/9 src16.png avif_hlg.avif
q avifenc -q 80 page_rgb.png avif_page.avif

# JPEG XL: VarDCT and modular, every layout, JPEG recompression, ICC, PQ,
# progressive, animation.
for l in "" _rgb _la _l; do
  q cjxl src$l.png jxl$l.jxl; q cjxl --modular=1 src$l.png jxl$l.modular.jxl
done
q cjxl jpg_420.jpg jxl_jpeg.jxl --lossless_jpeg=1
q cjxl jpg_l.jpg jxl_jpeg_l.jxl --lossless_jpeg=1
q cjxl png_gbr.png jxl_gbr.jxl; q cjxl png_gray10.png jxl_gray10.jxl
q cjxl src16.png jxl_pq.jxl -x color_space=RGB_D65_202_Rel_PeQ
q cjxl -p page_rgb.png jxl_page.prog.jxl; q cjxl page_rgb.png jxl_page.jxl

# TIFF: 8/16-bit, alpha, gray, strips and tiles, ICC. JPEG 2000: layouts.
magick src.png tif_rgba.tif; magick src_rgb.png -depth 16 tif_rgb16.tif
magick src_l.png tif_l.tif; magick src_rgb.png -profile icc/gbr.icc tif_gbr.tif
magick page_rgb.png -define tiff:tile-geometry=256x256 tif_page.tiled.tif
magick page_rgb.png -define tiff:rows-per-strip=16 tif_page.strips.tif
magick src.png jp2_rgba.jp2; magick src_rgb.png jp2_rgb.jp2; magick src_l.png jp2_l.jp2
magick page_rgb.png jp2_page.jp2

# Animations: full frames, then a smaller later frame with transparency.
for c in red lime blue; do magick -size 40x30 xc:$c f_$c.png; done
magick -size 20x10 xc:none -fill yellow -draw "circle 10,5 10,9" f_sub.png
magick -delay 10 -loop 0 f_red.png f_lime.png -page +10+10 f_sub.png -page +0+0 f_blue.png anim.gif
magick -delay 10 f_red.png f_lime.png f_blue.png APNG:anim.png
q img2webp -loop 0 -d 100 f_red.png f_lime.png f_blue.png -o anim.webp
q avifenc --fps 10 f_red.png f_lime.png f_blue.png anim.avif
q cjxl anim.png anim.jxl

if command -v heif-enc >/dev/null; then
  q heif-enc -q 80 src.png -o heif_rgba.heic; q heif-enc -q 80 page_rgb.png -o heif_page.heic
fi
rm -f f_*.png src* page*
