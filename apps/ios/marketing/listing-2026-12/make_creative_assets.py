#!/usr/bin/env python3
"""Crease's App Store header, search-results and universal images (Asset
Library), built like FAC's (dhcr-map ios/scripts/make_creative_assets.py):
type on its own layer inside Apple's ART SAFE AREA, checked so it never
leaves it or sits under the product page's buttons; decoration outside it
may crop. In Crease's brand: the icon's terracotta field, the wordmark in
Playfair Display Italic, the tagline in Plus Jakarta Sans, the app's own 3D
service pictures in cream circles. No prices, URLs or claims (Apple's rules).

    python3 make_creative_assets.py [OUT_DIR]   # default out-creative/
"""
import sys
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter, ImageFont

HERE = Path(__file__).resolve().parent
RAW = HERE / "raw"
FONTS = HERE.parent.parent / "Crease" / "Resources" / "Fonts"
PLAYFAIR = FONTS / "PlayfairDisplay-Italic-Variable.ttf"
JAKARTA = FONTS / "PlusJakartaSans-SemiBold.ttf"
CANVASES = {"header": (3840, 1646), "search": (3840, 2560), "universal": (5244, 2950)}
SAFE = {"header": (1097, 493, 1646, 661), "search": (836, 765, 2168, 1030), "universal": (1921, 660, 1402, 962)}
BUTTONS = {"header": [(1006, 490, 1290, 725), (2240, 490, 2833, 725)]}
TOP, BOTTOM = (192, 98, 66), (158, 70, 44)        # the icon's terracotta, deepened
CREAM, TILE = (255, 246, 238), (244, 241, 238)
TAGLINE = "Laundry, without the errand"
# The app's pictures: (capture, box) — same crops as the screenshot seams.
PICS = {
    "stack": ("02-services", (830, 2085, 1100, 2330)),
    "basket": ("02-services", (825, 735, 1100, 1015)),
    "shirt": ("02-services", (200, 735, 480, 1025)),
    "iron": ("02-services", (200, 1335, 480, 1600)),
    "washer": ("07-tracking", (100, 450, 335, 685)),
    "courier": ("06-activity", (116, 1722, 318, 1922)),
}
# Circles in canvas fractions (x, y, diameter as a fraction of height), all
# outside the safe area.
SPOTS = {
    "header": [("stack", 0.13, 0.50, 0.46), ("basket", 0.255, 0.20, 0.20), ("courier", 0.245, 0.83, 0.18),
               ("washer", 0.86, 0.50, 0.42), ("shirt", 0.75, 0.17, 0.20), ("iron", 0.76, 0.84, 0.18)],
    "search": [("stack", 0.12, 0.45, 0.34), ("basket", 0.17, 0.82, 0.20), ("shirt", 0.08, 0.14, 0.14),
               ("washer", 0.88, 0.42, 0.32), ("iron", 0.84, 0.82, 0.20), ("courier", 0.93, 0.12, 0.14)],
    "universal": [("stack", 0.18, 0.48, 0.40), ("basket", 0.26, 0.15, 0.17), ("courier", 0.24, 0.84, 0.17),
                  ("washer", 0.82, 0.48, 0.38), ("shirt", 0.74, 0.15, 0.17), ("iron", 0.76, 0.84, 0.17)],
}


def pic(name, d):
    cap, box = PICS[name]
    shot = Image.open(RAW / f"{cap}.png").convert("RGB").crop(box)
    s = round(max(shot.size) * 1.18)
    # Pad with the tile's own colour (sampled mid-edge, inside the tile), so
    # the circle is one even disc with no square showing behind the picture.
    sq = Image.new("RGB", (s, s), shot.getpixel((2, shot.height // 2)))
    sq.paste(shot, ((s - shot.width) // 2, (s - shot.height) // 2))
    sq = sq.resize((d, d), Image.LANCZOS).convert("RGBA")
    m = Image.new("L", (d * 3, d * 3), 0)
    ImageDraw.Draw(m).ellipse((0, 0, d * 3 - 1, d * 3 - 1), fill=255)
    sq.putalpha(m.resize((d, d), Image.LANCZOS))
    return sq


def circle(base, name, cx, cy, d):
    d = int(d)
    ring = max(8, d // 28)
    pad = 60
    sh = Image.new("L", (d + 2 * ring + pad * 2, d + 2 * ring + pad * 2), 0)
    ImageDraw.Draw(sh).ellipse((pad, pad, pad + d + 2 * ring, pad + d + 2 * ring), fill=110)
    sh = sh.filter(ImageFilter.GaussianBlur(28))
    base.paste(Image.new("RGBA", sh.size, (60, 20, 8, 255)), (int(cx - d / 2 - ring - pad), int(cy - d / 2 - ring - pad + 18)), sh)
    ImageDraw.Draw(base).ellipse((cx - d / 2 - ring, cy - d / 2 - ring, cx + d / 2 + ring, cy + d / 2 + ring), fill=CREAM)
    base.alpha_composite(pic(name, d), (int(cx - d / 2), int(cy - d / 2)))


def check_type(layer, kind):
    box = layer.split()[3].getbbox()
    x0, y0, x1, y1 = box
    sx, sy, sw, sh = SAFE[kind]  # always Apple's full box, not the header's lowered one
    if not (sx <= x0 and x1 <= sx + sw and sy <= y0 and y1 <= sy + sh):
        sys.exit(f"{kind}: type {box} leaves the safe area {SAFE[kind]}")
    for b in BUTTONS.get(kind, []):
        if not (x1 <= b[0] or x0 >= b[2] or y1 <= b[1] or y0 >= b[3]):
            sys.exit(f"{kind}: type {box} sits under an App Store button {b}")


def render(kind):
    w, h = CANVASES[kind]
    grad = Image.linear_gradient("L").resize((1, h))
    base = Image.composite(Image.new("RGB", (1, h), BOTTOM), Image.new("RGB", (1, h), TOP), grad).resize((w, h)).convert("RGBA")
    for name, fx, fy, fd in SPOTS[kind]:
        circle(base, name, fx * w, fy * h, fd * h)

    sx, sy, sw, sh = SAFE[kind]
    cx = sx + sw / 2
    if kind == "header":
        # The product page's back and share buttons cover y 490-725 at the
        # band's edges; keep the whole block below them.
        bottom = sy + sh
        sy = 745
        sh = bottom - sy
    layer = Image.new("RGBA", base.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    # Wordmark: as big as fits in 70% of the safe width and ~48% of its height.
    size = int(sh * 0.62)
    f = ImageFont.truetype(str(PLAYFAIR), size)
    while True:
        b = d.textbbox((0, 0), "Crease", font=f)
        if b[2] - b[0] <= sw * 0.70 and b[3] - b[1] <= sh * 0.50:
            break
        size -= 4; f = ImageFont.truetype(str(PLAYFAIR), size)
    b = d.textbbox((0, 0), "Crease", font=f)
    name_h = b[3] - b[1]
    ts = int(sh * 0.13)
    tf = ImageFont.truetype(str(JAKARTA), ts)
    while d.textlength(TAGLINE, font=tf) > sw * 0.94:
        ts -= 2; tf = ImageFont.truetype(str(JAKARTA), ts)
    tb = d.textbbox((0, 0), TAGLINE, font=tf)
    tag_h = tb[3] - tb[1]
    gap, rule = sh * 0.10, max(6, int(sh * 0.016))
    block = name_h + gap + rule + gap + tag_h
    y = sy + (sh - block) / 2
    d.text((cx - (b[2] - b[0]) / 2 - b[0], y - b[1]), "Crease", font=f, fill=CREAM)
    y += name_h + gap
    d.rounded_rectangle((cx - sw * 0.06, y, cx + sw * 0.06, y + rule), radius=rule // 2, fill=(236, 186, 165))
    y += rule + gap
    d.text((cx - (tb[2] - tb[0]) / 2 - tb[0], y - tb[1]), TAGLINE, font=tf, fill=CREAM)
    check_type(layer, kind)
    base.alpha_composite(layer)
    return base.convert("RGB")


def main():
    out = Path(sys.argv[1]) if len(sys.argv) > 1 else HERE / "out-creative"
    (out / "default").mkdir(parents=True, exist_ok=True)
    for kind, (w, h) in CANVASES.items():
        p = out / "default" / f"{kind}-{w}x{h}.png"
        render(kind).save(p, optimize=True)
        print("wrote", p)


if __name__ == "__main__":
    main()
