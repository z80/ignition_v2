"""Makes the short sounds of the game: game/{hangar,menu,vessels}/sounds/*.wav.

Run with: uv run --with numpy tools/rocket_parts/desk_sounds.py
"""

import wave
from pathlib import Path

import numpy as np

RATE = 44100
GAME = Path(__file__).parents[2] / "game"


def store(name: str, sound: np.ndarray, peak: int = 20000) -> None:
    path = GAME / name.replace("/", "/sounds/")
    path.parent.mkdir(parents=True, exist_ok=True)
    data = (np.clip(sound / np.abs(sound).max(), -1.0, 1.0) * peak).astype(np.int16)
    with wave.open(str(path), "wb") as file:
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


def boom() -> np.ndarray:
    """An explosion: noise that gets lower and lower, and a thump."""
    t = np.arange(int(RATE * 2.6)) / RATE
    noise = np.random.default_rng(9).normal(size=t.size)
    out = np.zeros(t.size)
    state = 0.0
    # Low pass whose limit falls from 3000 to 80 Hz.
    limit = 80.0 + 2900.0 * np.exp(-6.0 * t)
    share = 1.0 - np.exp(-2.0 * np.pi * limit / RATE)
    for k in range(t.size):
        state += share[k] * (noise[k] - state)
        out[k] = state
    thump = np.sin(2 * np.pi * (38.0 * t + 6.0 * (1.0 - np.exp(-9.0 * t)))) * np.exp(-4.0 * t)
    return (out / np.abs(out).max() * np.exp(-2.1 * t) + 0.8 * thump) * np.minimum(t * 700.0, 1.0) * np.minimum((2.6 - t) * 4.0, 1.0)


def impact() -> np.ndarray:
    """The player's crash: a sharp break, a heavy blast and a rolling tail."""
    length = 3.2
    t = np.arange(int(RATE * length)) / RATE
    rng = np.random.default_rng(310)
    frequency = np.fft.rfftfreq(t.size, 1.0 / RATE)

    def band(middle: float, width: float) -> np.ndarray:
        spectrum = np.fft.rfft(rng.normal(size=t.size))
        spectrum *= np.exp(-((np.log((frequency + 1.0) / middle) / width) ** 2))
        noise = np.fft.irfft(spectrum, t.size)
        return noise / noise.std()

    # Give the blast weight on small speakers too, rather than relying on sub-bass.
    crack = band(2100, 0.84) * np.exp(-19 * t)
    body = band(340, 0.92) * np.exp(-2.8 * t)
    rumble = band(95, 0.64) * np.exp(-1.65 * t)
    thump = np.sin(2 * np.pi * (48 * t + 7 * (1 - np.exp(-12 * t)))) * np.exp(-6 * t)
    # Let the lower, rolling tail bloom after the initial pressure wave.
    tail = band(180, 0.75) * (1 - np.exp(-6 * t)) * np.exp(-1.65 * t)
    blast = 0.6 * crack + 0.66 * body + 0.48 * rumble + 1.2 * thump + 0.5 * tail
    return np.tanh(blast) * np.minimum(t * 900, 1.0) * np.minimum((length - t) * 3, 1.0)


def splash() -> np.ndarray:
    """Something heavy falls into water: a dull blow, then spray that rains down again."""
    length = 2.8
    t = np.arange(int(RATE * length)) / RATE
    noise = np.random.default_rng(21)
    white = np.fft.rfft(noise.normal(size=t.size))
    frequency = np.fft.rfftfreq(t.size, 1.0 / RATE)
    band = lambda middle, wide: np.fft.irfft(white * np.exp(-(np.log((frequency + 1.0) / middle) / wide) ** 2), t.size)
    body, spray = band(320.0, 0.9), band(2600.0, 0.8)
    body, spray = body / np.abs(body).max(), spray / np.abs(spray).max()
    thump = np.sin(2 * np.pi * (55.0 * t + 5.0 * (1.0 - np.exp(-14.0 * t)))) * np.exp(-9.0 * t)
    rain = np.exp(-((t - 0.55) / 0.55) ** 2) * 0.5 + np.exp(-5.0 * t) * 0.6
    out = 0.9 * thump + body * np.exp(-3.2 * t) + spray * rain * 0.7
    return out * np.minimum(t * 400.0, 1.0) * np.minimum((length - t) * 3.0, 1.0)


def hiss() -> np.ndarray:
    """Cold gas: high noise, two seconds that can be repeated without a seam."""
    count = RATE * 2
    noise = np.random.default_rng(12).normal(size=count)
    spectrum = np.fft.rfft(noise)
    frequency = np.fft.rfftfreq(count, 1.0 / RATE)
    # Strongest around 4 kHz, with a little body below.
    spectrum *= np.exp(-(np.log((frequency + 1.0) / 4200.0) / 0.75) ** 2) + 0.12 * np.exp(-(np.log((frequency + 1.0) / 700.0) / 0.5) ** 2)
    out = np.fft.irfft(spectrum, count)
    return out / np.abs(out).max()


def beep(frequency: float, length: float) -> np.ndarray:
    """A clean tone, soft at both ends."""
    t = np.arange(int(RATE * length)) / RATE
    tone = np.sin(2 * np.pi * frequency * t) + 0.25 * np.sin(4 * np.pi * frequency * t)
    return tone * np.minimum(t * 250.0, 1.0) * np.minimum((length - t) * 60.0, 1.0)


def main() -> None:
    store("hangar/put.wav", hit([(180, 1.0, 22), (410, 0.6, 26), (1130, 0.25, 34), (1790, 0.12, 45)], 1.3, 0.28, 1))
    store("hangar/take.wav", hit([(520, 0.7, 40), (880, 0.5, 48)], 0.5, 0.14, 2))
    store("hangar/no.wav", hit([(130, 1.0, 14), (139, 0.8, 14)], 0.2, 0.24, 3))
    store("menu/click.wav", hit([(660, 0.6, 70), (1320, 0.3, 90)], 0.15, 0.07, 4) * 0.5)
    store("menu/back.wav", hit([(440, 0.6, 60), (880, 0.2, 90)], 0.15, 0.08, 5) * 0.5)
    store("vessels/separate.wav", hit([(95, 1.0, 16), (240, 0.5, 24), (610, 0.3, 30)], 3.0, 0.45, 6))
    store("vessels/boom.wav", boom())
    store("vessels/impact.wav", impact(), peak=24500)
    store("vessels/splash.wav", splash())
    store("vessels/gas.wav", hiss())
    store("vessels/beep.wav", beep(740.0, 0.11))
    store("vessels/beep_now.wav", beep(1175.0, 0.42))
    store("vessels/dock.wav", hit([(62, 1.0, 9), (148, 0.7, 13), (371, 0.35, 20), (905, 0.12, 30)], 2.0, 0.8, 8))


if __name__ == "__main__":
    main()
