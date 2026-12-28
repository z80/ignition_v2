"""Draws the icon of the game: the sign from the warning label on the loading picture, a rocket in a triangle.

    uv run --with pillow tools/icon/make_icon.py game            icon.png and icon.ico
"""

import math
import sys
from pathlib import Path

from PIL import Image, ImageDraw

SIZE = 1024
FINE = 3  # Drawn so much larger, for smooth edges.
YELLOW = (255, 205, 24, 255)
BLACK = (24, 22, 20, 255)


def rounded_triangle(draw, grow, color):
    """Its corners are round, by a circle in each of them. `grow`: how far it reaches beyond the middle line."""
    corners = [(512, 196), (878, 832), (146, 832)]
    points = [(x * FINE, y * FINE) for x, y in corners]
    draw.polygon(points, fill=color)
    draw.line(points + points[:2], fill=color, width=int(2 * grow * FINE), joint="curve")
    for x, y in points:
        r = grow * FINE
        draw.ellipse([x - r, y - r, x + r, y + r], fill=color)


def nose(half, foot, tip):
    """The right side of a pointed arch, from the tip down."""
    return [(half * math.sin(t * math.pi / 40), tip + (foot - tip) * (1 - math.cos(t * math.pi / 40)) ** 0.8) for t in range(21)]


def draw_sign(size):
    """The smaller the picture, the thicker the rocket and the rim."""
    small = size <= 32
    tiny = size <= 16
    rim = 112 if small else 98
    picture = Image.new("RGBA", (SIZE * FINE, SIZE * FINE), (0, 0, 0, 0))
    draw = ImageDraw.Draw(picture)
    rounded_triangle(draw, rim, YELLOW)
    rounded_triangle(draw, 40 if tiny else 56, BLACK)

    if tiny:
        # Exactly on the pixels, each of them 64 wide: a body of two, and fins.
        for left, top, right, bottom in [(448, 384, 576, 768), (384, 640, 640, 768)]:
            draw.rectangle([left * FINE, top * FINE, right * FINE - 1, bottom * FINE - 1], fill=YELLOW)
        return picture.resize((size, size), Image.BOX)

    half = 80 if small else 66
    tip, shoulder, tail = (330, 470, 700) if small else (318, 452, 690)
    right = nose(half, shoulder, tip) + [(half, tail - 118), (half * 2.3, tail - 16), (half * 2.3, tail + 44), (half, tail)]
    outline = [(512 + x, y) for x, y in right] + [(512 - x, y) for x, y in reversed(right)]
    draw.polygon([(x * FINE, y * FINE) for x, y in outline], fill=YELLOW)
    gap, wide, long = tail + 26, half * 0.72, 104
    flame = [(512 - wide, gap), (512 + wide, gap), (512, gap + long)]
    draw.polygon([(x * FINE, y * FINE) for x, y in flame], fill=YELLOW)
    r = half * 0.40
    y = shoulder + 40
    draw.ellipse([(512 - r) * FINE, (y - r) * FINE, (512 + r) * FINE, (y + r) * FINE], fill=BLACK)
    return picture.resize((size, size), Image.LANCZOS)


def main():
    folder = Path(sys.argv[1])
    draw_sign(256).save(folder / "icon.png")
    sizes = [256, 128, 64, 48, 32, 16]
    pictures = [draw_sign(size) for size in sizes]
    pictures[0].save(folder / "icon.ico", sizes=[(size, size) for size in sizes], append_images=pictures[1:])


main()
