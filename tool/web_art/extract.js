// Reads the website's drawing tables (studio parts 04 and 06) and prints them as JSON.
// Usage: node extract.js <web repo>/packcore/static/src/studio
const fs = require("fs");
const path = require("path");
const dir = process.argv[2];
const s06 = fs.readFileSync(path.join(dir, "06-home-dashboard.js"), "utf8");
const s04 = fs.readFileSync(path.join(dir, "04-revision-notes.js"), "utf8");

function block(src, start, end) {
  const a = src.indexOf(start);
  if (a < 0) throw new Error("missing " + start);
  const b = src.indexOf(end, a);
  if (b < 0) throw new Error("missing end of " + start);
  return src.slice(a, b);
}

function run(code, names) {
  const m = { exports: {} };
  new Function("module", `${code}\nmodule.exports = { ${names.join(", ")} };`)(m);
  return m.exports;
}

const art = run(
  block(s06, "const PP_BN_ART = {", "function ppEnsureArtDefs") +
    block(s06, "const PP_SUBJ_TONE = {", "function ppSubjTone"),
  ["PP_BN_ART", "PP_ART_DEFS", "PP_SUBJ_TONE"],
);
const cov = run(block(s04, "const M = [", "const PP_COVER_KEYS"), ["M", "FALLBACK"]);

process.stdout.write(
  JSON.stringify({
    banners: art.PP_BN_ART,
    defs: art.PP_ART_DEFS,
    tones: art.PP_SUBJ_TONE,
    covers: cov.M.map(([keys, re, svg]) => ({ keys, source: re.source, flags: re.flags, svg })),
    fallback: cov.FALLBACK,
  }),
);
