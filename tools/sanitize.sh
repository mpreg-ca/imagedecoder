#!/bin/sh
# Builds the CLI with ASan+UBSan (dependencies stay uninstrumented), then runs
# run-tests.sh and the stream and region checks under it, on the given images
# or on tools/make-corpus.sh's.
#
#   tools/sanitize.sh [image]...
set -eu
. tools/harness-flags.sh
OUT=build/asan; mkdir -p $OUT
clang++ -std=c++20 -O1 -g -fno-omit-frame-pointer -fsanitize=address,undefined \
  -fno-sanitize-recover=undefined -Isrc $INC cli/main.cpp src/*.cpp -o $OUT/imagedecoder-cli $LIBS
export ASAN_OPTIONS=detect_leaks=1:abort_on_error=1 UBSAN_OPTIONS=print_stacktrace=1
X=$OUT/imagedecoder-cli
sh tools/run-tests.sh $X
if [ $# -eq 0 ]; then
  [ -d $OUT/corpus ] || sh tools/make-corpus.sh $OUT/corpus
  set -- $(ls -d $OUT/corpus/*.* | grep -v '\.icc$')
fi
$X stream "$@" >/dev/null
$X region --rgba8 "$@" >/dev/null
for s in 3 8; do $X region --rgba8 --sample $s "$@" >/dev/null; done
echo "sanitized checks passed"
