#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
# Run from the repository root. All inputs and outputs are disposable.
set -eu
D=${1:-./build/exec/ddraig}
test -x "$D" || { echo "missing binary $D" >&2; exit 2; }
export SOURCE_DATE_EPOCH=1782086400
w=$(mktemp -d)
trap 'rm -rf "$w"' EXIT
cert=.well-known/accessibility-attestation.json
base=https://example.invalid/wiki
reject() {
    rc=0
    "$D" build "$w/src" "$w/$2" "$base" >"$w/log" 2>"$w/err" || rc=$?
    if [ "$rc" != 1 ] || ! grep -Fq "error[$1]" "$w/err"; then
        cat "$w/log" "$w/err" >&2
        echo "expected $1 and exit 1 for $2, got $rc" >&2
        exit 1
    fi
    [ "$2" = site ] || test ! -e "$w/$2/$cert"
}
mkdir "$w/src"
reject DDR0301 empty
printf '%s\n' '---' 'draft: true' '---' '# Draft' >"$w/src/index.md"
reject DDR0301 drafts
printf '# Home\n' >"$w/src/index.md"
printf 'old\n' >"$w/file"
reject DDR0006 file
grep -qx old "$w/file"
mkdir "$w/locked"
chmod 500 "$w/locked"
if [ ! -w "$w/locked" ]; then reject DDR0006 locked; fi
chmod 700 "$w/locked"
chmod 000 "$w/src/index.md"
if [ ! -r "$w/src/index.md" ]; then reject DDR0006 unreadable; fi
chmod 600 "$w/src/index.md"
mkdir "$w/src/templates"
printf '{{> missing}}\n{{content}}\n' >"$w/src/templates/default.html"
reject DDR0006 partial
rm "$w/src/templates/default.html"
printf '%s\n' '---' 'template: absent' '---' '# Home' >"$w/src/index.md"
reject DDR0006 missinglayout
printf '# Home\n' >"$w/src/index.md"
cp "$w/src/index.md" "$w/src/index.markdown"
reject DDR0007 duplicate
rm "$w/src/index.markdown"
for path in index.html INDEX.HTML feed.xml sitemap.xml "$cert" assets/style.css index.html/sub; do
    target="$w/src/public/$path"
    mkdir -p "$(dirname "$target")"
    printf 'shadow\n' >"$target"
    reject DDR0007 conflict
    test ! -e "$w/conflict"
    rm "$target"
done
mkdir -p "$w/src/assets" "$w/src/public/.well-known" "$w/site"
printf '\000\377\015\012\200\000' >"$w/src/assets/icon.bin"
cp "$w/src/assets/icon.bin" "$w/src/public/favicon.ico"
printf 'body { color: black; }\n' >"$w/src/assets/style.css"
printf 'test\n' >"$w/src/public/.well-known/security.txt"
printf '# Home\n\n<div>Raw</div>\n' >"$w/src/index.md"
"$D" build "$w/src" "$w/site" "$base"
for path in assets/icon.bin assets/style.css; do
    cmp "$w/src/$path" "$w/site/$path"
done
cmp "$w/src/public/favicon.ico" "$w/site/favicon.ico"
cmp "$w/src/public/.well-known/security.txt" "$w/site/.well-known/security.txt"
for path in feed.xml sitemap.xml "$cert"; do
    grep -Fq "$base/index.html" "$w/site/$path"
done
grep -Fq '"certified": true, "unchecked_raw_html_blocks": 1' "$w/site/$cert"
cp -R "$w/site" "$w/before"
printf '# Changed\n' >"$w/src/index.md"
reject DDR0007 site
diff -r "$w/before" "$w/site"
printf '# Home\n\n### Skipped\n\n![](chart.png)\n' >"$w/src/index.md"
rc=0
"$D" build "$w/src" "$w/failed" "$base" >"$w/log" 2>"$w/err" || rc=$?
test "$rc" = 1
grep -Fq 'error[DDR0801]' "$w/err"
grep -Fq '"certified": false' "$w/failed/$cert"
grep -Fq 'heading levels skip a level' "$w/failed/$cert"
echo 'build integrity: ok'
