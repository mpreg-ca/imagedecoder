#!/bin/sh
# Time and peak memory of decodes, for each git ref given ("wt" is the working
# tree), over generated flat and noise pages plus the given images, or
# tools/make-corpus.sh's pages.
#
#   tools/bench.sh <ref|wt>... [-- image...]
# Peak memory is the process's maximum RSS (/usr/bin/time) less that of a run
# that only loads the file. Time is the best of 3.
set -eu
. tools/harness-flags.sh
OUT=build/bench; mkdir -p $OUT
refs=""
while [ $# -gt 0 ] && [ "$1" != -- ]; do refs="$refs $1"; shift; done
[ $# -gt 0 ] && shift
[ -n "$refs" ] || { echo "usage: tools/bench.sh <ref|wt>... [-- image...]" >&2; exit 1; }

for r in $refs; do
  rm -rf $OUT/src_$r; mkdir -p $OUT/src_$r
  if [ $r = wt ]; then cp -r src $OUT/src_$r/; else git archive $r src | tar -x -C $OUT/src_$r; fi
  c++ -std=c++20 -O2 -DNDEBUG -I$OUT/src_$r/src $INC tools/bench.cpp $OUT/src_$r/src/*.cpp -o $OUT/bench_$r $LIBS
done

[ -f $OUT/flat.png ] || magick -size 3413x4800 xc:white -fill black -draw "rectangle 300,400 3100,4400" \
  -fill gray -draw "circle 1700,2400 1700,3400" $OUT/flat.png
[ -f $OUT/noise.png ] || magick -size 3413x4800 plasma:fractal -seed 5 $OUT/noise.png

run() { # mode file sample
  for r in $refs; do
    base=$( { /usr/bin/time -f %M $OUT/bench_$r load "$2" 1 1 >/dev/null; } 2>&1 )
    out=$( { /usr/bin/time -f %M $OUT/bench_$r "$1" "$2" "$3" 3; } 2>&1 )
    printf "%-28s %-5s /%-2s %-10s %9s ms %8.1f MB\n" "$(basename "$2")" "$1" "$3" "$r" \
      "$(echo "$out" | head -1)" "$(echo "($(echo "$out" | tail -1) - $base) / 1024" | bc -l)"
  done
}
if [ $# -eq 0 ]; then
  [ -d $OUT/corpus ] || sh tools/make-corpus.sh $OUT/corpus
  set -- $OUT/corpus/*page*
fi
for f in $OUT/flat.png $OUT/noise.png "$@"; do
  for s in 1 8; do run bands "$f" $s; done
  run whole "$f" 1; run whole "$f" 8
done
