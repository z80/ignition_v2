"""Makes the two quiet pieces of music, game/menu/sounds/{title,space}.wav, and the tick of a Geiger counter.

Run with: uv run --with numpy tools/music.py

Slow chords of soft tones, and now and then a bell. The end flows into the beginning.
"""

import wave
from pathlib import Path

import numpy as np

RATE = 22050
FOLDER = Path(__file__).parents[1] / "game" / "menu" / "sounds"


def tone(note: float) -> float:
    return 440.0 * 2.0 ** ((note - 69.0) / 12.0)


class Piece:
    def __init__(self, seconds: float, seed: int) -> None:
        self.size = int(RATE * seconds)
        self.sound = np.zeros((self.size, 2))
        self.random = np.random.default_rng(seed)

    def add(self, start: float, voice: np.ndarray, side: float) -> None:
        """Adds a voice; what sticks out at the end comes in at the beginning."""
        where = (int(start * RATE) + np.arange(voice.size)) % self.size
        self.sound[where, 0] += voice * np.sqrt(0.5 - 0.5 * side)
        self.sound[where, 1] += voice * np.sqrt(0.5 + 0.5 * side)

    def pad(self, start: float, length: float, note: float, strength: float) -> None:
        t = np.arange(int(RATE * (length + 5.0))) / RATE
        rise = np.clip(t / 3.5, 0.0, 1.0)
        fall = np.clip((length + 5.0 - t) / 5.0, 0.0, 1.0)
        shape = np.sin(rise * np.pi / 2.0) ** 2 * np.sin(fall * np.pi / 2.0) ** 2
        for side in (-0.7, 0.0, 0.7):
            frequency = tone(note) * (1.0 + side * 0.0022)
            wobble = 0.15 * np.sin(2 * np.pi * self.random.uniform(0.07, 0.15) * t + self.random.uniform(0, 6))
            voice = np.zeros(t.size)
            for part in range(1, 7):
                if frequency * part < 3500:
                    voice += np.sin(2 * np.pi * frequency * part * t + self.random.uniform(0, 6)) / part**2.1
            self.add(start, voice * shape * (1.0 + wobble) * strength, side)

    def bell(self, start: float, note: float, strength: float) -> None:
        t = np.arange(int(RATE * 5.0)) / RATE
        frequency = tone(note)
        voice = sum(share * np.sin(2 * np.pi * frequency * ratio * t) * np.exp(-decay * t) for ratio, share, decay in [(1.0, 1.0, 1.1), (2.0, 0.3, 1.9), (3.01, 0.1, 3.0)])
        voice *= np.minimum(t * 200.0, 1.0) * np.clip((5.0 - t) / 1.0, 0.0, 1.0)
        for echo in range(4):
            self.add(start + echo * 0.62, voice * strength * 0.5**echo, float(self.random.uniform(-0.8, 0.8)))

    def store(self, name: str) -> None:
        FOLDER.mkdir(parents=True, exist_ok=True)
        data = (self.sound / np.abs(self.sound).max() * 22000).astype(np.int16)
        with wave.open(str(FOLDER / name), "wb") as file:
            file.setnchannels(2)
            file.setsampwidth(2)
            file.setframerate(RATE)
            file.writeframes(data.tobytes())


def play(name: str, chords: list[list[int]], length: float, bells: list[int], rare: float, seed: int) -> None:
    piece = Piece(len(chords) * length, seed)
    for number, chord in enumerate(chords):
        for note in chord:
            piece.pad(number * length, length, note, 0.22 if note > 48 else 0.34)
    time = 2.0
    while time < len(chords) * length - 1.0:
        piece.bell(time, float(piece.random.choice(bells)), 0.10)
        time += piece.random.uniform(0.6, 1.4) * rare
    piece.store(name)


def tick() -> None:
    """A dry click with a little ring: game/world/residents/tick.wav."""
    rate = 44100
    t = np.arange(int(rate * 0.03)) / rate
    noise = np.random.default_rng(3).uniform(-1.0, 1.0, t.size)
    sound = noise * np.exp(-t * 1500.0) + 0.8 * np.sin(2 * np.pi * 2900.0 * t) * np.exp(-t * 420.0) + 0.4 * np.sin(2 * np.pi * 1300.0 * t) * np.exp(-t * 300.0)
    sound *= np.clip((t[-1] - t) / 0.005, 0.0, 1.0)
    with wave.open(str(FOLDER.parents[1] / "world" / "residents" / "tick.wav"), "wb") as file:
        file.setnchannels(1)
        file.setsampwidth(2)
        file.setframerate(rate)
        file.writeframes((sound / np.abs(sound).max() * 24000).astype(np.int16).tobytes())


def main() -> None:
    tick()
    # Hopeful: D, Bm, G, A with added tones.
    play("title.wav", [[38, 57, 62, 66, 69], [35, 59, 62, 66, 69], [31, 55, 59, 62, 66], [33, 57, 59, 64, 69]], 10.0, [74, 76, 78, 81, 83, 86], 2.3, 5)
    # Wide and still.
    play("space.wav", [[33, 52, 59, 64], [29, 53, 57, 64], [36, 55, 59, 62], [31, 50, 57, 62]], 11.0, [76, 79, 81, 83, 88], 5.0, 8)


if __name__ == "__main__":
    main()
