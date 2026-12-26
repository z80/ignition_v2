"""Draws four soft clouds for smoke, dust and fire: game/vessels/puffs.png.

Run with: uv run --with numpy --with pillow tools/rocket_parts/puffs.py
"""

from pathlib import Path

import numpy as np
from PIL import Image

SIZE = 256
TARGET = Path(__file__).parents[2] / "game" / "vessels" / "puffs.png"


def noise(random: np.random.Generator, cells: int) -> np.ndarray:
    """Smooth noise from -1 to 1."""
    grid = random.uniform(-1.0, 1.0, (cells + 1, cells + 1))
    at = np.linspace(0.0, cells, SIZE, endpoint=False)
    low = at.astype(int)
    part = at - low
    part = part * part * (3.0 - 2.0 * part)
    rows = grid[low][:, low] * (1 - part)[None, :] + grid[low][:, low + 1] * part[None, :]
    next_rows = grid[low + 1][:, low] * (1 - part)[None, :] + grid[low + 1][:, low + 1] * part[None, :]
    return rows * (1 - part)[:, None] + next_rows * part[:, None]


def cloud(seed: int) -> np.ndarray:
    random = np.random.default_rng(seed)
    billows = sum(np.abs(noise(random, 4 * 2**k)) * 0.55**k for k in range(5))
    billows = 1.0 - billows / billows.max()
    axis = np.linspace(-1.0, 1.0, SIZE)
    x, y = np.meshgrid(axis, axis)
    away = np.hypot(x, y) + 0.2 * noise(random, 5) + 0.12 * noise(random, 12)
    border = np.clip((0.98 - np.hypot(x, y)) / 0.25, 0.0, 1.0)
    dense = np.clip((0.95 - away) / 0.7, 0.0, 1.0) * border
    dense = dense * (0.55 + 0.45 * billows)
    light = 0.72 + 0.28 * billows
    picture = np.dstack([light, light, light, dense * dense * (3.0 - 2.0 * dense)])
    return (np.clip(picture, 0.0, 1.0) * 255.0 + 0.5).astype(np.uint8)


def main() -> None:
    clouds = [cloud(seed) for seed in (3, 11, 27, 42)]
    sheet = np.vstack([np.hstack(clouds[:2]), np.hstack(clouds[2:])])
    Image.fromarray(sheet, "RGBA").save(TARGET)
    print(f"Wrote {TARGET}")


if __name__ == "__main__":
    main()
