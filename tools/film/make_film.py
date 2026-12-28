"""Records the film at the top of the README, a GIF: plays short scenes in the game and puts words on them.

    uv run --with pillow --with numpy tools/film/make_film.py                   everything, about seven minutes
    uv run --with pillow --with numpy tools/film/make_film.py --only launch     one scene again, the others as they were
    uv run --with pillow --with numpy tools/film/make_film.py --only -          only puts it together again

What happens in the scenes is in film.gd. Close the game before; its windows open and close by themselves.
"""

import os
import shutil
import struct
import subprocess
import sys
from pathlib import Path

import numpy
from PIL import GifImagePlugin, Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parent.parent.parent
GAME = ROOT / "game"
FRAMES = ROOT / "build" / "film"
OUT = ROOT / "docs" / "images" / "ignition.gif"
SIZE = (720, 405)
RATE = 12  # Pictures per second, see film.gd.
SAME = 11  # A pixel that changes less than this stays as it is: much smaller files, and nobody sees it.
YELLOW, BLACK = (255, 205, 24), (24, 22, 20)

# Name in film.gd, caption, first and last picture that are used.
SCENES = [
    ("build", "Build it.", 0, 24),
    ("friends", "Make friends.", 2, 27),
    ("launch", "Launch it.", 1, 36),
    ("stages", "Drop the rest.", 0, 26),
    ("docking", "Meet somebody.", 0, 27),
    ("moon", "Land it. Gently.", 0, 26),
    ("glow", "Glow a little.", 0, 32),
]


def record(name):
    local = ROOT / "godot.local"
    godot = os.environ.get("GODOT") or local.read_text(encoding="utf-8-sig").strip()
    folder = FRAMES / name
    shutil.rmtree(folder, ignore_errors=True)
    folder.mkdir(parents=True)
    script, scene = GAME / "_film.gd", GAME / "_film.tscn"
    shutil.copy(Path(__file__).parent / "film.gd", script)
    scene.write_text('[gd_scene format=3]\n\n[ext_resource type="Script" path="res://_film.gd" id="1"]\n\n'
                     '[node name="Film" type="Node"]\nscript = ExtResource("1")\n', encoding="utf-8")
    try:
        subprocess.run([godot, "--path", str(GAME), "--resolution", "1280x720", "--fixed-fps", "60", "--disable-vsync",
                        "res://_film.tscn", "--", name, folder.as_posix()], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=400)
    finally:
        for left in GAME.glob("_film*"):
            left.unlink()
    print(name, len(list(folder.glob("*.png"))), "pictures", flush=True)


def caption(picture, words):
    """On a yellow plate like the warning label."""
    fine = 3
    font = ImageFont.truetype("bahnschrift.ttf", 25 * fine)
    font.set_variation_by_name("Bold")
    wide = int(font.getlength(words)) + 30 * fine
    plate = Image.new("RGBA", (wide, 42 * fine))
    draw = ImageDraw.Draw(plate)
    draw.rounded_rectangle([0, 0, wide - 1, 42 * fine - 1], 8 * fine, fill=YELLOW, outline=BLACK, width=3 * fine)
    draw.text((wide / 2, 21.5 * fine), words, font=font, fill=BLACK, anchor="mm")
    plate = plate.resize((wide // fine, 42), Image.LANCZOS)
    picture.paste(plate, (14, SIZE[1] - 42 - 14), plate)


def load(name, words, first, last):
    out = []
    for file in sorted((FRAMES / name).glob("*.png"))[first:last]:
        picture = Image.open(file).convert("RGB").resize(SIZE, Image.LANCZOS)
        caption(picture, words)
        out.append(picture)
    return out


def choose_colours(sheet):
    """255 of them. Small bright things count more than their size: otherwise the sky gets all colours, and red hair turns brown."""
    pixels = numpy.asarray(sheet).reshape(-1, 3) >> 2
    keys, counts = numpy.unique(pixels.astype(int) @ [4096, 64, 1], return_counts=True)
    colours = numpy.stack([keys >> 12, keys >> 6 & 63, keys & 63], axis=1) * 4 + 2
    bright = colours.max(axis=1) - colours.min(axis=1)
    often = numpy.ceil(counts ** 0.5 * (1.0 + bright / 90.0)).astype(int)
    often[counts < 4] = 0
    few = numpy.repeat(colours, often, axis=0).astype(numpy.uint8)
    return Image.fromarray(few[None, :, :]).quantize(255, method=Image.Quantize.MEDIANCUT, kmeans=2)


def write_scene(file, pictures, seconds):
    """One palette for the whole scene, and in each picture only what has changed."""
    few = pictures[:: max(len(pictures) // 6, 1)]
    sheet = Image.new("RGB", (SIZE[0], SIZE[1] * len(few)))
    for k, picture in enumerate(few):
        sheet.paste(picture, (0, SIZE[1] * k))
    palette = choose_colours(sheet)
    colours = palette.getpalette()[: 255 * 3]
    colours += [0] * (768 - len(colours))
    table = numpy.array(colours, int).reshape(256, 3)
    # A fixed pattern hides the steps in the sky, and does not flicker.
    pattern = numpy.array([[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]]) / 15.0 - 0.5
    pattern = numpy.tile(pattern, (SIZE[1] // 4 + 1, SIZE[0] // 4))[: SIZE[1], :, None] * 7.0
    shown = None
    for picture in pictures:
        wanted = numpy.clip(numpy.asarray(picture, float) + pattern, 0, 255)
        numbers = numpy.asarray(Image.fromarray(wanted.astype(numpy.uint8)).quantize(palette=palette, dither=Image.Dither.NONE)).copy()
        now = table[numbers]
        if shown is not None:
            still = numpy.abs(wanted - shown).max(axis=2) < SAME
            numbers[still] = 255  # Transparent: the last picture shows through.
            now = numpy.where(still[:, :, None], shown, now)
        shown = now
        frame = Image.fromarray(numbers, "P")
        frame.putpalette(colours)
        for block in GifImagePlugin.getdata(frame, (0, 0), duration=int(seconds * 1000), transparency=255, disposal=1, include_color_table=True):
            file.write(block)


def make():
    total = 0.0
    with open(OUT, "wb") as file:
        file.write(b"GIF89a" + struct.pack("<HHBBB", *SIZE, 0x70, 0, 0))
        file.write(b"\x21\xff\x0bNETSCAPE2.0\x03\x01\x00\x00\x00")  # For ever.
        for name, words, first, last in SCENES:
            pictures = load(name, words, first, last)
            before = file.tell()
            write_scene(file, pictures, 1.0 / RATE)
            total += len(pictures) / RATE
            print(f"{name}: {len(pictures)} pictures, {(file.tell() - before) / 1e6:.2f} MB")
        end = Image.open(GAME / "splash.png").convert("RGB").crop((180, 90, 1300, 720)).resize(SIZE, Image.LANCZOS)
        write_scene(file, [end], 2.2)
        file.write(b";")
    print(f"{OUT}: {total + 2.2:.1f} s, {OUT.stat().st_size / 1e6:.1f} MB")


def main():
    names = [scene[0] for scene in SCENES]
    if "--only" in sys.argv:
        names = [name for name in names if name in sys.argv]
    for name in names:
        record(name)
    make()


main()
