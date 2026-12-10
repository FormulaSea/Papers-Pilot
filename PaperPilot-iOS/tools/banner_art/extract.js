// Pulls the subject banner art out of the website's studio.js.
// Usage: node extract.js path/to/packcore/static/studio.js > art.json
const fs = require("fs");
const src = fs.readFileSync(process.argv[2], "utf8");
const start = src.indexOf("const PP_BANNER_RULES = [");
const end = src.indexOf("function ppSubjIconHtml");
if (start < 0 || end < 0) throw new Error("banner code not found in studio.js");
const code = src.slice(start, end);
const keys = ["physics", "chemistry", "math", "biology", "economics", "cs", "ess", "humanities", "language", "arts", "default"];
const names = { physics: "Physics", chemistry: "Chemistry", math: "Mathematics", biology: "Biology", economics: "Economics",
  cs: "Computer Science", ess: "Environmental Systems and Societies", humanities: "History", language: "English", arts: "Music", default: "Zzz" };
const fn = new Function(code + "\nreturn { ppSubjBanner, ppSubjBannerKey };")();
const out = {};
for (const k of keys) {
  if (fn.ppSubjBannerKey(names[k]) !== k) throw new Error("subject rule changed for " + k);
  out[k] = fn.ppSubjBanner(names[k]);
}
process.stdout.write(JSON.stringify(out));
