"""Makes the voices of the birds: game/world/nature/sounds/*.wav.

Run with: uv run --with numpy tools/surface_assets/animal_sounds.py
"""

import wave
from pathlib import Path

import numpy as np

RATE = 44100
FOLDER = Path(__file__).parents[2] / "game/world/nature/sounds"


def store(name, sound):
    FOLDER.mkdir(parents=True, exist_ok=True)
    data = (np.clip(sound / np.abs(sound).max(), -1.0, 1.0) * 20000).astype(np.int16)
    with wave.open(str(FOLDER / name), "wb") as file:
        file.setnchannels(1)
        file.setsampwidth(2)
        file.setframerate(RATE)
        file.writeframes(data.tobytes())


def tone(pitch, overtones):
    """A voice whose pitch (Hz, for every sample) may slide."""
    phase = 2.0 * np.pi * np.cumsum(pitch) / RATE
    return sum(strength * np.sin((k + 1) * phase) for k, strength in enumerate(overtones))


def edges(count, rise, fall):
    t = np.arange(count) / RATE
    return np.minimum(t / rise, 1.0) * np.minimum((count / RATE - t) / fall, 1.0)


def gull():
    """Three cries, each jumps up and slides down, a little hoarse."""
    noise = np.random.default_rng(3)
    out = []
    for length, high in ((0.42, 1.0), (0.36, 1.06), (0.5, 0.97)):
        count = int(RATE * length)
        t = np.linspace(0.0, 1.0, count)
        pitch = high * (760.0 + 620.0 * np.minimum(t / 0.16, 1.0) - 520.0 * np.maximum(t - 0.22, 0.0) / 0.78)
        pitch *= 1.0 + 0.018 * np.sin(2.0 * np.pi * 31.0 * t * length)
        hoarse = np.convolve(noise.normal(size=count), np.ones(9) / 9.0, mode="same")
        out.append(tone(pitch, [1.0, 0.65, 0.42, 0.2, 0.1]) * (1.0 + 0.5 * hoarse) * edges(count, 0.025, 0.12))
        out.append(np.zeros(int(RATE * 0.09)))
    return np.concatenate(out)


def bird():
    """A short song: a few quick whistles and a trill."""
    out = []
    for start, end, length, gap in ((3900, 5200, 0.07, 0.05), (4300, 5600, 0.07, 0.05), (5400, 3700, 0.13, 0.08)):
        count = int(RATE * length)
        out.append(tone(np.linspace(start, end, count), [1.0, 0.12]) * edges(count, 0.012, 0.03))
        out.append(np.zeros(int(RATE * gap)))
    count = int(RATE * 0.38)
    t = np.arange(count) / RATE
    out.append(tone(4700.0 + 650.0 * np.sin(2.0 * np.pi * 24.0 * t), [1.0, 0.1]) * edges(count, 0.02, 0.15) * 0.8)
    return np.concatenate(out)


store("gull.wav", gull())
store("bird.wav", bird())
