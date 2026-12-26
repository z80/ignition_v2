"""Draws the leaves of the plants of Ignition.

    uv run --with numpy --with pillow tools/surface_assets/leaf_textures.py

One picture with four tiles: a twig with broad leaves, a twig of a spruce, the leaf of a palm, and
narrow leaves for bushes. Afterwards run make_assets.gd (see there).
"""
import math
import random
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

RESULT = Path(__file__).resolve().parents[2] / "game" / "world" / "nature" / "leaves.png"
SIZE = 2048  # Of a tile while drawing.
FINAL = 512


def color(base, light, rnd, spread=0.10):
    f = light * (1 + rnd.uniform(-spread, spread))
    warm = rnd.uniform(-0.08, 0.10)
    return tuple(int(max(0, min(255, c * f * (1 + warm * k)))) for c, k in zip(base, (1.0, 0.2, -0.6)))


def leaf(draw, x, y, angle, length, width, base, light, rnd):
    """A pointed oval with a lighter half and a midrib."""
    side = []
    for i in range(13):
        t = i / 12
        w = width * math.sin(math.pi * t ** 0.8) * (1 - 0.25 * t)
        side.append((t * length, w))
    ca, sa = math.cos(angle), math.sin(angle)

    def at(u, v):
        return (x + u * ca - v * sa, y + u * sa + v * ca)

    upper = [at(u, w) for u, w in side]
    lower = [at(u, -w) for u, w in side]
    middle = [at(u, 0) for u, _ in side]
    draw.polygon(upper + middle[::-1], fill=color(base, light * 1.10, rnd, 0.04))
    draw.polygon(lower + middle[::-1], fill=color(base, light * 0.88, rnd, 0.04))
    draw.line(middle, fill=color(base, light * 1.35, rnd, 0.02), width=max(2, int(width * 0.10)))


def broad(rnd, base, count, length, width):
    image = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    draw = ImageDraw.Draw(image)
    bark = (92, 74, 52, 255)
    center = SIZE / 2
    tips = []
    for k in range(9):
        a = k / 9 * math.tau + rnd.uniform(-0.25, 0.25)
        r = SIZE * rnd.uniform(0.26, 0.37)
        end = (center + r * math.cos(a), center + r * math.sin(a))
        draw.line([(center, center), end], fill=bark, width=12)
        tips += [(center + (end[0] - center) * t, center + (end[1] - center) * t, a) for t in (0.35, 0.6, 0.85, 1.0)]
    spots = []
    for i in range(count):
        x, y, a = rnd.choice(tips)
        spots.append((x + rnd.uniform(-60, 60), y + rnd.uniform(-60, 60), a + rnd.uniform(-1.3, 1.3)))
    for i, (x, y, a) in enumerate(spots):
        depth = i / len(spots)
        s = rnd.uniform(0.75, 1.15)
        leaf(draw, x, y, a, length * s, width * s, base, 0.55 + 0.55 * depth, rnd)
    return image


def spruce(rnd):
    """Points to the right: the stem lies on the middle line from the left edge."""
    image = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    draw = ImageDraw.Draw(image)
    base = (72, 104, 66)

    def needles(x0, y0, x1, y1, long):
        n = int(math.hypot(x1 - x0, y1 - y0) / 9)
        a = math.atan2(y1 - y0, x1 - x0)
        for layer in range(2):
            for i in range(n):
                t = (i + rnd.random()) / n
                x, y = x0 + (x1 - x0) * t, y0 + (y1 - y0) * t
                for side in (-1, 1):
                    b = a + side * rnd.uniform(0.45, 0.95)
                    l = long * rnd.uniform(0.7, 1.1) * (1 - 0.35 * t)
                    draw.line([(x, y), (x + l * math.cos(b), y + l * math.sin(b))], fill=color(base, 0.62 + 0.55 * layer * rnd.random() + 0.1, rnd), width=9)
        draw.line([(x0, y0), (x1, y1)], fill=(86, 66, 46, 255), width=11)

    middle = SIZE / 2
    for i in range(13):
        x = SIZE * (0.05 + 0.068 * i)
        for side in (-1, 1):
            reach = SIZE * 0.40 * (1 - (i / 13.5) ** 1.3) * rnd.uniform(0.85, 1.1) + 60
            a = side * rnd.uniform(0.75, 1.0)
            needles(x, middle, x + reach * math.cos(a), middle + reach * math.sin(a), 74)
    needles(0, middle, SIZE * 0.97, middle, 90)
    return image


def palm(rnd):
    """The rib lies on the middle line; leaflets on both sides, pointing to the tip (right)."""
    image = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    draw = ImageDraw.Draw(image)
    base = (104, 134, 58)
    middle = SIZE / 2
    count = 40
    for i in range(count):
        t = i / count
        x = SIZE * (0.05 + 0.80 * t)
        length = SIZE * 0.47 * math.sin(math.pi * (0.12 + 0.84 * t)) ** 0.8
        for side in (-1, 1):
            a = side * (1.15 - 0.65 * t + rnd.uniform(-0.05, 0.05))
            leaf(draw, x, middle, a, length * rnd.uniform(0.92, 1.05), 21, base, rnd.uniform(0.72, 1.05), rnd)
    draw.line([(0, middle), (SIZE * 0.96, middle)], fill=(150, 142, 84, 255), width=20)
    return image


def finish(image):
    """Smaller, with the colour of the edges continued below the transparent parts."""
    small = np.asarray(image.resize((FINAL, FINAL), Image.LANCZOS)).astype(np.float32)
    rgb, alpha = small[..., :3], small[..., 3:] / 255
    filled, weight = rgb * alpha, alpha.copy()
    result, known = filled.copy(), weight.copy()
    for _ in range(9):
        for shift, axis in ((1, 0), (-1, 0), (1, 1), (-1, 1)):
            f, w = np.roll(filled, shift, axis), np.roll(weight, shift, axis)
            empty = known < 0.02
            result, known = np.where(empty, f, result), np.where(empty, w, known)
        filled, weight = result, known
    average = (rgb * alpha).sum((0, 1)) / alpha.sum()
    out = np.where(known > 0.02, result / np.maximum(known, 0.02), average)
    return np.dstack([np.clip(out, 0, 255), alpha * 255]).astype(np.uint8)


def main():
    rnd = random.Random(7)
    tiles = [broad(rnd, (98, 128, 58), 300, 215, 62), spruce(rnd), palm(rnd), broad(rnd, (112, 128, 74), 190, 230, 44)]
    tiles = [finish(t) for t in tiles]
    sheet = np.vstack([np.hstack(tiles[:2]), np.hstack(tiles[2:])])
    RESULT.parent.mkdir(parents=True, exist_ok=True)
    Image.fromarray(sheet).save(RESULT, optimize=True)
    print(RESULT, sheet.shape, "covered", [round(float((t[..., 3] > 128).mean()), 2) for t in tiles])


if __name__ == "__main__":
    main()
