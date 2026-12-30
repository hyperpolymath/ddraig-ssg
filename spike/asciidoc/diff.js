// Differential test: structure, text, links and code must match Asciidoctor's.
// Usage: bun diff.js a.adoc...   (expects a.html from adoc-spike beside each)
import { $ } from "bun";
import { norm } from "./norm.js";
let bad = 0;
for (const f of process.argv.slice(2)) {
  const ref = norm(await $`asciidoctor -s -a showtitle -o - ${f}`.text());
  const got = norm(await Bun.file(f.replace(/\.adoc$/, ".html")).text());
  let i = 0; while (i < ref.length && ref[i] === got[i]) i++;
  const same = ref.length === got.length && i === ref.length;
  if (!same) bad++;
  console.log(f.padEnd(24), same ? `match (${ref.length} tokens)` : `DIFF at ${i}: ref=${ref.slice(i, i + 3).join(" ")} | got=${got.slice(i, i + 3).join(" ")}`);
}
process.exit(bad ? 1 : 0);
