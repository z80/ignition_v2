# Ignition

Build rockets, fly them, land somewhere else. The plan is in [design.md](design.md).

![The first planet, from the beach to far away](docs/images/first_planet.png)

## Getting started

Needed: Godot 4.8 (official build), [uv](https://docs.astral.sh/uv/), Git, and on Windows Visual Studio 2026 with
*Desktop development with C++*.

```
git submodule update --init
```

Write the path of the Godot console program into a file named `godot.local`, then build and test everything:

```
uv run tools/check.py
```

Open the folder `game` in Godot. Two scenes show something, in the editor as well as in the
running game (F6 starts the open scene):

| Scene | Content |
|---|---|
| `world/first_planet.tscn` | The home planet in real scale, from the beach to far away |
| `world/system_map.tscn` | Map of the home system |

| Command | Effect |
|---|---|
| `uv run tools/check.py` | Builds everything and runs all tests |
| `uv run tools/check.py --core` | Only the simulation core, a few seconds |
| `uv run scons` | Builds the extension; an open editor takes it over |
| `uv run scons target=template_release` | Extension for exported games |

## On the first planet

| Keys | Effect |
|---|---|
| 1 to 6 | Beach, sunset, above the coast, orbit, far away, on the Moon |
| W A S D, Shift, Ctrl | Move, up, down. The speed grows with the height |
| Alt | Five times faster |
| Right mouse button | Look around |
| Comma and period | Slower and faster time |

In the editor, select `World` and change latitude, longitude, altitude or time to look at any other place.

## In the map

Right mouse button and wheel: turn and zoom. Tab: next body. Comma and period: slower and faster time.

## Folders

| Folder | Content |
|---|---|
| `core` | Simulation in plain C++: frames, orbits, flight, rigid bodies. Knows nothing about Godot |
| `extension` | Connects the core with Godot |
| `game` | The Godot project |
| `tools` | Checks and generators |
| `docs` | Pictures and prototypes |
