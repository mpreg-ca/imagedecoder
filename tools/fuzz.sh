#!/bin/sh
# Builds tools/fuzz.cpp with libFuzzer+ASan+UBSan and fuzzes it, seeded from
# the small files of tools/make-corpus.sh (pages make each run seconds long).
#
#   tools/fuzz.sh [libFuzzer args, e.g. -max_total_time=600 -jobs=8]
# Crashes land in build/fuzz/ as crash-*; replay one with build/fuzz/fuzz <file>.
set -eu
. tools/harness-flags.sh
OUT=build/fuzz; mkdir -p $OUT/corpus
if [ ! -d $OUT/seeds ]; then
  sh tools/make-corpus.sh $OUT/seeds; rm -rf $OUT/seeds/*page* $OUT/seeds/icc
fi
clang++ -std=c++20 -O1 -g -fsanitize=fuzzer,address,undefined -fno-sanitize-recover=undefined \
  -Isrc $INC tools/fuzz.cpp src/*.cpp -o $OUT/fuzz $LIBS
cd $OUT && exec ./fuzz -max_len=1048576 -rss_limit_mb=4096 -timeout=20 "$@" corpus seeds
