#!/usr/bin/env python3
"""Crease App Store screenshots, built like Marracat's December set (owner,
2026-12-08: "new assets that mimic the same assets we have for marracat and
fac"): one field across seven 1320x2868 panels, a two-line headline in the
wordmark's face (Playfair Display Italic), a big phone cropped by the bottom
edge, one UI piece lifted out of each screen, and the app's own 3D service
pictures straddling the seams so the set reads as one strip.

Screens: raw/ (copied from ../raw-2026-12b), captured by
CreaseUITests/MarketingScreenshots on an iPhone 17 Pro Max simulator,
status bar 9:41, from the build-74 code.

    python3 make_panels.py
"""
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter, ImageFont

HERE = Path(__file__).resolve().parent
RAW, OUT = HERE / "raw", HERE / "out"
FONTS = HERE.parent.parent / "Crease" / "Resources" / "Fonts"
PLAYFAIR = FONTS / "PlayfairDisplay-Italic-Variable.ttf"
W, H = 1320, 2868
SW = 1000
SCALE = SW / 1320
TOP = 700
BEZEL, RIM = 24, 4
INK = (43, 29, 24)            # Theme.ink
ACCENT = (168, 78, 50)        # Theme.accent
FIELD_TOP, FIELD_BOTTOM = (255, 246, 238), (243, 233, 224)   # Theme.onInk, warmed

# (capture, headline, lifted piece (x0, y0, x1, y1) in capture px or None, lift scale, nudge y)
PANELS = [
    ("01-home", "Laundry, without\nthe errand", (60, 1580, 1260, 1800), 0.92, 0),
    ("02-services", "Dry cleaning,\nwash & fold, pressing", None, 1.0, 0),
    ("03-address", "Picked up\nat your door", (60, 1048, 1260, 1428), 0.92, 0),
    ("04-booking", "Door to shop,\nmapped live", (60, 1860, 1260, 2035), 0.92, 0),
    ("05-menu", "Priced by\nthe pound", (60, 1308, 1260, 1524), 0.92, 0),
    ("06-activity", "Every order\nat a glance", (60, 664, 1260, 990), 0.92, 0),
    ("07-tracking", "Know when\nit's clean", (40, 1030, 1280, 1150), 0.92, 0),
]
N = len(PANELS)
# Service pictures on the seams: (capture, crop box in capture px, y centre in the panel)
BUBBLES = [
    ("02-services", (200, 735, 480, 1025), 1640),     # dry cleaning shirt
    ("02-services", (825, 735, 1100, 1015), 2380),    # wash & fold basket
    ("02-services", (200, 1335, 480, 1600), 1640),    # pressing iron
    ("07-tracking", (100, 450, 335, 685), 2380),      # washing machine
    ("06-activity", (116, 1722, 318, 1922), 1640),    # the courier
    ("02-services", (830, 2085, 1100, 2330), 2380),   # the folded stack
]


def font(size):
    return ImageFont.truetype(str(PLAYFAIR), size)


def rounded(img, r):
    m = Image.new("L", (img.width * 3, img.height * 3), 0)
    ImageDraw.Draw(m).rounded_rectangle((0, 0, m.width - 1, m.height - 1), radius=r * 3, fill=255)
    out = img.convert("RGBA")
    out.putalpha(m.resize(img.size, Image.LANCZOS))
    return out


def shadow(canvas, box, r, blur=40, alpha=150, dy=18):
    x0, y0, x1, y1 = [int(v) for v in box]
    pad = blur * 3
    s = Image.new("L", (x1 - x0 + pad * 2, y1 - y0 + pad * 2), 0)
    ImageDraw.Draw(s).rounded_rectangle((pad, pad, pad + x1 - x0, pad + y1 - y0), radius=r, fill=alpha)
    s = s.filter(ImageFilter.GaussianBlur(blur))
    canvas.paste(Image.new("RGBA", s.size, (43, 29, 24, 255)), (x0 - pad, y0 - pad + dy), s)


def build():
    canvas = Image.new("RGBA", (W * N, H))
    grad = Image.linear_gradient("L").resize((1, H))
    field = Image.composite(Image.new("RGB", (1, H), FIELD_BOTTOM), Image.new("RGB", (1, H), FIELD_TOP), grad)
    canvas.paste(field.resize((W * N, H)), (0, 0))
    d = ImageDraw.Draw(canvas)
    hf = font(118)
    for i, (name, headline, lift, lscale, ny) in enumerate(PANELS):
        ox = i * W
        for k, line in enumerate(headline.split("\n")):
            w = d.textlength(line, font=hf)
            d.text((ox + (W - w) / 2, 215 + k * 146), line, font=hf, fill=INK)
        # A short terracotta rule under the headline: the icon's underline.
        d.rounded_rectangle((ox + W / 2 - 70, 560, ox + W / 2 + 70, 572), radius=6, fill=ACCENT)
        shot = Image.open(RAW / f"{name}.png").convert("RGB")
        screen = shot.resize((SW, round(shot.height * SCALE)), Image.LANCZOS)
        sx = ox + (W - SW) // 2
        fx0, fy0 = sx - BEZEL - RIM, TOP - BEZEL - RIM
        fx1, fy1 = sx + SW + BEZEL + RIM, TOP + screen.height + BEZEL + RIM
        shadow(canvas, (fx0, fy0, fx1, fy1), 150, blur=50, alpha=80, dy=30)
        ImageDraw.Draw(canvas).rounded_rectangle((fx0, fy0, fx1, fy1), radius=150, fill=(120, 98, 88))
        ImageDraw.Draw(canvas).rounded_rectangle((fx0 + RIM, fy0 + RIM, fx1 - RIM, fy1 - RIM), radius=146, fill=(26, 20, 18))
        canvas.alpha_composite(rounded(screen, 122), (sx, TOP))
        if lift:
            x0, y0, x1, y1 = lift
            piece = shot.crop(lift)
            pw = round((x1 - x0) * SCALE * lscale * 1.30)
            ph = round(pw * piece.height / piece.width)
            piece = piece.resize((pw, ph), Image.LANCZOS)
            cx = sx + ((x0 + x1) / 2) * SCALE
            cy = TOP + ((y0 + y1) / 2) * SCALE + ny
            px, py = round(cx - pw / 2), round(cy - ph / 2)
            r = min(ph // 2, 52)
            shadow(canvas, (px, py, px + pw, py + ph), r, blur=34, alpha=110, dy=22)
            canvas.alpha_composite(rounded(piece, r), (px, py))
    for k, (name, box, cy) in enumerate(BUBBLES):
        # The whole picture on its own tile colour, padded square rather than
        # cropped square, so nothing is cut off at the rim.
        shot = Image.open(RAW / f"{name}.png").convert("RGB").crop(box)
        s = round(max(shot.size) * 1.12)
        bg = shot.getpixel((2, shot.height // 2))
        sq = Image.new("RGB", (s, s), bg)
        sq.paste(shot, ((s - shot.width) // 2, (s - shot.height) // 2))
        shot = sq
        D, ring = 300, 12
        photo = rounded(shot.resize((D, D), Image.LANCZOS), D // 2)
        cx = (k + 1) * W
        shadow(canvas, (cx - D / 2 - ring, cy - D / 2 - ring, cx + D / 2 + ring, cy + D / 2 + ring), D // 2 + ring, blur=30, alpha=120, dy=16)
        ImageDraw.Draw(canvas).ellipse((cx - D / 2 - ring, cy - D / 2 - ring, cx + D / 2 + ring, cy + D / 2 + ring), fill=(255, 255, 255))
        canvas.alpha_composite(photo, (int(cx - D / 2), int(cy - D / 2)))
    OUT.mkdir(parents=True, exist_ok=True)
    panels = []
    for i in range(N):
        p = canvas.crop((i * W, 0, (i + 1) * W, H)).convert("RGB")
        p.save(OUT / f"{i + 1:02d}.png")
        panels.append(p)
    h = 1000
    w = round(W * h / H)
    strip = Image.new("RGB", (N * w + (N + 1) * 24, h + 48), (233, 228, 224))
    for i, p in enumerate(panels):
        strip.paste(p.resize((w, h), Image.LANCZOS), (24 + i * (w + 24), 24))
    strip.save(OUT / "overview.png")
    return OUT / "overview.png"


if __name__ == "__main__":
    print(build())
