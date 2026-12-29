// Differential test: structure, text, links and code must match Asciidoctor's.
// Usage: bun diff.js a.adoc...   (expects a.html from adoc-spike beside each)
import { $ } from "bun";
const keep = /^(h[1-6]|p|ul|ol|li|pre|code|strong|em|a)$/;
const ent = { quot: '"', amp: "&", lt: "<", gt: ">", "#8217": "'", "#8216": "'", "#8201": "", "#8212": "--", "#8203": "" };
const decode = (s) => s.replace(/&(#?\w+);/g, (m, k) => ent[k] ?? m).replace(/[\u2019\u2018]/g, "'");
function norm(html) {
  const out = []; let text = "", pre = 0, li = 0;
  // Whitespace is significant inside <pre>; only the final newline is not.
  const push = () => {
    const t = pre ? decode(text).replace(/\n$/, "") : decode(text).replace(/\s+/g, " ").trim();
    if (t) out.push(JSON.stringify(t));
    text = "";
  };
  for (const tok of html.split(/(<[^>]+>)/)) {
    const m = tok.match(/^<(\/?)([a-z0-9]+)([^>]*?)\/?>$/i);
    if (!m) { if (!tok.startsWith("<!")) text += tok; continue; }
    const [, close, tag, attrs] = m;
    if (!keep.test(tag)) continue;
    if (tag === "code" && pre) continue;          // wrapper inside <pre>
    if (tag === "p" && li) continue;              // Asciidoctor wraps item text
    push();
    if (tag === "pre") pre += close ? -1 : 1;
    if (tag === "li") li += close ? -1 : 1;
    const href = tag === "a" && !close ? " " + (attrs.match(/href="([^"]*)"/)?.[1] ?? "") : "";
    out.push(`${close}${tag}${href}`);
  }
  push(); return out;
}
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
