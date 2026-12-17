"""Draw the Weather Control icons as PNGs, in the style of the game's ESC menu icons: flat white glyphs with grey
secondary parts on a transparent background.

    python draw_icons.py [<out dir>]     writes T_WC_<Name>.png (128x128) and preview.png; default out dir is the
                                         mod's WeatherControl/icons, which tools/install.ps1 copies into the game

Drawn at 4x and scaled down for smooth edges. Pure PIL, no game assets.
"""
import math
import os
import sys

from PIL import Image, ImageChops, ImageDraw, ImageFilter

S = 512            # drawing size
OUT = 256          # texture size
FILL = 0.80        # share of the texture the glyph fills (the menu's own icons leave this much margin)
WHITE = (245, 246, 247, 255)
GREY = (150, 158, 166, 255)
DARK = (96, 104, 114, 255)


def canvas():
    return Image.new("RGBA", (S, S), (0, 0, 0, 0))


def cloud(d, cx, cy, w, fill):
    """A cloud of three bumps on a flat base, centred at (cx, cy), w wide."""
    h = w * 0.55
    base_y = cy + h * 0.30
    r1, r2, r3 = w * 0.20, w * 0.27, w * 0.17
    d.ellipse([cx - w * 0.38 - r1, base_y - r1 * 1.6, cx - w * 0.38 + r1, base_y + r1 * 0.4], fill=fill)
    d.ellipse([cx - w * 0.05 - r2, base_y - r2 * 2.0, cx - w * 0.05 + r2, base_y + r2 * 0.0], fill=fill)
    d.ellipse([cx + w * 0.30 - r3, base_y - r3 * 1.9, cx + w * 0.30 + r3, base_y + r3 * 0.1], fill=fill)
    d.rounded_rectangle([cx - w * 0.5, base_y - w * 0.16, cx + w * 0.5, base_y + w * 0.04], radius=w * 0.10, fill=fill)
    return base_y + w * 0.04   # bottom of the cloud


def drop(d, x, y, size, fill, slant=0.0):
    """A raindrop (teardrop) with its tip up, centred on its round end at (x, y)."""
    r = size * 0.5
    tip = (x - slant * size, y - size * 1.5)
    d.ellipse([x - r, y - r, x + r, y + r], fill=fill)
    d.polygon([(x - r * 0.95, y - r * 0.3), tip, (x + r * 0.95, y - r * 0.3)], fill=fill)


def streak(d, x, y, length, width, fill, slant=0.35):
    d.line([(x, y), (x - slant * length, y + length)], fill=fill, width=int(width))
    r = width / 2
    for px, py in ((x, y), (x - slant * length, y + length)):
        d.ellipse([px - r, py - r, px + r, py + r], fill=fill)


def icon_game():
    """Back to the game's own weather: a counter-clockwise 'rewind' arrow around a small dot."""
    im = canvas(); d = ImageDraw.Draw(im)
    c, R, w = S / 2, S * 0.31, S * 0.085
    d.arc([c - R, c - R, c + R, c + R], start=-35, end=235, fill=WHITE, width=int(w))
    # arrow head at the arc's start (235 deg end, going counter-clockwise visually it ends top-left)
    a = math.radians(235)
    ex, ey = c + R * math.cos(a), c + R * math.sin(a)
    t = a + math.pi / 2       # tangent direction (clockwise)
    hs = S * 0.16
    p1 = (ex + math.cos(t) * hs * 0.9, ey + math.sin(t) * hs * 0.9)
    n = a                      # outward normal
    p2 = (ex + math.cos(n) * hs * 0.75 - math.cos(t) * hs * 0.25, ey + math.sin(n) * hs * 0.75 - math.sin(t) * hs * 0.25)
    p3 = (ex - math.cos(n) * hs * 0.75 - math.cos(t) * hs * 0.25, ey - math.sin(n) * hs * 0.75 - math.sin(t) * hs * 0.25)
    d.polygon([p1, p2, p3], fill=WHITE)
    r = S * 0.07
    d.ellipse([c - r, c - r, c + r, c + r], fill=GREY)
    return im.transpose(Image.FLIP_LEFT_RIGHT)   # counter-clockwise: "rewind"


def icon_flowing():
    """The clock runs: a play triangle."""
    im = canvas(); d = ImageDraw.Draw(im)
    d.polygon([(S * 0.34, S * 0.24), (S * 0.34, S * 0.76), (S * 0.78, S * 0.50)], fill=WHITE)
    return im


def icon_frozen():
    """The clock is stopped: pause bars."""
    im = canvas(); d = ImageDraw.Draw(im)
    for x in (0.30, 0.58):
        d.rounded_rectangle([S * x, S * 0.24, S * (x + 0.13), S * 0.76], radius=S * 0.03, fill=WHITE)
    return im


def _step(forward):
    """An hour back / forward: a clock face with a curved arrow around it."""
    im = canvas(); d = ImageDraw.Draw(im)
    # the arc sits above the clock: move both down so the whole glyph is centred vertically
    c, cy, R = S / 2, S * 0.57, S * 0.24
    w = S * 0.055
    d.ellipse([c - R, cy - R, c + R, cy + R], outline=WHITE, width=int(w))
    d.line([(c, cy), (c, cy - R * 0.62)], fill=WHITE, width=int(w))
    d.line([(c, cy), (c + R * 0.45, cy)], fill=WHITE, width=int(w))
    R2 = S * 0.38
    d.arc([c - R2, cy - R2, c + R2, cy + R2], start=-150, end=-30, fill=GREY, width=int(w))
    a = math.radians(-30)
    ex, ey = c + R2 * math.cos(a), cy + R2 * math.sin(a)
    t = a + math.pi / 2; n = a; hs = S * 0.11
    p1 = (ex + math.cos(t) * hs, ey + math.sin(t) * hs)
    p2 = (ex + math.cos(n) * hs * 0.8 - math.cos(t) * hs * 0.3, ey + math.sin(n) * hs * 0.8 - math.sin(t) * hs * 0.3)
    p3 = (ex - math.cos(n) * hs * 0.8 - math.cos(t) * hs * 0.3, ey - math.sin(n) * hs * 0.8 - math.sin(t) * hs * 0.3)
    d.polygon([p1, p2, p3], fill=GREY)
    return im if forward else im.transpose(Image.FLIP_LEFT_RIGHT)


def icon_later():
    return _step(True)


def icon_earlier():
    return _step(False)


def icon_sunny():
    im = canvas(); d = ImageDraw.Draw(im)
    c = S / 2
    for i in range(8):
        a = math.radians(i * 45)
        r0, r1 = S * 0.27, S * 0.40
        w = S * 0.065
        d.line([(c + r0 * math.cos(a), c + r0 * math.sin(a)), (c + r1 * math.cos(a), c + r1 * math.sin(a))],
               fill=GREY, width=int(w))
        for rr in (r0, r1):
            x, y = c + rr * math.cos(a), c + rr * math.sin(a)
            d.ellipse([x - w / 2, y - w / 2, x + w / 2, y + w / 2], fill=GREY)
    r = S * 0.20
    d.ellipse([c - r, c - r, c + r, c + r], fill=WHITE)
    return im


def icon_fog():
    im = canvas(); d = ImageDraw.Draw(im)
    cloud(d, S * 0.5, S * 0.36, S * 0.62, WHITE)
    w = S * 0.06
    rows =[[(0.14, 0.60), (0.68, 0.86)], [(0.22, 0.40), (0.48, 0.86)], [(0.14, 0.72)]]
    for k, segs in enumerate(rows):
        y = S * (0.63 + k * 0.12)
        for x0, x1 in segs:
            d.rounded_rectangle([S * x0, y - w / 2, S * x1, y + w / 2], radius=w / 2, fill=GREY)
    return im


def icon_rain():
    im = canvas(); d = ImageDraw.Draw(im)
    bottom = cloud(d, S * 0.5, S * 0.34, S * 0.70, WHITE)
    for x, dy in ((0.33, 0.0), (0.53, 0.07), (0.73, 0.0)):
        drop(d, S * x, bottom + S * (0.22 + dy), S * 0.085, GREY, slant=0.15)
    return im


def icon_heavy_rain():
    im = canvas(); d = ImageDraw.Draw(im)
    bottom = cloud(d, S * 0.5, S * 0.32, S * 0.74, WHITE)
    for i, x in enumerate((0.24, 0.38, 0.52, 0.66, 0.80)):
        y = bottom + S * (0.05 + (i % 2) * 0.07)
        streak(d, S * x, y, S * 0.20, S * 0.05, GREY)
    return im


def icon_overcast():
    im = canvas(); d = ImageDraw.Draw(im)
    cloud(d, S * 0.60, S * 0.34, S * 0.60, GREY)
    cloud(d, S * 0.42, S * 0.54, S * 0.70, WHITE)
    return im


def icon_dark_mood():
    """Night-like gloom: a crescent moon half hidden behind a dark cloud."""
    im = canvas(); d = ImageDraw.Draw(im)
    c, r = (S * 0.40, S * 0.36), S * 0.23
    moon = Image.new("L", (S, S), 0)
    md = ImageDraw.Draw(moon)
    md.ellipse([c[0] - r, c[1] - r, c[0] + r, c[1] + r], fill=255)
    md.ellipse([c[0] - r * 0.35, c[1] - r * 1.15, c[0] + r * 1.45, c[1] + r * 0.55], fill=0)
    im.paste(Image.new("RGBA", (S, S), WHITE), (0, 0), moon)
    d.ellipse([S * 0.70, S * 0.16, S * 0.74, S * 0.20], fill=WHITE)   # stars
    d.ellipse([S * 0.80, S * 0.30, S * 0.83, S * 0.33], fill=GREY)
    cloud(d, S * 0.55, S * 0.60, S * 0.70, DARK)
    return im


ICONS = {
    "Game": icon_game,
    "Sunny": icon_sunny,
    "Fog": icon_fog,
    "Rain": icon_rain,
    "HeavyRain": icon_heavy_rain,
    "Overcast": icon_overcast,
    "DarkMood": icon_dark_mood,
    "Flowing": icon_flowing,
    "Frozen": icon_frozen,
    "Earlier": icon_earlier,
    "Later": icon_later,
}


GOLD_LIGHT = (250, 236, 150)
GOLD_DARK = (196, 150, 52)


def gold(im):
    """The hovered look, like the menu's _ON icons: the glyph in gold (white parts light, grey parts darker) on a
    soft gold glow."""
    r, g, b, a = im.split()
    lum = Image.merge("RGB", (r, g, b)).convert("L")
    lo = Image.new("RGB", im.size, GOLD_DARK)
    hi = Image.new("RGB", im.size, GOLD_LIGHT)
    lum = lum.point(lambda v: max(0, min(255, int((v - 90) * 255 / (246 - 90)))))
    glyph = Image.composite(hi, lo, lum)
    glyph.putalpha(a)
    glow_a = a.filter(ImageFilter.GaussianBlur(im.size[0] / 28)).point(lambda v: int(v * 0.55))
    glow = Image.new("RGBA", im.size, GOLD_LIGHT + (0,))
    glow.putalpha(glow_a)
    return Image.alpha_composite(glow, glyph)


def main(out):
    os.makedirs(out, exist_ok=True)
    tiles = []
    for name, fn in ICONS.items():
        inner = int(OUT * FILL)
        im = Image.new("RGBA", (OUT, OUT), (0, 0, 0, 0))
        im.paste(fn().resize((inner, inner), Image.LANCZOS), ((OUT - inner) // 2, (OUT - inner) // 2))
        im.save(os.path.join(out, f"T_WC_{name}.png"))
        on = gold(im)
        on.save(os.path.join(out, f"T_WC_{name}_ON.png"))
        tiles.append((im, on))
    # preview on the ESC menu's dark slate, normal and hovered
    pad = 24
    sheet = Image.new("RGBA", (len(tiles) * (OUT + pad) + pad, 2 * (OUT + pad) + pad), (52, 60, 64, 255))
    for i, (im, on) in enumerate(tiles):
        x = pad + i * (OUT + pad)
        sheet.alpha_composite(im, (x, pad))
        sheet.alpha_composite(on, (x, 2 * pad + OUT))
    sheet.save(os.path.join(out, "preview.png"))
    print("wrote", len(tiles), "icons and preview.png to", out)


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "WeatherControl", "icons"))
