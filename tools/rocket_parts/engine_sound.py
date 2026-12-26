"""Makes the rumble of a rocket engine: noise, deep and rough, that can be repeated without a click.

    uv run --with numpy --with scipy tools/rocket_parts/engine_sound.py
"""
import wave
from pathlib import Path

import numpy as np

RESULT = Path(__file__).resolve().parents[2] / "game" / "vessels" / "rumble.wav"
RATE = 32000
SECONDS = 4


def main():
    rng = np.random.default_rng(5)
    n = RATE * SECONDS
    f = np.fft.rfftfreq(n, 1 / RATE)
    # Made in frequencies, so the end fits the beginning.
    shape = 1 / (1 + (f / 95) ** 1.35) + 0.10 / (1 + (f / 900) ** 1.6)
    shape *= 1 / (1 + (22 / np.maximum(f, 1)) ** 4)
    spectrum = shape * (rng.normal(size=f.size) + 1j * rng.normal(size=f.size))
    noise = np.fft.irfft(spectrum, n)
    slow = np.fft.irfft((1 / (1 + (f / 7) ** 4)) * (rng.normal(size=f.size) + 1j * rng.normal(size=f.size)), n)
    noise *= 1 + 0.35 * slow / np.abs(slow).max()
    noise = np.tanh(noise / noise.std() * 0.55)
    data = (noise / np.abs(noise).max() * 0.92 * 32767).astype(np.int16)
    with wave.open(str(RESULT), "wb") as out:
        out.setnchannels(1)
        out.setsampwidth(2)
        out.setframerate(RATE)
        out.writeframes(data.tobytes())
    print(RESULT, len(data) * 2)


if __name__ == "__main__":
    main()
