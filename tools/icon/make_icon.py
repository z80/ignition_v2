"""Draws the icon of the game: a small, chubby Sparrow on a round badge. In the smallest sizes only its capsule,
since a whole rocket would be three pixels wide.

    uv run --with pillow tools/icon/make_icon.py game            icon.png and icon.ico
    uv run --with pillow tools/icon/make_icon.py build --drafts  each drawing by itself
"""

import math
import sys
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter

SIZE = 1024
FINE = 2  # Drawn so much larger, for smooth edges.
SMALL = 32  # Pixels: up to this size the capsule alone.

NIGHT = (22, 34, 66)
DUSK = (52, 82, 140)
WHITE = (244, 245, 247)
SHADE = (176, 186, 204)
ORANGE = (255, 122, 36)
DARK = (40, 46, 60)
GLASS = (110, 196, 236)
INK = (14, 20, 38)


def blank():
    return Image.new("RGBA", (SIZE * FINE, SIZE * FINE), (0, 0, 0, 0))


def scaled(points):
    return [(x * FINE, y * FINE) for x, y in points]


def curve(start, bend, end, count=24):
    out = []
    for k in range(count + 1):
        t = k / count
        a, b, c = (1 - t) ** 2, 2 * t * (1 - t), t * t
        out.append((a * start[0] + b * bend[0] + c * end[0], a * start[1] + b * bend[1] + c * end[1]))
    return out


def mirrored(right):
    """The outline of something that is the same on both sides, from its right half, top to bottom."""
    return right + [(SIZE - x, y) for x, y in reversed(right)]


def shape(picture, points, color, outline=14):
    """Filled, with a dark line around it, and the right side in the shade."""
    mask = Image.new("L", picture.size, 0)
    ImageDraw.Draw(mask).polygon(scaled(points), fill=255)
    if outline:
        line = mask.filter(ImageFilter.GaussianBlur(outline * FINE * 0.5)).point(lambda v: 255 if v > 12 else 0)
        line = line.filter(ImageFilter.GaussianBlur(FINE))
        picture.paste(INK, (0, 0), line)
    picture.paste(color, (0, 0), mask)
    return mask


def shade(picture, mask, part=0.62, strength=70):
    """The far side of something round is darker."""
    box = mask.getbbox()
    ramp = Image.new("L", picture.size, 0)
    draw = ImageDraw.Draw(ramp)
    start = box[0] + (box[2] - box[0]) * part
    for x in range(int(start), box[2]):
        draw.line([(x, box[1]), (x, box[3])], fill=int(strength * min((x - start) / ((box[2] - start) * 0.5), 1.0)))
    picture.paste(INK, (0, 0), ImageChops.multiply(ramp, mask))


def badge(picture):
    """A round piece of the evening sky, with stars and the edge of a planet."""
    big = SIZE * FINE
    sky = Image.new("RGBA", picture.size)
    draw = ImageDraw.Draw(sky)
    for y in range(big):
        t = y / big
        draw.line([(0, y), (big, y)], fill=tuple(int(a + (b - a) * t) for a, b in zip(NIGHT, DUSK)) + (255,))
    for x, y, r in [(214, 330, 9), (300, 190, 7), (790, 262, 10), (700, 150, 6), (850, 430, 7), (160, 500, 6)]:
        draw.ellipse(scaled([(x - r, y - r), (x + r, y + r)])[0] + scaled([(x + r, y + r)])[0], fill=(255, 255, 255, 235))
    draw.ellipse([(-300 * FINE, 800 * FINE), (1324 * FINE, 2424 * FINE)], fill=(74, 150, 196, 255))
    draw.ellipse([(-300 * FINE, 826 * FINE), (1324 * FINE, 2450 * FINE)], fill=(70, 146, 92, 255))
    round_ = Image.new("L", picture.size, 0)
    edge = 14 * FINE
    ImageDraw.Draw(round_).ellipse([edge, edge, big - edge, big - edge], fill=255)
    picture.paste(sky, (0, 0), round_)
    ImageDraw.Draw(picture).ellipse([edge, edge, big - edge, big - edge], outline=ORANGE + (255,), width=30 * FINE)


def flame(picture, top, wide, long):
    for color, part in [((255, 116, 26), 1.0), ((255, 186, 60), 0.68), ((255, 246, 214), 0.36)]:
        half = wide * part
        end = top + long * (0.35 + 0.65 * part)
        right = curve((512 + half * 0.72, top), (512 + half * 1.5, top + long * 0.35), (512, end))
        shape(picture, mirrored(right), color, 0)


def capsule(picture, top, bottom, half_top, half_bottom, line=14):
    """The cone with its window, an orange nose for the parachute, and the heat shield."""
    nose = curve((512, top - half_top * 1.0), (512 + half_top * 0.95, top - half_top * 0.95), (512 + half_top, top + 4))
    shape(picture, mirrored(nose), ORANGE, line)
    shield = curve((512 + half_bottom, bottom), (512 + half_bottom * 0.8, bottom + half_bottom * 0.34), (512, bottom + half_bottom * 0.36))
    shape(picture, mirrored(shield), (120, 78, 56), line)
    right = [(512 + half_top, top), (512 + half_bottom, bottom)]
    cone = shape(picture, mirrored(right), WHITE, line)
    shade(picture, cone)
    draw = ImageDraw.Draw(picture)
    r = (half_top + half_bottom) * 0.25
    y = top + (bottom - top) * 0.52
    draw.ellipse(scaled([(512 - r - line, y - r - line)])[0] + scaled([(512 + r + line, y + r + line)])[0], fill=INK)
    draw.ellipse(scaled([(512 - r, y - r)])[0] + scaled([(512 + r, y + r)])[0], fill=GLASS)
    draw.ellipse(scaled([(512 - r * 0.62, y - r * 0.66)])[0] + scaled([(512 - r * 0.02, y - r * 0.06)])[0], fill=(232, 248, 255))


def band(picture, top, bottom, half, color, line=14):
    mask = shape(picture, [(512 - half, top), (512 + half, top), (512 + half, bottom), (512 - half, bottom)], color, line)
    shade(picture, mask)


def rocket(picture):
    """From below to above, like the real Sparrow: engine, fins, large tank, interstage, small tank, capsule."""
    flame(picture, 800, 92, 172)
    shape(picture, mirrored([(512 + 58, 760), (512 + 88, 822)]), DARK)
    for side in (1, -1):
        fin = [(512 + side * x, y) for x, y in [(110, 610), (232, 742), (232, 822), (110, 778)]]
        shade(picture, shape(picture, fin, ORANGE), 0.5, 50 if side > 0 else 0)
    band(picture, 520, 780, 128, WHITE)
    band(picture, 486, 530, 128, DARK)
    band(picture, 376, 492, 128, WHITE)
    band(picture, 712, 742, 128, ORANGE, 0)
    capsule(picture, 188, 366, 56, 126)


def draw_large(with_badge=True):
    picture = blank()
    if with_badge:
        badge(picture)
    rocket(picture)
    return picture.resize((SIZE, SIZE), Image.LANCZOS)


def draw_small(with_badge=True):
    picture = blank()
    if with_badge:
        badge(picture)
    capsule(picture, 312, 716, 134, 296, 30)
    return picture.resize((SIZE, SIZE), Image.LANCZOS)


def main():
    folder = Path(sys.argv[1])
    large, small = draw_large(), draw_small()
    if "--drafts" in sys.argv:
        large.save(folder / "icon_rocket.png")
        small.save(folder / "icon_capsule.png")
        draw_large(False).save(folder / "icon_plain.png")
        return
    large.resize((256, 256), Image.LANCZOS).save(folder / "icon.png")
    sizes = [256, 128, 64, 48, 32, 16]
    pictures = [(small if size <= SMALL else large).resize((size, size), Image.LANCZOS) for size in sizes]
    pictures[0].save(folder / "icon.ico", sizes=[(size, size) for size in sizes], append_images=pictures[1:])


main()
