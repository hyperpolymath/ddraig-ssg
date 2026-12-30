#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
# SPIKE test: every file in cases/reject must be refused; every file in
# cases/accept, plus any .adoc given as an argument, must give the same
# structure, text, links and code as Asciidoctor.
# Needs idris2 0.8.0, asciidoctor and bun. Run from anywhere.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp "$here/../../Html.idr" "$here/../../Attest.idr" "$here/../../Asciidoc.idr" "$here/../../AsciidocHtml.idr" "$work/"
cp "$here/Driver.idr" "$work/Main.idr"
(cd "$work" && idris2 --check Asciidoc.idr && idris2 Main.idr -o adoc-spike)
tool="$work/build/exec/adoc-spike"
bad=0
for f in "$here"/cases/reject/*.adoc; do
  if "$tool" "$f" > /dev/null; then echo "ACCEPTED but must be refused: $f"; bad=1; fi
done
n=0
for f in "$here"/cases/accept/*.adoc "$@"; do
  n=$((n + 1))
  cp "$f" "$work/in$n.adoc"
  "$tool" "$work/in$n.adoc" > "$work/in$n.html" || { echo "REFUSED but must be accepted: $f"; cat "$work/in$n.html"; bad=1; }
done
[ "$bad" = 0 ] || exit 1
bun "$here/diff.js" "$work"/in*.adoc
