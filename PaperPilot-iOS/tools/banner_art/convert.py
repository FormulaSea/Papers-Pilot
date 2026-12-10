import json, re, math, html
import xml.etree.ElementTree as ET

import sys
art = json.load(open(sys.argv[1] if len(sys.argv) > 1 else 'art.json'))
MOTIONS = {'pp-bn-scroll':'scroll','pp-bn-spin':'spin','pp-bn-spin-slow':'spinSlow','pp-bn-bob':'bob','pp-bn-nudge':'nudge',
           'pp-bn-rise':'rise','pp-bn-wobble':'wobble','pp-bn-sway':'sway','pp-bn-sway2':'sway2','pp-bn-pulse':'pulse',
           'pp-bn-bar':'bar','pp-bn-fade':'fade','pp-bn-turn':'turn','pp-bn-ping':'ping','pp-bn-blink':'blink'}

def num(s):
    return float(s)

def fmt(x):
    if abs(x - round(x)) < 1e-9: return str(int(round(x)))
    return ('%.4f' % x).rstrip('0').rstrip('.')

def style_of(el):
    st = {}
    for part in (el.get('style') or '').split(';'):
        if ':' in part:
            k, v = part.split(':', 1)
            st[k.strip()] = v.strip()
    return st

def colour(v):
    if v is None: return None
    v = v.strip()
    if v == 'none': return 'nil'
    m = re.match(r'var\(--b(\d)\)', v)
    if m: return m.group(1)
    if v == 'var(--ink)': return '0'
    raise ValueError(v)

def matmul(a, b):
    # 2x3 affine a*b ; (a,b,c,d,e,f) as SVG matrix
    a1,b1,c1,d1,e1,f1 = a; a2,b2,c2,d2,e2,f2 = b
    return (a1*a2 + c1*b2, b1*a2 + d1*b2, a1*c2 + c1*d2, b1*c2 + d1*d2, a1*e2 + c1*f2 + e1, b1*e2 + d1*f2 + f1)

def parse_transform(t):
    m = (1,0,0,1,0,0)
    for fn, args in re.findall(r'(\w+)\(([^)]*)\)', t or ''):
        a = [float(x) for x in re.split(r'[\s,]+', args.strip()) if x]
        if fn == 'translate':
            mm = (1,0,0,1,a[0], a[1] if len(a) > 1 else 0)
        elif fn == 'scale':
            sx = a[0]; sy = a[1] if len(a) > 1 else a[0]
            mm = (sx,0,0,sy,0,0)
        elif fn == 'rotate':
            r = math.radians(a[0]); c, s = math.cos(r), math.sin(r)
            mm = (c,s,-s,c,0,0)
            if len(a) == 3:
                cx, cy = a[1], a[2]
                mm = matmul(matmul((1,0,0,1,cx,cy), mm), (1,0,0,1,-cx,-cy))
        else:
            raise ValueError(fn)
        m = matmul(m, mm)
    return m

def paint(el, st, classes):
    stroked_class = 's' in classes
    fill = colour(st.get('fill'))
    stroke = colour(st.get('stroke'))
    if fill is None:
        fill = 'nil' if stroked_class else '0'
    if stroke is None: stroke = 'nil'
    width = st.get('stroke-width', '1')
    op = st.get('opacity', '1')
    dash = st.get('stroke-dasharray')
    dash_s = '[' + ', '.join(fmt(float(x)) for x in re.split(r'[\s,]+', dash.strip())) + ']' if dash else '[]'
    return f'BnPaint(fill: {fill}, stroke: {stroke}, width: {fmt(float(width))}, opacity: {fmt(float(op))}, dash: {dash_s})'

def fx_of(el, classes, st):
    motion = None
    for c in classes:
        if c in MOTIONS: motion = MOTIONS[c]
    speed = None
    if 'pp-bn-med' in classes: speed = 'med'
    if 'pp-bn-slow' in classes: speed = 'slow'
    if motion == 'scroll' and speed == 'med': motion = 'scrollMed'
    if motion == 'scroll' and speed == 'slow': motion = 'scrollSlow'
    delay = st.get('animation-delay')
    delay = float(delay.rstrip('s')) if delay else 0.0
    origin = None
    if 'transform-origin' in st and 'px' in st['transform-origin']:
        ox, oy = [float(x.replace('px','')) for x in st['transform-origin'].split()]
        origin = (ox, oy)
    matrix = parse_transform(el.get('transform')) if el.get('transform') else None
    return motion, delay, origin, matrix

def emit(el, ind):
    tag = el.tag.split('}')[-1]
    classes = (el.get('class') or '').split()
    st = style_of(el)
    motion, delay, origin, matrix = fx_of(el, classes, st)
    pad = '    ' * ind
    if tag == 'g':
        kids = [emit(ch, ind + 1) for ch in el]
        node = f'.group([\n' + ',\n'.join(kids) + f'\n{pad}])'
    elif tag == 'svg':
        x, y, w, h = (num(el.get(k)) for k in ('x', 'y', 'width', 'height'))
        kids = [emit(ch, ind + 1) for ch in el]
        node = f'.clip(CGRect(x: {fmt(x)}, y: {fmt(y)}, width: {fmt(w)}, height: {fmt(h)}), [\n' + ',\n'.join(kids) + f'\n{pad}])'
    elif tag == 'path':
        node = f'.path("{el.get("d").strip()}", {paint(el, st, classes)})'
    elif tag == 'ellipse':
        node = f'.ellipse({fmt(num(el.get("cx")))}, {fmt(num(el.get("cy")))}, {fmt(num(el.get("rx")))}, {fmt(num(el.get("ry")))}, {paint(el, st, classes)})'
    elif tag == 'circle':
        node = f'.circle({fmt(num(el.get("cx")))}, {fmt(num(el.get("cy")))}, {fmt(num(el.get("r")))}, {paint(el, st, classes)})'
    elif tag == 'rect':
        node = f'.rect({fmt(num(el.get("x")))}, {fmt(num(el.get("y")))}, {fmt(num(el.get("width")))}, {fmt(num(el.get("height")))}, {fmt(num(el.get("rx") or 0))}, {paint(el, st, classes)})'
    elif tag == 'text':
        italic = 'i' in classes
        size = float(st['font-size'].replace('px','')) if 'font-size' in st else (16.0 if italic else 11.0)
        text = (el.text or '').replace('\\', '\\\\').replace('"', '\\"')
        fillc = colour(st.get('fill')) or '0'
        node = f'.text("{text}", {fmt(num(el.get("x")))}, {fmt(num(el.get("y")))}, {fmt(size)}, italic: {"true" if italic else "false"}, color: {fillc})'
    else:
        raise ValueError(tag)
    if motion or matrix or origin:
        parts = []
        if motion: parts.append(f'motion: .{motion}')
        if delay: parts.append(f'delay: {fmt(delay)}')
        if origin: parts.append(f'origin: CGPoint(x: {fmt(origin[0])}, y: {fmt(origin[1])})')
        if matrix: parts.append('matrix: CGAffineTransform(' + ', '.join(f'{n}: {fmt(v)}' for n, v in zip('abcd', matrix[:4])) + f', tx: {fmt(matrix[4])}, ty: {fmt(matrix[5])})')
        node = f'.fx({node}, BnFx({", ".join(parts)}))'
    return pad + node

out = ['// Generated from the website\'s subject banners (ppSubjBanner in studio.js).',
       '// Regenerate rather than edit by hand, so the two stay identical.',
       'import CoreGraphics', '', 'extension BannerArt {', '    static let art: [String: [BnNode]] = [']
for key, svg in art.items():
    inner = re.search(r'<svg[^>]*>(.*)</svg>\s*</div>\s*$', svg, re.S).group(1)
    inner = html.unescape(inner.replace('&nbsp;', ' ')) if False else inner
    root = ET.fromstring('<root xmlns="http://www.w3.org/2000/svg">' + inner.replace('&#', '&#') + '</root>')
    nodes = [emit(ch, 3) for ch in root]
    out.append(f'        "{key}": [')
    out.append(',\n'.join(nodes) + ',')
    out.append('        ],')
out.append('    ]')
out.append('}')
open(sys.argv[2] if len(sys.argv) > 2 else 'BannerArtData.swift', 'w').write('\n'.join(out) + '\n')
print('wrote', sys.argv[2] if len(sys.argv) > 2 else 'BannerArtData.swift')
