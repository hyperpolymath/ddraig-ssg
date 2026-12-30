#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
#
# Scaling benchmark: does `ddraig build` take time linear in the page size and
# in the number of pages?
#
#   sh tests/scaling.sh [DDRAIG]
#
# DDRAIG defaults to ./build/exec/ddraig. Needs GNU date (for %N).
#
# For each page shape, builds one page at SCALE_BYTES and at 8 times that. For
# page counts, builds SCALE_PAGES small pages and 8 times as many, once all
# passing certification and once all failing it (the error report is its own
# code path). Each time is the best of SCALE_RUNS. Linear work gives a ratio of
# about 8 (less when start-up time dominates); quadratic work tends to 64. It
# fails above SCALE_MAX_RATIO. A ratio, not a time limit, so the result does not
# depend on how fast the machine is.

set -eu

ddraig=${1:-./build/exec/ddraig}
small=${SCALE_BYTES:-125000}
few=${SCALE_PAGES:-1000}
runs=${SCALE_RUNS:-3}
max_ratio=${SCALE_MAX_RATIO:-16}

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

# site SHAPE COUNT DIR: COUNT small pages in DIR. Each page of "failing" skips a
# heading level and has an image without alt text; each page of "pages" passes.
site() {
  site_shape=$1
  site_count=$2
  site_dir=$3
  awk -v shape="$site_shape" -v count="$site_count" -v dir="$site_dir" 'BEGIN {
    for (i = 0; i < count; i++) {
      f = dir "/p" i ".md"
      if (shape == "failing") printf "# Page\n\n### Skipped\n\n![](x.png)\n" > f
      else printf "---\ndescription: page %d\ndate: 2026-01-01\n---\n# Page\n", i > f
      close(f)
    }
  }'
}

# best_ms SHAPE SIZE: the fastest of $runs builds, in milliseconds. SIZE is a
# number of pages for "pages" and "failing", and of bytes for the other shapes.
best_ms() {
  bench_shape=$1
  bench_size=$2
  src=$work/$bench_shape-$bench_size
  mkdir -p "$src"
  want_status=0
  case $bench_shape in
    pages)   site "$bench_shape" "$bench_size" "$src" ;;
    failing) site "$bench_shape" "$bench_size" "$src"; want_status=1 ;;
    *)       page "$bench_shape" "$bench_size" > "$src/index.md" ;;
  esac
  best=
  i=0
  while [ "$i" -lt "$runs" ]; do
    rm -rf "$work/out"
    got_status=0
    t0=$(date +%s%N)
    "$ddraig" build "$src" "$work/out" > "$work/log" 2>&1 || got_status=$?
    t1=$(date +%s%N)
    # a failing site must fail for the expected reason, not for any reason
    if [ "$got_status" -ne "$want_status" ] \
      || { [ "$want_status" -eq 1 ] && ! grep -Fq 'error[DDR0801]' "$work/log"; }; then
      tail -n 20 "$work/log" >&2
      echo "scaling: FAIL: build gave status $got_status ($bench_shape, $bench_size)" >&2
      exit 1
    fi
    ms=$(((t1 - t0) / 1000000))
    if [ -z "$best" ] || [ "$ms" -lt "$best" ]; then best=$ms; fi
    i=$((i + 1))
  done
  echo "$best"
}

# compare SHAPE SIZE UNIT: time SIZE and 8 times SIZE, and judge the ratio.
status=0
compare() {
  shape=$1
  size=$2
  unit=$3
  a=$(best_ms "$shape" "$size")
  b=$(best_ms "$shape" $((size * 8)))
  [ "$a" -gt 0 ] || a=1
  ratio=$((b / a))
  verdict=
  if [ "$ratio" -gt "$max_ratio" ]; then
    verdict=' FAIL'
    status=1
  fi
  printf '%-9s %9s%-6s %8sms %9s%-6s %8sms %6sx%s\n' \
    "$shape" "$size" "$unit" "$a" $((size * 8)) "$unit" "$b" "$ratio" "$verdict"
}

for shape in mixed headings code para list table; do
  compare "$shape" "$small" B
done
for shape in pages failing; do
  compare "$shape" "$few" pages
done
[ "$status" -eq 0 ] && echo "scaling: ok (every ratio <= ${max_ratio}x for 8x the input)" \
  || echo "scaling: FAIL: time grows faster than the input" >&2
exit "$status"
