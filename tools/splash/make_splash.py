"""Puts the warning label on the picture that is shown while the game starts.

    uv run --with pillow tools/splash/make_splash.py game/splash.png

launch.jpg is a picture from the game itself. The label keeps away from the edges, since they are cut off on screens
that are wider or higher than 16:9.
"""

import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

HERE = Path(__file__).parent
FINE = 3  # Drawn so much larger, for smooth edges.
WIDE, HIGH = 640, 404
MIDDLE = (592, 372)
TILT = 3.0  # Degrees: somebody was in a hurry.
YELLOW = (255, 205, 24)
BLACK = (24, 22, 20)

WARNING = "WARNING!"
WORDS = ["Highly addictive content!", "You may turn into a space nerd!"]
SMALL_PRINT = ["Side effects: staring at the sky, adding more boosters,", "explaining orbits to strangers."]


def font(points, style="Bold"):
    out = ImageFont.truetype("bahnschrift.ttf", int(points * FINE))
    out.set_variation_by_name(style)
    return out


def fitted(draw, words, wide, style="Bold", most=200.0):
    """The largest letters with which all lines are narrow enough."""
    longest = max(draw.textlength(line, font=font(100, style)) for line in words) / FINE
    return font(min(100.0 * wide / longest, most), style)


def draw_label():
    size = (WIDE * FINE, HIGH * FINE)
    label = Image.new("RGBA", size)
    draw = ImageDraw.Draw(label)

    # Stripes at the top and at the bottom.
    body = Image.new("RGB", size, YELLOW)
    paint = ImageDraw.Draw(body)
    band, step = 40 * FINE, 44 * FINE
    for top in (0, size[1] - band):
        for x in range(-2 * step, size[0] + 2 * step, 2 * step):
            paint.polygon([(x, top + band), (x + step, top + band), (x + step + band, top), (x + band, top)], fill=BLACK)
    line = 5 * FINE
    paint.rectangle([0, band, size[0], band + line], fill=BLACK)
    paint.rectangle([0, size[1] - band - line, size[0], size[1] - band], fill=BLACK)
    mask = Image.new("L", size)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, size[0] - 1, size[1] - 1], 22 * FINE, fill=255)
    label.paste(body, (0, 0), mask)
    draw.rounded_rectangle([0, 0, size[0] - 1, size[1] - 1], 22 * FINE, outline=BLACK, width=7 * FINE)

    # The sign: a triangle with a rocket in it.
    left, top, side = 34 * FINE, 60 * FINE, 112 * FINE
    high = side * 0.88
    draw.polygon([(left + side / 2, top), (left + side, top + high), (left, top + high)], fill=BLACK)
    draw.line([(left + side / 2, top), (left + side, top + high), (left, top + high), (left + side / 2, top)], fill=BLACK, width=12 * FINE, joint="curve")
    middle, foot, r = left + side / 2, top + high * 0.80, side * 0.078
    rocket = [(middle, foot - r * 6.0), (middle + r, foot - r * 4.1), (middle + r, foot - r * 1.7), (middle + r * 2.2, foot - r * 0.4), (middle + r * 2.2, foot + r * 0.3),
              (middle + r, foot - r * 0.3), (middle - r, foot - r * 0.3), (middle - r * 2.2, foot + r * 0.3), (middle - r * 2.2, foot - r * 0.4), (middle - r, foot - r * 1.7), (middle - r, foot - r * 4.1)]
    draw.polygon(rocket, fill=YELLOW)
    draw.polygon([(middle - r * 0.6, foot), (middle + r * 0.6, foot), (middle, foot + r * 1.4)], fill=YELLOW)

    draw.text((166 * FINE, 110 * FINE), WARNING, font=fitted(draw, [WARNING], WIDE - 166 - 34), fill=BLACK, anchor="lm")
    big = fitted(draw, WORDS, WIDE - 68)
    for k, line_ in enumerate(WORDS):
        draw.text((size[0] / 2, (200 + k * 46) * FINE), line_, font=big, fill=BLACK, anchor="mm")
    little = fitted(draw, SMALL_PRINT, WIDE - 68, "SemiBold", 20.0)
    for k, line_ in enumerate(SMALL_PRINT):
        draw.text((size[0] / 2, (300 + k * 27) * FINE), line_, font=little, fill=BLACK, anchor="mm")
    return label


def main():
    picture = Image.open(HERE / "launch.jpg").convert("RGBA")
    label = draw_label().rotate(TILT, Image.BICUBIC, expand=True)
    label = label.resize((label.width // FINE, label.height // FINE), Image.LANCZOS)
    at = (MIDDLE[0] - label.width // 2, MIDDLE[1] - label.height // 2)
    shadow = Image.new("RGBA", picture.size)
    shadow.paste((0, 0, 0, 150), (at[0] + 8, at[1] + 12), label.getchannel("A"))
    picture.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(12)))
    picture.alpha_composite(label, at)
    picture.convert("RGB").save(sys.argv[1], optimize=True)


main()
