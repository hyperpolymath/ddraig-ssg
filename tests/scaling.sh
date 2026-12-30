#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
#
# Scaling benchmark: does `ddraig build` take time linear in the page size?
#
#   sh tests/scaling.sh [DDRAIG]
#
# DDRAIG defaults to ./build/exec/ddraig. Needs GNU date (for %N).
#
# For each page shape, builds one page at SCALE_BYTES and at 8 times that, and
# compares the times (best of SCALE_RUNS each). Linear work gives a ratio of
# about 8 (less when start-up time dominates); quadratic work tends to 64. It
# fails above SCALE_MAX_RATIO. A ratio, not a time limit, so the result does not
# depend on how fast the machine is.

set -eu

ddraig=${1:-./build/exec/ddraig}
small=${SCALE_BYTES:-125000}
runs=${SCALE_RUNS:-3}
max_ratio=${SCALE_MAX_RATIO:-20}
large=$((small * 8))

[ -x "$ddraig" ] \
  || { echo "scaling: $ddraig not found; build it with: idris2 Ddraig.idr -o ddraig" >&2; exit 2; }

SOURCE_DATE_EPOCH=1782086400
export SOURCE_DATE_EPOCH
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# page SHAPE BYTES: a page of about BYTES bytes on standard output.
page() {
  page_shape=$1
  page_bytes=$2
  awk -v shape="$page_shape" -v want="$page_bytes" 'BEGIN {
    print "# Title\n"; n = 9
    if (shape == "code")  print "```idris"
    if (shape == "table") print "| a | b |\n|---|---|"
    for (i = 1; n < want; i++) {
      if (shape == "mixed")
        s = sprintf("## Section %d\n\nSome **bold** and *italic* text with `code` and a [link](x.html), a < b & c.\n\n```idris\nfoo : Int -> Int\nfoo x = x + %d\n```\n\n", i, i)
      else if (shape == "headings") s = sprintf("## Heading {%d} & <more>\n\n", i)
      else if (shape == "code")     s = sprintf("foo%d x = if x < 0 && x > \"\" then x else %d\n", i, i)
      else if (shape == "para")     s = sprintf("line %d of one long paragraph with `code`, *stress* and a < b.\n", i)
      else if (shape == "list")     s = sprintf("- item %d with **bold** text\n", i)
      else if (shape == "table")    s = sprintf("| row %d | value & more |\n", i)
      printf "%s", s; n += length(s)
    }
    if (shape == "code") print "```"
  }'
}

# best_ms SHAPE BYTES: the fastest of $runs builds, in milliseconds.
best_ms() {
  bench_shape=$1
  bench_bytes=$2
  src=$work/$bench_shape-$bench_bytes
  mkdir -p "$src"
  page "$bench_shape" "$bench_bytes" > "$src/index.md"
  best=
  i=0
  while [ "$i" -lt "$runs" ]; do
    rm -rf "$work/out"
    t0=$(date +%s%N)
    "$ddraig" build "$src" "$work/out" > "$work/log" 2>&1 \
      || { cat "$work/log" >&2; echo "scaling: FAIL: build failed ($bench_shape, $bench_bytes bytes)" >&2; exit 1; }
    t1=$(date +%s%N)
    ms=$(((t1 - t0) / 1000000))
    if [ -z "$best" ] || [ "$ms" -lt "$best" ]; then best=$ms; fi
    i=$((i + 1))
  done
  echo "$best"
}

status=0
printf '%-9s %12s %12s %7s\n' shape "${small}B" "${large}B" ratio
for shape in mixed headings code para list table; do
  a=$(best_ms "$shape" "$small")
  b=$(best_ms "$shape" "$large")
  [ "$a" -gt 0 ] || a=1
  ratio=$((b / a))
  verdict=
  if [ "$ratio" -gt "$max_ratio" ]; then
    verdict=' FAIL'
    status=1
  fi
  printf '%-9s %10sms %10sms %6sx%s\n' "$shape" "$a" "$b" "$ratio" "$verdict"
done
[ "$status" -eq 0 ] && echo "scaling: ok (every ratio <= ${max_ratio}x for 8x the input)" \
  || echo "scaling: FAIL: time grows faster than the page" >&2
exit "$status"
