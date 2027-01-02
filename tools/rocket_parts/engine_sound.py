"""Make separate seamless loops for engine rumble and the air rushing past the vessel.

    uv run --with numpy --with scipy tools/rocket_parts/engine_sound.py
"""
import wave
from pathlib import Path

import numpy as np

RESULT = Path(__file__).resolve().parents[2] / "game" / "vessels" / "rumble.wav"
RATE = 32000
SECONDS = 4


def make_wind():
    # The whole sample is one periodic signal. No short repeated blocks,
    # pulses or slow gain envelope: flight pressure and heat set the level.
    rng = np.random.default_rng(816)
    frames = RATE * 30
    hz = np.fft.rfftfreq(frames, 1 / RATE)
    low_cut = hz**2 / (hz**2 + 160**2)
    body = 1 / np.sqrt(1 + (hz / 950)**2)
    high_cut = 1 / np.sqrt(1 + (hz / 6200)**6)
    phase = rng.uniform(0, 2 * np.pi, len(hz))
    spectrum = low_cut * body * high_cut * np.exp(1j * phase)
    spectrum[-1] = 0
    wind = np.fft.irfft(spectrum, frames)
    samples = np.rint(30000 * np.tanh(0.24 * wind / wind.std())).astype('<i2')
    path = RESULT.parent / 'sounds' / 'wind.wav'
    with wave.open(str(path), 'wb') as out:
        out.setnchannels(1)
        out.setsampwidth(2)
        out.setframerate(RATE)
        out.writeframes(samples.tobytes())
    print(path, samples.nbytes)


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
    make_wind()


if __name__ == "__main__":
    main()
