#!/usr/bin/env python3
"""4.7.5: round audio-language flags as SVG (bundled: Windows has no flag
emoji). Simplified at 64 px; regenerate with python3 tool/gen_language_flags.py."""
import math, os
OUT = os.path.join(os.path.dirname(__file__), '..', 'assets', 'images', 'language_flags')
S = 64

def h(*cols, w=None):  # horizontal stripes, optional weights
    w = w or [1] * len(cols); t = sum(w); y = 0; o = []
    for c, k in zip(cols, w):
        hh = S * k / t; o.append(f'<rect x="0" y="{y:.2f}" width="{S}" height="{hh+0.5:.2f}" fill="{c}"/>'); y += hh
    return ''.join(o)
def v(*cols):
    ww = S / len(cols)
    return ''.join(f'<rect x="{i*ww:.2f}" y="0" width="{ww+0.5:.2f}" height="{S}" fill="{c}"/>' for i, c in enumerate(cols))
def nordic(bg, cross, inner=None):
    o = f'<rect width="{S}" height="{S}" fill="{bg}"/>'
    o += f'<rect x="0" y="25" width="{S}" height="14" fill="{cross}"/><rect x="18" y="0" width="14" height="{S}" fill="{cross}"/>'
    if inner: o += f'<rect x="0" y="29" width="{S}" height="6" fill="{inner}"/><rect x="22" y="0" width="6" height="{S}" fill="{inner}"/>'
    return o
def circle(cx, cy, r, c): return f'<circle cx="{cx}" cy="{cy}" r="{r}" fill="{c}"/>'
def star(cx, cy, r, c, rot=-90):
    pts = []
    for i in range(10):
        rr = r if i % 2 == 0 else r * 0.4
        a = math.radians(rot + i * 36)
        pts.append(f'{cx + rr*math.cos(a):.2f},{cy + rr*math.sin(a):.2f}')
    return f'<polygon points="{" ".join(pts)}" fill="{c}"/>'
def crescent(cx, cy, r, c, bg, dx):
    return circle(cx, cy, r, c) + circle(cx + dx, cy, r * 0.8, bg)

RED, WHITE, BLUE, NAVY, GREEN, GOLD, YEL, BLK = '#D80027', '#F0F0F0', '#0052B4', '#002868', '#008A3E', '#FFCE00', '#FFDA44', '#202020'
F = {
 'de': h(BLK, '#DD0000', GOLD),
 'ru': h(WHITE, BLUE, RED), 'nl': h('#AE1C28', WHITE, '#21468B'), 'hu': h('#CD2A3E', WHITE, '#436F4D'),
 'bg': h(WHITE, '#00966E', '#D62612'), 'lt': h('#FDB913', '#006A44', '#C1272D'), 'ee': h('#0072CE', BLK, WHITE),
 'rs': h('#C6363C', '#0C4076', WHITE) + circle(24, 32, 7, '#C6363C'),
 'hr': h('#FF0000', WHITE, '#171796') + f'<rect x="24" y="22" width="16" height="18" rx="2" fill="#FF0000"/>',
 'si': h(WHITE, '#0000FF', '#FF0000') + f'<path d="M14 14h14v10q0 8-7 11q-7-3-7-11z" fill="#0000FF"/>',
 'sk': h(WHITE, '#0B4EA2', '#EE1C25') + f'<path d="M14 18h16v12q0 9-8 12q-8-3-8-12z" fill="#EE1C25" stroke="{WHITE}" stroke-width="2"/>',
 'in': h('#FF9933', WHITE, '#138808') + circle(32, 32, 6.5, '#000080') + circle(32, 32, 5, WHITE) + circle(32, 32, 1.6, '#000080'),
 'ir': h('#239F40', WHITE, '#DA0000') + circle(32, 32, 4, '#DA0000'),
 'th': h('#A51931', WHITE, '#2D2A4A', WHITE, '#A51931', w=[1, 1, 2, 1, 1]),
 'lv': h('#9E3039', WHITE, '#9E3039', w=[2, 1, 2]),
 'es': h('#AA151B', '#F1BF00', '#AA151B', w=[1, 2, 1]) + f'<rect x="16" y="26" width="9" height="12" rx="2" fill="#AA151B"/>',
 'it': v('#009246', WHITE, '#CE2B37'), 'fr': v('#0055A4', WHITE, '#EF4135'), 'ro': v('#002B7F', '#FCD116', '#CE1126'),
 'ie': v('#169B62', WHITE, '#FF883E'),
 'pl': h(WHITE, '#DC143C'), 'ua': h('#0057B7', '#FFD700'), 'id': h('#CE1126', WHITE),
 'se': nordic('#006AA7', '#FECC00'), 'no': nordic('#BA0C2F', WHITE, '#00205B'), 'dk': nordic('#C8102E', WHITE),
 'fi': nordic(WHITE, '#002F6C'),
 'jp': f'<rect width="{S}" height="{S}" fill="{WHITE}"/>' + circle(32, 32, 13, '#BC002D'),
 'bd': f'<rect width="{S}" height="{S}" fill="#006A4E"/>' + circle(28, 32, 14, '#F42A41'),
 'kr': f'<rect width="{S}" height="{S}" fill="{WHITE}"/>' + f'<path d="M20 32a12 12 0 0 1 24 0z" fill="#CD2E3A"/><path d="M20 32a12 12 0 0 0 24 0z" fill="#0047A0"/>'
       + ''.join(f'<rect x="{x}" y="{y}" width="8" height="3" fill="{BLK}" transform="rotate({r} {x+4} {y+1.5})"/>' for x, y, r in [(8, 14, -35), (48, 14, 35), (8, 47, 35), (48, 47, -35)]),
 'cn': f'<rect width="{S}" height="{S}" fill="#EE1C25"/>' + star(22, 24, 9, '#FFFF00') + star(36, 14, 3, '#FFFF00') + star(42, 22, 3, '#FFFF00') + star(42, 31, 3, '#FFFF00') + star(36, 38, 3, '#FFFF00'),
 'vn': f'<rect width="{S}" height="{S}" fill="#DA251D"/>' + star(32, 33, 15, '#FFFF00'),
 'tr': f'<rect width="{S}" height="{S}" fill="#E30A17"/>' + crescent(27, 32, 13, WHITE, '#E30A17', 3.5) + star(41, 32, 6, WHITE, rot=180),
 'pk': f'<rect width="{S}" height="{S}" fill="#01411C"/><rect width="16" height="{S}" fill="{WHITE}"/>' + crescent(38, 32, 12, WHITE, '#01411C', 4) + star(45, 26, 4, WHITE),
 'my': h(*(['#CC0001', WHITE] * 7), w=[1] * 14) + f'<rect width="32" height="32" fill="#010066"/>' + crescent(14, 16, 9, '#FFCC00', '#010066', 3) + star(25, 16, 5, '#FFCC00'),
 'ph': h('#0038A8', '#CE1126') + f'<polygon points="0,0 34,32 0,64" fill="{WHITE}"/>' + circle(12, 32, 5, '#FCD116'),
 'cz': h(WHITE, '#D7141A') + f'<polygon points="0,0 32,32 0,64" fill="#11457E"/>',
 'gr': h(*(['#0D5EAF', WHITE] * 4 + ['#0D5EAF']), w=[1] * 9) + f'<rect width="28" height="28" fill="#0D5EAF"/><rect x="11" y="0" width="6" height="28" fill="{WHITE}"/><rect x="0" y="11" width="28" height="6" fill="{WHITE}"/>',
 'il': f'<rect width="{S}" height="{S}" fill="{WHITE}"/><rect y="10" width="{S}" height="7" fill="#0038B8"/><rect y="47" width="{S}" height="7" fill="#0038B8"/>'
       + '<polygon points="32,19 43.5,39 20.5,39" fill="#0038B8"/><polygon points="32,45 43.5,25 20.5,25" fill="#0038B8"/>'
       + f'<polygon points="32,23.5 39.6,36.5 24.4,36.5" fill="{WHITE}"/><polygon points="32,40.5 39.6,27.5 24.4,27.5" fill="{WHITE}"/>',
 'sa': f'<rect width="{S}" height="{S}" fill="#006C35"/><rect x="16" y="22" width="32" height="5" rx="2" fill="{WHITE}"/><rect x="16" y="38" width="30" height="3" fill="{WHITE}"/><rect x="44" y="35" width="3" height="9" fill="{WHITE}"/>',
 'pt': v('#006600', '#FF0000', '#FF0000') + f'<rect x="0" y="0" width="25" height="{S}" fill="#006600"/>' + f'<circle cx="25" cy="32" r="10" fill="#FFCC00"/><rect x="20" y="26" width="10" height="12" rx="2" fill="{WHITE}" stroke="#FF0000" stroke-width="2"/>',
 'lk': f'<rect width="{S}" height="{S}" fill="#FFBE29"/><rect x="6" y="6" width="10" height="52" fill="#00534E"/><rect x="16" y="6" width="10" height="52" fill="#EB7400"/><rect x="30" y="6" width="28" height="52" fill="#8D153A"/>',
 'ge': f'<rect width="{S}" height="{S}" fill="{WHITE}"/><rect x="0" y="27" width="{S}" height="10" fill="#FF0000"/><rect x="27" y="0" width="10" height="{S}" fill="#FF0000"/>'
       + ''.join(f'<rect x="{x-1.5}" y="{y-5}" width="3" height="10" fill="#FF0000"/><rect x="{x-5}" y="{y-1.5}" width="10" height="3" fill="#FF0000"/>' for x, y in [(14, 14), (50, 14), (14, 50), (50, 50)]),
 'gb': f'<rect width="{S}" height="{S}" fill="#012169"/>'
       + f'<path d="M0 0L64 64M64 0L0 64" stroke="{WHITE}" stroke-width="12"/><path d="M0 0L64 64M64 0L0 64" stroke="#C8102E" stroke-width="4"/>'
       + f'<rect x="0" y="24" width="{S}" height="16" fill="{WHITE}"/><rect x="24" y="0" width="16" height="{S}" fill="{WHITE}"/>'
       + f'<rect x="0" y="27" width="{S}" height="10" fill="#C8102E"/><rect x="27" y="0" width="10" height="{S}" fill="#C8102E"/>',
 # Neutral marker: a grey globe for a language with no flag or unknown.
 'und': f'<rect width="{S}" height="{S}" fill="#8A8F98"/>' + circle(32, 32, 21, WHITE) + circle(32, 32, 18, '#8A8F98')
       + f'<ellipse cx="32" cy="32" rx="10" ry="19.5" fill="{WHITE}"/><ellipse cx="32" cy="32" rx="7" ry="17" fill="#8A8F98"/>'
       + f'<rect x="30.5" y="12" width="3" height="40" fill="{WHITE}"/><rect x="12" y="30.5" width="40" height="3" fill="{WHITE}"/>'
       + f'<rect x="16" y="20.5" width="32" height="2.5" fill="{WHITE}"/><rect x="16" y="41" width="32" height="2.5" fill="{WHITE}"/>',
}

def svg(body):
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{S}" height="{S}" viewBox="0 0 {S} {S}">'
            f'<defs><clipPath id="c"><circle cx="32" cy="32" r="32"/></clipPath></defs>'
            f'<g clip-path="url(#c)">{body}</g>'
            f'<circle cx="32" cy="32" r="31" fill="none" stroke="#000000" stroke-opacity="0.18" stroke-width="2"/></svg>\n')

os.makedirs(OUT, exist_ok=True)
for k, b in F.items():
    open(os.path.join(OUT, f'{k}.svg'), 'w').write(svg(b))
print(len(F), 'flags')
