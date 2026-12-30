#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
# Build the batch parser and run the differential fuzzer.
#   sh fuzz.sh SEED ROUNDS [PER_ROUND [SEED_DOCUMENT...]]
# Needs idris2 0.8.0 (or IDRIS_IMAGE, a docker image that has it), asciidoctor, bun.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
mkdir "$work/batch"
cp "$here/../../Html.idr" "$here/../../Asciidoc.idr" "$here/../../AsciidocHtml.idr" "$work/batch/"
cp "$here/Batch.idr" "$work/batch/Main.idr"
if [ -n "${IDRIS_IMAGE:-}" ]; then
  box=$(docker run -d -v "$work:/w" -w /w "$IDRIS_IMAGE" sleep 86400)
  trap 'docker rm -f "$box" > /dev/null; rm -rf "$work" 2> /dev/null || true' EXIT
  docker exec -w /w/batch "$box" idris2 Main.idr -o batch
  RUN="docker exec -w /w $box" bun "$here/fuzz.js" "$work" "$@"
else
  trap 'rm -rf "$work"' EXIT
  (cd "$work/batch" && idris2 Main.idr -o batch)
  bun "$here/fuzz.js" "$work" "$@"
fi
