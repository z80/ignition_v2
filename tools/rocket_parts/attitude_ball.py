"""Draws the picture around the attitude ball of the cockpit.

    uv run --with pillow tools/rocket_parts/attitude_ball.py

Left to right: heading 0 to 360 degrees (north, east, south, west). Top: straight up.
"""
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

RESULT = Path(__file__).resolve().parents[2] / "game" / "vessels" / "attitude_ball.png"
W, H = 4096, 2048


def main():
    image = Image.new("RGB", (W, H))
    draw = ImageDraw.Draw(image)
    for y in range(H):
        pitch = 90 - 180 * y / H
        if pitch >= 0:
            t = pitch / 90
            color = (int(96 - 62 * t), int(160 - 84 * t), int(214 - 74 * t))
        else:
            t = -pitch / 90
            color = (int(146 - 70 * t), int(98 - 50 * t), int(58 - 30 * t))
        draw.line([(0, y), (W, y)], fill=color)
    try:
        big, small = ImageFont.truetype("arialbd.ttf", 78), ImageFont.truetype("arialbd.ttf", 50)
    except OSError:
        big = small = ImageFont.load_default()

    def text(x, y, s, font, fill, wide):
        box = draw.textbbox((0, 0), s, font=font)
        w, h = box[2] - box[0], box[3] - box[1]
        layer = Image.new("RGBA", (w + 8, h + 8), (0, 0, 0, 0))
        ImageDraw.Draw(layer).text((4 - box[0], 4 - box[1]), s, font=font, fill=fill)
        # Near the poles the ball squeezes the picture.
        layer = layer.resize((max(1, int(layer.width * wide)), layer.height))
        for shift in (-W, 0, W):
            image.paste(layer, (int(x - layer.width / 2) + shift, int(y - layer.height / 2)), layer)

    import math
    white = (245, 245, 240)
    y_of = lambda p: H * (90 - p) / 180
    for p in range(-80, 81, 10):
        if p == 0:
            continue
        wide = 1 / max(math.cos(math.radians(p)), 0.17)
        for h in range(0, 360, 45):
            x = W * h / 360
            half = 130 * wide * (1.0 if p % 30 == 0 else 0.6)
            for shift in (-W, 0, W):
                draw.line([(x - half + shift, y_of(p)), (x + half + shift, y_of(p))], fill=white, width=7 if p % 30 == 0 else 5)
            if p % 30 == 0:
                text(x + (half + 58 * wide), y_of(p), str(abs(p)), small, white, wide)
    draw.line([(0, y_of(0)), (W, y_of(0))], fill=white, width=16)
    for h in range(0, 360, 10):
        x = W * h / 360
        draw.line([(x, y_of(0) - (46 if h % 30 == 0 else 26)), (x, y_of(0) + (46 if h % 30 == 0 else 26))], fill=white, width=8)
    for h in range(0, 360, 45):
        x = W * h / 360
        draw.line([(x, y_of(80)), (x, y_of(-80))], fill=(225, 225, 220), width=4)
        name = {0: "N", 90: "E", 180: "S", 270: "W"}.get(h)
        text(x, y_of(0) - 105, name or str(h), big if name else small, (255, 190, 90) if name else white, 1)
        text(x, y_of(0) + 105, name or str(h), big if name else small, (255, 190, 90) if name else white, 1)
    image.resize((W // 2, H // 2), Image.LANCZOS).save(RESULT, optimize=True)
    print(RESULT)


if __name__ == "__main__":
    main()
