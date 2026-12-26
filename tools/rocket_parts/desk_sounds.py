"""Makes the short sounds of the hangar: game/hangar/sounds/*.wav.

Run with: uv run --with numpy tools/rocket_parts/desk_sounds.py
"""

import wave
from pathlib import Path

import numpy as np

RATE = 44100
FOLDER = Path(__file__).parents[2] / "game" / "hangar" / "sounds"


def store(name: str, sound: np.ndarray) -> None:
    FOLDER.mkdir(parents=True, exist_ok=True)
    data = (np.clip(sound / np.abs(sound).max(), -1.0, 1.0) * 20000).astype(np.int16)
    with wave.open(str(FOLDER / name), "wb") as file:
        file.setnchannels(1)
        file.setsampwidth(2)
        file.setframerate(RATE)
        file.writeframes(data.tobytes())


def hit(tones: list[tuple[float, float, float]], noise: float, length: float, seed: int) -> np.ndarray:
    """A struck piece of metal: tones of (frequency, strength, decay per second) and a short crack."""
    t = np.arange(int(RATE * length)) / RATE
    out = sum(strength * np.sin(2 * np.pi * frequency * t) * np.exp(-decay * t) for frequency, strength, decay in tones)
    crack = np.random.default_rng(seed).normal(size=t.size) * np.exp(-140.0 * t)
    crack = np.convolve(crack, np.ones(5) / 5, mode="same")
    return (out + noise * crack) * np.minimum(t * 2000.0, 1.0) * np.minimum((length - t) * 100.0, 1.0)


def main() -> None:
    store("put.wav", hit([(180, 1.0, 22), (410, 0.6, 26), (1130, 0.25, 34), (1790, 0.12, 45)], 1.3, 0.28, 1))
    store("take.wav", hit([(520, 0.7, 40), (880, 0.5, 48)], 0.5, 0.14, 2))
    store("no.wav", hit([(130, 1.0, 14), (139, 0.8, 14)], 0.2, 0.24, 3))


if __name__ == "__main__":
    main()
