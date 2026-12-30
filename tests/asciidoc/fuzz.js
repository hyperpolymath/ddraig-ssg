// SPDX-License-Identifier: MPL-2.0
// Differential fuzzer: random documents, the parser over all of them,
// Asciidoctor over what it accepts, and a shrunk example for each mismatch.
//
//   bun fuzz.js WORKDIR SEED ROUNDS [PER_ROUND]
//
// WORKDIR/batch must be the built Batch.idr. RUN (env) is the command prefix
// that runs it with WORKDIR as current directory, e.g. "docker exec -w /w box".
import { $ } from "bun";
import { mkdirSync, rmSync, readFileSync, existsSync } from "node:fs";
import { norm } from "./norm.js";

const [work, seedArg, rounds, perRound = "2000", ...seedFiles] = process.argv.slice(2);
// real documents to mutate: the accepted cases and any files given
const seeds = [
  ...[...new Bun.Glob("cases/accept/*.adoc").scanSync(import.meta.dir)].sort((a, b) => Number(a > b) - Number(a < b)).map((p) => `${import.meta.dir}/${p}`),
  ...seedFiles,
].map((p) => readFileSync(p, "utf8"));
const run = (process.env.RUN ?? "").split(" ").filter(Boolean);
let state = Number(seedArg) >>> 0;
const rnd = () => {
  state = (state + 0x6d2b79f5) >>> 0;
  let t = state;
  t = Math.imul(t ^ (t >>> 15), t | 1);
  t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
  return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
};
const pick = (a) => a[Math.floor(rnd() * a.length)];
const times = (n, f) => Array.from({ length: n }, f);

const words = ["a", "bb", "word", "Z3", "x", "it's", "C++", "snake_case", "A_B", "3.14", "v2", "the", "é", "1", "I"];
const punct = [".", ",", ";", ":", "!", "?", "'", '"', ")", "("];
const marks = [..."*`+_#^~[]{}<>()-.=:/\"'&;|!?@$%\\,", "\t", "\u2014", "\u2019", "\u201c", "\u00a0", "\u2026", "\u00e9", "\u4e2d"];
const multi = ["**", "``", "__", "++", "##", "--", "...", "->", "=>", "<-", "<=", "<<", ">>", "[[", "]]", "(C)",
  "link:", "https://", "http://", "image:", "a.org", "x@y.com", "&amp;", "&#1;", "{x}", "[x]", "[]", "[a=b]", "^]",
  "'`", "`'", '"`', '`"', "::", ":: ", "//", " +", "* ", ". ", "- ", "# ", "= ", "== ", "----", "....", "|===",
  "NOTE:", "<<<", "'''", "```", "kbd:[", "footnote:[", "[source,bash]", "[arabic]", "[.a]", "[#b]", "{nbsp}", "  "];
const nice = () => pick([
  () => `*${pick(words)}*`, () => `\`${pick(words)}\``, () => `\`+${pick(words)} ${pick(marks)}+\``,
  () => `link:https://a.org/${pick(words)}[${pick(words)}]`, () => `https://a.org/x[${pick(words)}]`,
  () => `https://a.org/${pick(words)}`, () => `link:/d.html[]`, () => `*${pick(words)} ${pick(words)}*`,
  () => `\`${pick(marks)}${pick(words)}\``, () => `\`${pick(words)}${pick(marks)} ${pick(words)}\``,
])();
const atom = (wild) => {
  const r = rnd();
  if (r < 0.45) return pick(words);
  if (r < 0.55) return pick(words) + pick(punct);
  if (r < 0.66) return nice();
  if (r < 0.7) return nice() + pick(punct);
  if (r < 0.7 + wild * 0.15) return pick(marks);
  if (r < 0.7 + wild * 0.25) return pick(multi);
  if (r < 0.7 + wild * 0.3) return pick(marks) + pick(words) + pick(marks);
  return pick(words);
};
const inline = (wild) => {
  let s = atom(wild);
  for (const _ of times(Math.floor(rnd() * 5), () => 0)) s += (rnd() < 0.85 ? " " : "") + atom(wild);
  return s;
};
const line = (wild) => {
  const r = rnd();
  if (r < 0.24) return "";
  if (r < 0.52) return inline(wild);
  if (r < 0.62) return "* " + inline(wild);
  if (r < 0.68) return ". " + inline(wild);
  if (r < 0.74) return pick(["== ", "=== ", "==== ", "====== "]) + inline(wild);
  if (r < 0.82) return pick(["----", "...."]);
  if (r < 0.85) return pick(["[source,bash]", "[source,json]", "[arabic]"]);
  if (r < 0.88) return "// " + pick(words);
  if (r < 0.88 + wild * 0.08) return pick(multi) + (rnd() < 0.5 ? inline(wild) : "");
  if (r < 0.88 + wild * 0.1) return " " + inline(wild);
  return inline(wild);
};
const doc = () => {
  const wild = pick([0, 0.2, 0.5, 1]);
  const title = rnd() < 0.97 ? "= " + (rnd() < 0.7 ? pick(words) : inline(wild)) : inline(wild);
  const gap = rnd() < 0.95 ? "\n\n" : "\n";
  return title + gap + times(1 + Math.floor(rnd() * 9), () => line(wild)).join("\n") + "\n";
};

// a few small edits to a real document
const mutate = (text) => {
  for (const _ of times(1 + Math.floor(rnd() * 4), () => 0)) {
    const i = Math.floor(rnd() * text.length);
    const r = rnd();
    if (r < 0.55) text = text.slice(0, i) + (rnd() < 0.7 ? pick(marks) : pick(multi)) + text.slice(i);
    else if (r < 0.75) text = text.slice(0, i) + text.slice(i + 1 + Math.floor(rnd() * 3));
    else {
      const ls = text.split("\n"), a = Math.floor(rnd() * ls.length);
      if (r < 0.85) ls.splice(a, 1);
      else if (r < 0.93) ls.splice(a, 0, line(0.5));
      else ls.splice(a, 0, ls[Math.floor(rnd() * ls.length)]);
      text = ls.join("\n");
    }
  }
  return text;
};
const next = () => (seeds.length && rnd() < 0.3 ? mutate(pick(seeds)) : doc());

async function accepted(dir, texts) {
  rmSync(dir, { recursive: true, force: true });
  mkdirSync(dir, { recursive: true });
  const names = texts.map((_, i) => `d${i}.adoc`);
  await Promise.all(texts.map((t, i) => Bun.write(`${dir}/${names[i]}`, t)));
  const rel = dir.slice(work.length + 1);
  await Bun.write(`${dir}/list`, names.map((n) => `${rel}/${n}`).join("\n") + "\n");
  const out = await $`${run} ./batch/build/exec/batch ${rel + "/list"}`.cwd(work).text();
  return out.split("\n").filter(Boolean).map((p) => p.slice(rel.length + 1));
}
async function mismatches(dir, texts) {
  const ok = await accepted(dir, texts);
  if (!ok.length) return { ok: 0, bad: [] };
  mkdirSync(`${dir}/ref`, { recursive: true });
  for (let i = 0; i < ok.length; i += 500)
    await $`asciidoctor -q -S secure -s -a showtitle -D ref ${ok.slice(i, i + 500)}`.cwd(dir).quiet().nothrow();
  const bad = [];
  for (const n of ok) {
    const ref = `${dir}/ref/${n.replace(/\.adoc$/, ".html")}`;
    const a = existsSync(ref) ? norm(readFileSync(ref, "utf8")) : ["<no asciidoctor output>"];
    const b = norm(readFileSync(`${dir}/${n}.html`, "utf8"));
    if (a.join("\u0001") !== b.join("\u0001")) bad.push({ i: Number(n.slice(1, -5)), a, b });
  }
  return { ok: ok.length, bad };
}
// Delta debugging: drop lines, then characters, while the mismatch persists.
async function shrink(text) {
  const still = async (cands) => {
    const { bad } = await mismatches(`${work}/shrink`, cands);
    return bad.length ? cands[Math.min(...bad.map((x) => x.i))] : null;
  };
  for (const sep of ["\n", ""]) {
    let parts = text.split(sep), size = Math.ceil(parts.length / 2);
    while (size >= 1) {
      const cands = [];
      for (let i = 0; i < parts.length; i += size) cands.push([...parts.slice(0, i), ...parts.slice(i + size)].join(sep));
      const hit = await still(cands.filter((c) => c !== text));
      if (hit !== null) { text = hit; parts = text.split(sep); size = Math.min(size, Math.ceil(parts.length / 2)); }
      else size = size === 1 ? 0 : Math.ceil(size / 2);
    }
  }
  return text;
}

let total = 0, ok = 0, failed = 0;
const found = new Map();
for (let r = 0; r < Number(rounds); r++) {
  const texts = times(Number(perRound), next);
  const res = await mismatches(`${work}/round`, texts);
  total += texts.length; ok += res.ok; failed += res.bad.length;
  // shrink a few per round; many share one cause
  for (const m of res.bad.slice(0, 40)) {
    if (found.size >= 25) break;
    const small = await shrink(texts[m.i]);
    if (!found.has(small)) {
      const { bad } = await mismatches(`${work}/shrink`, [small]);
      if (bad[0]) found.set(small, bad[0]);
    }
  }
  if (found.size >= 25) break;
}
console.log(`seed ${seedArg}: ${total} documents, ${ok} accepted, ${failed} mismatched, ${found.size} distinct shrunk`);
for (const [t, m] of found) {
  let i = 0; while (i < m.a.length && m.a[i] === m.b[i]) i++;
  console.log(`  ${JSON.stringify(t)}\n      ref=${m.a.slice(i, i + 3).join(" ").slice(0, 90)} | got=${m.b.slice(i, i + 3).join(" ").slice(0, 90)}`);
}
process.exit(failed ? 1 : 0);
