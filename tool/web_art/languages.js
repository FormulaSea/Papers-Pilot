// Copies the website's language course material into the app: assets/languages.json and assets/lang_texts/.
// Usage: node tool/web_art/languages.js <web repo checkout>
const fs = require("fs");
const path = require("path");
const web = path.join(process.argv[2], "packcore/static");
const out = path.join(__dirname, "../../assets");
const js = fs.readFileSync(path.join(web, "languages.js"), "utf8");
const facts = js.slice(js.indexOf("const CRIT = {"), js.indexOf("function banner("));
const data = new Function(`${facts}
  return {
    crit: CRIT, themes: THEMES, types: Object.entries(TEXT_TYPES).map(([key, v]) => ({ key, name: v[0], list: v[1] })),
    questions: P2_QUESTIONS, terms: TERMS, phrases: PHRASES, oralPlan: ORAL_PLAN, oralQuestions: ORAL_QUESTIONS,
    oralCrit: ORAL_CRIT, weight: WEIGHT, prompts: B_PROMPTS,
    langs: Object.entries(LANGS).map(([name, v]) => ({ name, code: v.code, hi: v.hi, tone: HEX[LANG_TONE[v.code]], deep: DEEP[LANG_TONE[v.code]] })),
  };`)();
fs.writeFileSync(path.join(out, "languages.json"), JSON.stringify(data));
for (const f of fs.readdirSync(path.join(web, "lang_texts")).filter((f) => f.endsWith(".json"))) {
  fs.copyFileSync(path.join(web, "lang_texts", f), path.join(out, "lang_texts", f));
}
console.log(Object.entries(data).map(([k, v]) => `${k} ${Object.keys(v).length}`).join(", "));
