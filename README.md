# Ignition

Build rockets, fly them, land somewhere else. The plan is in [design.md](design.md).

![Two star systems and the moons of Jupiter](docs/images/m0_star_systems.png)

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

Open the folder `game` in Godot. The scene `world/system_map.tscn` shows the home system, also without starting the game.

| Command | Effect |
|---|---|
| `uv run tools/check.py` | Builds everything and runs all tests |
| `uv run tools/check.py --core` | Only the simulation core, a few seconds |
| `uv run scons` | Builds the extension; an open editor takes it over |
| `uv run scons target=template_release` | Extension for exported games |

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
