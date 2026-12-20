#!/usr/bin/env python3
"""Draws the website's subject banners and note-cover drawings into WebP assets for the app.

The website draws these as inline SVG with shared gradients, hatching, arrow markers and a drop shadow.
flutter_svg cannot draw markers, filters or CSS variables, so the drawings are rendered here once, in
Chromium, exactly as the website shows them, for the light and the dark themes.

Usage (needs node and Python Playwright with Chromium):
  python3 tool/web_art/render.py <web repo checkout>

Writes assets/art/*.webp and lib/widgets/subject_art_assets.dart. Run it again after the website's
drawings change (packcore/static/src/studio/04-revision-notes.js and 06-home-dashboard.js).
"""
import io
import json
import re
import subprocess
import sys
from pathlib import Path

from PIL import Image
from playwright.sync_api import sync_playwright

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "assets" / "art"
DART = ROOT / "lib" / "widgets" / "subject_art_assets.dart"
SCALE = 3  # pixels per drawing unit

KEYS = ["math", "physics", "chemistry", "sehs", "biology", "economics", "business", "cs", "ess", "politics",
        "psychology", "history", "geography", "humanities", "music", "arts", "english", "language", "default"]
BANNERS = KEYS + ["math-aa", "math-ai", "math-studies"]

THEMES = {
    # --bn-ink and the paper-white parts, as in studio.css (light default / dark themes)
    "l": {"ink": "#1F2433", "p0": "#FFFFFF", "p1": "#EEEAE2", "w0": "#FFFFFF", "w1": "#F4F6FA", "w2": "#9EA6B6"},
    "d": {"ink": "#E9E6F2", "p0": "#34363F", "p1": "#26282F", "w0": "#454856", "w1": "#30323B", "w2": "#1C1D22"},
}


def mix_white(hex_colour: str, pct: float) -> str:
    """color-mix(in srgb, <colour> pct%, #fff)."""
    h = hex_colour.lstrip("#")
    r, g, b = (int(h[i:i + 2], 16) for i in (0, 2, 4))
    f = lambda v: round(v * pct + 255 * (1 - pct))
    return "#%02X%02X%02X" % (f(r), f(g), f(b))


def page_html(data: dict) -> str:
    fonts = ROOT / "assets" / "fonts"
    return f"""<!doctype html><html><head><meta charset="utf-8"><style>
@font-face {{ font-family: Georgia; src: local("Gelasio"), local("DejaVu Serif"); font-style: normal; }}
@font-face {{ font-family: Georgia; src: local("Gelasio Italic"), local("DejaVu Serif Italic"); font-style: italic; }}
@font-face {{ font-family: Inter; src: url("{(fonts / 'Inter-Regular.ttf').as_uri()}"); font-weight: 400; }}
@font-face {{ font-family: Inter; src: url("{(fonts / 'Inter-SemiBold.ttf').as_uri()}"); font-weight: 600; }}
@font-face {{ font-family: Inter; src: url("{(fonts / 'Inter-Bold.ttf').as_uri()}"); font-weight: 700; }}
@font-face {{ font-family: "JetBrains Mono"; src: url("{(fonts / 'JetBrainsMono-Medium.ttf').as_uri()}"); }}
html, body {{ margin: 0; background: transparent; }}
#stage {{ position: absolute; left: 0; top: 0; }}
#stage svg {{ display: block; }}
</style></head><body><div id="defs">{data["defs"]}</div><div id="stage"></div></body></html>"""


def shoot(page, svg: str, w: int, h: int, theme: dict) -> bytes:
    page.evaluate(
        """([svg, t]) => {
            const r = document.documentElement.style;
            r.setProperty('--ppa-p0', t.p0); r.setProperty('--ppa-p1', t.p1);
            r.setProperty('--ppa-w0', t.w0); r.setProperty('--ppa-w1', t.w1); r.setProperty('--ppa-w2', t.w2);
            document.getElementById('stage').innerHTML = svg;
        }""",
        [svg, theme],
    )
    page.wait_for_timeout(15)
    png = page.locator("#stage svg").screenshot(omit_background=True)
    return png


def save(png: bytes, name: str) -> int:
    im = Image.open(io.BytesIO(png)).convert("RGBA")
    path = OUT / f"{name}.webp"
    im.save(path, "WEBP", quality=88, method=6)
    return path.stat().st_size


def main() -> None:
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    studio = Path(sys.argv[1]) / "packcore" / "static" / "src" / "studio"
    data = json.loads(subprocess.check_output(["node", str(Path(__file__).with_name("extract.js")), str(studio)]))
    OUT.mkdir(parents=True, exist_ok=True)
    for old in OUT.glob("*.webp"):
        old.unlink()
    tones = data["tones"]
    total = 0
    html_path = OUT.parent / ".web_art_page.html"
    html_path.write_text(page_html(data), encoding="utf-8")
    cover_rows = []
    with sync_playwright() as pw:
        browser = pw.chromium.launch()
        page = browser.new_page(device_scale_factor=SCALE, viewport={"width": 600, "height": 300})
        page.goto(html_path.as_uri())
        page.evaluate("document.fonts.ready")

        # Banners: the drawing only (the app draws the colour wash and pattern underneath).
        for key in BANNERS:
            art = data["banners"].get(key)
            if art is None:
                continue
            for tk, t in THEMES.items():
                svg = (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 400 110" width="400" height="110" '
                       f'style="color:{t["ink"]}">{art}</svg>')
                total += save(shoot(page, svg, 400, 110, t), f"bn_{key}_{tk}")

        # Note covers: each base drawing (no per-topic tilt; the app adds tilt, offset, mirror and dots).
        def cover(svg_body: str, key: str) -> str:
            gk = key if key in KEYS else "default"
            body = svg_body.replace('class="f"', f'class="f" style="fill:url(#ppa-nbf-{gk});fill-opacity:1"')
            body = body.replace('class="d"', f'class="d" style="fill:url(#ppa-nbd-{gk})"')
            return body

        def render_cover(body: str, key: str, name: str) -> None:
            nonlocal total
            tone = tones.get(key, tones["default"])
            for tk, t in THEMES.items():
                colour = tone if tk == "l" else mix_white(tone, .55)
                shadow = "filter:drop-shadow(0 1.2px 1px rgb(20 20 20 / .12));" if tk == "l" else ""
                svg = (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 120 92" width="120" height="92" '
                       f'style="color:{colour};{shadow}" fill="none" stroke="currentColor" stroke-width="2.4" '
                       f'stroke-linecap="round" stroke-linejoin="round">{cover(body, key)}</svg>')
                total += save(shoot(page, svg, 120, 92, t), f"{name}_{key}_{tk}")

        for i, row in enumerate(data["covers"]):
            keys = row["keys"].split() if row["keys"] else KEYS
            for key in keys:
                render_cover(row["svg"], key, f"cv{i}")
            cover_rows.append((row["keys"], row["source"], f"cv{i}", "<text" in row["svg"]))
        fb = data["fallback"]
        for key in KEYS:
            render_cover(fb.get(key, fb["default"]), key, "fb")
        browser.close()
    html_path.unlink()

    lines = [
        "// GENERATED by tool/web_art/render.py from the website (packcore/static/src/studio 04 + 06).",
        "// Banner and note-cover drawings are WebP files in assets/art/; this file maps names to them.",
        "// Do not edit by hand: change the website's drawings and run the tool again.",
        "",
        "/// Banner drawings that exist in assets/art/ (bn_<key>_<l|d>.webp, viewBox 400 x 110).",
        "const Set<String> kBannerKeys = {" + ", ".join(f"'{k}'" for k in BANNERS if k in data["banners"]) + "};",
        "",
        "/// One strong colour per subject (the website's PP_SUBJ_TONE).",
        "const Map<String, int> kSubjectTone = {",
    ]
    for k in KEYS:
        lines.append(f"  '{k}': 0xFF{tones.get(k, tones['default']).lstrip('#').upper()},")
    lines += [
        "};",
        "",
        "/// Topic cover drawings, first match wins: [subject keys (space separated, empty = any), title",
        "/// pattern, asset prefix, has text]. Files: assets/art/<prefix>_<key>_<l|d>.webp (viewBox 120 x 92).",
        "/// Topics that match nothing use fb_<key>.",
        "const List<(String, String, String, bool)> kCoverRules = [",
    ]
    for keys, source, prefix, has_text in cover_rows:
        lines.append(f"  ('{keys}', r'''{source}''', '{prefix}', {'true' if has_text else 'false'}),")
    fb_text = {k for k in KEYS if "<text" in data["fallback"].get(k, data["fallback"]["default"])}
    lines += [
        "];",
        "",
        "/// Subject fallback drawings that carry text labels (never mirrored).",
        "const Set<String> kFallbackWithText = {" + ", ".join(f"'{k}'" for k in sorted(fb_text)) + "};",
        "",
    ]
    DART.write_text("\n".join(lines), encoding="utf-8")
    n = len(list(OUT.glob("*.webp")))
    print(f"{n} images, {total / 1024 / 1024:.2f} MB; wrote {DART.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
