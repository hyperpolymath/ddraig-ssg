// SPDX-License-Identifier: MPL-2.0
// Reduce HTML to the things that must agree with Asciidoctor: block and inline
// structure, text including the spaces around inline elements, link targets,
// code language, and preformatted text exactly.
const block = /^(h[1-6]|p|ul|ol|li|pre)$/;
const inline = /^(a|code|strong|em)$/;
const named = { quot: '"', amp: "&", lt: "<", gt: ">", apos: "'", nbsp: "\u00a0" };
const decode = (s) =>
  s.replace(/&(#x[0-9a-fA-F]+|#\d+|\w+);/g, (m, k) =>
    k[0] === "#"
      ? String.fromCodePoint(k[1] === "x" ? parseInt(k.slice(2), 16) : Number(k.slice(1)))
      : (named[k] ?? m),
  ).replace(/[\u2019\u2018]/g, "'");

export function norm(html) {
  const toks = [];
  let pre = 0, li = 0;
  for (const tok of html.split(/(<[^>]+>)/)) {
    const m = tok.match(/^<(\/?)([a-z0-9]+)(.*?)\/?>$/is);
    if (!m) {
      if (tok.startsWith("<!")) continue;
      const last = toks.at(-1);
      if (last?.text !== undefined) last.text += tok;
      else toks.push({ text: tok, pre: pre > 0 });
      continue;
    }
    const [, close, tag, attrs] = m;
    if (tag === "code" && pre) {
      const lang = attrs.match(/language-([^"\s]+)/)?.[1];
      if (!close && lang) toks.findLast((t) => t.tag === "pre").extra = " " + decode(lang);
      continue;
    }
    if (tag === "p" && li) continue; // Asciidoctor wraps item text in <p>
    if (!block.test(tag) && !inline.test(tag)) continue;
    if (tag === "pre") pre += close ? -1 : 1;
    if (tag === "li") li += close ? -1 : 1;
    const href = tag === "a" && !close ? " " + decode(attrs.match(/href="([^"]*)"/)?.[1] ?? "") : "";
    toks.push({ tag, close: !!close, extra: href });
  }
  const out = [];
  toks.forEach((t, i) => {
    if (t.tag) return out.push(`${t.close ? "/" : ""}${t.tag}${t.extra}`);
    if (t.pre) return out.push(JSON.stringify(decode(t.text).replace(/\n$/, "")));
    let s = decode(t.text).replace(/[ \t\r\n]+/g, " ");
    const prev = toks[i - 1], next = toks[i + 1];
    if (!prev || block.test(prev.tag ?? "")) s = s.replace(/^ /, "");
    if (!next || block.test(next.tag ?? "")) s = s.replace(/ $/, "");
    if (s) out.push(JSON.stringify(s));
  });
  return out;
}
