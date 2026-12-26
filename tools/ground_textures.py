"""Builds the two pictures with all materials of the ground from the free library ambientCG.

    uv run --with numpy --with pillow --with scipy tools/ground_textures.py

Only needed to add or exchange a material. The originals (CC0) are kept in build/ground_sources.
The order must be the same as in the list `materials` of extension/src/terrain_def.cpp.

ground_color.jpg    Colour relative to the average of the material, 1/4 of it is stored. The
                    colour itself is chosen for each planet, so all planets can share materials.
ground_surface.jpg  Red and green: normal (DirectX direction). Blue: height.
"""
import io
import urllib.request
import zipfile
from pathlib import Path

import numpy as np
from PIL import Image
from scipy.ndimage import gaussian_filter

ROOT = Path(__file__).resolve().parent.parent
SOURCES = ROOT / "build" / "ground_sources"
RESULT = ROOT / "game" / "addons" / "ignition" / "textures"
SIZE = 2048
COLUMNS = 2

# Name, asset, how much of the large patches is removed (they would show the repetition), and how
# strong the relief is compared to the original.
MATERIALS = [
    ("Grass", "Grass004", 0.8, 0.7),
    ("Meadow", "Ground037", 0.6, 1.0),
    ("Sand", "Ground080", 0.9, 0.6),
    ("Ripples", "Ground097", 0.7, 0.8),
    ("Gravel", "Ground079S", 0.8, 1.0),
    ("Dust", "Ground054", 0.9, 0.35),
    ("Rock", "Rock048", 0.5, 1.0),
    ("Layered rock", "Rock023", 0.5, 1.0),
    ("Scree", "Ground108", 0.7, 1.0),
    ("Snow", "Snow010A", 0.8, 1.0),
]


def load(asset: str) -> zipfile.ZipFile:
    file = SOURCES / f"{asset}.zip"
    if not file.exists():
        SOURCES.mkdir(parents=True, exist_ok=True)
        request = urllib.request.Request(f"https://ambientcg.com/get?file={asset}_2K-JPG.zip", headers={"User-Agent": "Mozilla/5.0"})
        file.write_bytes(urllib.request.urlopen(request, timeout=120).read())
    return zipfile.ZipFile(file)


def picture(archive: zipfile.ZipFile, asset: str, kind: str) -> np.ndarray:
    image = Image.open(io.BytesIO(archive.read(f"{asset}_2K-JPG_{kind}.jpg")))
    if image.mode.startswith("I"):
        values = np.asarray(image).astype(np.float32) / 65535.0
        return np.repeat(values[..., None], 3, axis=2)
    return np.asarray(image.convert("RGB").resize((SIZE, SIZE))).astype(np.float32) / 255.0


def to_linear(v: np.ndarray) -> np.ndarray:
    return np.where(v <= 0.04045, v / 12.92, ((v + 0.055) / 1.055) ** 2.4)


def to_srgb(v: np.ndarray) -> np.ndarray:
    return np.where(v <= 0.0031308, v * 12.92, 1.055 * np.maximum(v, 0.0) ** (1.0 / 2.4) - 0.055)


def main() -> None:
    rows = (len(MATERIALS) + COLUMNS - 1) // COLUMNS
    colors = np.zeros((rows * SIZE, COLUMNS * SIZE, 3), np.uint8)
    surfaces = np.zeros_like(colors)
    for index, (name, asset, flat, relief) in enumerate(MATERIALS):
        archive = load(asset)
        color = to_linear(picture(archive, asset, "Color"))
        average = color.mean(axis=(0, 1))
        wide = np.stack([gaussian_filter(color[..., k], SIZE / 10, mode="wrap") for k in range(3)], axis=2)
        color = color / (average * (1.0 - flat) + wide * flat)
        color /= color.mean(axis=(0, 1))
        normal = picture(archive, asset, "NormalDX") * 2.0 - 1.0
        normal[..., :2] *= relief
        normal = normal / np.linalg.norm(normal, axis=2, keepdims=True) * 0.5 + 0.5
        height = picture(archive, asset, "Displacement")[..., 0]
        height = height - 0.7 * gaussian_filter(height, SIZE / 10, mode="wrap")
        low, high = np.percentile(height, [1, 99])
        height = np.clip((height - low) / max(high - low, 1e-6), 0.0, 1.0)
        surface = np.dstack([normal[..., 0], normal[..., 1], height])
        y, x = index // COLUMNS * SIZE, index % COLUMNS * SIZE
        colors[y : y + SIZE, x : x + SIZE] = np.round(to_srgb(np.clip(color * 0.25, 0.0, 1.0)) * 255)
        surfaces[y : y + SIZE, x : x + SIZE] = np.round(surface * 255)
        print(f"{index} {name}: {asset}, average colour {np.round(to_srgb(average), 2)}")
    RESULT.mkdir(parents=True, exist_ok=True)
    Image.fromarray(colors).save(RESULT / "ground_color.jpg", quality=86, subsampling=2)
    # Directions must not be mixed between pixels, therefore full colour resolution.
    Image.fromarray(surfaces).save(RESULT / "ground_surface.jpg", quality=88, subsampling=0)


if __name__ == "__main__":
    main()
