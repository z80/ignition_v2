# Ignition: review and design

Status: **draft 92**. Milestone M0 is finished. Of M1, everything exists except the first version of the "Ignition" tab. Of M2, two rockets fly: one to orbit and back, one to the Moon and back, with burns planned on the map (sections 6.3, 6.9, 6.10 and 7.3). Of M3, the hangar is there: rockets can be built, saved and flown (section 9.3). The menus, settings and save games work (sections 6.12, 6.13 and 6.15). Several missions fly at the same time in one world, with crews and old stages (section 6.16). Ships meet and dock, by hand or by the autopilot; a big ship flies to the Moon and sends only its lander down (section 6.17). Two launches, docked in orbit, fly to Mars and back, with a planner for the date (section 6.18). A countdown helps to land, engines and crashes leave craters (section 6.19), and people watch the launches (section 6.11). Surface navigation is complete through N5: the agency can save personal waypoints, discover villages and select destinations on rotating planetary maps without changing vessel targets (section 6.10). What is missing is listed in section 10. Reviewed code: `../ignition.git`, branch `dev`, commit `6f3bf3f76` (2023-12-17).

Every statement is one of three kinds, and the document says which when it matters:

- **Read**: taken from the source code.
- **Tested**: reproduced numerically, or run on the installed Godot 4.8.0 (official build).
- **Proposed**: a design choice that can still change.

The old game itself was **not run**; that would need the forked engine to be compiled.

Contents

1. [Summary](#1-summary)
2. [What exists today](#2-what-exists-today)
3. [Defects found](#3-defects-found)
4. [What changed in Godot](#4-what-changed-in-godot)
5. [Target architecture](#5-target-architecture)
6. [Subsystem designs](#6-subsystem-designs)
   - [Phobos and Deimos: implementation plan](#phobos-and-deimos)
7. [Editor integration](#7-editor-integration)
8. [Reuse map](#8-reuse-map)
9. [From prototype to game](#9-from-prototype-to-game)
10. [Milestones](#10-milestones)
11. [Risks](#11-risks)
12. [How we work together](#12-how-we-work-together)
13. [Decisions](#13-decisions)

---

## 1. Summary

**The project is worth resurrecting, and the engine fork can go.** Both reasons for the fork have disappeared:

| Reason for the fork | Now |
|---|---|
| Bullet, ported by hand from Godot 3.5.2 | Jolt is built into Godot since 4.4 and is the default for new 3D projects since 4.6 |
| Custom C++ classes as an engine module | GDExtension: a DLL loaded by the official editor. The module only uses engine classes that GDExtension also exposes |

**Direction: a new clean project, with code ported into it piece by piece.** Upgrading the old tree in place is not recommended, because it mixes two generations of most systems (section 2.6) and its structure is what prevents the editor from showing anything (section 7.1).

The main design choices:

1. **A pure C++ simulation core** in double precision, with no Godot dependency and with unit tests. A thin GDExtension binds it to Godot.
2. **Official single-precision Godot**, never a custom build. Large coordinates live only in the core; Godot sees positions relative to a nearby origin.
3. **One rigid body per vessel**, with centre of mass and inertia calculated from its current parts and fuel. No joints between parts (section 6.3).
4. **The same view code in the game and in the editor**, so the editor shows what the game will show.
5. **Vessels move on a perfect Kepler orbit plus RK4 for everything else** (section 6.2). This was the original intention, and it tests very well.
6. **All sizes, from a 200 km planet to the real Solar System.** The home planet is small because that plays well, not because the engine needs it (section 5.4).
7. **Fun before accuracy.** Realism stays where it creates interesting decisions and goes where it only annoys (section 9.4).
8. **Flight first, with ready-made rockets, then the hangar.** Earlier testers never got to fly, because building stopped them (section 9.1).

---

## 2. What exists today

### 2.1 Size

| Part | Lines | Note |
|---|---:|---|
| C++ module, compiled | 26,709 | `godot/modules/ignition` |
| C++ module, not compiled | 7,012 | `sphere/_zzz`, `vault13`, `src/unused` |
| Game GDScript, `physics/` | about 19,500 | The actual game |
| Game GDScript, `tryouts/` | about 7,500 | Includes the current voxel planets, which are live code |
| Engine classes registered | 35 | 8 of them are never used by any script or scene |
| Scenes | 293 | 167 were never re-saved by Godot 4 (`format=2`) |

The game was already ported from Godot 3.5 to 4.2.1. Only 13 converter TODO markers remain, so the GDScript is in reasonable shape for Godot 4.8.

### 2.2 Reference frames

Code: `src/ref_frame_*.cpp`, `src/se3.cpp`, `physics/ref_frames/`.

Each `RefFrameNode` stores a double-precision state (`SE3`): position, orientation, velocity and angular velocity relative to its parent node. Typical tree:

```
RefFrameRoot
└─ Sun                      RefFrameMotionNode     (gravity source)
   └─ Translation           RefFrameMotionNode     (planet on a Kepler orbit)
      ├─ Rotation           RefFrameRotationNode   (planet spin)
      │  └─ RefFramePhysics RefFrameNonInertialNode (landed / in atmosphere)
      │     ├─ Character    RefFrameBodyNode
      │     └─ Construction RefFrameAssemblyNode
      └─ RefFramePhysics    (in orbit)
```

**One correction to the mental model.** The tree is not re-rooted at the player. `relative_()` finds the common ancestor of two nodes and composes the transforms along both paths. The camera is one end of that computation, so everything ends up camera-relative. This is better than re-rooting: nothing has to be restructured when the player changes frame.

Physics frames also behave as floating origins:

- **Jump:** when the average body position is more than 4 m from the frame origin, the frame moves there and the bodies are shifted back.
- **Split / merge:** bodies are clustered; a frame splits at 150 m and merges at 120 m.
- **Rotating ↔ orbiting:** a frame changes parent at the top of the atmosphere, with 100 m of hysteresis.
- **Change of planet:** a frame moves to the body with the strongest gravitational pull.

Verdict: **the concept is right and is the most valuable part of the project.** The weakness is that frames are scene-tree nodes. Each change of parent removes and re-adds a subtree, which destroys and re-creates its physics bodies and joints.

### 2.3 Orbital mechanics

Code: `celestial/celestial_motion.cpp`.

- Elliptic, parabolic and hyperbolic Kepler motion, with a damped Newton solver.
- RK4 fallback for near-radial trajectories.
- Orbit parameters for the UI, and orbit points for drawing.
- Fictitious forces for rotating and accelerating frames.

Verdict: **good scope, port it with tests.** It contains several real errors (section 3).

### 2.4 Rendering at several scales

Code: `physics/singletons/visual_layer/`, `src/scale_distance_ratio.cpp`.

There are three layers:

| Layer | Content | How |
|---|---|---|
| Space | Planets, atmosphere, orbits, stars | Separate `SubViewport`, shown on a plane behind the near scene |
| Near | Vessels, terrain near the player | Main viewport, camera far plane 8,192 |
| Overlay | Coupling nodes, gizmos | Transparent `SubViewport` on top |

**The scaling is no longer linear-log.** The linear-log class (`DistanceScaler`) is only used by older scenes. The current code uses `ScaleDistanceRatio`:

$$k(d) = \frac{D}{D + s\,d}, \qquad \text{drawn position} = k\,s\,\vec r, \qquad \text{drawn size} = k\,s\,R$$

Position and size shrink by the same factor, so the object looks exactly the same size on screen. That property is correct and worth keeping.

It has one flaw. The factor is computed once per object, from its centre, so **the depth order can be wrong** (tested by calculation). With \(D = 1000\) and \(s = 10^{-3}\):

| | Real distance | Drawn distance |
|---|---:|---:|
| Near face of a planet (centre at 1,000 km, radius 500 km) | 500 km | 250 |
| Moon in front of it | 490 km | 329 |

The moon is in front in reality and hidden behind the planet on screen. The original linear-log idea avoids this near the player. Section 6.4 returns to it.

### 2.5 Terrain

Code: `cubes/marching_cubes_dual*.cpp`, `tryouts/celestial_bodies_voxel_2/`.

- Dual marching cubes on an adaptive octree, which gives crack-free transitions between detail levels.
- One whole-planet mesh for the space layer, rebuilt around a focal point.
- 27 near cells (3×3×3) around each body, each with mesh, collision, foliage and saved objects.
- Triplanar shader with up to four height-based layers and a slope material. It uses a `common_point` offset to hide floating-point errors in the texture coordinates.
- An older cube-sphere quadtree height-field terrain is still in `sphere/` (3,662 lines).

Two performance problems (read):

- The density function is GDScript and is called once per sample. **Tested on 4.8: 1.8 µs per sample**, against 0.065 µs for one native noise call. The function makes four noise calls, so most of the time is interpreter overhead.
- Near cells are requested with `synchronous = true`, so new terrain is built on the main thread.

The live test planet has a **radius of 500 m**, 9 m/s² gravity and a 30 m atmosphere. It is a test object, not a game world.

### 2.6 Gameplay code

More exists than "early prototype" suggests. Screenshots in `../ignition.git/docs/images` show launch, orbit, map view, navball and several planets, partly from the Godot 3 version.

| System | State |
|---|---|
| Parts: 2 engines, 4 tanks, capsule, decoupler, reaction wheels | Working; stacking and surface attachment |
| Fuel search through connected parts, balancing between tanks | Working |
| Thrust dependent on air pressure, exhaust with shock diamonds, sounds | Working |
| Air drag per mesh face with occlusion between parts | Working; the per-face loop is GDScript |
| Shock-wave visual effect | Exists; the calls are commented out |
| Astronaut: walk, enter capsule | Working |
| Navball, orbit read-outs, map mode, time warp, control groups | Working |
| Construction mode with grab gizmo | Working; testers disliked it |
| Static blocks: houses, roads, trees, gas station | Models exist |
| Save / load, per-cell object storage | Partial |
| In-game wiki | Working |
| Technology tree | Data class and an availability check; no technology defined |
| Start menu, pause menu with save, load and quit | Working; no settings, quick save is empty, no way back to the start menu |

There are two or more generations side by side: `construction` and `construction_new`, three copies of the 625-line `manip_grab.gd`, `celestial_surface` and two voxel planet versions, and orbital motion in both GDScript and C++.

Each part exists **three times**: a frame node, a frozen `RigidBody3D` in the near scene, and a simulated `RigidBody3D` in a hidden viewport. Each hidden viewport is also set to render every frame.

### 2.7 Why the known problems look the way they do

| Problem | Cause found in the code |
|---|---|
| **Sky looks unnatural** | The sky colour is a blend of two fixed colours, chosen only by the angle to the sun. Height of the sun, air density and the ground are not considered. There is also an error at `shader_atmosphere.gdshader:57`: from inside the atmosphere, the path length uses the distance to the planet's *centre*. On the test planet, looking straight up gives 530 m of air instead of 28 m, so the whole sky is saturated |
| **Orbits look bad** | `orbit_visualizer.gd:37` draws `PRIMITIVE_LINES`, which needs pairs of points, but passes a continuous list. **Every second segment is missing.** Lines are 1 pixel wide. With 128 points, the line of an Earth-sized orbit misses the planet by up to 46,000 km |
| **No manoeuvre nodes, no planning** | Only the current orbit is known: apsides, period, times. There is no propagation into the future, no closest approach, no target |
| **Orbital mechanics not as intended** | Closer than remembered: frames do move on Kepler orbits, and bodies inside do get the difference in acceleration from all masses. But that difference was integrated by Bullet at normal speed even during time warp, and the RK4 code meant to replace it contains defect 1 and is switched off by default |
| **Ground looks like 1980s pixel graphics** | One texture tile covers 50 m. The grass, sand and snow images are about 370 pixels wide, so **one pixel is 13 cm on the ground**. Normal maps and the slope material exist but are commented out or unused. The colour textures lack the `source_color` hint, so their brightness is wrong |
| **Landscape is dull** | Four noise functions and 10 m of total height, the same recipe everywhere |
| **Rocks and plants in cells** | Half implemented, see section 6.8. Plants are generated again from a seed, without collision. Movable objects are saved per cell, but **a file is written each time a cell unloads, changed or not** (`collision_surface_one.gd`, `_delete_data`), and it goes to `res://` |
| **Parts are laborious to make** | A fuel tank needs a part scene, a visual scene, a raw visual scene, an air-drag scene, a script and a catalogue file, plus a second, hand-made mesh for air drag and six vapour ribbons with their own skeletons |
| **Controls cannot be changed** | Actions are named after keys (`ui_w`, `ui_space`), not after their meaning. The space bar starts engines *and* fires decouplers |
| **SDF objects** | `VolumeSourceTree` already does almost what was wanted: objects with a bounding radius in an octree, with add, carve and material-only modes. **No script ever used it.** Three things need changing: objects stop abruptly at their boundary, empty space returns the distance to the planet's centre, and the query result is shared, so only one thread can use it |

---

## 3. Defects found

These are not a to-do list for the old tree. They are **the first test cases for the ported code**, so the errors do not come along.

| # | Defect | Where | Effect | Evidence |
|---|---|---|---|---|
| 1 | RK4 sums `k1.x[0]` for every component; it must be `k1.x[i]` | `celestial_motion.cpp:599`, `numerical_motion.cpp:58` | Numerical trajectories are wrong. A circular 200 km orbit reaches 4,428 km after 60 s; the corrected code stays at 200 km | Tested |
| 2 | Orbit clock is truncated to whole milliseconds each step | `celestial_consts.cpp:17` | At the project's 120 Hz, 8.33 ms becomes 8 ms: **planets and orbits run 4 % slow** compared with physics. At 144 Hz it would be 14 % | Tested |
| 3 | Wrong sign in the velocity part of `SE3::inverse()` | `se3.cpp:120` | Part velocities in a rotating vessel are wrong; drag uses them | Tested |
| 4 | Parabolic start time uses 0.6; Barker's equation needs 0.5 | `celestial_motion.cpp:492` | Position jumps at launch, for example from 60.0° to 67.6° true anomaly | Tested |
| 5 | Spin axis is not rotated into the physics frame (`q · q⁻¹` is always identity) | `ref_frame_non_inertial_node.cpp:355` | Centrifugal and Coriolis forces point the wrong way if the frame is not aligned with the planet axis. Hidden today because frames stay aligned | Tested |
| 6 | `DistanceScaler::unscale()` is only the inverse of `scale()` when `log_scale = 1` | `distance_scaler.cpp:66` | Legacy code only | Tested |
| 7 | Fuel is set to 0, then overwritten with the negative value | `thruster.gd:224, 233, 253` | Negative fuel. Visible in the old screenshots as "fuel left: -0.002295" | Read |
| 8 | Merging two orbital frames calls `change_parent()` with one argument; it needs two. The same mistake when an astronaut leaves a capsule in another frame | `ref_frame_physics.gd:518`, `habitat.gd:129` | Script error when two vessels meet in orbit, so rendezvous cannot work | Read |
| 9 | Pitch and roll of an attachment both use `yaw` | `coupling_attachment.gd:95-96` | Wrong part orientation after rotating it | Read |
| 10 | Saves are written to `res://` | `constants.gd:60`, `data_storage.gd:3` | Saving fails in an exported game. Must be `user://` | Read |
| 11 | "Strongest gravity" is used as the sphere of influence, and its protection for moons is inactive because it looks for a property that no longer exists | `celestial_body.gd:116, 175` | A vessel near a moon may be handed to the wrong body | Read |
| 12 | Notification of a jump recurses twice per level | `ref_frame_body_node.cpp:108-120` | Calls grow as 2^depth for nested parts | Read |
| 13 | A velocity change above 5 m/s between two frames deletes the whole vessel | `part.gd:120` | Depends on frame rate; explains "vanishing" rockets | Read |
| 14 | `rotation.gd:58` reads `surface_source_solid`, which does not exist; `collision_surface.gd:141, 159` iterates keys as if they were cells and reads a missing property | as listed | Script errors if those paths run | Read |
| 15 | The check whether a part's technology is unlocked is calculated and then ignored | `game.gd`, `get_blocks` | Every part is always available; no effect yet, because no technology was ever defined | Read |

---

## 4. What changed in Godot

Installed here: **Godot 4.8.0 stable, official, single precision**.

| Topic | Fact | Consequence |
|---|---|---|
| Jolt | Built in since 4.4, default since 4.6, no longer experimental | Drop Bullet. Joint softness, damping and restitution properties are ignored by Jolt |
| GDExtension | Extensions built for an earlier 4.x should work in later 4.x versions | No rebuild for each Godot update |
| godot-cpp | Version 10+ is independent of Godot and targets a version through `api_version` | Pin one godot-cpp release |
| Editor access | `EditorPlugin`, `EditorNode3DGizmoPlugin` and `EditorInspectorPlugin` are in the extension API (checked in the 4.8 API dump) | Editor tools can be native or GDScript |
| Physics server | Spaces and bodies can be created directly from an extension (checked) | No hidden viewports needed for extra physics worlds |
| Double precision | Still requires compiling the editor and all export templates | **Not used**, see 5.2 |

### 4.1 Experiments on Godot 4.8 with Jolt

**Independent physics spaces: they work.** Bodies at the same coordinates in different spaces did not touch each other, overlapping bodies in the same space separated, and a deactivated space stayed frozen. So several simulated areas remain possible without viewports.

**Jointed rockets: also work, but bend.** A stack with 20 t tanks between a light engine and a light capsule was pushed for 5 s, with the thrust direction swinging ±3°:

| Parts | Largest gap | Largest bend, one body per part | One body per vessel |
|---:|---:|---:|---:|
| 10 | 0.3 mm | 0.1° | 0° |
| 30 | 2.8 mm | 1.6° | 0° |
| 60 | 6.2 mm | 2.5° | 0° |

Limits of this test: a straight stack only, no side boosters, no impacts, no time acceleration.

### 4.2 Existing projects

| Project | What it offers | Recommendation |
|---|---|---|
| [Regolith](https://github.com/PhialsBasement/regolith) (MPL 2.0, created November 2026) | True-scale planets from elevation data, atmosphere, patched conics, time warp | Closest to our goal, but made for a **patched, double-precision Godot**; on stock Godot its author says it runs slowly. Study it, do not depend on it |
| [Voxel Tools](https://github.com/Zylann/godot_voxel) (MIT) | Mature voxel terrain, now also as a GDExtension for official Godot 4.4.1+ | Fallback for terrain if our own does not meet its budget |
| [Solar system demo](https://github.com/Zylann/solar_system_demo) | Example game on Voxel Tools, with origin shifting | Reference for transitions between space and ground |

---

## 5. Target architecture

### 5.1 Layers

```mermaid
flowchart TB
    subgraph CPP["C++ (one DLL)"]
        core["ign_core<br/>frames, orbits, vessels, terrain meshing<br/>double precision, no Godot"]
        bind["ign_godot<br/>GDExtension nodes and resources"]
        core --> bind
    end
    subgraph GD["Godot project"]
        view["SpaceView<br/>draws a simulation at all scales"]
        game["Game<br/>GDScript: UI, building, missions"]
        plugin["Editor plugin<br/>preview, gizmos, inspectors"]
    end
    bind --> view
    view --> game
    view --> plugin
    tests["Unit tests, no Godot needed"] --> core
```

Rules:

- `ign_core` never includes a Godot header. It builds and is tested in seconds.
- `SpaceView` only reads the simulation. The game and the editor use the same class.
- GDScript holds game rules and UI. It never runs once per voxel, per mesh face or per orbit point.

### 5.2 Why single precision is enough

Coordinates are large only in the core, which uses `double`. Godot receives positions relative to the current physics origin or to the camera.

| Distance from origin | Smallest step of a 32-bit float |
|---:|---:|
| 1 km | 0.06 mm |
| 200 km | 16 mm |
| 10,000 km | 1 m |
| 150 million km | 16 km |

As long as the active origin stays within about 2 km of the player, precision is far below what can be seen or felt. **GDScript must therefore never receive a large position as a `Vector3`.** The API returns relative positions, or altitude, latitude and longitude as `float` (which is 64-bit in GDScript).

### 5.3 Repository

```
D:\projects\ignition\ignition\
├─ design.md
├─ pyproject.toml, uv.lock   build tools (SCons), installed by uv into .venv
├─ docs\          manual, building, pictures
├─ SConstruct, README.md
├─ core\           pure C++ library and tests
├─ extension\      GDExtension bindings
├─ thirdparty\     godot-cpp (submodule), doctest
├─ game\           Godot project (open this in the editor)
│  ├─ addons\ignition\   DLL, .gdextension, editor plugin
│  ├─ base\              controls, settings, events, progress, saves
│  ├─ bodies\            planet definitions, with their air
│  ├─ parts\             one folder per part
│  ├─ vessels\           ready-made rockets
│  ├─ ui\  world\  missions\
│  └─ tests\
└─ tools\          build and test scripts, generators for residents, icon, loading picture and film
```

This should be a **new Git repository**. The old one is 528 MiB of history, mostly engine source and old binaries. It stays as a read-only archive.

Build tools are contained in the project: `uv sync` creates `.venv` with SCons 4.11.1, and `uv run scons` starts a build. The C++ compiler is the exception; it comes from Visual Studio 2026.

### 5.4 All scales, up to the real Solar System

The planet radius is a value in a resource. Nothing in the engine may assume a small one. Checked by calculation:

| Limit | Value | Enough? |
|---|---|---|
| Position step of a `double` at Neptune's distance (4.5 billion km) | 1 mm | Yes, and frames relative to the parent body are finer still |
| Clock step after 100 years | 0.5 µs | Yes, 1.4 cm at 30 km/s |
| Levels of terrain detail from the whole body to 64 m chunks | 200 km radius: 13. Earth: 18. Jupiter: 21 | Yes: Earth needs about 40 % more levels, not 1,000 times more data |
| Drawing distance | No limit, see 6.4 | Yes, tested with both systems |

**Every milestone is tested on two systems:** the small game system and a real-size Sun, Earth, Moon and Mars. That keeps the promise honest.

---

## 6. Subsystem designs

### 6.1 Frames

- Frames are plain data in `ign_core`: an array of frames with a parent index and an `SE3` state. Changing parent becomes a change of index; no scene node moves.
- Frame types: `inertial` (centred on a body), `rotating` (fixed to a body's surface) and `local` (floating origin of the physics area).
- `relative(a, b)` keeps the common-ancestor algorithm. Results are cached once per tick.
- The local origin moves when the player is **1 to 2 km** away, not 4 m. This avoids disturbing Jolt's contacts and terrain cells all the time.
- The Laplace sphere of influence, \(r_{SOI} = a\,(m/M)^{2/5}\), decides which body is the *reference* for the Kepler orbit, the display and the camera. It no longer changes the physics: all bodies pull at all times, so there is no jump at the border.

### 6.2 Orbits: a Kepler frame plus RK4

This is the model that was originally intended. In the literature it is called **Encke's method**.

- The vessel's frame moves on an exact Kepler orbit \(\vec\rho(t)\) around the reference body.
- Only the small deviation \(\vec\delta\) from it is integrated, with RK4:

$$\ddot{\vec\delta} = \mu\left(\frac{\vec\rho}{\rho^3} - \frac{\vec r}{r^3}\right) + \sum_k \mu_k\left(\frac{\vec s_k-\vec r}{|\vec s_k-\vec r|^3} - \frac{\vec s_k}{s_k^3}\right) + \vec a_{thrust} + \vec a_{drag}, \qquad \vec r = \vec\rho+\vec\delta$$

where \(\vec s_k\) is the position of every other body. After each step the frame moves to the new true orbit and the deviation returns to zero.

**Tested** on an Earth-size case with the pull of Moon and Sun, 2 days, against a high-precision reference:

| Step | Low orbit: plain RK4 | Low orbit: Kepler + RK4 | 400 × 60,000 km: plain RK4 | 400 × 60,000 km: Kepler + RK4 |
|---:|---:|---:|---:|---:|
| 10 s | 1.5 m | < 1 mm | 0.7 m | 1 mm |
| 60 s | 8.5 km | < 1 mm | 1.2 km | 1 mm |
| 300 s | useless | 3 cm | useless | 25 cm |
| 900 s | useless | 22 m | useless | 29 cm |

A pure Kepler orbit, as in KSP, differs from the true path by 44 m and 9 km in these two cases.

What this gives the game:

- **High time warp at high accuracy**, because steps can be long.
- **One continuous force model.** No sudden change when passing from planet to moon.
- **Real effects KSP does not have:** orbits that drift, Lagrange points, low-energy transfers.
- **Engines that keep running during time warp**, because thrust is just another term.

Rules around it:

- Planets and moons stay on fixed Kepler orbits. They are exact at any time in the past or future, which planning needs.
- An orbit describes the common centre of a planet *and its moons*; the planet itself circles around it, as in reality. Only then do positions and accelerations agree, and a vessel can use any body as reference without the smallest jump. (Added while building M0.)
- The subtraction in the first bracket loses precision when written directly. The code uses Battin's form.
- Step length is a fraction of the shortest time scale: orbit period, or distance divided by speed. Without the second rule, a fast vessel jumped over the whole Moon in one step.
- Between two steps the path is checked for contact with the ground, and the moment is found to a microsecond.
- A vessel near the player with contacts or drag is simulated by Jolt in the same Kepler frame. All other vessels in flight use RK4 alone.
- One simulation clock in `double` seconds, given to every orbit as absolute time. It keeps the rounding error of each addition; otherwise the Moon would be 14 m off after a month at 144 steps per second. Defect 2 cannot return.

#### Parked vessels

| Where | What happens |
|---|---|
| On the ground, at rest | **Physics off.** The vessel is stored in its ground cell (section 6.8) and fixed to the rotating planet. It costs nothing |
| In orbit | **Kepler + RK4, always**, the same as when flying |

Does a parked station wander off? Tested with the pull of Moon and Sun on circular orbits around an Earth-size planet, 20 steps per orbit:

| Start altitude | Time | Altitude range during that time |
|---:|---:|---|
| 400 km | 30 days | 400.0 to 400.0 km |
| 2,000 km | 60 days | 2,000.0 to 2,000.0 km |
| 35,786 km | 1 year | 35,780 to 35,790 km |
| 150,000 km | 1 year | 147,900 to 151,200 km |

**So no "stable orbits" option is needed.** Only orbits far out, close to a moon's influence, change visibly, and there it is interesting. The small Solar System passes the same test (M0): 60 km stays within 25 m for 60 days, 3,000 km within 30 km for a year.

Cost, measured in M0: 100 vessels in low orbit at 100,000× time warp need 9.7 ms per frame on one processor core. That works, but is too much for one frame; the positions of the bodies can be shared between vessels, and vessels can be spread over several cores.

When a ground vessel is loaded again, it stays fixed until the ground collision is ready at full detail and something touches or starts it. This avoids the well-known jump of landed vessels after loading.

### 6.3 Physics and vessels

**Decided: one rigid body per vessel, no joints between its parts.** Parts are child nodes with meshes and collision shapes. Solvers that hold bodies together with constraints can become unstable; one body cannot. (The straight stacks in section 4.1 held, but they were an easy case.)

The core calculates mass, centre of mass and the **full inertia tensor** from parts and fuel, whenever something changes:

$$M=\sum m_i, \qquad \vec c=\frac{1}{M}\sum m_i\vec r_i, \qquad I=\sum\Big(I_i + m_i\big(|\vec d_i|^2\,\mathbb 1-\vec d_i\vec d_i^{\,T}\big)\Big), \quad \vec d_i=\vec r_i-\vec c$$

Tests in Godot 4.8 with an asymmetric vessel (stack plus one heavy side tank) showed three traps, all solvable:

| Trap | Test result | Solution |
|---|---|---|
| Godot accepts only three inertia values, not a full tensor | – | The body's axes are turned to the principal axes of inertia; parts are placed relative to them |
| Jolt, as Godot sets it up, ignores the gyroscopic effect: a tumbling vessel keeps a constant spin axis | After 20 s the orientation is completely wrong (more than 140° off) | **The core keeps the angular momentum** and gives Jolt the spin that follows from it. Error after 20 s: below 0.1° |
| Moving the centre of mass changes the speed of the whole vessel | The speed of the nose jumps from 5 to 3 m/s | Correct the velocity by \(\vec\omega\times\Delta\vec c\). Speed stays at 5.00 m/s |

Updating these values on every physics tick costs 8 µs for 10 shapes and 38 µs for 200 shapes, so fuel can drain smoothly.

What follows from one body:

- **Decoupling and breaking:** the body is split into two. Each half gets \(\vec v_i=\vec v+\vec\omega\times(\vec c_i-\vec c)\), so momentum is preserved.
- **Docking:** two bodies become one, with the reverse calculation.
- **Structural failure:** the core calculates the load in each connection from masses and accelerations. Above its limit, the connection breaks. Bending can be shown as a visual effect without influence on the physics.
- **Moving parts** such as landing legs and solar panels move their shapes inside the body. Wheels use rays with a calculated spring.
- **Collisions** remain Jolt's task. Changes of spin caused by contacts are read back into the core.

**As built (M2).** `ign::Vessel` in the core knows parts, fuel, engines, steering and stages; `IgnVessel` brings it into Godot; the scene is a `RigidBody3D` with `vessels/vessel.gd`. A vessel is always in one of these states:

| State | Who moves it | When |
|---|---|---|
| Resting | Nobody | Stands on the ground. Wakes up when the engines start |
| Touching | Jolt; the core supplies force and torque and burns the fuel | Below 90 m going up, below 60 m coming down |
| Flying | The core, in double precision: gravity of all bodies, thrust, air, tumbling | Everywhere else |
| Destroyed | Nobody | After a hit faster than 11 m/s. Into the sea: 15 m/s down or 50 m/s along it (`water_speed_down`, `water_speed_along` of the vessel) |

- The two ways to move use the same forces, so nothing jumps when they change (tested). The world follows the vessel, so it always stays close to the origin.
- **Time:** up to 4 times faster with thrust or air, up to 10,000 times without. It slows down by itself before air begins and before the guide wants to do something.
- **Steering** by swinging nozzles, fins and reaction wheels together. The controller knows how strong each of them is at this moment, and holds an attitude or a direction.
- Separated stages fly on as vessels of their own. Until they are apart for the first time they only slide along the axis of the separation, because an engine sits inside its interstage. After that they collide like everything else.
- **The sea** is no body for Jolt. The vessel compares its lowest point with the surface, and at the first touch its speed decides (`Vessel._touches_water`): it breaks, or it floats with a splash (`vessels/splash.gd`). Before, the water only slowed it down, and a dive ended 140 m deep without a scratch. Floating: a force upwards and friction (`IgnVessel::get_push`), a torque that turns capsules nose up and long stages on their side, and ATT does not hold against it. Engines go on, because they carry their oxygen; every 10 m of water count as one more atmosphere at the nozzle, so the thrust of the Sparrow falls from 112 kN to nothing at about 90 m. The camera goes below the surface when the vessel is more than 8 m deep, and the shader of the sea has a second half for the view from there: blue haze, and the bright window of 48.6 degrees above.
- **Contacts in flight** (`vessels/contacts.gd`): in the air and in space every vessel is moved by its core, not by Jolt. When two come close, Godot is asked only where their shapes meet, and both cores get the impulse that follows, with friction and a little bounce. Momentum is kept (tested). Above 11 m/s both break. Not while the time runs faster than 4 times.
- **Jolt moves vessels only while the world stands still on the ground.** As soon as it goes along with a flying vessel, everything near the ground is handed over to its core. Before, dropped stages jumped past the ship at that moment.
- Tests: the change of speed agrees with the rocket equation within 0.2 %, separating keeps the momentum, and the supplied rocket flies to orbit and back, in the core alone and in the real scene.

#### Simulation bubbles

The old idea is right: vessels far apart need their own local origin, and vessels close together need a common one. Merging and splitting stays. What changes is **how much depends on it**.

A bubble is only needed where things can *touch*. A vessel alone in space has nothing to collide with, so it needs no physics engine at all: the core calculates its path, spin, thrust and drag.

| Level | When | Calculated by |
|---|---|---|
| **Free** | Nothing within reach | Core only: Kepler + RK4 and spin |
| **Player's bubble** | Always exactly one | Core for forces, Jolt for contacts, in the normal scene |
| **Extra bubble** | Something far from the player touches the ground or another vessel, for example a booster that lands by itself | The same, in a separate Jolt space |

**When bubbles merge and split:**

- **Merge** when two vessels are closer than \(R=\max(1\ \text{km},\ 5\ \text{s}\cdot v_{closing})\). Fast approaches merge early, slow ones late.
- **Split** when they are farther apart than \(1.5\,R\) and do not touch. The gap between the two limits prevents constant switching.
- Groups are chains: if A is near B and B is near C, all three share a bubble.
- The origin of a bubble moves on the Kepler orbit of its main vessel. Close to the ground, the bubble stands still relative to the ground.

**Merging is only a change of coordinates** in double precision, plus moving one body to another Jolt space. No scene nodes are moved and no bodies are created again, which was the fragile part of the old version.

| Test | Result |
|---|---|
| A vessel flies 950 m in Jolt, without any handover | 3.4 cm position error |
| The same with 114, 1,140 and 11,400 handovers between two moving bubbles | 3.2, 3.5 and 4.4 cm; speed and spin unchanged |
| Collision directly after merging | Works, momentum preserved |
| Two vessels 15 km apart in low orbit, each in its own frame or both in a common one | Difference after 10 minutes: 0.008 mm |

Special cases:

- **Very fast encounters.** At 3 km/s a vessel moves 25 m per physics tick, and Jolt could miss the hit. The core calculates the closest approach between two ticks, and a hit at such speed simply destroys both.
- **Time warp.** It slows down automatically before two vessels meet, and before reaching the ground or the atmosphere.

#### Joining and separating

Docking, undocking, decoupling, breaking, boarding and leaving a vessel are **one pair of operations: join and separate**. They are placed in a queue and executed between two physics ticks, never during one.

$$\text{join:}\quad \vec v=\frac{\sum m_i\vec v_i}{\sum m_i}, \quad \vec\omega=I^{-1}\sum\big(I_i\vec\omega_i+m_i\,\vec d_i\times(\vec v_i-\vec v)\big) \qquad\quad \text{separate:}\quad \vec v_i=\vec v+\vec\omega\times\vec d_i,\quad \vec\omega_i=\vec\omega$$

Tested by calculation with a 30 t ship and a 120 t station, both turning: momentum and spin are preserved exactly in both directions.

**Docking** has four steps, so it feels good and does not need perfect piloting:

1. *Approach:* the display shows distance, speed and angle relative to the port.
2. *Capture:* within about 1 m, a gentle magnetic pull aligns the two ports. It is a calculated force, not a physics joint.
3. *Join:* below about 5 cm, 2° and 0.3 m/s the two bodies become one.
4. Each vessel remembers its name, its control groups and its command seat, so undocking gives both back unchanged.

**Separating** needs care, because the new bodies touch each other:

- Tested with a spinning stack cut in two: if the shapes only touch, both halves move exactly as calculated. If they overlap by 5 cm, Jolt pushes them apart. So the two do not collide with each other until they are clear.
- A decoupler adds a small push, equal and opposite on both sides.
- Control stays with the half in which the player sits. The other half becomes its own vessel, or debris if it has no place for people.
- Both halves start in the same bubble and split later by the normal rule.
- Debris in the atmosphere is removed when it leaves the bubble. In orbit it is kept, up to an adjustable number.

**Leaving a vessel** is a *separate* with an astronaut of about 100 kg: he appears at the hatch with the speed of the hatch, not of the vessel's centre. If the hatch is blocked, the next one is tried, otherwise the game says why. Boarding is a *join*.

### 6.4 Rendering at all scales

**Implemented: one scene in real metres, from the pebble at your feet to the farthest planet.** The first plan had two layers of different scale, like the old game, only better. It turned out not to be needed:

- **Depth.** Planets, moons and orbits write their own depth (`no_far_limit.gdshaderinc`). Up to half the far limit of the camera it equals Godot's own depth, so Godot materials (rocks, vessels, people) and ours can be mixed freely. Beyond that it falls with 1 / distance. Because Godot stores depth as a floating-point number with the far end at zero, the relative error stays near one ten-millionth at *every* distance.
- **Position.** The origin of the scene is the place where the player is. The core calculates in `double` and hands over directions and heights, not large coordinates.
- **Surface.** Terrain (section 6.6), and an exact sphere calculated for each pixel for the sea and for bodies without terrain. A body smaller than a pixel stays visible as a dot.

| Two layers (old plan) | One scene (implemented) |
|---|---|
| Objects change layer, which can be visible | No change, nothing to see |
| The air must fit across both | One calculation |
| Moon and planet can appear in the wrong order | Real distances, always right |
| Every effect must work in both scales | Everything is written once |

Tested with both systems: beach, 30 m, 300 m, 3 km, 20 km, orbit, 100,000 km, the ground of the Moon, and the Earth and Moon of the real Solar System. An automatic test flies from the ground of Earth to the ground of the Moon and checks that no step makes a jump.

![Places in the small Solar System](docs/images/first_planet.png)

### 6.5 Sky and atmosphere

![Old formula and scattering](docs/images/sky_prototype.png)

The top row is the old formula, the others are the CPU prototype.

**Implemented: the method of Hillaire (2020)**, which many current games use. Air is described by a few physical numbers per planet (`IgnAirDef`); blue sky, white horizon, red sunset, the thin blue line from orbit and haze over distant land all follow from the same calculation.

- **Tables in the core** (`core/air`): how much sunlight arrives at each height, light scattered more than once, light of the whole sky on the ground. About 0.15 s per planet, once. They are covered by tests without a graphics card.
- **One pass per pixel** (`IgnAirEffect`, a compute shader) adds the air to the finished picture. It costs about 1.5 ms at full HD on a GeForce RTX 4070, measured on the ground, and less from orbit.
- **The same air lights the scene:** colour and strength of the sun and the light from the sky change with height and time of day, also for Godot's own materials.
- **Exposure follows the light** like an eye, so dusk is dim but not black.
- Stars: the *Deep Star Maps 2020* of NASA, a real sky.

**Small planets need tuned air.** At sunset, light crosses about 35 times more air than at noon on Earth. On a 200 km planet with Earth's air it is only 6 times, with thinner air layers about 11 times, so sunsets become pale. `IgnAirDef.sunset` strengthens the colours while the sun is low. The home planet also has a little more than half of Earth's amount of air, because colours of the ground were washed out from orbit. Real-size planets need no correction.

Stars and distant planets disappear behind a bright sky, the sun does not.

Earth has moving cloud layers with local mist and optional cloud shadows (W1–W3 below). Still missing: shadows of mountains over long distances and moonlight.

**Flames and smoke** have no depth. The air effect would treat them as if they were as far away as the sky behind them, and hide them. A second small effect, `IgnAirBefore`, therefore keeps the picture from before they are drawn, and they are added again after the air. Both belong into the compositor of a scene.

#### W. Weather and clouds on Earth (W1–W7.4 implemented; visual review open; lower-end GPU check pending)

**First aim:** give the clear sky some life. From the launch pad, see patches of blue between moving white clouds. After launch, look back down at the same cloud banks over the coast. From the Moon, see the larger formations on the sunlit side of Earth. Keep the navigation map clear.

**Decided: clouds do not follow the landscape.** Give each layer a height above sea level. A low bank can meet a hillside, cover a village or leave a summit in sunshine above it. Do not query terrain elevations, raise the layer or cut holes around mountains. When drawing, stop at the depth of the first solid surface: cloud in front of a ridge is visible, cloud behind it is not. This does not require detailed fog or a volumetric renderer in W1.

**W1 as built.** `IgnAirDef` holds the height above sea level, characteristic size, eastward speed at the equator and seed. Zero height means no clouds. The small Earth (`home`) uses 1.6 km, 5 km, 9 m/s and seed 17; real-size Earth (`earth`) uses 2.1 km, 14 km, 13 m/s and seed 31. The Moon and Mars are unchanged. W2 below adds optional banks and thin streaks to both Earths.

![Clouds off and on at the pad, at sunset and from orbit](docs/images/clouds_w1.jpg)

**W1 checks.** In Godot 4.8, compared the launch pad, coast, ridges, sunset and orbit with clouds off and on. Flew the camera from the pad to 60 km and inspected the same banks on both sides of the 35 km atmosphere boundary. Advancing the clock 90 seconds moved the clouds; setting it back reproduced the same sky pixels. Also checked orbit over real-size Earth.

**Initial GPU measurements.** RTX 4070, Forward+, 1920 × 1080 at full scale. Compared whole-viewport GPU time with Simple and Off, using four blocks per setting of 48 frames each after warm-up. Differences between the medians of the block medians: about 0.2 ms looking up, 0.4 ms towards the horizon at the launch site, 0.3 ms in orbit. These are estimates, not isolated shader timings. Frame times varied, especially looking up. Weaker cards still need testing.

**W1.5 — Cloud immersion (implemented).** Keep the W1 view from the ground and from orbit. Close to the sheet, reduce *optical visibility*, not the camera's far distance. A pilot in a clear gap can still see the ground. In dense cloud, nearby objects stay visible while the horizon disappears. At the upper edge, looking up reveals blue sky before looking sideways does.

- `IgnAirDef.cloud_thickness_km` sets the full virtual thickness. Both Earths use 500 m, centred on their existing layer: 1,350–1,850 m on the small Earth, 1,850–2,350 m on real-size Earth. Zero restores the W1 sheet. The camera, not the vessel origin, determines whether the mist is active.
- The compositor projects the eye and nearby points onto the same drifting pattern. Each 8 by 8 group of pixels shares 13 coverage samples: the eye and the four corner directions at three distances. Each pixel still uses its own view direction and surface depth. The local estimate stops at the layer boundary, first surface or 650 m, whichever comes first. It assumes the layer is locally flat and fades at its edges. It does not trace individual wisps.
- Density falls towards the top and bottom. Light from the scene is attenuated exponentially beyond the first 6 m, with a maximum extinction of 22 per km. The mist takes its colour from sunlight and scattered light at cloud height. It replaces the nearby sheet gradually; distant clouds remain visible. No new terrain queries, depth writes, simulation state or changes to camera clipping.

![Crossing the layer, with distance markers in a bank and a gap](docs/images/clouds_w15.jpg)

**W1.5 checks.** `tools/check_clouds.gd` runs on a real GPU. It draws dark unlit markers at 5, 40, 100, 200 and 500 m at fixed locations and times on both Earths. The nearest stayed clear in the bank, the last two nearly disappeared, and all five were clear in a gap, with clouds off and above the layer. Returning to the same height reproduced the readings. The markers are test objects only.

**W1.5 cost.** Compared Simple with and without local mist in the same shader (500 m versus zero thickness), not against Off. With the RTX 4070 at 1080p, warmed runs indicated roughly 0.3–0.5 ms of extra viewport GPU time inside the altitude band, including clear gaps. Above it the sampling branch is skipped. Four 36-frame blocks per thickness, comparing the medians of block medians. Timings varied with load. These are incremental estimates; the original 0.5 ms budget for *all* of Simple is not guaranteed near clouds.

**W2 — Layers and light (implemented).** Select *Medium* on the Clouds line, not the overall graphics preset. It keeps the low layer in the same place as Simple and adds two independently moving layers. Heights are above sea level; speeds describe drift at the equator of each layer's rotation axis, not physical winds.

| Layer | Small Earth | Real-size Earth | Appearance |
|---|---|---|---|
| Low | 1.6 km, 9 m/s | 2.1 km, 13 m/s | The existing broken clouds and 500 m mist band |
| Middle | 3.4 km, 15 m/s | 4.6 km, 21 m/s | Broader banks, a 720 m mist band and darker undersides |
| High | 7.5 km, 28 m/s | 10.5 km, 39 m/s | Fine translucent cirrus and a light 240 m veil |

- The upper layers rotate about different tilted axes. Coverage builds and disperses slowly with the planet seed and simulation clock. The base layer does not move when quality changes. `IgnAirDef` exposes the extra heights and speeds. A zero height omits that layer; heights must increase and remain inside the atmosphere.
- From orbit the line of sight can cross both sides of several shells at the limb. Draw the far crossings from highest to lowest, then the near crossings from lowest to highest, stopping at scene depth. Only the mist band around the camera needs the W1.5 local grid. No separate full-screen pass per layer.
- Sample sunlight at each crossing. The bases darken and sun-facing edges warm up at dusk. Thin cirrus admits more light. When the independent shadow switch is on, the low and middle layers each attenuate direct light. Cirrus casts no ground shadow.

**W2 checks.** At fixed world times, compared the launch site, the coast, a flight between layers and inside a middle bank, dusk, orbit and real-size Earth. A separate coastal trial lowered the low sheet to 460 m and viewed it from 850 m: peaks emerged above it. The normal height remains 1.6 km. The GPU check looks up at 2.2, 5 and 9 km: Medium adds cloud detail in the first two views, not above all three. Advancing and resetting the clock restored the same sky. The shadow switch was checked in both modes.

**W2 cost.** With cloud shadows off on the RTX 4070 at 1080p, the estimated extra viewport GPU time for Medium over Simple was 0.9 ms near the pad, 0.3 ms over the coast and 0.4 ms in orbit and looking up. These are the medians of four paired differences between 36-frame block medians. Frame times varied considerably. This does not establish the 1.5 ms target over Off or performance on weaker cards.

![Simple and Medium clouds at the same world times](docs/images/clouds_w2.jpg)

**Where the clouds are:**

- Use a seed and coordinates fixed to the rotating planet. Combine broad clear and cloudy regions with smaller groups and irregular edges. The low layer drifts as a whole. The upper layers also change coverage.
- Derive drift from the world clock, not the time since the game started. Pausing, loading, changing vessels, moving the origin and switching reference frames must not move the clouds unexpectedly. Time warp advances the weather without simulating every intervening second.
- Shared layers have the same formations at the same time in every quality level that displays them. Weather is visual only: no changes to flight, wind forces, power generation or mission rules. No individual clouds to save.

**How to draw them.** In `IgnWorldView`, pass the planet's orientation and the drift of each layer to `IgnAirEffect`. Intersect the line of sight with spherical layers, not a flat plane or a picture on the sky. Find the crossings explicitly: the existing air samples can miss a thin layer seen from orbit. Use the existing sunlight tables at cloud height and keep the haze between the eye and the cloud. Preserve the treatment of nearby flames and smoke by `IgnAirBefore`, and check the sea separately.

| Step | Visible result and check |
|---|---|
| **W1. First clouds (done)** | One moving layer, visible from below and above. Switch between Off and Simple. Follow a formation from the pad to orbit and check that a ridge hides only what is behind it. |
| **W1.5. Cloud immersion (done)** | Direction-dependent local fog in dense clouds, clear gaps and smooth entry and exit. |
| **W2. Layers and light (done)** | Add layers, changing coverage, shaded bases and warm edges at sunset. Try a low coastal bank with peaks above it. |
| **W3. Moving shadows (done)** | Sample the same coverage towards the sun from land and sea. Reduce direct light, not skylight. Check that nearby vessels, people and buildings agree with the ground. |
| **W4. Volumetric trial (done)** | High adds nearby self-shaded banks. Compared aircraft and rocket passes with W1.5 and W2; retain as opt-in. |
| **W5. Cost and defaults (done)** | Share half-resolution lighting, skip empty volume slices, stop at opacity and choose preset defaults from measurements. |
| W6. Local weather | Weather, local precipitation and distant showers are implemented on both Earths. Wet surfaces, shelter and thunderstorms are in place. |

**Picture → Clouds** (`graphics/clouds`, section 6.13). Off skips clouds and mist. Simple draws one layer with local mist. Medium adds banks, cirrus and richer lighting. High adds nearby volumetric clouds. Low selects Off, Medium selects Simple and High selects Medium. Volumetric High clouds are opt-in. The choice takes effect immediately and persists across restarts.

**W3 — Picture → Cloud shadows** (`graphics/cloud_shadows`). Implemented before W2 because a single moving layer is enough to test the lighting and its cost. Off by default, separate from both ordinary shadows and quality presets. Switching clouds off disables the effect but remembers the choice for when clouds return. Off skips the shadow samples, not the clouds or mist.

- From land and water, follow the direction to the sun to the drifting cloud sphere. Use the same seeded pattern as the visible clouds, filtering away fine wisps. Compute shade at terrain vertices and interpolate across the triangles; the exact sea and distant sphere use their surface intersections. Shade fades at low sun and near the layer; above it there is none.
- Attenuate direct light by up to 65%, including reflections of the sun on water. Leave skylight, lamps, eye adaptation, night detection and flight physics unchanged. For nearby Godot materials (people, vessels and buildings), a matching CPU sample at the scene origin adjusts the directional light. They share one value, so a distant object may not match its ground exactly. No new shadow map or GPU readback.

**W3 checks.** With clouds on in both views, the Forward+ regression toggled shadows off, on and off again. Of 4,800 sampled surface pixels, 1,896 darkened and recovered; none of the sampled sky pixels changed beyond tolerance. Headless tests cover the saved switch, a bank and a gap, time reversal, exposure and flight above the layer.

**W3 cost.** Extra GPU time for cloud shadows only (RTX 4070, Forward+, full-scale 1080p): about 0.2 ms at the launch site in repeat runs, 0.7 ms over the coast, 0.4 ms over open water and 0.6 ms in orbit. Fixed views, four 36-frame blocks per setting, comparing medians of block medians. The first launch-site run had large timing swings, so this is an estimate, not a guarantee on other hardware.

![Cloud shadows off and on, with the clouds themselves unchanged](docs/images/cloud_shadows_w3.jpg)

**W4 — Nearby volumes (trial implemented).** Choose *Picture → Clouds → High*. Keep it as a separate option, not a new preset default. The most useful difference is at the edges of a bank: from a gap the pilot can see a cloud ahead or beside the aircraft before the cockpit enters it. In a dense centre the cheaper local mist is already convincing.

- Inside 2.6 km of the camera, sample through the low and middle banks instead of drawing their sheets and W1.5 mist. Fade to Medium by 4.8 km. The camera can be above, below or inside either band. Keep cirrus and the view from space on Medium's path. Skip a deck's volume work entirely when the nearest altitude is out of range.
- Use the same rotating coverage field, with height falloff and three-dimensional noise to break up the edges. Two short samples towards the sun shade the cloud itself. **Cloud shadows** still controls only the moving shade on surfaces. No extra shadow map or weather simulation.
- In the existing air pass, each 8 × 8 tile shares 16 density and light samples along each of four corner rays. Near the horizon use common sample distances to reduce streaks. Composite front to back within each volume, stopping at opacity or each pixel's solid depth. The first 6 m stay clear. This is an approximation: small wisps can look soft or streak across a shallow view.

**W4 checks.** Compared scripted passes of a Peregrine through a bank at 1,560 m and a Sparrow ascending through the same layer with Simple (W1.5), Medium and High. Same craft, world time and camera at each comparison point, not a flight-physics test. Checked dense banks and gaps with depth markers on both Earths, restored the clock, and toggled surface shadows. At 60 km above the small Earth the sampled view matched Medium.

![Peregrine crossing and Sparrow ascent in Simple, Medium and High](docs/images/clouds_w4.jpg)

**W4 cost.** Estimated extra viewport GPU time in milliseconds at 1920 × 1080, 100% scale, RTX 4070, Forward+, cloud shadows off. Four paired differences of 36-frame block medians per view, alternating the measurement order. The table gives the median difference in each case.

| Small Earth view | High over Off | High over Medium |
|---|---:|---:|
| Coast, 30 m | 1.7 ms | 0.7 ms |
| Inside the low bank, 1,480 m | 2.5 ms | 1.3 ms |
| Looking down from 60 km | 2.1 ms | <0.1 ms |

The 16-sample pass was within the 4 ms trial budget in these views. A 32-sample variant with extra edge detail softened some streaks but added 2.7 ms over Medium in the bank. W4 kept 16; see W5 for the revised sample budget. Total frame times moved considerably between runs, sometimes even reversing the apparent cost of turning clouds on. These estimates are not a guarantee for other scenes or cards. W5 below adds a sky-filling stress view.

**W5 — Cost and defaults (implemented).** The High graphics preset and fresh settings now use Medium clouds. Simple keeps the lower-cost Medium preset useful, and Low still skips clouds. High clouds are a separate choice for close flying. Cloud shadows stay off by default and independent of the presets. A saved choice takes precedence; an older High configuration with Simple explicitly saved now reads as Custom.

- In the existing air pass, share the nearest cloud lighting at half resolution in each direction. A 16 × 16 tile includes its neighbours' boundary samples. Interpolate premultiplied colour and opacity, **not** scene depth. Cut each pixel at its own terrain, water or vessel depth. A ray that touches the far side of a layer still shades that separate hit at full resolution.
- W5 used 24 samples in depth instead of W4's 16, with four rays per tile at 1080p. At render heights of 720 pixels or less it used nine rays so interpolation still spanned only eight pixels. W7.2 later replaced that grid. A shared bit mask records the occupied slices. Skip empty stretches without counting them towards optical thickness, and stop integrating when less than 0.8% of the light gets through. This skips integration, not the initial density tests.
- Keeping the same shading grid through ascent avoids evaluating both paths during a resolution change. In a trial that blended two resolutions at 11 km, Medium alone cost 2.71 ms over Off. Nearby volumes still fade to the layered renderer by 4.8 km along the view ray.

**W5 measurements.** Extra viewport GPU milliseconds over Off on the RTX 4070, Forward+ at full-scale 1080p, surface cloud shadows off. The same scripted views on small Earth, four forward/reverse sweeps, median of paired 36-frame block medians. The bank here is at its centre, not W4's original 1,480 m camera. The transition view was added during W5.

| View | Simple | Medium | High | High before W5 |
|---|---:|---:|---:|---:|
| Coast, 30 m | 0.30 | 0.91 | 1.28 | 1.79 |
| Dense bank, 1,600 m | 0.16 | 0.71 | 1.87 | 2.70 |
| Clear gap, 1,600 m | 0.21 | 0.73 | 1.69 | 2.38 |
| Cloud edge, 2,000 m | 0.22 | 0.81 | 1.40 | 1.99 |
| Looking up, 400 m | 0.32 | 0.78 | 3.08 | 5.47 |
| Ascent, 11 km | 0.48 | 1.02 | 0.95 | — |
| Orbit, 60 km | 0.20 | 0.49 | 0.48 | 0.95 |

The sampled views met the three trial budgets on this card. These are whole-viewport estimates: small differences, including High vs Medium at altitude, can be timing noise. No weaker GPU was available. Repeat on lower-end hardware before considering volumes as a preset. Fixed views show fewer horizontal streaks at the cloud edge but slightly softer wisps from space. The visibility checks cover depth markers on both Earths, clock reset, the shadow switch and orbital fallback. See [the profiling instructions](docs/building.md#cloud-gpu-timings).

![High clouds before and after W5 at the cloud edge and in orbit](docs/images/clouds_w5.jpg)

**How to judge it.** Compare fixed views at the same world time with clouds off and on: the pad at noon, sunset and night, a coastal ridge, a flight through the layer, orbit and Earth from the Moon. Repeat on real-size Earth. Check for jumps during time warp and after reloading. At fixed render scale, measure the extra GPU time over Off at 1080p on the RTX 4070 and a weaker card, including a view filled with clouds. Trial budgets on the 4070: under 0.5 ms for Simple, 1.5 ms for Medium and 4 ms for High. These are targets, not measured costs; the 1.5 ms above is for air alone.

**W6 — Local weather on Earth.** Keep weather visual and audible, separate from flight, heating, power, navigation and mission rules. The weather at a location is independent of which layers a player chooses to render. There are no individual weather systems or drops to save. Do not change terrain or bend cloud layers around mountains.

| Step | Scope |
|---|---|
| **W6.1 Weather field (done)** | Sample the rotating low and middle banks above the observer. Combine coverage, moisture, altitude and a climate temperature proxy. |
| **W6.2 Rain (done)** | Nearby rain streaks, distance-dependent rain haze, sound and a separate precipitation choice. |
| **W6.3 Snow (done)** | Slower, drifting flakes and a smooth mixed phase near freezing. No persistent accumulation. |
| **W6.4 Distant showers (done)** | Localized curtains visible from outside a shower, including from aircraft. |
| **W6.5 Surfaces and shelter (done)** | Wet materials, splashes, water ripples and occlusion under roofs and overhangs. |
| **W6.6 Storms (done)** | Darker cloud banks, lightning and delayed thunder. |
| **W6.7 Cost and defaults (implemented)** | Auto quality, performance work and a repeatable benchmark. Tested at two resolutions on one GPU. |

**W6.1.** Use the existing Earth seeds, rotations and simulation clock, not time since loading. A slowly varying moisture field prevents every dense cloud producing rain. A low deck alone can drizzle; a middle bank can rain harder and overlapping banks can give heavy rain. Cirrus never precipitates. Fade each contribution independently through its source layer. Use latitude and height above sea level to estimate the liquid fraction, not the vessel thermal model. W6.3 renders the frozen fraction as snow.

**W6.2.** *Picture → Precipitation* (`graphics/precipitation`) has Auto, Off, Simple and High. W6.7 replaces the initial trial default of Off with Auto. Off suppresses both picture and sound, not the underlying weather. Both active modes use localized, depth-tested streaks, distance haze and a rain loop on the Effects bus. High spends more particles on finer, denser streaks. Skip the draw and stop the loop when dry. Keep the map and hangar clear. W6.4 adds distant curtains to High. W6.5 adds nearby shelter beneath static roofs and overhangs.

**Checks.** Compare a dry gap, light rain, a dense shower and ascent above it. Test both Earths, cold and non-weather bodies, clock jumps, changes of frame and saved settings. Check GPU cost over Off at 1080p; trial targets are below 0.05 ms dry, 0.5 ms Simple and 1.5 ms High.

**W6.1–2 as built.** `IgnWorldView.get_weather(point)` samples the camera column in the rotating frame on `home` and `earth`. It returns moisture, temperature in °C, total precipitation, liquid rain and (since W6.3) snow; other bodies return an empty dictionary. The low and middle decks supply up to 30% and 70% respectively. Moisture drifts east at 4 m/s at the equator. The temperature proxy starts at 26 °C at the equator, loses up to 48 °C at the poles and decreases by 6.5 °C per kilometre. The liquid fraction rises smoothly from zero at −1 °C to one at 2 °C. These are visual tuning values, not climate or flight physics.

One instanced draw wraps camera-local streaks in a 32 m cell fixed to the moving planet, fading out by 15 m. The shader uses at most 6,000 instances for Simple or 18,000 for High and scales the visible count with intensity. The existing air pass attenuates the view after the first 8 m, capped at a 1.25 km optical path. Both pictures and sound follow rain strength. The shower is reproducible after time jumps; individual drops are cosmetic. Cloud rendering can be turned off independently, so rain can appear without visible clouds.

**W6 checks.** At the small Earth beach, use 3,204 s for a dry gap, 20,820 s for drizzle and 20,952 s for a shower. At the pad coordinates at 20,988 s, rain weakened above the low layer and stopped above the middle layer. At 3,700 m the rendered views with precipitation off and on matched. Checked the real Earth at 0° latitude, 12° longitude at 160,140 s, a cold site, the Moon and Mars, frame changes, clock reset and preferences across a restart. On the RTX 4070 at 1080p with Medium clouds and shadows off, the incremental viewport timings fluctuated too much to resolve a reliable cost. Repeat measurements before changing defaults.

![Same time and view with precipitation disabled and on High](docs/images/rain_w6.jpg)

**W6.3 — Snowfall (implemented).** The existing Precipitation choice covers both phases. Snow is the part of the precipitation that is not liquid: all snow at −1 °C and below, equal shares at 0.5 °C and all rain at 2 °C and above. Cold alone cannot create snow. As the observer climbs through a shower the sound follows the remaining rain and stops in pure snow. The air pass blends in a brighter, denser haze without applying visibility loss twice.

Drops and flakes share one draw and one limit: 6,000 instances on Simple, 18,000 on High. Flakes fall at about 1.25 m/s instead of 11 m/s, drift sideways, sway and tumble with the simulation clock. Their size and tilt vary. The particles pause with the clock. No persistent accumulation or changes to traction, aircraft icing or thermal physics.

**W6.3 checks.** On small Earth at 42° N, 2° E at 24,660 s, the view at 300 m showed rain, at 616 m a nearly equal mix and at 900 m snow. The same 7,429 visible instances were shared throughout on High. On real Earth at 46° N, 12° E at 151,380 s, the mix at 102 m became snow by 370 m. Checked clock reset, changes of origin and reference frame, and clear air above the banks. For the winter village below, start near 60.858674° N, 160.624993° W at 21,708 s on small Earth.

![High snowfall in a winter village, captured in Godot](docs/images/snow_w63.webp)

**W6.4 — Distant showers (implemented).** *Picture → Precipitation → High* shows localized curtains under the low and middle clouds. Simple keeps the cheaper local particles, sound and haze. Auto never selects High. The camera can be dry and silent while a rain shaft or a brighter snow shower obscures a distant ridge. The precipitation setting is independent of visible clouds, so hiding the source layer does not stop its shower. For the clearest correspondence use Medium or High clouds.

- Use the same planet-fixed vertical column as W6.1: both drifting cloud patterns, moisture, temperature, cloud-base fades and the world clock. Local particles and rain sound still depend only on the observer's sample. Fine streaks modulate existing precipitation; they cannot create a shower in a dry column.
- In the air pass, a 16 × 16 tile shares 28 depth samples on each of six or nine rays (W6.7). Skip empty slices, cut the path at each pixel's first solid surface and stop at high opacity. Split the optical depth at the low cloud layer so a cloud can hide rain behind it. Approximate the shower lighting at its density-weighted distance; small wisps can soften at long range.
- Blend from local haze to the sampled curtain starting about 350–400 m away, fully sampled by 1.25 km. Fade the far end from 10 to 16 km along the line of sight. Fade the whole effect as the camera climbs from 8 to 10 km above sea level; skip the curtain grid at 10 km and higher. No new particles, weather state or flight forces.

**W6.4 checks.** Scripted camera passes at 1,250 m above sea level on the small Earth, with the world clock fixed. Looking back towards the pad at 20,988 s, the camera was dry 5.6 and 2.2 km away. Local drops and the rain loop were active at 1.1 km. A pass towards the winter village at 21,708 s produced flakes but no rain sound. The GPU check toggles the distant effect from dry points: the view changes but a 100 m marker does not. The sampled view at 60 km matched with curtains off and on. Also checked all four cloud modes and a real-size Earth shower.

**W6.4 cost.** At 1080p on the RTX 4070 with surface cloud shadows off, High precipitation over Simple cost about 0.83 ms looking towards rain from a dry point and 0.88 ms inside it with Medium clouds. The dry view with High clouds cost about 0.95 ms extra. These are median paired differences over four alternating 36-frame blocks of viewport GPU timing, not isolated shader timings. The inside comparison also includes extra local particles. High pays for finding distant showers even if no drops fall at the camera. Weaker hardware is untested.

![Simple and High precipitation from the same dry approach to rain and snow](docs/images/showers_w64.jpg)

**W6.5 — Surfaces and shelter (implemented).** Both active Precipitation settings darken exposed soil, sand and rock and change the shine of nearby village roofs, concrete and the runway. Simple also broadens the highlights on water during rain. High adds animated impact rings, short splashes on exposed ground and beads of spray, using a fraction of the existing liquid particle budget. The original launch-site materials return when the film dries or precipitation is switched off. No changes to wheel friction, collisions or flight physics.

- Sample the liquid component at the ground or sea below the camera, not at flight altitude. Blend the current rain with eight samples at 15-second intervals over the previous two minutes, favouring recent rain. The film can last after the last drop; impacts cannot. Loading, jumping the clock or returning to a site does not need a saved wetness map. This is local shading, not a simulation of puddles, flow or ice. The ground response fades between 180 and 650 m; visible ripples fade out by 32 m. Fully frozen precipitation does not add a rain film.
- A 33 × 33 metre grid follows the camera in a local tangent frame. Downward physics queries find the top of static surfaces and the terrain model supplies missing heights near overhangs and impacts. The grid scrolls as the observer moves and is refreshed in small batches. Test each drop or flake at its own position: an observer inside can see rain beyond the door. Suppress local rain haze and muffle rain audio under cover. The one-metre samples can miss narrow eaves, and the grid takes time to refill after a jump. Moving objects are not general-purpose shelters.

**W6.5 checks.** At the launch site the rain stopped before the film cleared: at 3,240 s the wetness was about 0.51, at 3,300 s about 0.10 and at 3,360 s zero. Checked the original runway material and collision shape, rain and snow on both Earths, walking out through the hangar door, a daylight rock arch and a solid test roof. Isolating the new surface visuals during High rain on the RTX 4070 at full-scale 1080p gave around 0.07–0.11 ms extra viewport GPU time over water. Sand was noisier (about 0.29–0.71 ms in two runs). These are paired block estimates, not a stable budget or measurements of CPU shelter work.

![Runway and view out of the hangar in dry and rainy conditions](docs/images/shelter_w65.jpg)

![High precipitation: splash droplets and expanding rain rings](docs/images/wet_surfaces_w65.webp)

**W6.6 — Thunderstorms (implemented).** With precipitation active, intense rain under a dense middle bank can produce lightning on either Earth. Drizzle alone and pure snow do not. The observer can be outside the shower. Dense storm clouds darken, and High also shades distant moist banks. Turning off *Picture → Lightning flashes* hides the bolt and its illumination without muting thunder. Precipitation Off disables the entire effect. It does not damage people or vessels, apply forces, change the flight clock or write events into saves.

- A seeded 3.2 km lattice in rotating planet coordinates provides candidate columns. Test the local weather at the onset, including the temperature at the actual ground or sea surface. Select at most one nearby strike within 14 km per 6-second window, with onset in its middle half. Consecutive flashes are at least 3 seconds apart. This is an observer-local selection, not a global electrical simulation.
- The channel starts at the middle bank and branches towards the terrain or water. A single 0.48 s pulse illuminates nearby cloud and the contact area. The channel depth-tests against geometry. It fades out at altitude, and events stop at 10 km. No full-screen strobe or permanent ground marks.
- Thunder propagates from the strike at an assumed 343 m/s. Recheck the distance in the rotating frame until the sound reaches the listener. A small pool of spatial voices on the Effects bus plays a synthesized crack and rolling decay, quieter with distance and under shelter. Time warp, a clock discontinuity, a large camera jump, leaving the world view or turning precipitation off cancels pending events. Pausing does not accumulate new events.

**W6.6 checks, updated during W7 review.** At the small Earth launch site, slot 441 gives a strike about 1.71 km away. Check delayed thunder at rest and approaching at 100 m/s, flashes disabled, a dry observer, pure snow, both Earths, other bodies, an origin change and a time jump. To find a dusk strike, approach 23,095.61 s at normal speed near the launch site and look east-southeast. The pictures below are separate frames from W6.6, not a flashing animation.

In one-hour samples starting at 20,400 s on small Earth and 159,600 s on real Earth, changing the window from 12 to 6 seconds raised the number of selected strikes from 156 to 304 and 102 to 207 respectively. These counts include all directions within 14 km, not just strikes in view. The rain and temperature requirements are unchanged.

![Lightning before and during the discharge at three times of day](docs/images/thunderstorms_w66.jpg)

**W6.7 — Cost and defaults (implemented; lower-end hardware check pending).** *Picture → Precipitation* now starts on **Auto**. It resolves to Off when Clouds is Off, otherwise Simple. Auto is not a GPU detector and does not change the weather field. The preset buttons still never overwrite a manual Off, Simple or High choice. The original numeric settings retain their meanings. Auto uses a separate value. The cloud shadow and lightning preferences are independent. Lightning flashes now default to On. Keep the original saved preference, including explicit Off. Thunder still follows precipitation.

| Picture preset | Clouds | Precipitation on Auto | Cloud shadows by default |
|---|---|---|---|
| Low | Off | Off | Off |
| Medium | Simple | Simple | Off |
| High (startup) | Medium | Simple | Off |

Simple retains local rain, snow, wet surfaces, shelter and thunder. High precipitation, volumetric clouds and moving cloud shadows remain separate manual upgrades. The game can show a clear foreground and a distant shower only on High precipitation.

- In low flight more than 24 m above the ground, use a conservative physics box around the shelter rays to skip all 1,089 queries if empty. Do not skip terrain overhangs. The normal queries resume for tall structures and at low clearance. Cache the local surface rain history for at most 0.1 s of simulation time and 2 m of travel, invalidating on rewind or body change. This does not cache the observer's rain, sound or particle motion.
- Use the farthest visible depth in each tile to skip curtain slices entirely behind solid objects. Keep the individual depth test for every pixel. At internal heights of at least 900 pixels use three columns and two rows of rays per tile instead of three rows; keep 28 depth samples per ray. The finer horizontal sampling preserves vertical streaks. Checked a matched 1080p rain view, snowy village, shower edges and a lightning strike against the previous renderer. Small differences remain near the edges of curtains.
- Lightning uses a single strip with zero-area joins between branches. The 208 channel segments take 468 vertices instead of 1,248. Skip unchanged storm uniforms when the sky is quiet.

**Measurements.** Ran the [weather profiler](docs/building.md#complete-weather-profile) on an RTX 4070, including both Earths, a dry site, a heavy shower, a winter village, a low 240 m/s camera pass, a storm and orbit. On the 1080p low pass, High precipitation shelter work fell from about 650 µs to 8–12 µs per physics tick in open air. Peak weather update CPU time in the scripted strike block fell from about 1.1 ms to about 0.5 ms with flashes enabled. These are callback timings, not total frame savings.

The 1080p GPU differences varied by several milliseconds across sweeps and sometimes reversed sign. They do **not** establish the W6 budget. A steadier 720p run gave the following indicative differences over Medium clouds alone, not over an empty sky. Whole-viewport timing still includes unrelated work; small values near zero are within noise. The lower resolution was measured on the same card, not separate hardware.

| 720p scene | Simple precipitation | High precipitation |
|---|---:|---:|
| Dry observer | ~0 ms | 0.18 ms |
| Heavy rain | ~0 ms | 0.24 ms |
| Snow | 0.03 ms | 0.26 ms |
| Low flight | 0.14 ms | 0.33 ms |
| Thunderstorm with lightning enabled | 0.08 ms | 0.44 ms |

![Matching camera views with Auto, High precipitation and maximum weather](docs/images/weather_w67.jpg)

#### W7. Cloud shape and stability in motion (W7.1–4 implemented; visual review open)

**Aim.** Break up the smooth spherical outline of the cloud decks seen from above and remove the flickering square patches visible in nearby High clouds during normal flight. Keep the cost comparable to the current High mode. Prioritize ordinary motion over perfect pictures during a rapid camera turn.

**Why motion matters.** With the clock frozen and precipitation off, a matched camera pan at 1,580 m showed a repeating brightness error as the view moved across the sampling grid. Before W7.2, High sampled every 8 pixels at an internal height of 720 pixels or less, but every 16 pixels above that. Stationary pictures alone missed the problem. Separately, the low and middle volumes fade to spherical sheets by 4.8 km, and cirrus is a sheet even nearby.

**W7.1 — Undulating layers, locally flat fog (implemented).** Vary the elevation of each sheet smoothly in the same rotating, drifting coordinates as its cloud pattern. Combine a broad undulation with smaller variations related to cloud density. Keep the planet's overall curvature and each layer's existing thickness. Heights remain relative to sea level: clouds may intersect mountains and must not follow the terrain.

| Layer | Small Earth nominal height | Default elevation variation | Horizontal scale | Thickness |
|---|---:|---:|---:|---:|
| Low | 1,600 m | ±120 m | 3–10 km | 500 m |
| Middle | 3,400 m | ±300 m | 8–25 km | 720 m |
| Cirrus | 7,500 m | ±200 m | 10–40 km | 240 m |

The table gives tuning values, not physical specifications. Real Earth retains its 2.1, 4.6 and 10.5 km nominal heights. `IgnAirDef` exposes the three amplitudes in kilometres under Clouds: `cloud_relief_km`, `cloud_bank_relief_km` and `cloud_cirrus_relief_km`. Zero restores a constant-height sheet. The broad wavelengths are 10, 25 and 40 km. The smaller wave reuses the first large feature of the coverage pattern, so its scale follows the planet's cloud size. Calculate coverage at the nominal radius to avoid sliding the pattern when changing the elevation.

- For each camera, evaluate one local offset per layer. Centre the existing flat fog profile and nearby High volumes there. Do not sample elevation noise at every fog or volume step. The sheet uses the local height out to 650 m and transitions to the varying surface by 2.5 km. High retains its existing blend from volumes to sheets. Cirrus remains thin and non-volumetric.
- Bound each half of a ray by the minimum and maximum radii. At ordinary angles correct the nominal hit twice. For grazing rays sample eight intervals and refine the first sign change on each side of the tangent. Soften crest silhouettes and retain the scene depth of each pixel. This is not a full search for every fold: very shallow views can still miss overlapping wisps.
- Use the same displacement for sunward shadow sampling, precipitation origins, distant curtain order and lightning height. `IgnWorldView.get_cloud_heights(point)` reports all three local centres in metres above sea level, independently of graphics settings. No terrain queries or flight changes are involved in the height field.

**W7.1 checks.** On small Earth above the launch site at 3,060.2 s, the centres were 1,670, 3,459 and 7,647 m. Compared the same Medium views with all three amplitudes set to zero and then restored. The plots sample 60 km through the site at the same world time; they are not terrain profiles. Flew a scripted vertical sweep through each layer on Medium and High. Tested fog with depth markers, different cloud settings, clock reversal, origin and reference-frame changes, shadows and precipitation. At 1080p on the RTX 4070, High over Off measured about 1.5 ms on the coast, 2.4 ms at the bank edge, 3.9 ms looking up and 1.2 ms in orbit. These are whole cloud costs, not the cost of relief alone. The shared volumetric grid and frame history remain future work.

![Matched Godot views and local cloud elevation profiles](docs/images/cloud_relief_w71.jpg)

**W7.2 — Shared volumetric sampling grid (implemented).** The W7.2 baseline generated an 8-pixel grid on every High frame. W7.3 reuses its compute pass with a different sampling schedule. Each GPU invocation owns one ray of one active deck. It evaluates the same 24 depth intervals, including the two self-shadow probes at occupied samples. It writes density and density-weighted sunlight as a pair of half floats, including explicit zeros for misses. A GPU barrier separates generation from the atmospheric pass. No history, adaptive cadence, CPU readback or world-space cache.

- The compositor gathers nine nodes per 16 × 16 tile, reusing boundary samples. The per-pixel integration keeps its empty-slice mask, first-solid depth test, early opacity exit and transition to the W7.1 sheets. There is a final row and column for interpolation. Partial edge tiles do not read off the grid. The low and middle decks occupy contiguous slots, including when only the middle one is near. Cirrus stays a sheet.
- At 1920 × 1080 there are 241 columns and 136 rows per deck. Two decks require about 6 MiB of scratch storage. They write about 6 MiB and the tile gathers request about 13.4 MiB per frame before caching. These are layout counts, not hardware bandwidth measurements. Reuse capacity through ascent and resizing, release it on leaving High, and skip generation when neither deck is in range. If the volume pipeline or storage is unavailable, use the layered renderer with local mist.
- At 1280 × 720 the previous renderer already sampled at 8 pixels; sharing reduces the nominal evaluations per deck from 32,400 to 14,651. At 1080p, the extra unique rays replace duplicate corners rather than reducing the total ray count. RTX 4070 timings varied considerably across repeated 1080p runs, including in non-volumetric modes. No frame-time improvement or fixed GPU budget is established.

**W7.2 motion baseline.** High clouds, fixed clock, no precipitation or cloud shadows, near the launch site. For 32 camera yaw offsets spanning 1–32 pixels at the image centre, align each image to the initial viewing directions, then measure the absolute brightness change in a 256 × 96 crop. On the 0–255 scale, the mean fell from 0.607 to 0.347 at the 1,580 m low cloud edge in 1080p; the 3,710 m middle-bank crop improved less, from 0.303 to 0.289. The matched low-cloud test at 736 pixels high went from 1.084 to 0.565. These are specific crop measurements, not a guarantee for every view. Also replayed a 250 m/s camera pass. The [grid check](docs/building.md#cloud-visibility-check) exercises the old 720-pixel transition, odd viewport edges and motion. Retain the fully refreshed renderer as the baseline for W7.3.

![High cloud edge before and after W7.2, with motion-compensated brightness differences](docs/images/cloud_grid_w72.png)

**W7.3 — Fixed four-frame updates (implemented).** High now stores a 4-pixel grid for each active low or middle deck. Split every two-by-two group into four phases and update one per rendered frame in a fixed cycle. There are no speed-dependent refresh rates. The 24 depth samples, layer relief, current lighting and per-pixel scene depth are retained. No change to quality defaults or cirrus.

- Each phase retains its original sampling pose per deck and view. Transform a point on the current ray into the old view through the drifting planet-fixed pattern. Calculate camera displacement in double precision, including the deck's local relief shift. Reproject into that phase's own 8-pixel lattice and invert the nonlinear depth spacing to sample between slices. When the old view does not cover a point, interpolate nearby fresh samples. Only real density and self-shadow samples write the history; never feed the reconstructed result back into it. This is not a world-space cache.
- A small separable tent filter combines adjacent samples, including one node beyond the tile edges, before integrating the volume. This removes the alternating checkerboard seen in the unfiltered prototype at the cost of some softness. Terrain, vessels and the finished picture are not temporally blended. Shared lighting and precipitation samples use packed half floats; sheet and solid depths stay at full precision.
- Rebuild the entire grid on first use, a camera or followed-vessel change, loading, explicit placement, changes of viewport, render size, planet or active decks, interrupted rendering, clock reversal or a forward clock jump over one second. A jump beyond the 4.8 km local range also discards history. A floating-origin rebase with the same physical eye does not. No generation in orbit. Reuse allocated capacity through ascent, and release it on leaving High.

**W7.3 checks.** The [grid test](docs/building.md#cloud-visibility-check) verified 32,776, 32,640, 32,535 and 32,400 rays per deck across the four phases at 1080p. A rebuild writes all 130,351. With two decks, allocation rose from about 6 MiB to 23.9 MiB per view (95.2 MiB at 4K by layout). Steady-state grid writes still average about 6 MiB per frame at 1080p. Reprojection and filtering add reads and computation, so matching the previous ray budget does not guarantee matching GPU time.

Compared the same W7.2 and W7.3 camera paths, advancing the pan one pixel per frame without waiting for intervening refreshes. Mean aligned brightness change in the 1080p low-edge crop was 0.340 versus 0.324; the middle crop was effectively unchanged at 0.289 versus 0.290. A 250 m/s flight exposed a checkerboard in the first trial. The picture below amplifies differences from neighbouring frames, including real motion, to show the effect of filtering. Fast camera turns and abrupt changes in contrast can still produce artifacts. RTX 4070 viewport timings were too variable to establish a speedup. Retain wider motion and hardware checks for W7.4.

![W7.2, unfiltered interleaving and final W7.3 in a 250 m/s camera pass](docs/images/cloud_interleave_w73.png)

| High mode at 1080p | Sample spacing | Approximate ray evaluations per frame per active deck |
|---|---:|---:|
| Before W7.2, including duplicate tile corners | 16 px | 32,640 |
| W7.2, shared and fully refreshed | 8 px | 32,776 |
| W7.3, shared with four fixed phases | 4 px | 32,588 on average |

These are nominal counts, not timings. W7.3 counts steady-state updates only. Measure buffer traffic, extra passes, history rebuilds and GPU memory as well as the cost of sampling.

**W7.4 — Motion and performance checks (implemented).** The [motion replay](docs/building.md#cloud-motion-replay) runs 33 poses per path on both Earths. It covers frozen-clock pans, walking, flight at 250 and 900 m/s, ascent through the banks, a gap, views above each deck and orbit. Walking, both flights and ascent repeat with High precipitation and cloud shadows enabled. The separate visibility check covers immersion, camera changes and history resets, including sustained time warp and resuming normal cadence.

**Pan results.** Mean absolute brightness change after aligning viewing directions, on a 0–255 scale. The 216 × 96 crop is narrower than W7.2's. The 720 and 736 views match focal length. The old jump in flicker just above 720 pixels is gone. Most of the gain came from sharing the grid at W7.2, not from W7.4 tuning.

| Renderer | Small Earth 720 / 736 / 1080 | Real Earth 720 / 736 / 1080 |
|---|---|---|
| W7.1 | 0.540 / 1.064 / 0.660 | 0.314 / 0.331 / 0.272 |
| W7.2 | 0.540 / 0.541 / 0.354 | 0.314 / 0.313 / 0.268 |
| W7.3 | 0.546 / 0.491 / 0.335 | 0.310 / 0.310 / 0.269 |
| W7.4 | 0.491 / 0.491 / 0.335 | 0.310 / 0.310 / 0.269 |

![Same camera pan on three High renderers; lower row amplifies brightness changes after alignment](docs/images/cloud_motion_w74.png)

**Flight.** Compare each interleaved frame with a second run rebuilding the same 4-pixel grid at every pose. This measures disagreement with a fresh grid, not physical accuracy. In dry flight at 250 m/s, mean absolute luminance difference was 0.96 on small Earth and 0.17 on real Earth. At 900 m/s it rose to 3.18 and 0.47. No conspicuous repeating squares in the ordinary flight crops. Expect some lag at fast, high-contrast edges. Clouds above the middle bank still use the undulating sheets and local fog, not a third volume.

**Tuning.** Each tile now skips gathering and filtering slices beyond the farthest visible point of any pixel in that deck. This saves work behind solid objects without changing generation, interpolation neighbours or the depth cut at each pixel. Skip cloud-shadow projection on water hidden by opaque land, with a margin for shorelines. Under high sun and well below a deck, use one height correction instead of two when the maximum projected relief is below 2.4% of the patch size. Blend the second correction back by 4% or near the deck. Match this rule in the local CPU lighting calculation.

**GPU cost.** RTX 4070, Forward+, 1080p, small Earth. Whole-viewport GPU milliseconds, not isolated cloud costs. Four alternating sweeps of 33 measured frames per setting. In the wet 250 m/s pass, High with precipitation and shadows went from about 12.1 ms at W7.3 to 11.1–11.4 ms. In a repeat the final renderer measured 7.8 ms with both extras off, 9.3 ms with precipitation, 11.3 ms with both. Shadows remain optional. In dry flight W7.3 and W7.4 were close (7.5 and 7.4 ms). Terrain streaming can affect early blocks.

The finer grid is not uniformly faster. Looking up, High measured about 5.9 ms at W7.1, 4.4 ms at W7.2 and 5.3 ms at both W7.3 and W7.4. Keep the fixed four-frame schedule, 24 slices and existing defaults. Lower-end GPU measurements are still outstanding.

**W7 visual review — daylight compositing.** A translucent foreground could subtract a fraction of the raw Sun from a sky already dimmed by clouds, leaving a black disc. Keep any loss with the background before atmospheric attenuation. Only add positive foreground light afterwards. This is an approximation for transparent effects without depth. The test below uses an 18% opaque foreground at 3,160 s on small Earth. Direct sky views alone did not reproduce the black disc. The GPU check covers the Sun, Moon and Mars on Medium and High.

![Sun through clouds with the old and corrected blending, and without the test foreground](docs/images/daylight_clouds_w7.png)

**W7 visual review — turbojet exhaust over water.** The sea writes depth during the transparent pass. Wherever that depth changed, the old foreground extraction left the jet in the water colour. Clouds then hid the gas over water but not over land. This could trace an invisible coastline across the exhaust. In flight, draw the turbojet volume once after the atmosphere, intersecting its box with the final depth, including water. Process only the projected rectangle unless the box intersects the near plane. The original spatial path remains available during startup and without the compositor. Both paths share the same nozzle profile, 32 samples and afterburner lighting. As with the old land path, this approximates a nearby jet; it does not model intervening cloud extinction for a distant aircraft.

The GPU check places the engine 10 m from the camera at 4,400 m over the small Earth launch site at 3,060.2 s. Look down 50° with a yaw rotation of 60° (first row) or 210° (second row). Compare the same thrust against land and water. Test with and without afterburner, then put a solid surface in front and remove the engine.

![Coast visible with clouds off, interrupted turbojet plume before the fix, continuous plume after](docs/images/jet_cloud_coast.png)

**Deferred.** Adaptive temporal updates, advanced ghosting suppression, a world-space volume cache, variable layer thickness and fully volumetric cirrus. No flight or weather simulation changes are required.

### 6.6 Terrain: a sphere plus SDF objects

**Decided: voxels with dual marching cubes, built asynchronously.** They avoid the stretching and the missing overhangs of height maps, and allow caves and digging later.

**Implemented**, in `core/terrain*` and `IgnTerrainDef`. **A planet is a list of simple things**, stored with the definition of the planet, so all scenes show the same ground:

$$f(\vec p) = |\vec p| - R - \sum_i n_i(\vec p) \;\; \text{then, in order, each object } k: \; f \leftarrow \operatorname{op}_k\big(f,\, s_k(\vec p),\, w_k(\vec p)\big)$$

| Resource | Meaning |
|---|---|
| `IgnTerrainLayer` | Noise \(n_i\) over the whole planet: smooth hills, ridges, dunes, or a level that deepens the sea. Can be limited to patches and to a range of heights |
| `IgnTerrainStamp` | One placed object \(s_k\) that acts only inside its own circle: hill, mesa, crater, flat ground, canyon, volcano, cave, arch, village (nearly level ground with paths and fields), track, works (level ground for industry) |
| `IgnTerrainScatter` | A rule that places many objects by itself: "craters of 3 m to 9 km, each size on 7 % of the ground". Or canyons, volcanoes and villages, only where the ground is between two heights |

Rules that make it efficient and smooth:

- **The weight \(w_k\) fades to exactly zero at the bounding sphere**, for example \(w = (1-u^2)^2\) with \(u\) the relative distance. With a hard border, neighbouring samples of a test object jumped by 23 m; with the fade the largest step was 0.12 m.
- **Each chunk collects its objects once** from an octree, and then evaluates only those.
- **Scattered objects are never stored.** They are calculated from a random seed per cell of the planet's surface, the same every time.
- **Empty chunks are skipped**, because each layer and stamp declares its largest possible height.

**Volcanoes and canyons (implemented).** None of the volcanoes is active.

![A volcano near the launch site, its crater, a canyon on Earth, a canyon on Mars](docs/images/volcanoes.jpg)

- A volcano is a cone with a crater, a rim of uneven height, gullies cut by rain, and dark tongues of old lava. Nothing that needs soil grows on the lava (`needs_soil` of a rule).
- A canyon winds, has five side arms, and walls of hard and soft layers with ledges between them. A valley is at most about as deep as its walls are wide; otherwise the ridges between two valleys become thinner than the mesh can show.
- **Placed by hand:** a volcano 9.5 km east of the launch pad, visible from there; a volcano as an island in the west; a canyon 6.5 km to the north-east; Olympus Mons, a 7 km cone on Mars.
- **Placed by a rule:** about 130 volcanoes and 50 canyons on Earth, 60 and 200 on Mars. They are few and large, so they are calculated once, in 1 to 2 ms, when a planet is loaded, and never closer than 2.5 km to a launch site.
- **Steep walls need care:** a cube of the mesh was left out when its middle was far from the ground, with slopes up to 2 in mind. Near a canyon or a mesa, 27 points are asked now. Before, pieces of a wall were missing.
- Cubes of up to 1 km cast shadows (before: 64 m), so the wall of a canyon darkens its floor. The time per picture stayed the same.

#### Mars: Olympus Mons and the ground around it

**Scope:** the small Mars (`rust`, radius 106.4 km). The real-size system is separate. Keep the positions of the important places by hand; let the seed give them detail. Players find landmarks by looking out from orbit, flying over them or exploring on foot. They can name and save a personal waypoint if they want to return.

![Olympus Mons: giant cone, low shield and tall shield, from three matching viewpoints](docs/images/olympus-comparison.jpg)

**Tested in the explorer:** A (cone) had the clearest peak on approach, B (low shield) nearly disappeared, and C (tall shield) had a distinctive basal cliff. The deciding view was from the surface. We kept the cone and compared four heights at the same position and light.

![Olympus Mons seen from the ground at four heights](docs/images/olympus-heights-ground.jpg)

[Low approach](docs/images/olympus-heights-approach.jpg) · [High approach](docs/images/olympus-heights-flight.jpg)

**R1 — implemented on the small Mars.** At 18° N, 34° E the existing `rust_giant` is now named Olympus Mons. Use the regular `Volcano` stamp with a 20 km radius, 7 km height, roughness 0.45 and seed 3. Height is added to the underlying terrain, not measured from the planet's reference sphere. The rim rises above a single deep crater. Keep the radial gullies and lava flows. This is intentionally steeper than the real mountain: the 4.2 km cone was hidden behind a foreground ridge where the 7 km cone stood out. The shield generator is available for Tharsis, not for Olympus.

**R3 — implemented on the small Mars.** A region is a circular patch on the globe with a full-strength inner part, a fading belt and an optional irregular boundary. A layer uses the weight for height, a scatter rule for probability. Outside weight 1 leaves the old behaviour unchanged. The northern plains sit up to 850 m lower and have fewer ridges, impacts, volcanoes and canyons. The southern highlands rise up to 710 m and have an extra population of old impacts.

![Tharsis, southern highlands, both poles, northern ice and northern plains in Godot](docs/images/mars-regions.jpg)

- Tharsis is a broad rise of up to 1,150 m. Its three shields are Ascraeus (3.2 km), Pavonis (2.5 km) and Arsia (2.8 km). These are stamp heights above the underlying ground. Keep random impacts, including their ejecta, outside the four large volcanic footprints. Engines and crashes may still dig there.
- Ice lies on raised polar terrain. The material starts around 70° north and 75° south with irregular margins, independently of sea level and of whether the planet has an ocean. A setting of 90° disables the corresponding cap. No seasonal changes yet.
- Tested: in 360 paired samples per hemisphere between 48° and 63°, the south averages over 1 km higher, with more than twice the average absolute change in height over one degree of longitude. Repeated the R1 terrain, walking and Robin tests. Inspected the six views above. Old saves with landed craft in changed regions still need a compatibility check.

**R4 — Valles Marineris and Noctis Labyrinthus (implemented).** A 144.7 km main trough runs east from the fractured plateaus beyond Tharsis. Parallel chasms diverge and rejoin. The deepest specified cut is 1.95 km. No map flags or automatic discoveries.

![Rift from orbit, Noctis, parallel chasms, Candor and two views near the floor](docs/images/mars-rift.jpg)

- The 19 editable `IgnTerrainPath` resources contain 90 great-circle segments. Each point gives latitude and east longitude in degrees, half width and depth in metres. Only nearby segments are evaluated in each chunk. At junctions use the deepest cut, not a sum. Rock layers follow the existing canyon profile. Irregular wall retreats expose isolated mesas; fine noise is reduced on deep floors. Random landmarks and impacts stay out of the paths.
- Tested in Godot: sampled the main route at intervals no greater than 100 m. A steep step at the first western crossing was corrected by extending the entry slope. Each sampled change is now below 100 m. This is a continuity check, not a guarantee of a walkable route. The core test checks depth at a crossing, local against wide sampling and the longitude seam. A synthetic crossing averaged about 14 ms per 512 m mesh over 12 cubes on this machine, not a frame-time measurement.

**R5 — Ancient water and exploration (implemented).** Dry channels lead from the eastern end of the rift to the old lake at Jezero. Two spillways divide and rejoin the main channel. Three tapered remnants stand above its bed. Four smaller cuts branch across a raised delta fan. Hellas Planitia is a broader, deeper basin with a broken rim. These are shaped landforms, not flowing water or a hydraulic simulation. No artificial canals, markers or automatic discoveries.

![Floodplain, streamlined island, Jezero, delta channels, Hellas and a tube entrance](docs/images/mars-water.jpg)

- `IgnTerrainPath` now has Rift, Flood and Deposit profiles. Flood has low banks, a bench and an inset bed. Deposit raises the surface. At crossings take the largest deposit and deepest cut separately, so overlapping segments do not double the relief. Basin stamps smooth the old ground, keeping both cuts and deposits. The Jezero and Hellas stamp radii are 11.6 and 31.6 km respectively.
- Added two lava tubes beside natural landing sites. Godot tests land and relaunch Robin at each site, walk through both entrances and check for rock overhead. The chamber test also checks the far end of each hand-placed cave. No end-to-end flight or migration test of old landed saves yet.

**Implementation order.** Skip R2 (map and destinations). Each step leaves a playable build.

| Step | Work | Check before moving on |
|---|---|---|
| R1 — Olympus Mons | Regular cone, 40 km across and 7 km high, replacing the old giant in place. | Godot checks the rim in 16 directions, walks on the crater floor and lands and launches Robin there. Still inspect the rim at close range across mesh detail changes. |
| R3 — Regions | Implemented: northern plains, southern highlands, Tharsis and both ice caps. | Regional height and relief checks, visual review and R1 regression tests passed. |
| R4 — Valles Marineris | Implemented: linked chasms, layered walls and the western Noctis maze. | Checked the main floor profile, segment joins and six views in Godot. |
| R5 — Ancient water and exploration | Implemented: flood channels, islands, delta, two basins and two lava tubes. | Reviewed six views in Godot and tested both landing sites and entrances. |

Before shipping changed terrain, check saved landed craft and engine craters at changed sites. Keep a fixed seed and compare before and after; do not silently leave craft buried or suspended.

#### Phobos and Deimos

**P1–P7 complete for the small Solar System. Current-build saves only. Two pre-existing aircraft test failures are recorded in P7.** Work on the small Solar System first. Leave the real-size system unchanged and keep testing it. Build both moons together, then develop Phobos first. The aim is to recognise each moon by its outline from orbit and to find a reason to explore it after landing. Exaggerate what makes it distinctive, not every detail.

**P1 values and P2 shape targets.** Keep the approximate relative sizes and orbital distances, but enlarge both moons to make room for landscapes and give them enough gravity for encounters. The dimensions are full extents, not semi-axes. Periods, escape speeds and spheres of influence are estimates from the current game model, not flight tests. Recalculate them if the inputs change.

| Small system | Phobos | Deimos |
|---|---:|---:|
| Permanent ID, parent | `phobos`, `rust` | `deimos`, `rust` |
| Reference radius | 4.5 km | 2.5 km |
| Target dimensions (P2) | 11 × 9 × 7.5 km | 6 × 5 × 4.3 km |
| Orbital radius from the centre of Mars | 295 km | 735 km |
| Gravity at the reference radius | 0.24 m/s² | 0.14 m/s² |
| Orbital period and synchronous rotation | 1 h 22 min | 5 h 22 min |
| Escape speed at the reference radius | 46.5 m/s | 26.5 m/s |
| Sphere of influence, radius from the moon’s centre | 7.85 km | 9.85 km |
| Apparent diameter of Mars from the near side | 43° | 17° |

**How to follow the plan.** Each step leaves a playable build. Tick a task after its check passes. At each review, record what was tested, the chosen variant and anything still open, then move the **Next** marker. For visual comparisons use the same seed, camera, field of view and light. Save the selected views with the review, as for Olympus Mons.

##### P1. Two moons in the Martian sky

- [x] **P1.1** Append two airless `IgnBodyDef` resources to `game/bodies/home_system.tres` after Mars. Give each a simple rocky terrain and a distinct colour. Keep existing IDs and order. Check both systems load and the moons belong to `rust`.
- [x] **P1.2** Start with circular prograde orbits in Mars’s equatorial plane. Match spin axes, periods and phases so the same face looks towards Mars. Test the direction to Mars in body coordinates over several orbits and after time warp. Check that Phobos orbits faster than Mars rotates and Deimos more slowly. From the Martian surface they should cross the sky in opposite directions.
- [x] **P1.3** Add repeatable Explorer views from Mars, on approach to each moon and looking back towards Mars. Keep the existing ten shortcuts usable. Check the orbit lines and labels on the system map.

**P1 review — Godot 4.8, small system.** At P1 both moons were still round, with seeded terrain: dark, rough and cratered on Phobos, lighter and smoother on Deimos. Mars is overhead at the equator at **0° longitude on Phobos and 60° E on Deimos**. Use these as the near-side centres when placing landmarks. To frame Mars near the horizon instead, start around 70° E on Phobos and 17° W on Deimos. The rotation periods are stored in hours, not rounded to the minutes in the table. If the mass or orbit changes, update the spin period too.

- **Tested:** both systems load. The equatorial orbits and near-side directions hold at sampled times out to 100,000 revolutions. Over one minute at the dusk viewpoint Phobos descends and Deimos climbs. Mars spans about 42° and 17° respectively from the two low viewpoints. The flight map shows both labels and orbit lines.
- **Existing Mars trip:** after redocking, Stork’s low point fell from 38 km to the top of the air (28 km) during the long wait for Earth. Time warp correctly slowed to 4×. For a return from Mars more than two days away, the guide now plans a circularising burn at the high point if the low point is below 50 km and the apsides differ by more than 10 km. It keeps the departure date and leaves the warp limits alone. The parking check, the Mars round trip through parachute descent and the Stork trip to the Moon and back passed. This is not a guarantee for every parking orbit or departure date. The broader checks are recorded in P7.
- **Explorer:** run `game/world/first_planet.tscn`. Hold **Shift** and press **1** for both moons at dusk, **2** to approach Phobos, **3** to look back at Mars, **4** to approach Deimos or **5** to look back at Mars. Each resets the clock to a fixed instant and pauses it; use `.` to advance time and `,` to slow it. The dusk view uses a 40° lens; the other views restore the scene’s normal 62°. Plain number keys are unchanged.
- **Visual check:** at first local sunset switched off the light on distant terrain too. Distant spheres and terrain now use their own computed sunlight independently of local shadows. `tools/review_mars_moons.gd` checks both disks against the surrounding sky and captures the five views and flight map in Forward+. Give each comparison a new name. The first row shows the Martian sky and the map; the next two show Phobos and Deimos, approach on the left and looking back on the right.

![P1: the two moons at dusk, their orbits, and Mars from each moon](docs/images/mars-moons-p1.jpg)

##### P2. Irregular shapes shared by terrain, collision and map

- [x] **P2.1** Add an optional base shape to `IgnTerrainDef` and the C++ terrain model: three semi-axes, broad seeded distortions and a few editable flattened faces. Keep a sphere as the default, and the reference radius for orbital calculations. Apply ordinary layers, paths and stamps on top. Verify unchanged heights on existing worlds.
- [x] **P2.2** Include the full shape in terrain bounds, chunk selection, ground queries, collision and altitude above ground. Sample the tips, short axes and deepest hollows. Check for missing ground, floating rocks and sudden changes as detail levels switch.
- [x] **P2.3** Give the map and distant view the same coarse silhouette and major basins. Keep the old shaded sphere for ordinary planets. Compare it with the flight view at matching orientations, including the transition to detailed terrain.

**P2 review — selected the middle row for both moons.** In each row the left three are Phobos and the right three Deimos, seen from the Mars-facing end, east side and north pole. Each is shown at the same scale relative to its own reference radius. The first row was too regular. In the last row both moons had sharp cut ends. The middle Phobos keeps a long sloping flank and a blunt, uneven end; the gentler cuts on Deimos give it a rounded triangle seen from the pole. The neutral material makes the outlines easy to compare. These are the actual Godot map meshes, not an artist’s reconstruction.

![Three shape trials for Phobos and Deimos, selected row in the middle](docs/images/moon-shapes-p2.jpg)

**Editing.** In the terrain resource’s *Base shape* group, set all three semi-axes in metres (X, north, Z) to enable the shape. A zero axis restores the sphere. Longitude turns the long X axis east; it points at Mars on each moon. Distortion in metres and the seed control broad relief. Each face is a `Vector4`: latitude and east longitude of the plane normal in degrees, distance from the centre in metres, then rounding width in metres. These angles are body-fixed, not relative to the long axis. Phobos uses six planes, Deimos four. Gravity and orbital speeds still use the table’s reference radius.

**Shared ground.** The ellipsoid, broad noise and rounded cuts set the starting height, then the existing layers, paths and stamps act on that surface. The rendered terrain, solid chunks, rock positions, height above ground and map pins use that ground. Coasting now tests the rotating terrain on these bodies rather than treating the reference sphere as solid. The distant view and map share a closed coarse mesh including major crater relief. Fine detail, local digging and overhangs are not reproduced on that mesh. A spherical sunlight cutoff caused a black wedge on Deimos; the new airless shapes use the actual surface normals instead.

![P2 flight views and the system map at the P1 viewpoints](docs/images/mars-moons-p2.jpg)

**Tested.** All 158 simulation-core tests and 17 focused Godot tests passed. Checks include the disabled shape, relief bounds, rocks, a deep crater, three mesh resolutions, and contact during coasting inside and outside the reference sphere. In Godot, a 10° grid located the sampled high and low points on each moon. At those points, the tips, one side and both poles, ground rays, map radii and altitude agreed; Jolt hit the ground within 25 cm of the expected height at all 14 sites. Existing Earth, Moon and Mars checks passed in the selected tests. The full campaign and old saves remain P7 work.

**Forward+ comparison.** Flight on the left, map on the right at the same camera position, rotation and time. The silhouettes agree; the map deliberately has much less surface texture. Both disks stayed visible at sampled apparent radii of 5, 3.1, 2.9 and 2.4 pixels and on the way back across the 3-pixel switch. To repeat, use `tools/review_moon_shapes.gd` at 1920 × 960 for variants and `tools/review_mars_moons.gd` at 1280 × 720 for flight. With the latter, append `match` after a new comparison name for matched views and the distance check.

![Phobos and Deimos: detailed flight terrain on the left, map mesh on the right](docs/images/moon-map-p2.jpg)

##### P3. Phobos — the fractured moon

- [x] **P3.1** Place Stickney on the Mars-facing side. Try a basin about 4 km across with a broken rim, terraces and a smaller crater inside. Choose a viewpoint on the floor where the broken rim frames Mars. Check the rim, floor and approach against the terrain mesh.
- [x] **P3.2** Add the Claw Marks: long, nearly parallel grooves that cross or fade under debris. Try the existing `IgnTerrainPath` first; add a fracture profile only if it is needed. Keep a quieter Rubble Sea nearby for landing.
- [x] **P3.3** Compare dark graphite and rusty brown rock, pale fresh exposures and coarse rubble under low and high sunlight. Keep the main grooves readable from orbit and the landing area clear of large hazards.

**Initial P3 review — selected the middle row for depth and palette.** This comparison predates the rim revision. Left to right: lower and higher sunlight from the same orbital camera, then Mars from 1.7 m above the floor. The shallow graphite version (798 m) lost the rim under high sun. In the deepest, rustier version (1,368 m) the rim hid too much of Mars. At 1,140 m below the original centre surface, the pale broken ridge just overlaps the planet, and the rusty fines separate the graphite rock and exposed walls. These are game-scale choices, not measured topography.

![Stickney depth and palette comparison: shallow graphite, selected mixed rock, deep rust](docs/images/phobos-profiles-p3.jpg)

**Stickney rim revision.** The first rim looked like a raised arena. Keep the 1,140 m centre excavation but cut the bowl into the local slope instead of building up the low flank. The nominal added lip is 7.5% of depth, down from 22%; only short, displaced shelves survive. The north route and secondary impact remain. [Before and after](docs/images/stickney-before-after.jpg) · [Six orbital angles and lighting checks](docs/images/stickney-rim-p3.jpg) · [Original P3 views](docs/images/phobos-p3.jpg).

At 6° S, 78° W the west rim is now 696 m above the floor instead of 1,098 m. Across 72 radial profiles, sampled every 20 m from 600 to 2,700 m out, the 95th percentile of absolute radial slopes fell from 58.9° to 43.9°. Some local scarps remain steep. The route from the Rubble Sea is unchanged.

**Explore in the small system.** In Explorer hold Shift and press **6** for the orbital view, **7** for a 98 m pass along the middle trench, **8** for the Rubble Sea approach or **9** to look up at Mars from Stickney. Below: the orbital view at two sun angles, trench and approach, then the inner impact and the view from the floor.

![Phobos in Godot: Claw Marks, Rubble Sea, revised Stickney and Mars](docs/images/phobos-refined-p3.jpg)

- Stickney is centred at **6° S, 52° W**. The new `Terraced Crater` stamp has a nominal 2 km radius, slumped benches, a broken lip and an open sector pointing north at zero turn. A separate 300 m radius impact lies west of the viewpoint. Five `IgnTerrainPath` rifts run east, tapering out in places under debris. The existing rift profile worked with shorter-scale wall noise on small bodies. Two later impacts interrupt a bank.
- Land at **25° N, 52° W**. The Rubble Sea has a level, rock-free central radius of about 180 m. Head south along 52° W through the gap, not over the terraces. Sampling every 0.1° gave a 2,438 m route, a 647 m drop and a steepest sampled grade of 28.1°. The walker stood at the landing site, partway down and on the floor. Robin settled in a 15 m drop with legs deployed. This is not an end-to-end traverse or a transfer from Mars.
- **Initial P3 checks.** All 160 core tests passed, including a regression for a near-centre terrain chunk that could stall the orbital view. Godot checked both systems, the shortcuts, all five trench depths and the descent. Map positions, ground queries and Jolt collision agreed at six new sites (bed, inner impact, rim, ramp, landing site and trench) within the 25 cm collision tolerance.
- **Repeat.** Run `tools/review_phobos.gd` with Forward+ at 1280 × 720 and a fresh image name after `--`. Append `profiles` for the three variants with the current rim, `rim` for six orbital views, or run headless with `-- survey` for the route and slope measurements.

##### P4. Deimos — the dust-covered moon

- [x] **P4.1** Shape broad smooth slopes and the pale Ivory Plains. Give Swift a buried rim and level floor; make Voltaire sharper with bright exposed material. Keep the plains free of dense small craters and grooves.
- [x] **P4.2** Compare warm grey, dusty beige and muted violet-brown ground with bright downhill streaks and a few exposed dark outcrops. Choose a high viewpoint where the curvature of the horizon is conspicuous.

**P4 review — the small system.** In Explorer use **Ctrl + 1–6** in the order shown: orbit, the landing site on the Ivory Plains, Swift, Voltaire, the Ivory Overlook on foot and the view 180 m above it. From the last position the horizon curves below Mars, with Swift just beyond the ridge. [Compare six lookout positions](docs/images/deimos-lookouts-p4.jpg).

![Deimos in Godot: orbit and plains, Swift and Voltaire, on the overlook and above it](docs/images/deimos-p4.jpg)

**Two different impacts.** Swift (9° N, 114° E) has a level fill, a low northern rim buried in the plains and a crescent of darker rock to the south. Voltaire (23° S, 82° E) is a deeper, sharper impact with groups of fresh streaks descending the walls. These streaks are a surface treatment, not trenches. Both map and flight materials take their locations from the terrain stamps. The plains and Swift use the same editable `Infilled Basin` profile. The positions and scale are artistic choices.

**Palette — middle row.** Warm grey lost some contrast with the pale slides. The violet-brown version made the deposits stand out but coloured nearly the entire disk. Dusty beige keeps the plains light, with darker outcrops and bright exposed material at Voltaire. Camera, light and terrain seed are fixed down each column.

![Warm grey, dusty beige and muted violet-brown in orbit and at Voltaire](docs/images/deimos-palettes-p4.jpg)

**Matched views.** Phobos left, Deimos right. In the 1280 × 720 viewport, sampled widths were 749.4 and 749.0 pixels, with the Sun at 45.26° in both views. The middle row is the same capture in greyscale. Deimos has two broad impact features and an otherwise quiet surface instead of repeated grooves. The last row compares the moons at 1.7 m, looking in the same local direction with the Sun at 35.19°.

![Phobos and Deimos: same lighting in orbit, greyscale and on foot](docs/images/moons-p4.jpg)

**Landing and climb.** Start at **30° N, 106° E** in the centre of the Ivory Plains. The inner 136 m radius is reserved for touchdown. The direct eastward climb reaches 40.6°. Instead go via **41° N, 127° E**, then **41° N, 138° E**, then south to **27° N, 137° E**. Sampling these legs at no more than 0.1° intervals gave 1,791 m of travel, 438 m of net height gain and a maximum along-route slope of 26.6°. This is a ground survey, not a complete crew traverse.

**Checks.** All 161 core tests and 16 focused Godot tests passed. Robin settled after a 15 m drop on the plains, and the walker stood at all four route points. Six new Deimos sites passed the map, ground ray and Jolt collision checks (25 cm collision tolerance). The checks also covered both systems, the existing Phobos sites and all six new shortcuts. A transfer from Mars and a full traverse were not tested here.

**Repeat.** Use `tools/review_deimos.gd` with Forward+ at 1280 × 720 and a new sheet name after `--`. Append `palettes`, `lookouts` or `pair` for each comparison. Use `-- survey` headless for the routes and crater profiles.

##### P5. Landmarks worth visiting

**Name the formation after seeing it, not the other way round.** Phobos should look fractured and exposed; on Deimos the same kinds of rock should look half lost in dust. Preserve the P3 and P4 silhouettes and leave stretches of empty ground, especially on Deimos. Most new detail should become apparent on descent or on foot. The eight sites below are candidates, not a quota. Their names, locations and trial sizes are game design choices, not claims about real geography.

###### P5.1 — Shared geological formation system

- [x] Generate irregular rock masses from a repeatable seed. Share the generator between moons, with controls for scale, fracture, weathering, burial and debris density. Compare the same rock exposed on Phobos and partly buried on Deimos.
- [x] Use solid terrain for large formations and seeded scatter for loose fragments. Blend the bases into the ground. Let slope and local relief guide placement: expose bedrock on steep faces, collect fragments below them and settle dust in hollows. Avoid repeated outlines, even spacing and symmetry.
- [x] Allow a few hand-picked locations and seeds for exceptional formations, using the same rules as the surrounding terrain. Protect the Rubble Sea landing area and north descent into Stickney, and the Ivory Plains landing area and northern climb to the overlook.

**P5.1 review — same seed, different exposure.** Two unnamed examples are in the small system. In Explorer use **Shift + 0** on Phobos and **Ctrl + 0** on Deimos. Plain **0** still goes to the cave. These are reference formations, not the Monolith or Sleeping Giant.

| Reference | Phobos | Deimos |
|---|---|---|
| Site | 8° N, 72° E | 5° N, 130° E |
| Fracture / weathering | 0.90 / 0.13 | 0.28 / 0.88 |
| Burial / debris density | 0.26 / 0.92 | 0.67 / 0.21 |
| Rise above the original surface at the centre | 19.22 m | 8.32 m |

Both use seed 427, a 21 m long half-axis, breadth ratio 0.72, full height 29 m and turn 71°. The generator cuts inclined faces into a solid mass and tapers the breaks. The weathered version rounds the edges and blends the foot into the surrounding dust. Compare from above, at 1.7 m and looking up from the downhill side. The left column is Phobos, the right Deimos.

![Same seed on Phobos and Deimos: aerial view, walking height and downhill contact](docs/images/outcrops-p51.jpg)

**Authoring.** Append an `Outcrop` stamp after the terrain it should sit on. `size` is the long horizontal half-axis; `height` includes the embedded part. `search_radius` of zero uses the authored coordinates. A positive radius scores up to 20 repeatable candidates including the centre: fresher blocks favour slopes, more weathered ones favour gentler ground and hollows. Cover increases in depressions. Seeded fragments favour the downhill side and use the existing solid stone meshes. The moon’s `rock_reserves` entries are latitude, east longitude and clearance in metres. They exclude outcrops and their debris aprons along the established routes, in addition to the existing landing clearances. A blocked fixed site or an exhausted search yields no formation.

**Checks.** All 163 core tests and 16 focused Godot tests passed. The core checks include an embedded base, ray contact, triangle intersections at 0.5, 1 and 2 m cell sizes, deterministic placement and debris, and rejection inside reserves. On both moons the centre, flank and walking viewpoint passed the ground, map and Jolt checks (25 cm collision tolerance). The walker stood at both viewpoints. The two touchdown tests and the earlier route samples still pass. Continuous traverses, clearance around the named landmarks and their final selection belong to P5.4.

**Repeat.** Run `tools/review_outcrops.gd` in Forward+ at 1280 × 720 with a fresh sheet name after `--`, or use `-- survey` headless to compare the terrain with and without the outcrops.

###### P5.2 — Phobos: exposed rock and collapse

- [x] **The Monolith.** One broad, split boulder with an inclined face, a broken toe and a smaller detached fragment. The centre rises 62.9 m above the original ground. Its full 94 m height includes buried rock.
- [x] **Stickney Debris Fields.** Seven blocks below the west wall and six in the south, with long diameters of 8–42 m before burial. Smaller, seeded fragments collect preferentially downhill. The two falls are separate, leaving the north descent and most of the bowl clear.
- [x] **The Chasm.** A wider, deeper stretch of the middle Claw Mark between 25° and 35° E. The new cut follows the old one rather than adding both depths. Two masses emerge on the north bank. A slide from the south carries three blocks partway across the floor. There is no bridge.
- [x] **The Broken Shelf.** The uphill end disappears into Stickney’s east wall. Increasing burial from 0.42 to 0.61 shortened the unsupported lip while leaving a walkable pocket below it.

**P5.2 review — small system only.** From orbit the crater and grooves still dominate. The new sites are for low passes and walking. All four go forward to the P5.4 scale and gameplay review; these Explorer views are not navigation markers.

| Explorer: Ctrl + Shift + | Formation | Site or anchor (latitude, longitude) | Seeds |
|---|---|---|---|
| 1 | Monolith at eye height | 29.2° N, 68.6° W | 611, 616, 618 |
| 2, 3 | West and south rockfalls | 1.8° S, 61.6° W; 12.18° S, 45.92° W | 710–716, 730–735 |
| 4, 5 | Chasm from above and below the collapse | 12.95° S, 29.5° E; 14.3° S, 30.85° E | cut 318, slide 541, blocks 647, 651, 653–655 |
| 6, 7 | Broken Shelf in profile and on approach | 2° S, 44° W | 633 |

At **Ctrl + Shift + 7**, release the modifiers, press **Enter** and walk straight uphill for about 20 m. Look north along the underside. The view starts outside the overhang because entering walking mode directly above the lip places the walker on the roof.

![Monolith from above and below, west and south rockfalls, Chasm and collapse, Broken Shelf and shelter](docs/images/phobos-p52.jpg)

**Measurements.** The trench floor at 12.95° S, 29.5° E is 68.1 m below the original groove. At 14.3° S, 30.85° E the slide restores 39.6 m of the 69.4 m cut before adding the fallen rock. The earlier low pass at 9° S, 18° E is unchanged. On the sheltered slope at 2° S, 44.416° W there is about 3.5 m of rock clearance above a 1.7 m eye height.

**Checks.** All 17 focused Godot tests passed (459 checks). All 22 new blocks were accepted. Map height, ground rays and Jolt agreed at the Monolith, both rockfalls, the slide and the shelf top. The walker reached the shelter from view 7 and the underside matched the collision mesh within 25 cm. Both moon touchdown tests and the existing route samples passed. Continuous traverses and jetpack clearance remain for P5.4.

**Repeat.** Run `tools/review_phobos_sites.gd` in Forward+ at 1280 × 720 with a fresh sheet name after `--`. The sheet uses Explorer views 1–6 plus an overhead Monolith view and a camera under the shelf. The Phobos-only talus rule uses seed 729 and the same downhill mask as the fine fragments.

###### P5.3 — Deimos: burial and dust accumulation

- [x] **The Sleeping Giant.** A weathered ridge on the western approach to the Ivory Plains. Its 224 m full length includes two buried ends. The exposed ridge is about 185 m long at the 1 m contour, with 29.5 m showing at the centre and a peak of 31.4 m along the sampled axis. The low end fades into the slope.
- [x] **The Dark Islands.** Four outcrops on the eastern and southeastern margins of the plains. Their centres rise 4.4–18.5 m above the dust. The first pass buried their colour as well as their bases. The surface shader now lets exposed rock show through a pale deposit, with more dust on level shoulders than on steep faces. The landing area stays open.
- [x] **Voltaire Falls.** Two sparse trails of nine solid fragments in total beneath the bright slides on the northwest wall. The trails follow the existing streaks, roughly 126° and 150° counterclockwise from local east. Rock rises 1.6–7.7 m at the fragment centres. The rays and the crater profile outside the fragments are unchanged.
- [x] **The Buried Crater.** An infilled depression 420 m across away from the plains. The bed is only 10 m below the original centre. Three disconnected pieces of the lip emerge; low-angle light reveals the depression without a second dark crescent like Swift’s.

**P5.3 review — small system only.** Swift and Voltaire still dominate the orbital view. All four new sites go forward to P5.4. Explorer shortcuts are paired: a wider view followed by a closer one. The coordinates below are formation anchors, not camera positions or new navigation markers.

| Explorer | Formation | Site or anchor (latitude, longitude) | Seeds |
|---|---|---|---|
| Alt + 1, 2 | Sleeping Giant | 29.6° N, 89.9° E | 832 |
| Alt + 3, 4 | Dark Islands | 24.1° N, 116.85° E (largest) | 843, 848, 852, 855 |
| Alt + 5, 6 | Voltaire Falls | 17.67° S, 78.15° E; 19.45° S, 75.57° E | 861–869 |
| Alt + 7, 8 | Buried Crater | 20° S, 5° E | basin 872, lip 873–875 |

![Deimos: the Sleeping Giant, Dark Islands, Voltaire Falls and Buried Crater, each from two distances](docs/images/deimos-p53.jpg)

**Checks.** All 18 focused Godot tests passed (520 checks). The placement system accepted all 17 new outcrops. Map heights, ground rays and Jolt collision agreed at samples on all four sites. The walker stood at the three new eye-height views. Both moon touchdown tests and the northern climb samples passed. Continuous traverses and jetpack clearance remain for P5.4.

**Repeat.** Run `tools/review_deimos.gd` in Forward+ at 1280 × 720 with a fresh sheet name followed by `sites` after `--`. Omit `sites` for the original P4 views.

###### P5.4 — Visual and gameplay review

- [x] Compare every candidate with the P5.1 terrain at four distances with fixed lighting and camera settings. Check scale against Lin and Robin.
- [x] Sample collision, climbing, footing and jetpack clearance at each formation, enter the shelf shelter, retest touchdown and traverse both established routes continuously.
- [x] Identify the region in an orbital view, test a local touchdown, then travel on foot to a confirmed sightline and mark the viewpoint on each moon. The orbital review and landing are separate checks, not a flight from orbit.
- [x] Decide what to retain, document the evidence and shortlist navigation destinations. The anchor coordinates and terrain seeds in P5.2 and P5.3 remain unchanged.

**Decision: retain all eight; name four in navigation first.** No new structures, marker geometry or enlargement for orbital visibility. Use Stickney and the Claw Marks to recognise Phobos, and Swift, Voltaire and the Ivory Plains to orient on Deimos. The small formations reward a descent. A destination should lead to a useful viewpoint or entrance, not the top of a rock.

| Site | Decision at player scale | Navigation recommendation |
|---|---|---|
| Monolith | Keep the slant, split face and broad foot. Clearly distinct from a pillar, especially against Mars. | **Monolith lookout** on the Rubble Sea side |
| Stickney Debris Fields | Keep both falls. The west deposit reads as isolated blocks on a steep slope; the gaps matter more than the count. | Leave as incidental terrain |
| The Chasm | Keep the asymmetric cut and partial fill. The low pass shows the constriction better than the orbital view. | **Chasm approach**, not the unstable-looking slide |
| Broken Shelf | Keep the more deeply embedded P5.2 version. The uphill shoulder carries the ledge; the downhill pocket can be entered. | **Shelf approach**, outside the lip |
| Sleeping Giant | Keep the low, uneven ridge. One end disappears into dust; no figurative outline is needed. | **Giant viewpoint** on the plains side |
| Dark Islands | Keep the P5.3 exposed faces and pale shoulders. Useful for orientation from the landing area. | Personal lookout on the plains; no separate pins on the four rocks |
| Voltaire Falls | Keep both thin trails. The bright streaks, not the loose fragments, remain the main feature. | Use Voltaire as the regional landmark |
| Buried Crater | Keep the faint dip and disconnected remnants. At eye height it nearly disappears; grazing light is the clue. | Leave unmarked for discovery |

![Walking scale, Phobos on the left and Deimos on the right](docs/images/scale-p54.jpg)

**Matched captures.** Open the [Phobos pairs](docs/images/phobos-p54.jpg) and [Deimos pairs](docs/images/deimos-p54.jpg) at full size. Rows follow the table for each moon. Across a row the pairs are orbit, approach, low pass and ground. Left is the earlier terrain, right the retained terrain. Each pair shares latitude, longitude, height **above local ground**, heading, pitch, field of view and time. This avoids burying the camera inside the old Chasm wall or crater floor. The comparison disables the new formations on a copy of the system in memory; both halves use the current renderer. The suited resident and parked, legs-down Robin stage are game models at native scale. They are references, not permanent objects or proof of safe landing on the slopes.

**Traversal and discovery.** At normal sprint speed, with no position jumps, the walker reached the floor of Stickney via the northern breach and the Ivory Overlook via the northern climb. Both runs finished within 3 m horizontally of their endpoints. Separate flight tests started Robin 15 m above Rubble Sea and Ivory Plains with a 0.5 m/s descent. Both settled, and the pilot exited and travelled continuously on foot. Automated steering used known coordinates; this verifies visibility and access, not whether an unfamiliar player would find the route unaided.

| Test waypoint | Walking position (latitude, longitude) | Eye to landmark |
|---|---|---|
| Monolith lookout | 28.779° N, 66.432° W | about 160 m |
| Dark Islands lookout | 27.362° N, 111.133° E | about 230 m |

These are representative test-agency personal marks, not changes to a player save. The exact stop varies with touchdown and footing; the second lookout ranged from 230 to 244 m from the rock across runs. At each stop the terrain ray reached the intended rock within 1 m of its sampled crown. The Destinations panel marked the walker’s actual position, selected it on foot and the catalogue preserved the mark through an in-memory write/read. The following views revisit the two sightlines without guidance markers.

![Orbital context and walking sightlines: Phobos above, Deimos below](docs/images/lookouts-p54.jpg)

**Movement limit for P6.3.** The test walker climbed a surveyed 10 m uphill line on six formations and 5 m on the two small blocks at the west rockfall and Voltaire Falls. On the longer trials a step over those two crests could carry the walker off the rock in low gravity. Do not treat them as flat stopping points. From settled footing, an equipped test walker cleared 9 m vertically at each site after 1.5 s of held jump. The ordinary player was not given a jetpack. The separate shelf walk checks the roof against Jolt; a powered ascent under the lip is not a safe route.

**Regression.** 24 focused Godot tests passed (614 checks). The Destinations menu test now verifies all five terrain bodies by ID instead of assuming the three pre-expansion bodies. Both continuous route runs and both discovery runs passed separately.

**Repeat.** Run `tools/review_moon_sites.gd` in Forward+ at 1280 × 720 with `-- phobos fresh-name`, `-- deimos fresh-name` or `-- lookouts fresh-name`. Run `tools/traverse_moons.gd` headless with `--fixed-fps 15`, then `-- phobos route` or `-- phobos discovery`; repeat with `deimos`. The fixed frame rate batches eight 120 Hz physics ticks per frame without changing movement speeds.

##### P6. Travel, landing and low-gravity exploration

- [x] **P6.1 — Satellite selection and capture.** The burn panel lists terrain-bearing children of the current planet. Around Earth this remains the Moon; around Mars it offers Phobos and Deimos. The guide checks parentage, uses a six-hour planning window for the two local transfers and preserves an existing plan when a request fails. The planner shortens approach steps for narrow reference spheres, refines the miss distance more tightly and never reports an apsis in another body’s frame.
- [x] **P6.2 — Descent and return.** The guide brakes relative to the rotating ground, deploys legs and transitions to local terrain following. The manual countdown also checks slow falls from 1.5 m/s with a descent rate of at least 1 m/s. An encounter lead of 100 s leaves time to slow warp before entry. The surface map tests check rotation, selection, bearing, distance and preservation of the existing rendezvous target and burns. After a landing, climb vertically and coast back to a bound Mars orbit rather than trying to circularise outside the moon’s boundary.
- [x] **P6.3 — Movement.** A normal jump on these two moons targets 0.60 m. Run + jump retains the original impulse. The walker can step down a small crest without snapping across a gap. A fitted pack fires after 0.35 s of held jump in the air; releasing it brakes towards a 1.5 m/s sink. It is still optional and off by default. Earth and the Moon retain their previous jump behaviour.

![Burn panel and Phobos encounter from a 52 km equatorial orbit of Mars](docs/images/mars-moon-transfer-p6.jpg)

**Orbit survey.** Local heights below are measured from the reference sphere unless labelled clearance. The terrain scan sampled a 2° grid and is not an exact bound. The entry radii are 7.847 km and 9.847 km from the respective centres; leaving uses the existing 5% hysteresis. The real-size system is unchanged.

| Small system | Phobos | Deimos |
|---|---:|---:|
| Reference radius | 4.50 km | 2.50 km |
| Highest sampled terrain | 1.530 km | 0.546 km |
| Entry boundary above datum | 3.347 km | 7.347 km |
| Guide clearance floor above datum | 1.70 km | 0.85 km |
| Planned encounter altitude | 2.25 km | 2.20 km |
| Arrival strategy | Brake on entry, descend directly | Circularise near periapsis, then descend |
| Vertical departure speed target | 55 m/s | 38 m/s |

At 2.2, 2.5 and 3.0 km the six initially circular equatorial trials per moon used both directions of travel. Every Phobos trial struck terrain or changed reference before one nominal period. This rules out relying on those orbits, not every mathematically possible orbit. All six Deimos trials lasted four nominal periods. A separate **powered Deimos capture** reached about 1.58–2.31 km; over the next four nominal periods (400 samples), minimum sampled terrain clearance was about 912 m and maximum altitude 2.49 km. From there the orbital departure planner predicted a Mars periapsis of about 40 km.

**Flight review.** Robin’s separated lander started with 1,500 kg of fuel in a circular, prograde, equatorial 52 km orbit of Mars. The fixture supplies that starting state; after that it operates the map, flight guide, pilot and walker. Each trip included a powered landing, exit, a short walk, reboarding and launch. Normal and warped refer to both reference crossings, not the entire cruise. Fuel is in-game propellant, not a guaranteed budget for other craft or departure phases.

| Destination | Crossings | Fuel at touchdown | Fuel back at Mars | Used | Mars periapsis on return |
|---|---:|---:|---:|---:|---:|
| Phobos | 1× | 1,286 kg | 1,239 kg | 261 kg | 189 km |
| Phobos | 4× | 1,299 kg | 1,251 kg | 249 kg | 189 km |
| Deimos | 1× | 1,245 kg | 1,213 kg | 287 kg | 549 km |
| Deimos | 4× | 1,245 kg | 1,213 kg | 287 kg | 549 km |

**Limits.** The guide found irregular ground near 0.57° N, 117.03° W on Phobos and 0.12° S, 122.01° W on Deimos in the normal runs. A slight change in approach changed the landing spot. The settled centre of mass was about 3.2–3.4 m above local ground, even though the Phobos landing was approximately 337 m below datum. Surface flags provide directions, not automatic landing targeting. The return ends in a bound orbit above the atmosphere, not the original parking orbit or a rendezvous. Flight checks used automated game controls, not a blind manual playthrough. Selecting departure orbit, choosing a lander with enough fuel and arranging any subsequent rendezvous remain player decisions.

**Movement review.** At Rubble Sea and Ivory Plains respectively, taps reached 0.60 m and returned in 4.49 s and 5.88 s. A short running launch carried the walker about 307 m and 495 m before landing after 44.4 s and 74.9 s. Curvature and relief change the flight from the level-ground estimate. With a test pack, holding jump for one second produced peaks of about 3.7 m and 3.5 m and a return in about 4.3 s and 4.2 s. These are samples, not guaranteed trench clearance.

**Repeat.** See [the controls](docs/playing.md#from-mars-orbit-to-phobos-or-deimos). Run `tools/review_satellites.gd` with `-- survey`, `-- phobos`, `-- deimos`, either moon followed by `warp`, `-- deimos coast`, or `-- jumps` headless. Use `-- phobos map fresh-name` with graphics for the panel capture. The core suite passed 163 tests; the focused Godot run passed 30 tests (925 checks), including the Earth–Moon round trip. Save compatibility and broader performance work remain in P7.

##### P7. Current saves, performance and regression checks

- [x] **P7.1 — Current build only.** In development we do not require pre-expansion saves to load. Check the current trips through real save files, including crew, plans, navigation and surface changes. Compare Mars trajectories with and without its satellites, starting from the same state.
- [x] **P7.2 — Regression and performance.** Run the core and Godot checks, including the small and real-size systems, the Earth–Moon and Earth–Mars returns, and a matched pre-P1 performance comparison.
- [x] **P7.3 — Record the retained configuration.** The two moons belong to the small system only. Adding them to the real-size system would be a separate decision.

**Save and flight review.** From Robin’s 52 km Mars orbit, each flight saved and reloaded after planning, on the outbound coast, after touchdown, outside the lander and again on ascent. All ten checkpoints passed and both ships returned to bound Mars orbits. The checks use the flight save service in isolated test slots, not an old player save. They compare the permanent vessel ID, reference body, position and velocity components (within 1 cm and 1 cm/s), fuel, crew, guide, leg state, ship and walking waypoints, and the engine craters including location, radius, depth and soot. The planned encounter must still clear the terrain and its predicted low point must agree within 1 cm. In the sampled runs Phobos’s exhaust crater grew from 2.26 to 3.61 m radius and Deimos’s from 1.61 to 3.42 m. The active guide now saves the next correction deadline as well as the number of corrections. Loading still deliberately starts at 1×; the test requests cruise warp again.

**Effect on existing Mars flights.** Four nominal periods at 52 km with the same starting conditions and 400 samples stayed within 0.1 m of that altitude in the four-body control. With both satellites present the range was 51.940–52.075 km, still clear of the atmosphere. Applying identical transfer burns gave a single Mars leg in the control, and Mars → intended moon → Mars flybys in the expanded system before capture. This does not make arbitrary eccentric orbits safe over a long wait; keep the return-window parking check in P1.

**Regression results.** All 163 core tests passed (668,957 assertions). The full Godot run completed 140,284 checks: **394 tests passed, 2 failed**. The small and real-size system checks, Earth–Moon and Earth–Mars round trips, Mars parking burn, both moon approaches and landings, waypoint, rock collision, walking and jetpack tests passed. The aircraft aileron test now checks the documented 50 ms partial deflection and subsequent full throw instead of expecting full travel immediately. A Skylark nose-wheel settling failure in the initial run did not recur in the isolated retest or final full run.

**Outstanding, independent of the moons.** `test_brake_chute_approaches` and `test_brake_chute_field` failed the Raven Mk II controlled-touchdown check. The approach cases reached 5.13–5.17 m/s downward and the field case 5.05 m/s, above the 5.0 m/s limit. Both failures reproduced on `032896a`. Keep the aircraft physics and threshold unchanged for separate investigation. The moon review is complete; the full game suite is not green.

**Performance review.** Pre-P1 is revision `032896a` with its own native extension. Godot 4.8 Forward+, Windows, RTX 4070, 1280 × 720, 100% viewport scale, VSync off. Use medians of three separate launches per version with imported assets. Baseline and candidate runs were interleaved. Headless regression tests also ran on the machine, so treat small timing changes as noise, not a claim of speedup. Startup is Godot elapsed time through the first rendered menu frame, not installation or asset import. Map time is toggle through the next rendered frame; repeated time uses three more openings per launch.

| Timing | Pre-P1 | P7 |
|---|---:|---:|
| Startup to menu | 7.15 s | 5.18 s |
| First map open | 22.40 ms | 16.69 ms |
| Repeat map open | 19.24 ms | 20.86 ms |
| Mars dusk, median / 95th percentile | 2.53 / 3.28 ms | 2.58 / 3.10 ms |
| Mars low pass, median / 95th percentile | 11.19 / 16.14 ms | 10.18 / 15.07 ms |
| Phobos low pass, median / 95th percentile | — | 12.44 / 16.50 ms |
| Deimos low pass, median / 95th percentile | — | 3.86 / 5.45 ms |

**Startup fix.** Before optimisation the expanded build took 9.17 s to reach the menu. Twelve terrain rules rebuilt convex hulls for the same six stone meshes. Each world rebuild now prepares six hulls instead of 72. Only the unscaled points are shared. Instances retain their own scale, body and collision shape; the cache goes away at the end of the rebuild so edits cannot retain stale geometry.

**Reproducible views and streaming.** After the terrain reports ready, warm up for 30 frames and sample 150 rendered frames. Use the P1 dusk time (178,680 s, 10° N 140° E, 18 m, 40° lens) and the same direction on the four-body build. Both moon centres were brighter than adjacent sky in every expanded run. For low passes start at 65 m clearance, look east and down, and advance 4 m per frame for 600 m (240 m/s at 60 Hz, not a fixed wall-clock speed). Start on Mars at 10° N 20° E, on Phobos at 29.2° N 73° W and on Deimos at 24.1° N 108° E. All three streamed continuously. After stopping, the time to three consecutive fully ready frames was 2.34 s on pre-P1 Mars, 2.32 s on current Mars, 0.48 s on Phobos and 0.87 s on Deimos. This is full detail, not time to first visible terrain.

**Development trade-offs.** Accept the small repeat-map and dusk differences for this build. Phobos is the heaviest low pass: the median of the three worst frames was 21.48 ms, and the corresponding Mars value was 25.02 ms. Streaming can still hitch; these runs are not a guarantee of a locked 60 fps. Retest on lower-end hardware before release. Navigation still guides to a viewpoint, not a precision touchdown, and the two small rock crests noted in P5.4 remain poor places to stop.

**Final small-system values.** Semi-axes are the foundation before planes, relief and stamps, in engine X/Y/Z order. Both orbits are circular, equatorial and synchronous, with 25° tilt and a 90° ascending node.

| Parameter | Phobos | Deimos |
|---|---:|---:|
| Reference radius / orbital radius | 4.5 / 295 km | 2.5 / 735 km |
| Surface gravity | 0.24 m/s² | 0.14 m/s² |
| Spin period | 1.3625606328 h | 5.3588841225 h |
| Initial mean anomaly | 90° | 150° |
| Semi-axes | 5820 / 3830 / 4560 m | 3120 / 2190 / 2600 m |
| Shape seed / distortion | 137 / 620 m | 231 / 245 m |
| Long-axis longitude | 0° | 60° E |
| Explorer fixed views | Ctrl + Shift + 1–7 | Alt + 1–8 |

**Keep all eight.** [Phobos](docs/images/phobos-p54.jpg): Monolith, Stickney Debris Fields, Chasm and Broken Shelf. [Deimos](docs/images/deimos-p54.jpg): Sleeping Giant, Dark Islands, Voltaire Falls and Buried Crater. P5.2–P5.4 give the coordinates, seeds, paired cameras and navigation shortlist. No change to the real-size system.

**Repeat.** Use `tools/review_satellites.gd` headless with `-- mars`, `-- phobos reload` and `-- deimos reload`. Run `tools/profile_moons.gd` with graphics (`--windowed --resolution 1280x720 --audio-driver Dummy`), passing the same absolute script path to both builds. The profiler prints one JSON record per view and checks both disks when present. Use the core tests and `res://tests/run_tests.tscn` for the regression suites.

#### Villages (implemented)

(`core/village`, `world/villages`, `world/residents/villagers.gd`).

![The village seen from the launch pad, at the well, at night, from above](docs/images/villages.jpg)

- **One plan for everything.** `plan_village(size, seed)` makes streets, houses, small things and fields. The ground uses it for paths, fields and for what may not grow there; the game puts houses in the same places. Nothing is stored.
- **Places by a rule:** about 240 on Earth, on dry, nearly level ground between 7 m and 1,100 m, up to 72° north and south, not on a canyon or volcano, and always the same. Two were placed by hand: **Little Apogee**, 480 m from the launch pad, visible from there, with a track and a signpost; and one at the bay, 3.8 km away.
- **Built like this:** a main street with one well, two or three lanes, 15 to 40 houses of six kinds, one mill that turns, gardens, lamps, and fields around it. Under a village, four fifths of the hills are levelled.
- **Nothing destroys a house.** Houses are solid, and no crater reaches them (`Villages.get_free_radius`). The ground between them can be dug up as everywhere.
- **At night** two thirds of the windows get light, one after the other, and the lamps. From far away and from orbit each village is a point of light.
- **The people:** a minimum of 32 daytime villagers by default, increasing with village size, selected for the village nearest to the camera from 125 ordinary or 94 fox identities. `Crowd` is what they share with those at the launch site (`Spectators`): they walk, wave, speak, watch rockets, are blown away and get up again. Their ways lead along a net of the streets and paths (`find_route`), and whoever is blocked stops for a moment and goes somewhere else. Before, they walked against a wall in about 3 % of the time. They have phrases of their own, gather around a ship that stands in their village ("Is that thing yours?"), and half of them stay at home at night.
- **Measured with the original 14 residents:** a new village takes about 10 ms, spread over three pictures; its people 0.3 ms per picture. 60 pictures per second in the village.
- **Not yet:** houses cannot be entered, and the editor shows only the ground of a village.

**Industry (implemented)** (`Works` in `core/village` and `world/villages/works.gd`). The user wanted villages that stay as they are, with modern touches **beside** them, not between the houses.

![Factory, solar tower, nuclear plant, wind turbines](docs/images/modern.jpg)

| Kind | What stands there | On Earth |
|---|---|---:|
| Factory | A hall of 60 m with a saw tooth roof, offices with solar cells, silos, containers, trucks | about 100 |
| Solar tower | About 280 large mirrors in rings, each turned so that it throws the sunlight onto the top of a tower of 75 m, which shines; two tanks for molten salt, a hall for the generator, a cooler. At night the mirrors lie flat. Only up to 45° from the equator | about 40 |
| Nuclear plant | Reactor with a dome, turbine hall, offices, a stack, transformers on an open apron, two open cooling towers of 62 m with steam | about 50 |
| Wind turbines | Five in a row, 90 m high, that look into the wind; everywhere the same wind as for the steam | about 100 |

- The rule for villages has a value *Industry*: how many of them have some. The works look for level ground beside the village and get a road to its main street. One of each kind was placed by hand near the launch site.
- Like houses, they are solid, and no crater reaches them. At night their windows are lit, and red lights blink on everything high. They are built up to 16 km away.
- All mirrors are one `MultiMesh`; a shader turns them. Building the largest plant takes several pictures, none longer than 1 ms for it.
- Measured: 7 ms of the graphics card for a picture with a whole plant in full HD; a low flight over the coast at 60 pictures per second, 21 ms at worst.
- They have no effect on the game yet. For the economy they could be what delivers parts and fuel.

**Fox villages (implemented).** Under *Villages → People → Fox villages*, the four controls are *Enabled* (on in the playable scene), *Seed* (42), *Summer Count* (9 villages) and *Winter Count* (12 villages). Rank villages by a stable combination of the fox seed and each village’s terrain seed. Take the requested number in each climate, up to the available count. No elevation weights or additional geographical exclusions. Winter means more than 47° from the equator. *Winter Everywhere* changes clothes, not which villages are selected. Selected villages draw from the fox roster with Japanese first names and matching seasonal outfits. The buildings, settlement names, behaviour and map remain ordinary. Switching off restores the ordinary roster.

**Cold villages (implemented).** Beyond 47° north and south the villagers wear winter clothes, and spruces stand between the houses. From about 53° on, snow lies on the ground and the roofs; paths and yards are cleared.

Each cold village has one Christmas tree beside the central plaza (beside the well in older layouts), with ornaments, twinkling lights at dusk and a steady golden star. Once the village snow value reaches 0.3, snowmen made of uneven, hand-packed snowballs with carrot noses stand around the square and along residential streets, clear of paths and doors. The seed fixes their places. These are decorations only, with no collision shapes or gathering points. Villagers still gather around a landed vessel.

**S8b winter check.** The packaged seed-21 adaptive layouts had 218 cold villages with one tree each and 4,510 snowmen across 109 snowy villages. `test_adaptive_winter_scenery` checks repeatable positions and path clearance across the catalogue, then streams a snowy village. [Daylight, street and dusk views](docs/images/settlement_s8b_winter.jpg).

![A village in the snow and its people](docs/images/winter.jpg)

- Men: quilted parkas with a hood and a rim of fur, or a cap with a pompom, thick boots, mittens. Women, designed with the user in four rounds: very thick, fluffy coats with a roll of fur as a collar, and hats of fur that are larger than the head and tilted back, so that the forehead is free; boots of fur or leg warmers. Two of them wear a long, tight coat of smooth cloth instead, with very much fur at its hem and sleeves, and take small steps in it. Wilma and Imani both have buttoned coats. Imani also has a second pink coat with matching fur from collar to hem (`front_fur`). Lotte and Anouk keep their original coats and can also wear short fitted jackets, buttoned for Lotte and fur-fronted for Anouk. Each cold village consistently chooses between the available cuts. Each has **one colour** with light variations: white, black, ginger, pink or light blue; no strong contrasts, no belts, and **no brown**. Their arms are held to the sides. The same 14 people have everyday and winter clothes.
- **Fur is not modelled** (that looked like crumpled paper). The generator makes a smooth shape and says how long the hair on it is, 3 to 15 cm; `fur.gdshader` draws it in 26 layers, in 13 beyond 8 m, and not at all beyond 45 m. All 14 people right in front of the camera cost 3 ms in full HD, from 11 m away about 0.5 ms.
- In cold villages, a nonempty cold phrase list replaces the regular list for that occasion. Cold greetings and landing remarks are supplied; other occasions keep their normal lines until cold alternatives are added.
- Grass, flowers, bushes, broad trees and palms have a limit too (*Farthest From Equator* of a rule), so nothing green grows out of the snow except spruces.

#### Village development roadmap — V and S1–S8 complete, S8b active

**S9 rollout: S8b terrain-first villages are the default.** Normal launches use the existing S8b catalogue and saves. For previous S8 saves use `-- --s8-settlements`; for original saves use `-- --legacy-settlements`. Earlier milestone notes describe the defaults at the time of testing.

##### Phase V — Village population

**Goal.** Make streets feel inhabited and give each village a recognisable cast. Keep the existing pre-generation pipeline: build and inspect complete models before shipping, not a runtime character editor. Retain existing villagers within the totals. Leave named astronauts and launch-site spectators separate. The hairstyle previews in section 6.11 are design references, not extra villagers.

| Available resident pool | Women | Men | Total identities |
|---|---:|---:|---:|
| Ordinary | 75 | 50 | 125 |
| Fox | 75 | 19 | 94 |
| Total | 150 | 69 | 219 |

These are roster targets, **not simultaneous crowds**. Each identity has a summer outfit and at least one winter outfit. Alternative coats do not count as additional people. Start with 32 people outdoors by day in the smallest village, configurable independently of roster size. Retain the nearest-village simulation model initially.

**Appearance.** In each pool, start with three distinct women per hairstyle variation. Make that number configurable. The 25 variations include the original straight layered hair, waves, curls, single braid and ponytail, plus H2–H9: twin ponytails (2), rear braids (1), front braids (2), loose hair over both shoulders (2), side braids (4), side sweeps (4), half-up (3) and twin buns (2). Vary face, complexion, eyes, hair colour, glasses, build, clothing, palette and gait. Avoid near-duplicates and overusing the same look within one village.

**Names.** Use first-name lists larger than the active population, independent of appearance. Assign names without duplicates within a settlement, using its seed and underlying climate, not the *Winter Everywhere* clothing override. The following are starting weights across villages, not quotas for each small group. They apply to people, not settlement names.

| Population | First-name pools and initial weights |
|---|---|
| Ordinary, temperate | English 20%, American 15%, German 20%, Slavic 20%, French 10%, other European 10%, Nordic 5% |
| Ordinary, cold | Nordic (including Scandinavian) 65%, Slavic 15%, German 10%, other European including English, plus American, 10% combined |
| Fox, both climates | Japanese 100% |

**Separation and persistence.** Keep stable internal IDs distinct from display names. Use the village seed to select a repeatable subset without replacement, preserving the same people and their outfit choices on return. Keep the current fox enable switch, seed and separate summer/winter village counts. Fox residents appear only in designated villages, never at the base or in ordinary villages. No differences in behaviour, discovery or map symbols should reveal a fox village in advance.

**V1 implementation.** The resident generator's `HAIRSTYLES` dictionary supplies the original five styles and all 20 parade recipes. `village_slots` counts existing women towards the configurable minimum per style. It reserves stable slots for the rest of the cast. Reuse the established clean-shaven male appearances; do not add new male haircuts or facial hair. The generated catalogue uses a pool-qualified asset stem as ID. It stores the model key, sex, hair key, available or planned coat cuts (original first) and readiness. A coat is never a separate person.

`VillageRoster.build(village_seed, cold, fox, count)` defaults to ready identities only. With `include_planned` it also returns incomplete slots for inspection, with an empty path for each missing season. The `summer_ready` flag exposes the summer model independently; `ready` requires both seasons. A local seeded draw selects without replacement and spreads female styles across the roster before repeating them. Separate draws assign region-weighted, case-insensitively unique names and a coat per ID. Choosing fewer residents takes a prefix of the same list. Use the true climate for naming; winter clothing does not rename residents.

**V7 live integration.** Under *Villages → People*, *Count* sets the smallest village’s daytime population (default 32; zero disables the crowd). With *Scale by Size* enabled, multiply that baseline by the ratio of the village’s residential diameter to the smallest on the planet and round to the nearest person. Use the entire village list, not just loaded sites. Nearby industry does not contribute. The original 238 sites at baseline density ranged from 32 to 53 by day, including 39 at Little Apogee. Disable scaling for a fixed count. Cap at the number of distinct residents in the chosen pool (125 ordinary or 94 fox). *Population Seed* defaults to zero, using the terrain village seed directly. A nonzero value reshuffles the local roster independently of the seed that chooses fox villages. Winter fox women rotate evenly through the three coat cuts. Regional names appear in the Talk hint, but internal IDs and model keys remain separate. *Winter Everywhere* affects clothing only.

The nearest village requests only its selected seasonal models within 1,200 m. Hidden residents are prepared in batches of up to four per frame, then activated together. The usual 700 m visibility threshold and night-time sleeper rules still apply. Leaving a village discards its cast and staging list; obsolete requests are drained without publishing stale models. No resident data is added to the save format.

**Steps and acceptance checks**

- [x] **V1 — Generation rules and names.** Verified 25 styles in both pools, 219 planned identities including 28 existing residents, and all 83 existing seasonal model links. Tested 100 seeds in each pool and climate for repeatability, local uniqueness and regional naming. All 170 existing character generation recipes were preserved.
- [x] **V2 — Ordinary women.** Built 68 new summer models and preserved the seven originals. Three women per style across all 25 styles. Reviewed all groups standing, walking from behind and running in Godot. The parade's *Ordinary villagers / Women / Summer* filter combination shows these 75 models grouped by hairstyle, with sample names from seed 42. All have blinking eyes, long hair and 13 animation clips. Winter partners are covered by V4.
- [x] **V3 — Ordinary men (revised).** Skip new male hairstyles and facial hair. Keep the seven original men and reuse their existing face and hair combinations for 43 additional identities, with existing clothing, colour and gait variations. All 50 men and 75 women have summer models.
- [x] **V4 — Ordinary winter outfits.** Preserved the 14 original winter residents and their alternative coats, and generated 111 matching winter partners. Women keep long hair with full fur or fur-trimmed coats. Men wear the existing quilted parka styles with hoods or small knitted hats. Parade filters use a single sample roster to compare both seasons; O keeps the selected identity. All 125 pairs loaded in Godot.
- [x] **V5 — Fox residents.** The pre-generated pool now contains 75 women (three per hairstyle) and 19 clean-shaven men. Each woman has summer clothes and three winter coats; each man has a summer outfit and winter parka. All 338 models retain fox ears, a moving tail, trousers and fluffy leg warmers. Names come from the Japanese pool. Verified outfit lookup and separation from ordinary populations.
- [x] **V6 — Parade inspection.** Both parades filter by population, sex, season, hairstyle and clothing before instantiating models. The generator supplies outfit metadata for all 678 models. Villager lists show one outfit per identity; press O to change just the followed resident's outfit, retaining the camera and pause state. Leaving that person restores the filtered outfit. Both scenes use an editable area multiplier (default 8), with scaled walking bounds, camera travel, picking and overview framing. Verified roster coverage and both seasonal populations.
- [x] **V7 — Village selection and population limits.** Live seeded populations replace the fixed 14-person cast. Tested count limits, repeat visits, seed changes, summer and winter selection, the fox switch and complete outfit changes. See V7 live integration above.
- **V8 — Street activity (skipped by design).** Keep the current strolling and nighttime behaviour. A nearby landed vessel remains a point of interest that draws villagers to gather around it. Do not add social groups, activity quotas or a limit on how many villagers respond to a landing.
- [x] **V8a — Cold village dialogue.** Completed ahead of V1. In ordinary and fox villages with a cold climate, a nonempty cold list overrides only its own occasion, checked before any fallback to `waving`. Empty lists and a missing cold resource preserve normal phrase selection. Spontaneous remarks and requested replies use the same shuffled rotation. *Winter Everywhere* affects clothing only. Regression tests cover all six occasions, both interaction paths, cold and temperate villages, and rotation through the supplied greeting and landing lines.
- [x] **V9 — Profiling and regression.** Measured 34 live-scene cases and four close-up comparisons. All 42 targeted Godot regression tests passed (89,850 checks), including night and dawn, village selection, repeat visits, conversations, landing reactions, paths, seasonal outfits and hair. No changes to gameplay population limits or behaviour.

**V9 planning decision.** Keep the current 32–53 daytime range. Use **64 active residents** as a conservative planning budget for S7, not a new hard cap. The 80-person cases still met the 16.67 ms/frame target in this run but with little margin. At 94 both fox gathering views exceeded the target; at 125 both ordinary gathering views exceeded it. Test on slower hardware and in busy weather before raising the budget. For larger towns, measure distance-based simulation and rendering before simulating all neighbourhoods at full detail.

**Reference run.** Godot 4.8 Forward+, RTX 4070, 1920×1080 viewport, 4× MSAA, VSync off, clouds and rain off. The largest generated site in each climate (indices 150 and 175) requested 53 people under the default rule. The 14-person cases use the new roster with the former count, not an old executable. For each case allow 45 frames to settle, then time 120 frames each looking down the street and at the gathering ring. Ring placement is a stress fixture, not a simulated ship landing. Crowd logic advances by 1/60 s per rendered frame. Values below are the higher of the two 95th-percentile frame intervals in milliseconds. Do not attribute differences between sites to clothing alone.

| Site and roster | 14 | 32 | Scaled (53) | 64 | 80 | 94 | 125 |
|---|---:|---:|---:|---:|---:|---:|---:|
| Temperate, ordinary | 14.85 | 14.98 | 14.97 | 15.39 | 15.78 | 15.98 | 18.99 |
| Temperate, fox | 15.26 | 15.10 | 15.07 | 15.09 | 15.98 | 17.72 | — |
| Cold, ordinary | 7.94 | 9.92 | 11.86 | 12.33 | 14.52 | 15.65 | 19.21 |
| Cold, fox | 8.50 | 10.95 | 12.23 | 14.11 | 14.94 | 17.06 | — |

**Loading and cost.** At 53 in daylight, cast preparation took 147–222 ms across multiple frames, with the worst individual arrival frame at 26.91 ms. This is a streamed-in village with the crowd reloaded, not cold application startup. Street memory deltas were about 13–21 MiB of Godot static memory and 13–53 MiB of video memory, not total process usage. Cache warm-up and other world streaming can affect these deltas. All 64 fixed route probes succeeded per case; daytime route p95 at 53 was 0.58–0.67 ms per request. At night 26 of 53 were active per site and roster, with street p95 of 8.45–9.47 ms. The crowd callback alone, excluding animation and rendering, peaked at 2.17 ms p95 across the four daytime scaled cases and 6.90 ms p95 at 125.

**Close-up.** With 12 animated long-haired residents within 8 m, hiding fur reduced median GPU time by about 0.49 ms for summer foxes, 1.14 ms for cold ordinary residents and 1.21 ms for cold foxes, compared with the mean of two normal passes. Disabling hair springs had no consistent frame-time effect across the four cases. These are diagnostics, not instructions to disable either effect.

##### Phase S — Settlement expansion

**Decision: Option C, hybrid settlements at multiple elevations.** One central residential cluster contains the main square, well and shops. Add smaller satellite neighbourhoods with houses, gardens and local streets, connected by roads and pedestrian routes. Give each cluster its own terrain patch and allow different elevations from the first placement attempt. Preserve natural slopes and gaps between neighbourhoods so the residential silhouette varies from the air, even without an industrial landmark.

**One logical village.** All clusters share one settlement ID, seed, name, climate, ordinary/fox classification, population pool, discovery record and navigation destination at the centre. Use one connected pedestrian network. Industry remains optional and separate from residential areas. Ordinary and fox settlements follow the same layout and size rules.

**Fresh-game boundary.** Phase S does not require compatibility with pre-S saves. Locations, seeds, identifiers, terrain and layouts may change. Do not implement legacy migration or delete old save files. Start a new game for the new world. Within the new format, generation must remain deterministic and saves must restore residents, discoveries, destinations and landed craft consistently.

**Density (S1a implemented).** The home planet uses **3×** density. On a village scatter rule, `village_density_multiplier` (default 1.0) scales the area-based request before rounding. `village_attempt_limit` (default 4,500) caps attempts per size class, not successful placements. Zero in either setting leaves hand-placed settlements intact. Other listed landmarks retain their 1,500-attempt limit. Terrain and spacing checks still apply, so the original estimate of 714 settlements is not a quota.

**Home planet measurements, seed 21, pre-cluster layouts.** Settlement totals include Little Apogee and the bay village. Works count individual facilities, not industrial villages. At 1×, both the village and works lists matched their pre-change fingerprints. The industry probability remains 60%. S1e increased the fox defaults from 3 temperate and 4 winter to 9 and 12 respectively.

| Density | Attempt limit | Attempts used | Settlements | Works |
|---|---:|---:|---:|---:|
| 1× | 4,500 | 803 | 238 | 302 |
| 2× | 4,500 | 1,606 | 488 | 642 |
| 3× (old limit for comparison) | 1,500 | 1,500 | 457 | 593 |
| **3× (playable)** | **4,500** | **2,409** | **733** | **926** |

**S1a checks.** All 26 terrain tests and 17 targeted Godot tests passed. The 733 settlements still have 32–53 daytime residents each, with 39 at Little Apogee. These are generation and gameplay checks, not the multi-seed performance study planned for S1f.

**Category selection (S1b–S1c implemented).** The five relative weights on `IgnTerrainScatter` normalize to probabilities. Zero disables a category. The system checker reports negative, non-finite or all-zero mixes and the terrain generator skips that village rule without renumbering later rules. A dedicated random stream derived from each procedural site seed selects a category, then independently samples homes, clusters and indicative span in whole metres within its inclusive ranges. The default combined probability of a large village or small town is 30%. The last column shows actual requests for the 731 procedural sites on the current home planet (seed 21), excluding the two hand-placed sites.

| Settlement | Clusters | Residential buildings | Indicative span | Weight | Target share | Seed 21 requests |
|---|---:|---:|---:|---:|---:|---:|
| Hamlet | 1 small | 5–10 | 80–140 m | 8 | 26.67% | 193 |
| Small village | 1 | 11–24 | 140–220 m | 7 | 23.33% | 176 |
| Standard village | 1–2 | 25–44 | 220–350 m | 6 | 20.00% | 141 |
| Large village | 2–4 | 45–74 | 350–600 m | 5 | 16.67% | 117 |
| Small town | 4–7 | 75–150 | 600–1,000 m | 4 | 13.33% | 104 |

`get_villages()` exposes `requested_category`, `requested_homes`, `requested_clusters` and `requested_span_m`. These are requests, not built geometry. Keep `houses`, `size` and population scaling tied to the existing layout until the cluster and population phases. S1b–S1c checks: 28 terrain and 10 targeted Godot tests passed, including range endpoints, repeatability, independent fox selection and unchanged positions and works under a hamlet-only mix.

Cluster counts include the centre. Count homes, not shops, barns, mills or industrial facilities. Span describes the residential layout, not a mandatory circular footprint; coastal and valley settlements can stretch farther. Keep 32 as the default daytime baseline for the smallest settlement. Derive larger populations from residential size rather than fixed category quotas; revisit the size measure for multiple clusters in S7.

**Hand-placed settlements (S1d implemented).** Set *Settlement Category* on each `IgnTerrainStamp` of kind Village (default Standard Village). The stamp sets the centre and category directly. Its own seed selects the remaining request details within that category, independently of scatter seeds, density and weights. `get_villages()` marks these requests with `settlement_fixed = true` so later layout fitting must not move or downgrade them. The following are requests, not changes to the current buildings.

| Site | Centre (latitude, longitude) | Stamp seed | Category | Homes | Clusters | Span |
|---|---|---:|---|---:|---:|---:|
| Little Apogee | 7.10822°, −177.27267° | 114 | Standard village | 28 | 1 | 304 m |
| Bay village | 6.45583°, −176.56590° | 16 | Large village | 51 | 3 | 462 m |

**S1d checks.** Both records stayed unchanged with scatter seeds 21, 0 and 83, a hamlet-only mix and zero density. All five manual categories were exercised. Five targeted core tests and 11 Godot tests passed. Seed 21 still yields 731 procedural and two fixed sites.

**Industry and fox villages (S1e implemented).** Every accepted procedural settlement, including hamlets, uses the same configurable 60% industry chance. `industry_selected` records the draw before terrain and clearance checks, not whether any facility fits. Hand-placed sites use authored works rather than the draw. With terrain seed 21, 431 of 731 procedural sites were selected: 112 hamlets, 107 small villages, 84 standard villages, 66 large villages and 62 small towns. The planet has 926 facilities including hand-placed works.

The playable scene enables 9 temperate and 12 winter fox villages with independent fox seed 42. Both counts remain editable. Disabling fox villages restores ordinary residents without changing settlement requests or works. With only hamlets enabled for procedural generation, the same sites were selected for fox residents and industry and the facility list was unchanged. Six targeted core tests and 15 Godot tests passed.

**S1f baseline (before clusters).** Nine fresh Godot processes, terrain seeds 21, 42 and 83 at each density. Raw measurements: `docs/settlement_profile_s1f.jsonl`. Each cell below is requested / placed across three seeds, excluding fixed sites. All attempted positions are classified, even those later rejected over water. “Placed” means the old single footprint accepted the centre, not that the requested buildings fit.

| Category | 1× temperate | 1× winter | 2× temperate | 2× winter | 3× temperate | 3× winter |
|---|---:|---:|---:|---:|---:|---:|
| Hamlet | 441/138 | 164/51 | 925/279 | 341/107 | 1384/430 | 515/160 |
| Small village | 423/137 | 146/38 | 831/280 | 276/71 | 1242/414 | 420/117 |
| Standard village | 372/108 | 114/28 | 734/240 | 240/60 | 1093/356 | 387/102 |
| Large village | 286/105 | 94/23 | 571/192 | 196/50 | 859/277 | 294/75 |
| Small town | 262/95 | 107/29 | 497/171 | 207/56 | 740/251 | 293/91 |

| Density | Sites per seed (21 / 42 / 83), incl. fixed | Procedural attempts / placed | Industry selected / with works | Procedural facilities |
|---|---|---:|---:|---:|
| 1× | 238 / 258 / 262 | 2409 / 752 | 452 / 436 | 979 |
| 2× | 488 / 503 / 521 | 4818 / 1506 | 911 / 887 | 1999 |
| 3× | 733 / 759 / 787 | 7227 / 2273 | 1353 / 1317 | 2947 |

At 3× the height/latitude screen rejected 4372, local level/dry checks 565 and overlap/path checks only 17. Each planet additionally has two authored sites and four authored facilities. Most rejection happens before spacing is checked. Keep 3× as the working setting, not a guarantee of future cluster capacity.

**Performance.** Median of three per-seed results. Spacing is nearest centre by great-circle distance, including manual sites. Generation is the sum of the two normal terrain catalogue calls, not full startup. Memory is a single process-private and rendering-server video snapshot, not peak usage. Ground query time includes the script call. Frame percentiles are from the same 360-frame daylight camera path over Little Apogee at 1080p, Forward+, RTX 4070, weather disabled. This is not an aircraft physics benchmark.

| Density | Median spacing km | Generation ms | Private / video MiB | Ground µs | Frame p50 / p95 ms | GPU p95 ms |
|---|---:|---:|---:|---:|---:|---:|
| 1× | 13.64 | 402 | 3072 / 1273 | 5.52 | 12.66 / 19.28 | 6.90 |
| 2× | 9.40 | 699 | 3082 / 1267 | 6.96 | 13.04 / 20.19 | 6.69 |
| 3× | 7.47 | 1005 | 3082 / 1269 | 8.46 | 13.55 / 20.79 | 6.71 |

Median frame time stayed below 16.67 ms, but p95 exceeded it even at 1×. Do not infer a sustained 60 FPS or attribute all slow frames to density. Recheck terrain query scaling and streaming before expanding active footprints. All nine traces matched live placement and industry totals. All 28 terrain tests passed. Repeat after S3–S5, including cluster fit and fallback outcomes.

**Terrain suitability — Option C (S2a–S6 implemented in the planner).** Follow the hillside at cluster scale and level individual plots only where necessary. Tilt the ground, not the buildings. Screen for a viable centre and respect protected sites without requiring the entire settlement to be flat. Clusters can sit at different elevations and orientations. Steep ground between buildable patches is acceptable if a traversable route connects them.

**S2a survey.** `Terrain::survey_settlement` samples full-detail natural layers only, before stamps, paths, scatter and settlement edits. The 49 samples are the centre and three rings of 8, 16 and 24 points at one-third, two-thirds and the full patch radius. A least-squares plane fits radial elevation against east and north offsets in metres. It reports measured centre height separately from fitted elevation, both gradient components, grade as a ratio, unit downhill direction (zero if flat), RMS and maximum deviations above and below the plane, and the lowest sample's clearance above the specified water level. Treatment uses grade alone; sample clearance and residuals do not certify individual plots. S2c samples individual footprints and entrances separately.

Godot: `IgnTerrainDef.survey_settlement(radius_km, latitude, longitude, patch_radius_m, water_level_m = 0)` uses degrees and returns an empty dictionary for invalid inputs. This is an on-demand survey, not a change to the live placement filter. The core accepts custom grade limits.

**S2a checks.** At 80 m radius on the 733 previously accepted sites (seed 21), 479 fell in the preserve band, 242 in smooth and 12 in local pads. No sampled points were at or below sea level. Little Apogee had 3.83% grade but up to 3.18 m of ground below the fitted plane; the bay village had 5.94% grade. These results describe the old placement sample, not the availability of new hillside sites. All 31 terrain tests and eight targeted Godot tests passed, including synthetic inclines in eight directions, grade boundaries, flat ground at the poles, ridge and hollow cases and independence from settlement edits.

The current generator screens the village footprint against an 11% centre-to-sample grade and retains 20% of the original relief in the inner area. Replace that whole-footprint test with local checks, not just a higher global limit. S1f grouped slope and local dryness failures together; do not assume all 565 rejected candidates at 3× can be recovered.

**S2b cluster proposals.** `IgnTerrainDef.plan_cluster(radius_km, latitude, longitude, residential_radius_m, homes, central, seed, turn_degrees = null)` surveys the site and returns a deterministic local plan or an empty dictionary if the input is invalid or the layout cannot accommodate all requested homes. The main street follows the contour unless given an explicit angle from east towards north. Each cluster retains its own centre, plane, residential radius, provisional smoothing strength and outer blend width. The local plan uses the existing village coordinates and asset kinds. Parallel lanes connect at shared vertices; `street_count` separates streets from door paths in building order. Only the centre adds a shop, square, well and benches. The shop is additional to the home count.

**S2b checks.** Tested 144 layouts across 12 seeds, central and satellite roles and six housing counts from 5 to 44. Checked connected routes, door positions, residential bounds, building separation and independent elevations. Godot exercised an eight-home hamlet, a 28-home centre and a 12-home satellite. All 33 terrain tests and 10 targeted Godot tests passed. These checks describe the horizontal layout before S2c fitting. The live world still uses the original generator.

**S2c — Foundation-aware plots (implemented).** `plan_cluster` now fits foundations by default. Pass `fit_foundations = false` as the final argument for the S2b layout only. The fitter works on a copy and returns no proposal if any plot fails, without losing homes or moving the street junctions. It first tries existing ground and setback changes up to 1.5 m along the door axis, then a graded approach, then a local pad with a 1.1 m blended edge. Buildings stay upright. The tall house uses its offset doorway and the corner house uses its recessed entrance and two actual foundation footprints.

**Initial fit limits.** Sample the smoothed terrain under each footprint, the front steps and the path to the street. Reserve 0.15 m of support on the 1.3 m house/shop foundations (1.2 m on the mill). Default maximum burial is 0.10 m. Require sampled ground at least 0.25 m above the water datum and limit sampled cut and fill to 2.5 m each. Check local path centreline grade at intervals of at most 0.2 m against 15%. Recheck every plot with neighbouring edits applied. These are sampled proposal checks, not a guarantee of final mesh clearance or drainage. Review rendered approaches in S2d and revalidate after road and terrain blending in S4–S5.

**S2c verification.** The 28-home centre plus shop used 22 pads and 26 graded approaches. The 12-home satellite used 11 pads and 11 graded approaches. The eight-home hamlet plus shop used six pads and nine graded approaches. All 35 terrain and 10 targeted Godot tests passed. The playable map still uses the original generator.

**S2d — Visual inspection.** [Godot comparison sheet](docs/images/settlement_s2d.jpg). Same seed 16, 44 m radius, eight homes and one shop on controlled inclines. The optional `preview_cells` argument to `plan_cluster` samples the fitted surface and path distances on a local grid (disabled by default). The inspection uses the actual buildings and props with diagnostic grass, soil and path colours, not the final streamed terrain mesh.

| Grade | Pads / buildings | Peak door approach | Least cover at sampled foundation bottom vertices |
|---|---:|---:|---:|
| Flat | 0 / 9 | 0% | 1.30 m |
| 7% | 4 / 9 | 9.51% | 0.76 m |
| 18% | 9 / 9 | 15.00% | 1.26 m |

The inspected entrances were clear and the sampled foundation bottoms, lamps, benches and well showed no gaps. The steep case exposed abrupt cut/fill edges and a sloping square. S4 checks the cross street independently of the door approaches. S5 addressed these issues and repeated the views below. This is not a navigation or collision test. Five targeted Godot regression tests passed.

**Natural terrain grade (initial configurable thresholds).** Use the grade of the fitted local plane before settlement earthworks to choose a treatment. Check deviations from that plane separately so a gentle average cannot hide a cliff, hollow or wet plot. These bands guide the search; they do not override foundation, drainage, clearance or access checks.

| Natural grade | Preferred residential treatment |
|---|---|
| Up to 5% | Preserve most natural relief. |
| Above 5% through 10% | Smooth gently towards the local inclined plane. |
| Above 10% through 15% | Follow the incline and level individual plots as needed. |
| Above 15% through 25% | Use individual building terraces and contour-following streets. |
| Above 25% through 35% | Exceptional hillside sites only, with verified support and access. |
| Above 35% | Normally reject the residential patch, not the entire settlement. |

**Building and asset placement.** Keep walls and lamp posts upright relative to local gravity. Sample the entrance, centre and corners of each rotated footprint. Set the floor from the entrance, then check downhill foundation exposure, uphill burial, drainage and the door-to-path connection. The common house foundation extends about 1.3 m below nominal ground; use each model's actual support depth and a safety margin, not a universal 1.3 m allowance. Where support and access are already adequate, leave the ground alone. Otherwise try reorientation or a small, nearly level pad with bounded cut and fill. Blend the edges and recheck adjacent plots. Relocate an unsuitable plot rather than leaving a floating foundation or buried door.

Keep the central square and well nearly level. Check shops and barns against their own footprints. Let fences follow the grade in segments and retain natural slopes in gardens and fields. Keep existing industrial foundation rules, including individual turbine support. Evaluate industrial sites and their access independently; failure to fit a facility must not downgrade an otherwise viable residential settlement.

**S3 — Multi-elevation proposals.** `IgnTerrainDef.plan_settlements(radius_km, max_sites = 8, options = {})` returns a repeatable, bounded batch. It considers authored centres first, then procedural candidates after the mask, height and latitude screens. The candidate pass replaces the old 11% whole-site screen with local S2a surveys and S2c plot fitting. It reserves earlier successful patches including blend widths and a gap, avoids protected land, existing works and terrain paths, and defers procedural facilities. This pass has its own candidate sequence, not the live catalogue's indices. No new layouts are streamed into play before road and surface integration.

The search splits homes across a centre and satellites, tries contour and alternate orientations and varies patch radii and satellite locations. For procedural sites it tries nearby centres before reducing to the category minimums, then tries smaller enabled classes if allowed. Authored centres cannot move or downgrade. Failed proposals return no partial clusters. Options: `centre_retries` (4), `satellite_attempts` (12), `orientations` (3), `allow_downgrade` (true), `gap_m` (6), `max_rms_m` (2.5) and `water_level_m` (0). Each result records requested versus fitted category, cluster count, homes and span, centre shift, moved satellites and patch rejection counts. S4 checks the street and connection profiles during placement. S5 applies and checks the blended proposal before acceptance.

**S3 checks.** All eight seed-21 sample sites fitted at their requested categories. Little Apogee retained 28 homes, the bay site retained 51 across three clusters at 18.59, 11.32 and 22.91 m, and an 88-home town fitted seven clusters. Tested repeatability, a slope beyond the old limit, blocked satellite relocation, reduced counts, disabled downgrades, protected clearances and flooded fixed sites. All 37 terrain tests and 14 targeted Godot tests passed. This sample is not a whole-planet fit rate.

**S4 — Connected street and road proposals.** The settlement planner samples each local street and inter-cluster centreline at roughly one-metre intervals or closer. It pins the elevations of street junctions, including the ends of the S2c door paths. Intermediate heights can change by up to `road_earthwork_m` (default 0.8 m) to meet the grade limits below. For each alignment try 5%, 10% and 15% grades. Try the direct alignment, then deterministic bends and switchbacks on either side (`route_attempts` defaults to 13, range 1–25). `mountain_roads` is off by default; when enabled a failed ordinary alignment search can retry up to 20%. Reject flooded or obstructed samples. An unsuccessful route triggers further orientation or placement attempts instead of committing a disconnected satellite.

Every local network must connect its streets and door paths through shared vertices. The centre is first. Each satellite links to the perimeter of an already connected neighbourhood. `plan_settlements` returns `street_profiles` per cluster and `links` per settlement. Profiles include length, half-width, peak grade, bend count, mountain status and packed `lat_lon_height` triples (degrees, degrees, metres). Link indices identify both clusters. Diagnostic counters distinguish failed street and link searches from foundation failures. These are design profiles, not yet the final terrain, collision surface or live resident navigation.

**S4 checks.** All eight seed-21 sample settlements retained their requested categories and home counts. The 17 clusters used nine direct links, including six in the seven-cluster town. Godot checked both ends of every link and independently recomputed sampled grades and lengths. Controlled terrain tests covered switchbacks, a hidden steep segment between level endpoints, mountain limits, a protected obstruction, rerouting and rejection of disconnected paths. All 40 terrain tests and 14 targeted Godot tests passed.

**Connecting road gradients (initial tuning values).** Use the absolute elevation change divided by horizontal distance along each sampled part of the route, not just the average between endpoints. There is no separate fixed limit on the elevation difference between clusters. Check the final road profile again after terrain blending, including junctions and transitions onto each terrace.

| Local grade | Placement rule |
|---|---|
| Up to 5% | Preferred |
| Above 5% through 10% | Normal |
| Above 10% through 15% | Acceptable |
| Above 15% through 20% | Exceptional mountain roads only |
| Above 20% | Reject this route and search for a gentler one |

**S5 — Blended settlement surface.** [Godot hillside comparison](docs/images/settlement_s5.jpg). `Terrain::with_settlements` creates a separate terrain from connected plans for mesh extraction, contact queries, path and field masks, vegetation clearance and impact protection. The playable world still uses the original catalogue. Cluster smoothing fades at the perimeter. Individual pads have blended shoulders and steep rear banks receive retaining wall sections with matching collision boxes. Available strips behind houses can receive garden plots. The square has a 1.2% crown around the well. Road shoulders blend over two metres, preserving the heights of the fitted approaches and leaving the land outside the corridors unchanged.

**S5 checks.** Failed checks trigger placement retries and increment `surface_failures`. Sample the blended street and link profiles including midpoints, door approaches, foundation footprints, minimum dry height and outward fall near the well. This checks local drainage, not a watershed simulation. All eight seed-21 sample layouts passed without a surface retry. The repeated 0%, 7% and 18% inspections used 0, 4 and 9 pads and 0, 0 and 51 retaining wall sections respectively. No sampled prop gaps or exposed foundation bottoms were found. The 18% inspection explicitly allows mountain roads. All 42 terrain tests and 15 targeted Godot tests passed. Full-world performance, collision and navigation checks remain part of S6–S8.

**S6 — Suitability and validation.** The planner reserves residential clusters and roads before attempting industry. Radial placement is the default. `linear = true` tries alternate sides of an axis before falling back to other satellite positions. Both use the same terrain and access constraints. `industry_attempts` defaults to 14 per requested facility (0–32). No industrial attempt can downgrade a residential cluster. Procedural works use their own ground levels and a graded access route from a street endpoint to the facility entrance or wind farm perimeter. The route is checked again on the blended terrain. The four hand-placed works remain separate. [Aerial comparison](docs/images/settlement_s6.png): same temperate town, 88 homes in seven clusters, with industry forced off and on for inspection. The placement and resident behaviour of the normal game have not been switched over.

**Validation.** The coast test placed satellites uphill of a wet boundary, the valley case used both slopes, and the plateau test compared linear and radial placement at 1,080 m. Other cases covered steep terraces, blocked routes, site relocation, bounded retries, disabled downgrade classes, fixed centres, failed industrial searches and independently elevated works. With industry set to zero and one, the 12-site integration test returned identical housing and residential links. All 44 terrain and 16 targeted Godot tests passed. These tests do not cover S7 satellite population or S8 save/restore.

**S6 versus S1f.** [Nine raw runs](docs/settlement_profile_s6.jsonl), one fresh process per seed/density, identical seeds (21, 42, 83), camera pass, 1080p Forward+ and RTX 4070. The clustered inspection builds the residential and industrial plans, stores the blended terrain in memory and streams the new buildings. It is not a full new-game loading time. The original site sequence changes after the initial terrain screens, so compare totals, not site indices. One initial 42/3× process produced no result; its rerun completed. Cause undetermined.

| Density | Sites per seed (21 / 42 / 83) | Candidates / accepted | Clusters requested / fitted | Centre moves | Reduced within class | Downgraded | Rejected | Industrial selections / served / procedural works |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| 1× | 279 / 301 / 281 | 938 / 861 | 1975 / 1778 | 105 | 10 | 17 | 77 | 522 / 482 / 880 |
| 2× | 562 / 605 / 573 | 1885 / 1740 | 3968 / 3579 | 188 | 16 | 37 | 145 | 1067 / 1004 / 1814 |
| 3× | 853 / 877 / 867 | 2805 / 2597 | 5825 / 5280 | 282 | 20 | 50 | 208 | 1564 / 1477 / 2661 |

Counts are summed across three seeds except the first column of site totals. S6 candidates include the two fixed sites per world and exclude mask, latitude and ground-height failures. Category/climate bins in the raw data distinguish requested and fitted classes. At 3×, 92.6% of candidates fitted and 90.6% of requested clusters were retained. Of 41,133 patch trials, 12,579 failed on slope, 8,853 on roughness, 7,417 on foundations, 1,930 on clearance, 1,335 on footprint and 237 on wet ground. There were 3,596 street failures, 202 link failures and 265 failed surface checks. These are retry diagnostics, not mutually exclusive reasons for the 208 rejected sites. Accepted layouts included 124 satellite relocations and 462 bent links.

| Density | Generation S1f → S6 (s) | Frame p95 S1f → S6 (ms) | S6 frame p50 / GPU p95 (ms) | Ground query (µs) | Private / video (MiB) | Nearest centre (km) |
|---|---:|---:|---:|---:|---:|---:|
| 1× | 0.40 → 20.09 | 19.28 → 19.02 | 10.69 / 5.59 | 6.25 | 3151 / 1236 | 14.24 |
| 2× | 0.70 → 47.58 | 20.19 → 19.94 | 10.67 / 5.74 | 8.19 | 3237 / 1227 | 9.20 |
| 3× | 1.01 → 66.07 | 20.79 → 18.69 | 11.09 / 3.81 | 5.13 | 3096 / 1190 | 7.37 |

Medians of the three runs. Do not infer a performance improvement from the flyover: nearby loads differ and p95 still exceeds 16.67 ms. The large synchronous generation cost is a rollout blocker. Profile terrain sampling, surface validation and placement retries, then evaluate pre-generation or a versioned cache and repeat the same benchmark. Keep this work separate from changes to density or industry probability.

**S6a — Pre-generation and caching.** The default home planet (seed 21, 3×, 60% industry) ships as a versioned, compressed native plan. Complete batches use a matching bundled plan first, then a local cache. Partial batches bypass storage because the other reservations can change industrial placement. The key covers the effective terrain layers, scatter rules, fixed sites, paths, radius, ordered candidate list and planner settings. The generator revision must change with algorithm, footprint or data format changes. Resident names, outfits and player saves are not part of this data. Cache misses still require a synchronous first generation. See the build guide for bake, verify and benchmark commands.

The default asset is 27,706,051 bytes. A clean bake and reload matched plans, catalogue and works: 853 sites, 1,769 clusters and 858 facilities. Three fresh Godot flyover processes loaded the catalogue plus facilities in 420.48, 402.99 and 403.56 ms (median 0.404 s), versus 66.07 s for the same seed and density in S6. This measures catalogue preparation, not full startup. Flyover p95 was 18.89–24.45 ms; caching does not solve frame pacing. All 17 targeted Godot tests passed, including local cache round-trip, key changes, damaged data and recovery. Windows export inclusion is configured, not yet verified in a packaged build.

**S7 — Cluster population.** The daytime request uses the sum of fitted residential homes across all neighbourhoods. Shops, industrial buildings, roads and gaps contribute nothing. For a positive base count \(B\), home count \(H\) and configurable rate \(r\), request \(B + \operatorname{round}(r\max(0,H-5))\). Defaults are 32 and 0.64. Zero disables the crowd and disabling scaling uses the base count. Keep one climate, ordinary/fox selection and seeded roster per town. The unique identity pools still cap actual residents at 125 ordinary or 94 fox. Legacy villages still use the V7 diameter rule.

Assign homes in stable roster order, giving each neighbourhood a resident before weighting additional assignments by housing. Each resident retains their home when visiting or gathering around a vessel. The default 80% local chance applies when choosing an ordinary outing from home, not time spent there. Visitors choose a return trip next. Project cluster streets, obstacles, retaining walls and S4 links into one walking network in the centre's local frame. A long trip no longer expires after one minute. A resting vessel within 170 m of any neighbourhood centre triggers the existing gathering behaviour. No new social groups or scripted street activities.

**Detail and checks.** Default to 64 full-detail walkers, not a 64-person roster. Reconsider camera distance every 0.25 s, prioritising active conversations and tumbles and keeping representation in occupied neighbourhoods where possible. Other awake residents are hidden and advance along their routes at approximately 0.4 s intervals while the crowd is in range. Sleepers remain separate. Across the 853 cached settlements requests ranged from 32 to 125. The 88-home, seven-cluster test town had 85 residents. All seven neighbourhoods were represented, 803 of 1,000 seeded outing choices were local, and a distant walker completed a cross-town trip. Night/day and satellite gathering checks passed. The targeted Godot run passed 20 tests and 17,118 checks.

**S7 profile.** Forward+, 1080p, RTX 4070, same temperate 85-person town. Street / staged gathering p95 frame times were 16.13 / 16.96 ms at 64 full-detail walkers and 19.77 / 21.65 ms with all 85 at full detail. All 64 route probes succeeded in each case. Retain the 64 default. The gathering still narrowly exceeded 16.67 ms. This is not a largest-town, winter, or slower-hardware guarantee. Check those cases and actual vessel arrival at outlying clusters in S8.

**S8 — Whole-settlement regression and rollout decision.** Normal launches load the matching pre-generated world on a private terrain resource for inspection. A missing cache stops this launch rather than silently generating a different world. Use the user argument `--legacy-settlements` to compare the original layout and access its saves. Clustered saves are separate, grouped by layout key. Flight loading rejects a different key before changing the world. Stable identities and home neighbourhoods come from the seeded roster. The active settlement also stores non-tumbling residents' local positions, not transient animation or dialogue state.

Streaming, low-flight discovery, lighting, rain response and impact protection account for satellites. Walking and flight discovery resolve to a single destination at the settlement centre. Checked the aerial lookup at all 1,769 cluster centres across 853 distinct settlement IDs. In a seven-cluster town, exercised all seven on-foot and low-flight approaches, satellite landing, a gathering of at least five residents, and save/reload of the walker, residents, discovery, selected destination and landed vessel. The targeted Godot regression run passed 55 tests and 112,085 checks without logged errors. This was not a physical landing at every site or a full packaged-game regression.

**Large-town profile.** Forward+, RTX 4070, 1080p, daytime, 64 full-detail walkers. The profiler selects the largest town in each climate and forces each roster in turn. Distant updates are staggered and obstacle checks use a local spatial index. Values below are frame p95 in milliseconds after these changes.

| Town | Roster | Residents | Street | Staged gathering |
|---|---|---:|---:|---:|
| Temperate, 149 homes | Ordinary | 124 | 19.45 | 17.49 |
| Temperate, 149 homes | Fox | 94 | 18.26 | 19.31 |
| Winter, 150 homes | Ordinary | 125 | 16.72 | 18.78 |
| Winter, 150 homes | Fox | 94 | 18.72 | 24.83 |

All 64 route probes succeeded in each case. The worst gathering p95 across these runs fell from 36.61 to 24.83 ms, still over the 16.67 ms target. One winter fox arrival frame reached 100.62 ms. These measurements remain a historical baseline, not a required optimization pass. Verify the exported catalogue in S9. Do not delete or migrate original saves.

**S6–S8 terrain fallback (current baseline; S8b.9 will replace this order).** Keep retry budgets bounded, configurable and deterministic. Preserve the requested category as long as possible:

1. Try the requested layout at local elevations. Resolve plot failures with orientation, local pads or relocation before rotating or rearranging whole clusters.
2. Reroute difficult connections along contours or use switchbacks. A failed straight road does not invalidate the site.
3. Adjust individual cluster sizes and spacing, then move unsuitable satellites independently. Recheck connections after each change.
4. For procedural sites, try nearby settlement centres before reducing the building or cluster count within the requested category.
5. If downgrading is enabled (default), retry one permitted category smaller at a time. Reject only when no permitted layout fits. Keep hand-placed centres and categories fixed; report failures rather than moving or downgrading them.

Record requested and placed categories, cluster counts, terrain treatments, reroutes, relocations, downgrades and rejection reasons. Distinguish wet ground, excessive slope or roughness, inadequate foundation support, conflicting earthworks and lack of a traversable connection.

**Steps and acceptance checks**

- [x] **S1a — Density and attempt budget.** Verified the 1× baseline, zero settings, repeatability and 3× placement beyond the old ceiling. Existing layout rules are unchanged.
- [x] **S1b — Category settings.** Expose the five classes and their weights. Test normalization, disabled categories and rejection of an all-zero configuration.
- [x] **S1c — Deterministic requests.** Select category, residential building count, cluster count and indicative span. Verify repeatability, range boundaries and independence from fox settings.
- [x] **S1d — Manual overrides.** Verified Little Apogee and the bay village retain their assigned classes and centres across seed changes.
- [x] **S1e — Industry and fox defaults.** Verified the shared 60% chance, both climate counts, hard switch and independence from category selection.
- [x] **S1f — Distribution and performance.** Recorded the nine-run pre-cluster baseline above. Repeat after S3–S5 to measure actual cluster fit and fallback rates.
- [x] **S2a — Terrain sampling and inclined reference planes.** Implemented and verified the deterministic natural-ground survey described above.
- [x] **S2b — Reusable residential cluster generator.** Verified standalone hamlets, connected local networks and independently elevated clusters without duplicate central amenities.
- [x] **S2c — Foundation-aware plots.** Verified upright placement, varied support depth, uphill, downhill and side-facing approaches, neighbouring edits and rejection of unsuitable sites.
- [x] **S2d — Visual review before rollout.** Compared 15 views, checked sampled foundation contact and recorded bank, square and cross-street follow-ups for S4–S5.
- [x] **S3 — Multi-elevation placement.** Verified deterministic centre and satellite proposals, independent elevations, clearances and bounded placement fallback. Route acceptance follows in S4.
- [x] **S4 — Grade-aware streets and connections.** Verified local grades, junction continuity, switchback and obstruction cases, connected door paths and a rooted network of satellite links. S5 rechecks the blended profiles.
- [x] **S5 — Terrain blending and terraces.** Combined cluster, plot, road and square edits. Verified support, approach and road grades, drainage near the well, contact queries, field masks, vegetation and impact protection.
- [x] **S6 — Suitability, fallback and validation.** Tested terrain scenarios, layout alternatives, independent industrial access and failure isolation. Repeated S1f and recorded the synchronous generation cost as a rollout blocker.
- [x] **S6a — Pre-generation and caching.** Baked and verified the default world, tested cache invalidation and recovery, and repeated three cached flyovers.
- [x] **S7 — Population scaling.** Verified housing-based scaling, stable home neighbourhoods, local and cross-town trips, satellite visibility and the distance-based detail budget in the cached inspection world.
- [x] **S8 — Whole-settlement regression and readiness assessment.** Functional checks passed. Enabled for normal playtesting, not yet cleared for release.

##### S8b — Settlement quality, terrain-first planning and regional production (active plan)

**Design decision.** Choose a location and a settlement brief, not a finished village. The brief describes the desired residential category, homes, economic role and land demand. Let the land determine the actual neighbourhood count, shapes, orientations, elevations, street network and division of homes. A village may follow a valley, curve around water, spread over terraces or grow around a compact centre. A flat plain should not force a circular layout either.

**World premise.** A peaceful, highly automated civilization has widespread energy, agriculture and advanced industry. Aerospace is its new collective project. Only the player's base researches, tests, assembles or manufactures aircraft, rockets, spacecraft and aerospace propulsion. Exclude those functions, assets and specializations from every procedural district, including secondary industries and fallback variants. Keep civilian machinery, electronics and robotics available planet-wide. Convey a plausible economy visually; no production, demand or freight simulation is required.

**Implementation order.** Step IDs retain the earlier discussion labels. Work top to bottom below, not in numerical order: S8b.1–5 → S8b.7 visual review → S8b.6a and I1 rules → S8b.8–9 terrain planner → S8b.6b–f and I2–I10 districts → S8b.I11–I18 separation, industrial scale and landmarks → S8b.10–12 performance and validation → S9 release review. Inspect a playable bake at each integration milestone. All new dimensions and area tolerances below are configurable trial values, not measured results.

**Preserve throughout.** Keep 3× density, the five weighted residential classes, the existing 60% industrial selection setting, authored locations and facilities, fox controls, home identities and attraction to the vessel. Give agriculture and industrial subtypes independent seeded choices; agriculture does not consume an industrial slot or displace a selected factory. Keep the main plaza and discovery identity unique per settlement. Do not reduce population, density or industrialization to hide performance or placement problems.

###### First playable fixes — before changing settlement distribution

- [x] **S8b.1 — Separate loading from generation.** Time catalogue read/decode, initial terrain queries, visible tiles, collision, buildings, residents and first playable frame separately from offline baking. Capture cold and warm New Game and restore runs, at the base and in a large town. Record the first frame showing actors relative to local ground readiness. Reproduce the doorway, rear-window trench, raised bank and tiny garden cases with seed, site, house type, camera and terrain detail level.
- [x] **S8b.2 — Safe arrival.** Prioritize the spawn area's ground and collision. Show a loading transition before blocking work; keep the UI responsive and hold actors, input and physics until the correct local surface is visible and usable. Check whether the existing whole-view readiness signal waits for distant terrain; use a local readiness test if needed. Show named stages, percentages only for measurable work, and a clear error on failure. Test starting, restoring and relocating without an ocean-only frame, falling or waiting for the entire planet.

**Stage 1 results.** The boot splash covers synchronous scene initialization. The interactive scene then shows an opaque animated arrival screen. Pause simulation and input, schedule collision first, prioritize terrain covering the destination, reposition buildings and stage residents without advancing their behaviour. Release after consecutive ready frames; an outfit still streaming does not block play. On timeout keep the cover up and offer an error exit. Logs distinguish catalogue read/decode, scene setup, arrival milestones and main-thread work (overlapping, not additive). No offline generation runs on this path.

**Reproduction.** Run `test_arrival_new_game_and_town_restore` with Forward+ at 960 by 540, RTX 4070, test terrain setting 30 pixels per cell, bundled world seed 21. The first base visit in a fresh test scene took 11.22 s from arrival start, relocation to the last district of town seed 416514628 took 6.18 s and restoring there took 6.13 s. Same-location warm base restore took 0.04 s. Catalogue preparation was 0.41 s including 0.14 s read/decode. On relocation, collision was ready at 0.58 s and the local cast at 0.41 s; visible ground was the limiting stage. The test checks the opaque corners, first uncovered daylight land colours, frozen player and clock, contact and save location. These are individual test runs, not guaranteed times or a full process-launch benchmark. Normal headless title startup also passed. Standalone release verification remains S9.

**S8b.3–5 inspection fixtures.** In the original seed 21 bake at 9.720517° N, 97.126349° E, all 20 thresholds were 0.949–0.957 m below their intended level. Revision 2 moved the same cottage (3064905196) and tall house (4033002108) to 9.847364° N, 97.086285° E. For a steep cut in revision 2 inspect corner house 2895913701 at 9.816954° N, 97.135966° E (2.49 m cut). Compare front and rear views at 1.6 m eye height, 6 m from each facade at 30 and 6 pixels per cell. These are catalogue stress cases, not identified locations of the original screenshots.

- [x] **S8b.3 — Protect actual entrances.** Place each clustered house at the ground under its actual path origin, not relative to a fitted plane. Reserve a 3 m wide, 2 m deep landing (4.6 m wide for double barn doors); protect the approach from road blending. Check 20 samples per landing against the 2 mm planning tolerance after neighbouring edits and on the final surface. The streamed test checked 20 entrances, with peak measured terrain collision error of 1.43 mm under the two inspected doorsteps. Separate steep-hill tests passed the 2 cm triangle tolerance for 0.5 m and 1 m cells without changing global resolution. Revision 2: 851 settlements, 1,765 clusters, 860 facilities. Fresh and cached fingerprints matched (plans 1478737223, sites 4291133782, works 894220137). The new layout key selects a separate save folder. Rear grading and retaining walls remain S8b.4–5.
- [x] **S8b.4 — Grade yards together.** Upright houses now share a distance-weighted terrace. Allow 3 m to the sides and 5 m at the rear where space permits, with up to 35 m beyond that to blend back into the hill. Keep street axes, plaza drainage, foundations and door approaches protected. Try setback changes up to 1.5 m before accepting a deep cut or fill. Limit sampled foundation exposure to 0.30 m below the building datum.
  - [Same hillside house before and after](docs/images/settlement_s8b4.jpg): at 1.25 m behind the house the rise fell from 2.68 m to 0.03 m; at 5 m it fell from 3.58 m to 0.20 m. The steep synthetic test checks overlapping rows and reversed lot order. A tight gap between rows at very different heights can still have a steep middle bank; review these in S8b.5.
  - Revision 3, seed 21: 851 settlements, 1,764 clusters, 32,208 homes, 857 facilities. Deep cuts/fills over 1.5 m fell from 995 to 939. No lots triggered the old near-window retaining strips (previously 13,016 segments). Fresh and cached fingerprints matched (plans 146756739, sites 3098425013, works 675646925). Start a new game for the revised layout key.
- [x] **S8b.5 — Exceptional retaining walls.** Use a planted slope for opposing rear lots up to 42% average grade. Above that, share a single masonry face at the outer edge of both yards. Keep 3 m clear on each side, confine the retained step (up to 2.5 m) to the stone, and retry the local cluster if the remaining slope or clearances do not fit. Keep gardens out of the wall, check final grade and support, and preserve the landing tests.
  - [Tightest retained yard in the streamed world](docs/images/settlement_s8b5.jpg), 9.81695° N, 97.13597° E. Measured rise 2.44 m. Sample the final ground on both sides at intervals up to 0.35 m, bury the foot and ends, and use the same triangles for rendering and collision. Review the exposed rock at the returns from additional angles in S8b.7.
  - Revision 4, seed 21: 851 settlements, 1,761 clusters, 32,068 homes, 859 facilities. Only 75 of 4,078 opposing yard pairs use stone, across 45 settlements. Minimum measured plan clearance 3.005 m. Fresh and bundled fingerprints matched (plans 2349281001, sites 2841969562, works 2447756499). Start a new game for this layout key.
- [x] **S8b.7 — First visual review.** Revision 4, town seed 3090523990, centre 9.77347° N, 97.08223° E. Real streamed terrain, not a preview grid. [Matched views](docs/images/settlement_s8b7_comparison.jpg) show the previously buried front steps and rear windows clear. [On foot](docs/images/settlement_s8b7_foot.jpg): lower and upper sides of the tight wall, rear yard and cross-slope street. No detached foundation strip visible; the abrupt rock at the end of the wall still merits a softer transition.
  - [Low flight and overview](docs/images/settlement_s8b7_flight.jpg): all five neighbourhoods visible. The four links are present but fade at distance, so the town can read as separate villages. Recheck road visibility and spacing with terrain-led growth and larger farm parcels. Tiny garden patches are not commercial fields.
  - 102 approaches, 16 streets and 4 links each peaked at 15% grade or less. In 1,224 landing samples the largest offset over the treads was 1.05 mm; eight outer samples on three houses reached 5–5.51 mm at the 2 m transition into the driveway. The radial plan check stayed within 0.005 mm. Track this distinction between fixed-size buildings at altitude and the projected terrain plan. Actual collision probes under two doorsteps peaked at 1.35 mm at both 30 and 6 pixels per cell.
  - Repeat after S8b.9 and S8b.12: run `test_streamed_hillside_review` with `IGN_CAPTURE_TOWN=1` in a graphical test session, plus `test_streamed_entrances` and `test_streamed_yard`. Preserve these baseline images before replacing them. No gameplay or catalogue changes in this review.

###### Define land demand before drawing the layout

- [x] **S8b.6a — Climate and agricultural demand.** Use persistent local climate, including elevation and permanent snow in both hemispheres, not temporary weather or the clothing override. Snow takes precedence over latitude. Sample the actual farm parcel, not just the village centre. Use the same productive-area budget for an agricultural role in every climate. Keep kitchen gardens optional and separate. Test climate boundaries and a snowy equatorial highland.
- [x] **S8b.I1 — Economic roles.** Choose a primary role and optional compatible secondary roles, separately from residential size. Include residential, agricultural, mixed, industrial and energy settlements. Weight food processing near farms, machinery near materials suppliers, and automation near electronics. Allow a small automated town to serve a large factory. Use the same economic rules for fox and ordinary villages. Record requested roles, area and power requirements before placement.

**Revision 5 rules.** These are planning requests, not placed fields, new factory meshes or guaranteed utility connections. The colder of absolute north-axis component and elevation relative to the permanent snow line sets the band. Trial boundaries are 0.42 / 0.70 / 0.80 for the north-axis component and 0.42 / 0.70 / 0.90 for relative elevation. Survey the full proposed footprint including edges and centre at up to 25 m pitch; the coldest sample governs. Cold and snowy kitchen gardens are suppressed. S8b.8–9 must survey any moved or split parcel again before reservation; a provisional footprint is not proof of available, dry or connected land.

- A separate 38% agricultural draw requests 15,000, 30,000 or 45,000 m² of productive ground regardless of climate. The trial crop mix allows glasshouses in warm and temperate areas; cold requests are glass or insulated; snowy requests always require insulated halls and nuclear service. Record electricity, artificial light and heat separately. Kilowatt budgets are gameplay assumptions, not an engineering supply model. S8b.I8 / 6f implemented dedicated local supply. S8b.I12 supersedes that requirement with shared regional service; retain the climate rules and visible lighting.
- Keep the existing industrial selection and independent factory/power draws. Civilian production weights use a 30 km neighbourhood of requested suppliers, including local farms: fourfold weight for food processing near farms, machinery near metallurgy and robotics near electronics. Revisit proximity after placement; a request does not establish a trade route. No industry decision reads resident type or scales with home count. Authored works stay separate and aerospace remains base-exclusive.
- Seed 21, 851 placed settlements: 228 residential, 127 agricultural, 17 industrial, 74 energy and 405 mixed. 288 agricultural requests (167 outdoor, 56 glass, 65 insulated); 115 also request factories. Of the 65 insulated requests, 60 are snowy. All seven civilian production types occur; 36 sites with 24 homes or fewer request heavy machinery or metallurgy. Housing unchanged at 32,068 homes in 1,761 clusters; 859 existing facilities. Fresh and bundled fingerprints matched (plans 2215564517, sites 3837075995, works 2447756499). New layout key, separate saves.

| Persistent climate | Permitted cultivation | Power and production |
|---|---|---|
| Equatorial / warm | Large open fields, optional gardens or glasshouses | Solar, wind and nuclear; all civilian industries |
| Temperate | Open fields and commercial glasshouses | Solar where suitable, wind and nuclear; all civilian industries |
| Cold | Powered glasshouses or insulated growing halls; no outdoor crops or gardens | Wind and nuclear; heating and lighting required; retain industry |
| Snowy / polar | Closed, insulated and artificially lit growing halls only | Nuclear-backed regional heat and electricity, wind supplementary; retain industry |

###### Terrain-first planner — replace equal shares and prescribed satellite rings

**Town cohesion — agreed after S8b.7.** A multi-cluster settlement should read as one town from low flight, not separate villages. Keep the common plaza and identity. Use the five-cluster review town as the control and retain its housing demand.

- **S8b.8 / 9a:** Prefer nearby buildable patches and shorter connections over empty gaps or a prescribed ring. Score separation between usable edges, not just centres. Preserve yard transitions, grades and protected ground.
- **S8b.9a / 9b:** Reserve suitable space between neighbourhoods for productive farm parcels, greenhouses and compatible industrial districts. Keep heavy industry clear of homes and preserve through routes; do not fill unsuitable ground merely for continuity.
- **S8b.9b:** Extend housing along suitable connecting street frontage, including short branches, without double-counting homes or blocking service access.
- **S8b.9d / 12:** Make connecting roads readable from the air with continuous surfacing and distance-aware width/contrast. Compare the same overview and low passes for missing road sections, empty gaps, occupied frontage and a legible shared centre.

- [x] **S8b.8 — Map capacity at the picked location.** Keep the existing global scatter and authored anchors. Survey a bounded surrounding area once, at coarse resolution first. Refine promising patches using natural elevations, contours, slope, roughness, water, snow, existing roads, reservations and protected areas. Do not reject a whole valley because a ridge crosses the survey. Estimate buildable street frontage, usable plots after yards, farm area and separately levelled industrial pads. Link patches by feasible road corridors. Expose an inspection overlay of capacity, obstacles and route costs before altering terrain.
  - [Godot inspection overlay](docs/images/settlement_capacity_3090523990.png) for the S8b.7 town. Run `tools/village/inspect_capacity.gd` in a graphical Godot session with the game project, optionally passing `-- <seed>`. `capacity_seed` on the settlement report inspects just that requested anchor with neighbouring reservations, excluding its own old footprint. No startup survey or change to revision 5.
  - Trial extent 1,056 m across, 33 by 33 cells of 32 m. Check centres and corners first, then refine eligible cells at 8 m spacing, sharing samples. Record local gradients, plane residual, coldest climate, blockers, potential frontage, plot slots, farm ground and pad datum. Road profiles pin neighbouring junctions and respect the existing earthwork and grade limits. Costs favour short, smooth, low-grade routes. Retain disconnected components but exclude them from the anchor totals. A blocked centre does not move automatically.
  - Control seed 3090523990: 17,689 natural samples, 1,088 reachable cells and 3,426 feasible candidate links. Gross alternatives: 1,592 potential plot slots, 109.7 ha farm or 48.3 ha separately levelable pads. Not additive, not a target population and not proof of contiguous usable land. S8b.9 must reserve competing uses, fit streets, refine routes at construction resolution and check individual lots and pads. Original catalogue fingerprints unchanged.
- [x] **S8b.9a — Allocate neighbourhoods.** Choose a connected centre and reserve road corridors plus prospective farm, power and production land. Allocate homes by usable frontage and capacity, not equal shares. Treat requested cluster count and span as preferences within configured bounds. For example, 100 homes could occupy patches of 38, 24, 11, 8 and 19 homes. Let broad land support a dense centre and narrow shelves support smaller satellites. Compare the same brief on a plain, valley, ridge and coast.
  - Inspection only: `tools/village/inspect_capacity.gd` accepts `-- 3090523990 allocation` for the [five-district control](docs/images/settlement_allocation_3090523990.png). The optional survey report contains the cell uses, access chains, district frontage, residential span, land held and shortfalls. Keep the existing playable catalogue until S8b.9d. No new save key.
  - Choose centres near usable frontage and connect via the surveyed graph. Test category-bounded counts and span preferences. Hold exclusive cells for corridors, housing, farms, factories and power. Require a full shared edge for access. Leave service exits, check farm climate and keep a trial four-cell centre-to-centre separation from housing for heavy industry and nuclear sites. Service land can span multiple blocks. These 32 m reservations are not building lots or proof of utility supply.
  - Control: 101 homes split 25 / 28 / 22 / 15 / 11, residential span 692 m (target 625 m). All 17.50 ha of heavy manufacturing demand fits; 7.99 of 11.34 ha of solar land held. Carry the remaining 3.35 ha to local fallback; do not remove housing.
  - Identical 100-home trial, five neighbourhoods and 700 m preferred span: plain 22 / 20 / 20 / 18 / 20 (675 m), valley 24 / 20 / 22 / 18 / 16 (737 m), ridge 28 / 22 / 22 / 14 / 14 (865 m), coast 18 / 24 / 24 / 14 / 20 (647 m). All held 30,000 m² production and 20,000 m² power demand or more. The ridge held only 26,624 m² of 30,000 m² farm demand, recorded as a shortfall. All other trial farms fit.
- [x] **S8b.9b — Grow streets and lots.** Trace streets along contours, shorten or branch them at obstacles and place lots along actual frontage. Reuse the existing foundation, route and surface checks on the resulting geometry. Budget yards, independent elevations and connections before filling remaining lots. Validate all doors, junctions, building support, industrial accesses and pedestrian connectivity after the final combined grading pass.
  - [Street preview](docs/images/settlement_streets_3090523990.png): run `tools/village/inspect_capacity.gd` with `-- 3090523990 streets`. The opt-in `grow_streets` report uses the allocation from the same survey. Seeded house footprints, approach paths, graded frontages, public corridors and service gates are inspection geometry only; the version 5 catalogue, saves and live village generation are unchanged.
  - Control: 101 homes in five districts, 23 through lanes, 7 service gates and 202 graded road sections. Peak 15%. All external gates and door paths connected to the central plaza node in a graph rebuilt from exported samples. Combined surface checks passed. Gates terminate at reserved land; internal factory, farm and utility circulation remains district work. The S8b.9a power shortfall is unchanged.
  - Plain, valley, ridge and coast tests each fitted 100 homes and passed final surface and connectivity checks. Deliberately breaking a gate route invalidates the proposal. Failed cells and fitting counters are exposed for S8b.9c. Do not treat these samples as a planet-wide acceptance test. Check actual rendered yards, path transitions and collision when integrating S8b.9d.
- [x] **S8b.9c — Local fallback before relocation.** Reorient or shift the failed lot → reshape its street or terrace → reroute links → redistribute homes among connected patches, splitting or merging neighbourhoods → expand the local survey within its budget → trim homes within category. Only then try another nearby procedural anchor, downgrade if permitted, or reject. Never move or downgrade an authored centre. Retry failed industrial modules separately; split or relocate their pads, then record unmet demand rather than deleting housing or silently substituting a tiny facility. Log each decision and cap every search.
  - [Local fallback inspection](docs/images/settlement_fallback_3090523990.png): run the capacity inspector with `-- 3090523990 fallback`. The opt-in `fallback` report records attempted stage, affected cells, home counts, survey width, district count, unmet land and decision. Inspection only; revision 5 remains the playable catalogue.
  - Up to 40 trials. Try lot, terrace and road changes locally, then redistribute frontage and try alternative district counts. Expand once from 33 to 41 cells per side at 32 m pitch. Trim only within category. A blocked centre cannot be repaired by growing a wider survey. Allow up to four nearby procedural anchors, then eligible smaller categories if permitted. Authored centres never move or downgrade. Reject an unresolved residential plan.
  - Isolate service failures from housing. Split or relocate pads, then try a wider survey with existing homes reindexed in place. Keep improvements only after rechecking the combined surface and connectivity. Report unmet area independently of residential acceptance. Verify actual electrical and heat supply in I8/6f; reserved land is not installed generation.
  - Hillside control: splitting solar pads recovered the 33,540 m² shortfall in the original survey. All 101 houses, door positions, grades, elevations and five districts unchanged; 0 m shift, 23 through lanes, 9 service gates, 212 road sections, peak 15%. Repeated results matched. Regression fixtures cover protected anchors, nearby recovery, category restrictions, search limits, expanded service land and residual demand.
- [x] **S8b.9d — Playable integration (opt-in comparison).** Run the game with `-- --terrain-first` and start a new game. Without this argument S8 remains the default. The two bundled catalogues have separate save keys. No generation at startup. Rebuild offline with `--headless --path game --script ../tools/village/bake_settlements.gd -- terrain-first`; append `verify` for a read-only comparison. Requires a valid S8 control bake. Workers survey against the same control, then commit in seed catalogue order. A failed or conflicting proposal retains its S8 record, including rejection if originally unplaced.
  - Same 924 requests, 35,830 requested homes. S8 → comparison: 851 → 857 placed, 32,068 → 32,573 homes, 62 → 34 shifted centres, 73 → 67 rejections. Of 857, 835 use terrain-first layouts and 22 keep S8. In category order (hamlet, small, standard, large, small town): 233/204/159/132/123 → 262/175/161/133/126. More homes overall but a larger hamlet share; review downgrades before rollout.
  - Estimated reserved area 24,276 → 33,696 ha. This measures S8 neighbourhood/works discs vs occupied 32 m cells including corridors, not roof area or productive hectares. Likewise 1,765 S8 inter-cluster and facility connections vs 43,390 comparison road sections and retained connections have different granularity. The gameplay graph test checks actual connectivity: all 92,347 walking paths (including approaches and service routes) form one network per terrain-first site. Millimetre projection keys avoid floating-point splits at door junctions.
  - Render and collide fitted houses in neighbourhood frames, navigate in the plaza frame. Use irregular land masks for discovery and impact clearance, outer reach for streaming, and a 64 m lookup for large terrain tiles. Covered growing, production and energy sites use solid colour-coded placeholder blocks. Outdoor land uses a surface mask. None of these represent completed production facilities or verified energy supply.
  - [Same hillside flight views as S8b.7](docs/images/settlement_s8b9d.jpg), seed 3090523990: 101 homes, five neighbourhoods, 282 solid placeholders, 2,427 connected walking nodes. Discovery and impact protection checked 724 m out. Peak of 303 tread samples 2.31 mm or less. Toggling rain appearance left house placements unchanged. The continuous roads read more clearly; the central junction still needs a stronger landmark, and the blocks are conspicuously repetitive. Revisit with the construction kit and S8b.12. Run `test_terrain_first` in the game test runner, setting `IGN_CAPTURE_ADAPTIVE=1` for the graphical flight review.

###### Agricultural and industrial districts — build and inspect in increments

**Scale rule.** Compare cultivated outdoor area with the combined ground footprint of productive growing bays, excluding roads, unused reserved land, storage and power plants. For the same agricultural brief, trial a target within 20% of the requested productive area in every climate, not equal crop yield. A greenhouse district may need *more* total land than open fields. Split across nearby shelves before reducing capacity. Report any shortfall. Trial dimensions describe typical footprints, not one required flat rectangle.

| Development | Initial scale | What should be recognizable from the air |
|---|---|---|
| Open agriculture | 80 by 150 m to 150 by 300 m per field | Groups of contour-following parcels, crop colours, access tracks |
| Commercial or polar growing complex | 100 by 150 m to 250 by 400 m; combine sites for extensive farms | Repeated glass roofs or insulated halls, heat connections and service lanes |
| Food processing | 150 by 200 m | Silos, conveyors, packing halls and cold storage |
| General manufacturing / machinery | 200 by 300 m to 250 by 350 m | Workshops, assembly lines, equipment storage and cranes |
| Heavy machinery / metallurgy | 350 by 500 m to 400 by 600 m | Tall assembly bays, gantries, test yards, furnaces and material handling |
| Electronics / robotics | 150 by 250 m and up | Clean production halls, ventilation banks and automated handling |

- [x] **S8b.I2 — Shared construction kit.** The opt-in terrain-first world now uses `game/world/villages/district_kit.gd` in place of solid placeholder blocks. No catalogue rebake or save-key change. The authored works, S8 control and outdoor crop masks are unchanged.
  - Nine reusable assemblies: workshop, high bay, dispatch hall, gantry and storage yard, tank battery, utility hall, solar racks, glasshouse and insulated bays. Lot seed and cell coordinates select the assembly independently of housing. Each part records bounds, footprint, clearance and connection point. Each assembly has a ground approach, pedestrian obstacles and a collider derived from the structural mesh. Cached meshes are batched by assembly; fine trim disappears at distance. Entrances use the personnel door rather than a loading dock as their ground reference.
  - [In-game flight and street inspection](docs/images/settlement_s8b_i2.jpg), seed 3090523990. 282 solid assemblies, 101 homes. The dispatch step measured 7.5 cm at the front edge. All nine assemblies fit their 32 m cells with 1.5 m clearance. Five Godot tests passed (2,142 checks): kit contracts, streamed collision and entrances, all 835 walking networks and both authored works tests. Rerun with `test_district_kit test_terrain_first test_works` and `IGN_CAPTURE_ADAPTIVE=1` for the graphical review.
  - Still provisional: these are independent exterior assemblies on existing reservations. I7 must handle cross-slope loading docks, shared platforms, service routes and the repetitive grid. Solar racks and utility buildings are not verified supply; greenhouse materials, polar heating, production specializations and area balancing remain in their own stages.
- [x] **S8b.I7 — Multi-elevation district layout.** The opt-in bake now grows internal service lanes from the accepted gates, using surveyed edges within each land use. Sites with no grade-safe access stay unbuilt. Lanes, building platforms and unused reservations are separate. Buildings face a connected lane. Each bench uses its own cut/fill interval, includes a loading apron and blends back to natural terrain before the cell edge. Open fields are not levelled. The legacy authored works and S8 control still use their original representation.
  - The new adaptive records store cell, lane, gate, kit type, level, footprint and compact lane profiles separately from the old three-facility list. Use `-- --terrain-first` with a new comparison save (key `529a9fe6…`). The installed 89.2 MB catalogue passed fresh vs cached comparison. Across 835 adaptive sites: 149,539 platforms, 135,992 lane cells and 3,677 unfitted reservations. Peak fitted profile grade 15%. Still 857 settlements including 22 retained S8 sites; 32,573 homes. Routing, setbacks and unused cells reduce actual productive capacity. Do not count the reserved hectares as built; revisit in 6e and I9.
  - [Hillside inspection](docs/images/settlement_s8b_i7.jpg), seed 3090523990: 105 assemblies in seven gate groups, 156 lane cells and 21 unused cells, with 38.83 m elevation spread in one group. All 101 homes retained. Peak ground error 4.32 cm over 135 loading-dock samples. The dispatch step measured 7.5 cm. Roads are now visible between the platforms; some shoulders are steep and the layout is still sparse and grid-aligned. Review density and road land cost during balancing.
  - Verification: 176 native tests, including separate benches, natural boundary, impossible access and missing-gate cases. Five headless Godot tests (2,614 checks), including every baked footprint and all 377,878 walking paths across the adaptive sites. The graphical pass checked the four streamed views. These are game clearances, not industrial hazard modelling.
- [x] **S8b.6b — Outdoor fields.** Use the existing terrain-first outdoor reservations and their street gates. Group contiguous cells and split large blocks only into connected parcels (trial minimum 12 cells, target 15; gross land, not cultivated area). Leave smaller remnants grassy. Rounded margins, ripe grain, green crops, ploughed earth and contour-oriented rows use deterministic surface masks. Farm tracks share a stem from the gate, follow natural terrain and widen visually at distance. They are not graded streets or new navigation links. No terrain height changes, catalogue rebake or save-key change. The existing bake excludes wet, cold, road, housing and protected cells. Keep small vegetation out of crops and tracks but allow it on margins.
  - [In-game outdoor inspection](docs/images/settlement_s8b6b.jpg): seed 4067578864, 69 homes, 44 reserved cells, three crop states and 2.92 m relief across the sampled cell centres. These are shaded ground rows, not individual crop meshes. Reproduce with `test_outdoor_parcels` and `IGN_CAPTURE_FARM=1`.
  - Of 167 adaptive outdoor requests, 110 sites contain 114 qualifying blocks; 23 small fragments stay grassy. **57 sites lack a qualifying block.** Revisit land allocation and net crop area after margins and tracks in S8b.6e, rather than counting every request as a completed farm. Native coverage includes a field-only tile, gate, unchanged heights, vegetation and fragment exclusion. Six graphical Godot tests passed (2,792 checks).
- [x] **S8b.6c — Commercial glasshouses.** Three connected bays with an exterior translucent skin, shared columns, ridge caps, gutters, rafters, planted benches, cross aisles and overhead light strips. Glass panels are part of the solid envelope. Interior detail uses the kit distance cutoff. The comparison catalogue contains 581 glasshouse modules.
- [x] **S8b.6d — Insulated polar growing halls.** 660 closed modules with a single steep pitched roof, raised ridge extractors, service and personnel doors, utility pipes and illuminated clerestory bands. Emissive fixtures respond to daylight without a shadow light per bay. Visible equipment and illumination do not establish heat or electrical supply; that remains S8b.I8 / 6f.
  - [Matched in-game views](docs/images/settlement_s8b6cd.jpg): warm seed 4061729609 (left) and snowy seed 1576312142 (right), flight, ground and dusk. Each requested 15,000 m² and fitted nine 24 m by 22 m shells: only 4,752 m² gross enclosure per site before excluding aisles and support space. Comparable size does not mean adequate productive area; address in 6e. No rebake or new save key.
  - `test_greenhouse_climates` checks climate selection, both matched sites, doors at grade, wall and roof hits on all 18 modules, transparent vs sealed envelopes and dusk response. Set `IGN_CAPTURE_GREENHOUSES=1` for the graphical review. Seven combined headless Godot tests passed (5,962 checks).
- [x] **S8b.6e — Agricultural area balancing.** Measure outdoor planting on a 1 m grid using the actual crop mask, excluding margins and tracks. For both covered types credit only fitted growing modules, once per farm cell: 24 benches of 1.29 m by 8.5 m, or 263.16 m² per module. The sealed hall assumes the same single-level bed layout as the glasshouse. No credit for aisles, storage, power, service roads or unused land. These are footprint estimates, not crop yield.
  - Preserve accepted settlements and reserve against neighbouring footprints. Grow on adjacent suitable land first, then try secondary parcels with fitted access, including shared service junctions and straight, checked diagonal exits between corner houses. Up to 16 passes within the accepted survey. Keep only net improvements within the upper tolerance. Report local deficits without offsetting them by surpluses elsewhere.
  - Comparison bake `0d66d65d…` (new terrain-first save, S8 unchanged): 260 of 285 requests within ±20%, previously 60. Outdoor 162/167 (two with no planted land), glass 48/54, insulated 50/64. Remaining local shortfalls total 105,466 m² outdoor, 143,154 m² glass and 254,997 m² insulated, rounded. 25 sites still below tolerance. Inspect `initial_crop_m2`, `planted_m2`, `crop_shortfall_m2` and `farm_passes` per site or run the bake tool with `-- terrain-first verify` for aggregate figures.
  - [Warm and snowy controls](docs/images/settlement_s8b6e.jpg): seeds 4061729609 and 1576312142 each rose from 9 to 57 modules, or 2,368.44 to 15,000.12 m² planted against 15,000 m² requested. [Outdoor control](docs/images/settlement_s8b6e_fields.jpg): seed 4067578864 rose from 36,533 to 46,283 m² against 45,000 m² requested. 857 sites and 32,573 homes retained. All 835 terrain-first walking networks connected. 178 native tests and 7 Godot tests passed. Heat and electricity supply are still unverified; address them next.
- [x] **S8b.I8 / S8b.6f — Energy, heating and lighting.** Covered farms now require a fitted local station and verified service routes. A requested energy role or unused reservation earns no supply. First try a fitted power platform, then a suitable vacant platform beside a farm lane, then convert one growing hall and subtract its beds. Withhold unserved halls instead of substituting outdoor crops. All sites in this bake resolved locally; there is no inter-settlement grid or utility economy.
  - The solver reconstructs the shared road tree on load, checks both halves of each gate, junction heights, a 15% profile grade limit and a 4 km maximum source-to-hall run. Dedicated farm supply only; other industrial loads are not booked against these stations. Trial game capacities: nuclear 10 MW electric / 12 MW heat; wind or solar with storage and heat pumps 6.5 MW electric / 5 MW heat, assumed COP 3. Loads use fitted bed area at 100 W/m² electric plus 100 W/m² heat (180 W/m² for snowy farms). No cold solar or wind-only snowy supply. Nuclear stations retain the 128 m housing-centre setback.
  - Terrain-first save key `bfcb4cf9…`: 118 covered sites, 13,017 growing halls, 84 nuclear, 25 wind and 9 solar stations. All 59 snowy farms have local nuclear service. Longest run 3,972.4 m. Five halls were traded for stations; 260 of 285 agricultural requests still meet the area tolerance. Default S8 is unchanged. [Station, connection and dusk inspection](docs/images/settlement_s8bi8.jpg): warm and snowy control sites both have nuclear suppliers, 57 growing modules each. Orange supply and blue return pipes share an overhead rack with a dark electrical tray. Grow lights require connected terminals. Review detailed support and vehicle clearances in I9–I10.
  - 179 native tests passed, including disconnection, excessive load, incompatible generation and unmet-supply cases. Seven graphical Godot tests passed (52,350 checks), including network endpoints and lamp response. All 835 adaptive settlement walking networks remain connected.
- [x] **S8b.I3 — Food processing and storage.** [Flight inspection](docs/images/settlement_s8b_i3.jpg), seed 4137691550. Grain elevators, covered conveyors, twin-roof packing halls and cold stores with condenser banks. Start the intake sequence near local crop reservations or fitted greenhouse buildings when present. Of 74 fitted processing settlements, 23 have local cultivated land; the others assume regional deliveries, not verified trade routes.
- [x] **S8b.I4 — Manufacturing and machinery.** [Flight inspection](docs/images/settlement_s8b_i4.jpg), seeds 3160894376 and 3194915444. Sawtooth workshops, compact service shops and depots at 40 general manufacturing sites. Roller lines, tractor yards and cultivators distinguish 35 machinery sites.
- [x] **S8b.I5 — Heavy machinery and metallurgy.** [Flight inspection](docs/images/settlement_s8b_i5.jpg), seeds 3090523990 and 2915115862. 47 heavy machinery sites feature tall assembly bays, gantries and tracked test rigs. 36 metallurgy sites use furnace towers, inclined ore feeds, rolling mills and steel coil storage.
- [x] **S8b.I6 — Electronics and robotics.** [Flight inspection](docs/images/settlement_s8b_i6.jpg), seeds 260016671 and 2450809224. Sealed cleanrooms with roof air galleries, ventilation banks and airlocks at 33 electronics sites; fenced manipulators and pallet conveyors at 27 robotics sites. Machinery is static exterior scenery. No aerospace production outside the base.
  - Terrain-first only. Select deterministic assemblies on the existing factory platforms without changing housing, power, agricultural land or save key. All 12,525 fitted factory lots across 292 settlements passed footprint checks. 75 additional production requests have no fitted factory platform; they are not counted as built. Review these gaps, nearby suppliers and inter-building connections during I9–I10. Eight Godot tests passed (167,694 checks), including all 835 walking networks. Run `test_production_districts` with `IGN_CAPTURE_PRODUCTION=all` for unlabelled flight comparisons, or select `i3`, `i4`, `i5` or `i6`.
- [x] **S8b.I9 — District integration.** Fit tapered loading aprons to the existing driveways, add lit enclosed conveyor spans between compatible adjacent halls, and route shared factory electrical ducts to reachable exchange or solar platforms. Keep dedicated greenhouse supply separate. Check both verges against nearby paths and obstacles before placing pipe supports. Overhead transfers have collision and a 4.5 m minimum sampled ground clearance. Retain the existing terrain-first catalogue and save key.
  - All 12,525 fitted factory lots have a road endpoint. 11,597 have a local duct route; 928 lack a reachable eligible electrical terminal in the current layout. Duct connectivity is not proof of generation capacity. Of 74 processors, 73 have a planted farm within 30 km (straight-line proximity, not verified deliveries). The 75 production requests with no fitted platform remain unbuilt. No new factory land was reserved in this stage.
- [x] **S8b.I10 — In-game review.** [Distance, connections, road level and dusk](docs/images/settlement_s8b_i9_i10.jpg). Warm seed 4137691550: 12 food-processing buildings and 5 transfers beside outdoor crops. Snowy seed 1576312142: 57 nuclear-served halls, 188 supported pipe sections. Heavy machinery seed 1064240350: 13 homes, 71 production platforms over 61.52 m of vertical relief, 26 transfers and 218 supported pipe sections. Minimum sampled pipe centreline headroom to underside across the two piped controls was 5.56 m; peak dock grade discrepancy across the production controls was 4.60 cm. These are sample and collision checks, not a swept-vehicle study. Roof markers are more visible at dusk; the industrial grid still reads strongly from a distance.
  - Reproduce with `test_integrated_districts` and `IGN_CAPTURE_INTEGRATION=1` in the graphical runner. Nine Godot tests passed (168,391 checks), including all 835 adaptive walking networks, supplier links, supported factory lots and original works. Use these results as the pre-I12 reference when measuring streaming cost separately from offline generation.

###### Industrial scale, separation and flight landmarks — terrain-first playtest

**Design principle.** Settlements should be interesting to discover from orbit, recognizable from the air, entertaining to fly around and believable on foot. Build on the terrain-first districts rather than replacing them. Preserve housing, populations, vessel attraction, the seven civilian industries, growing capacity, specialized equipment, loading areas and conveyors. Keep the authored sites and the base’s exclusive aerospace role. A small village may serve a very large industrial site. Do not impose a fixed building-size mix or reduce industrial selection to solve a placement problem.

The checked I1–I10 entries record earlier builds and tests. The following stages supersede the dedicated local utility rules; the earlier builds remain historical baselines. All dimensions and probabilities are configurable trial values. Keep the S8 control and the pre-I11 terrain-first bake as comparison points.

- [x] **S8b.I11 — Residential buffers and industrial separation.** Keep residential lots fixed. Reserve one clear 32 m planning cell (roughly one or two house lots) between housing and ordinary factories, workshops or power sites, including diagonal neighbours. Prefer 16–32 m for greenhouses. Preserve the existing 128 m centre-to-centre minimum for heavy industry and nuclear sites as an additional constraint. Fields and traditional windmills need no industrial setback. Let grass, trees, paths, minor roads and compatible farmland occupy the buffer.
  - Measure the clear strip from the **outer limit of grading**, including cut, fill, slopes, retaining walls and transitions, to the residential lot edge. Apply it during initial selection, retries, expansion and final surface checks. Move or split industrial land before sacrificing capacity; never move houses to accommodate a landmark. Report remaining conflicts and unmet demand. Seed 21 baseline: 370 of 835 adaptive settlements have edge contact with a factory or power platform, 373 including corners. Target zero such contacts in new adaptive layouts.
- [x] **S8b.I12 — Shared planetary grid and underground utilities.** Assume regional sharing of surplus power and heat. Keep cold-climate heating, lighting and insulated snowy halls; imply nuclear-backed regional supply in snowy areas. Do not require a local generator, an exact load balance or a visible connection for a farm to operate. Remove the dedicated-supplier acceptance test and the fallback that trades growing space for generation. Recover those beds where suitable; keep compact stations as optional local assets.
  - Retire inter-building utility racks, overhead lines, supports, collision and avoidance obstacles. Do not replace them with long visible strips on every road. Keep occasional cabinets, access covers, substations, plant-internal pipes, material conveyors and service roads. Decouple night lighting from the old terminal count. Replace local-supplier regression checks with shared-grid, lighting, capacity and unobstructed-approach checks.
- [x] **S8b.I13 — Multi-cell rectangular platforms and wider blending.** Use the 32 m grid to find land, not to limit building size. Survey the whole rectangle, apron and transition, including edges and corners. Try both axes and contour-aligned orientations; choose an elevation that balances cut and fill. Trial 10–20 m industrial cut/fill limits, up to 30 m only in exceptional cases, with 30–120 m transitions widened as relief increases. Keep residential limits unchanged. Allow retaining walls where gradual slopes cannot fit without encroachment.
  - Trial flat rectangles: 32 × 32 m for existing modules, 64 × 96 m for medium halls, 96 × 160 m for large plants, 160 × 224 m for major complexes and 256 × 320 m for exceptional sites. These are **platforms**, not mandatory building dimensions. Reserve the complete earthwork envelope separately. Verify drainage and water clearance, protected land, neighbours, road grades, door and dock contact, collision, terrain masks, streaming bounds and impact protection against the final surface.
  - **Fallback order:** fit inside the district → rotate → adjust elevation → widen the blend → try nearby satellite land → reduce size or split across terraces → retain the existing small-module arrangement where it fits. Never relax the buffer or reject a successful settlement for an optional large building.
- [x] **S8b.I14 — Restore the original full-size assets.** Keep large industrial buildings and nuclear plants open at the perimeter, including authored sites and satellites. People respect working areas without security fences, gates or invisible boundary walls. Retain physical collision on buildings and equipment, local machinery guards and residential garden fences. Make the original nuclear plant, solar thermal tower and mirror field, large wind farms and boxy generic factory available to procedural terrain-first settlements, not only fixed sites or S8 fallbacks. Preserve authored scale, footprints, collision, moving blades, mirror tracking, illumination and cooling-tower steam. Retain compact generators, photovoltaic arrays and all specialized production assets. Test each original asset independently before mass placement.
- [x] **S8b.I15 — Independent satellite placement and trails.** After fixing the settlement, search suitable nearby land for each large landmark. Associate it with the settlement for discovery without adding a separate village or population. Prefer distances from the residential outskirts of 200–800 m for a generic factory, 300–1,500 m for solar thermal, 300–2,000 m for a wind farm and 500–2,000 m for nuclear. These are soft ranges; a more distant site is acceptable if the relationship is clear from the air. Respect hard clearances and avoid conflicts across settlements.
  - Try a narrow trail or service road to the nearest suitable street. If no reasonable route fits, keep the landmark without forcing a steep cut or rejecting the village. Record connected and unconnected cases separately. Include detached footprints in streaming, collision, protection and discovery checks without treating the open ground between sites as occupied.
- [x] **S8b.I16 — Larger halls and consolidated greenhouses.** Combine suitable adjacent cells into continuous buildings with shared roofs, walls, ventilation, loading fronts and service access. Trial 40 × 60 m production halls, 80 × 120 m factories, 100 × 180 m heavy assembly halls, 100 × 200 m greenhouse complexes and 120 × 200 m warehouses where the platform and apron fit. Keep workshops, cranes, storage, test yards and robotic cells as supporting facilities. Preserve glass and insulated variants. Remove redundant internal roads only after checking access to all remaining doors, docks and growing areas.
  - Compare net planted area, industrial capacity, road area and building footprints before and after consolidation. Count each occupied floor footprint once, never the entire platform. Retain the 6e agricultural target and report shortfalls. Keep the smaller arrangement if consolidation worsens fit or capacity.
- [x] **S8b.I17 — Traditional windmills.** Restore the original animated mill and its footpath as a cultural landmark independent of wind power, industrial selection and resident counts. Prefer an exposed grassy edge, field or low rise 30–200 m from housing. Check foundation contact, sail sweep, collision and visibility. Skip an unsuitable mill site without disturbing the village. Start with the highest likelihood near outdoor farming and food processing; allow occasional pairs or groups in larger agricultural settlements. Include ordinary and fox villages.
- [x] **S8b.I18 — Regional preferences, distribution and flight review.** Favour solar thermal as the major solar landmark in suitable warm regions (trial 70% thermal, 30% photovoltaic); retain supplementary photovoltaic arrays. Prefer wind on exposed terrain and nuclear in cold regions. Measure requests, successful placements and failures separately by climate and asset, distinguishing authored, procedural, retained S8 and compact variants. Compare the seed 21 full-size counts below as references, not quotas. Investigate material losses rather than compensating with more small buildings.
  - Inspect unlabelled approaches from several kilometres, orbital and low passes, day and night. Check silhouette recognition, tower and blade visibility, moving-part collision, smooth detail transitions, open approaches between turbine groups, room to circle cooling towers and long roof passes. Keep intentional openings legible; avoid hard-to-see utility wires. Flight opportunities should arise from credible spacing, not obstacle-course layouts. Recheck at walking height and include a small residential core with a dominant industrial landmark.

| Seed 21 landmark baseline, including fixed sites | S8 | Terrain-first before I11 |
|---|---:|---:|
| Original nuclear plants | 159 | 1 |
| Original solar thermal plants | 108 | 2 |
| Original wind farms (sites, not individual turbines) | 265 | 8 |
| Original generic factories | 327 | 2 |
| Traditional windmills | 0 | 0 |

**I11–I18 playtest results — seed 21.** Use `-- --terrain-first` and a new comparison save. The S8 default is unchanged. Catalogue key `ed4faad1f41cbb156a29a601d6e02334e167b82be098c08b84db15942689ac54`, summary fingerprint 742164172, 95,797,765 bytes. The 857 settlements (835 adaptive and 22 retained S8) contain 32,573 homes. The serialized residential cluster geometry, including house positions and frontage street widths, matched the pre-I11 fingerprint. Preserve the broad streets and close residential neighbourhoods. Only industrial satellites should spread outward.

| Landmark | New adaptive placements | Total including fixed sites and S8 fallbacks |
|---|---:|---:|
| Full-size nuclear | 219 | 220 |
| Solar thermal | 104 | 106 |
| Wind farms | 394 | 402 |
| Original boxy factory | 362 | 364 |
| Traditional mills | 248 | 248 |
| Large production halls | 365 | 365 |
| Continuous growing ranges | 157 | 157 |

- **Buffers and service.** No fitted adaptive industrial platform shared an edge or corner with a home. 5,052 candidate pads were left clear. Service lanes may cross the green strip. Compact factory lots fell from 12,525 to 11,531, all with road access. Large halls supplement these; do not equate their floor area to simulated throughput. Dedicated overhead distribution, supports and long cable covers were removed. Heat and electricity are implicit regional services, including nuclear-backed polar heat; grow lighting does not depend on a local station. Internal plant equipment and material conveyors remain.
- **Land and capacity.** The planner surveys oriented rectangles near the district edge or on nearby land rather than rebuilding accepted housing or merging occupied house lots. It fitted 2 small, 276 large and 87 major production platforms (64 × 96, 96 × 160 and 160 × 224 m respectively). Peak sampled cut/fill was 24.18 m. The 256 × 320 m exceptional option remains a trial size, not a placed variant. The new hall shells cover about 483 ha. Summed service-road length times width, before deducting junction overlap, fell from about 3,524 to 3,489 ha, excluding landmark trails. The 65 glass and 92 insulated ranges hold 3,588 bench sets in addition to 10,605 small growing modules. 277 of 285 farm requests are within 20% of target (162/167 outdoor, 52/54 glass, 63/64 insulated), previously 260. Eight shortfalls remain.
- **Connections.** 1,549 of 1,849 new landmarks have terrain-following trails, including all 248 mills. The other 300 are detached without a trail. A trail is a surface marking, not a graded vehicle route. Detached sites retain owner discovery without filling the intervening gap. The 70% solar thermal preference is a draw, not a quota. Full-sized sites are counted separately from compact utility buildings.
- **Flight review.** [Landmarks](docs/images/settlement_s8b_i18.jpg) and [approaches and dusk](docs/images/settlement_s8b_approaches.jpg). The solar tower and cooling towers are strong visual anchors. Wind turbines are less distinct at 3 km; the 9 km overhead view was cloud-obscured. These are sampled camera passes, not a completed orbital visibility or swept-aircraft clearance study. Retest long-range contrast, moving-blade contact in flight, terrain transitions, blocked views and climate-by-asset rejection rates across seeds in S8b.12 before promotion.
- **Checks.** All 180 native tests and the 11-test Godot settlement regression selection passed. The extended graphical `test_landmark_rollout` with `IGN_CAPTURE_LANDMARKS=1` passed 159,235 checks. The fresh and reloaded comparison summaries matched. The 835 adaptive walking networks remained connected.

###### Generation cost, larger settlements and acceptance

- [x] **S8b.10 — Measure and improve generation speed.** Offline only: reuse the 8 m survey lattice on same-anchor expansion, prune road bends only when their score cannot win, and skip expensive surface validation on already failed proposals. Keep full validation on every viable layout. Group potentially overlapping farm searches by their existing 2 km dependency radius, preserving catalogue order within each group. At runtime, index nearby fixed stamps, terraces and settlement zones; retain ordered linear lookup for broad queries and always include subsequent impacts.
  - Seed 21, terrain-first, six workers. Run the bake tool with `-- terrain-first` for timings or `-- terrain-first verify` to read the bundled world. One instrumented baseline and two optimized runs, in seconds. Worker times sum elapsed time across concurrent workers; retries are a subset of fitting and validation. Do not add the worker rows to wall time. Timings vary with machine load.

| Offline stage | Baseline | Optimized 1 | Optimized 2 |
|---|---:|---:|---:|
| Total catalogue build, wall time | 93.74 | 55.82 | 44.53 |
| Placement proposals, wall time | 48.38 | 39.91 | 34.46 |
| Farm balancing, wall time | 38.97 | 9.57 | 5.93 |
| Landmark placement, wall time | 3.29 | 3.28 | 2.01 |
| Write and verify, wall time | 2.63 | 2.59 | 1.71 |
| Survey, summed worker time | 48.09 | 42.15 | 37.10 |
| Road fitting, summed worker time | 111.85 | 85.11 | 74.46 |
| Surface checks, summed worker time | 115.91 | 97.76 | 83.68 |
| Retry subset, summed worker time | 133.96 | 102.24 | 87.62 |

**Output equivalence.** Same 1,705 surveys and 2,319 trials. Reused 4,608,050 terrain samples, ran 1,696 candidate surface checks instead of 2,319, and scheduled 283 independent farm groups. The baseline and both optimized bakes matched the pre-change catalogue byte for byte (95,797,765 bytes; summary fingerprint 742164172). No new save key or layout change.

**Arrival checks.** Two fresh graphical runs per build, Godot 4.8 Forward+, RTX 4070, 960 × 540, 30 pixels per cell. Run `test_terrain_first_arrival_cycle` for the base and town 3090523990 in daylight. Catalogue preparation was 1.29–1.30 s before and 1.31–1.42 s after (read/decode about 0.49–0.54 s). Separately, the first base arrival took 4.00–5.04 s before and 3.93–5.06 s after; relocation 1.35–1.87 s before and 1.27–1.79 s after. No clear startup speedup. Visible terrain, not local collision, still determines first arrival. Preserve the opaque cover, pause and readiness checks. All 181 native tests and 14 selected Godot tests passed, including the indexed/linear comparison, save restoration and catalogue checks.
- [x] **S8b.11 — Larger settlements experiment.** [Same-scale flight comparison](docs/images/settlement_s8b11.jpg), read left to right, top to bottom. Residential-only fox site 2493519492, 47.155768° N, 114.294360° W. Use the same anchor, seven neighbourhoods, street widths and 41-cell survey for the three trials. The expanded survey has 3,362 potential housing slots before roads. This is a deliberately favourable site, not a planet-wide capacity estimate. The standard small-town ceiling remains 150 homes. The trial cache accepts up to 350 adaptive frontage records, not 350 neighbourhoods; the largest test uses 175 rows of two houses each.

| Layout | Actual span | Reserved residential land | Road length / sections | Walking paths | Peak plot cut / fill | Residents / requested | Arrival |
|---|---:|---:|---:|---:|---:|---:|---:|
| 150 control | 768 m | 12.39 ha | 5.22 km / 253 | 403 | 0.22 / 0.28 m | 94 / 125 | 4.03 s |
| 150 wider | 1,120 m | 12.90 ha | 5.32 km / 255 | 405 | 0.34 / 0.44 m | 94 / 125 | 3.94 s |
| 220 | 1,216 m | 17.92 ha | 7.69 km / 375 | 595 | 0.34 / 0.44 m | 94 / 170 | 4.30 s |
| 350 | 1,227 m | 29.18 ha | 12.37 km / 600 | 950 | 0.34 / 0.44 m | 94 / 253 | 4.72 s |

**Interpretation.** Land measures occupied 32 m planning cells including streets, not roof area or a bounding rectangle. Peak road grade 15% throughout. Times are one matched graphical relocation pass at 960 by 540, RTX 4070, 30 pixels per cell, excluding catalogue preparation. A second run during other tests took 4.18–5.86 s. Do not infer a fixed timing penalty. The wider 150-home case looks separated from the air. At 350 the town fills in more than it spreads, but the same 94 distinct fox residents are distributed more thinly. Ordinary identity limit 125. Keep these layouts experimental; review crowd density and less regular street shapes before any promotion.

**Reproduction.** Use `-- --terrain-first` alone for the control. Append `--town-trial=150`, `--town-trial=220` or `--town-trial=350` for one pre-generated substitution. These flags change only this town and give each trial a separate save root. The offline bake tool accepts `-- town 2493519492 350 1100` (substitute the desired count; append `verify` to read only). `test_larger_towns` compares all four with `IGN_CAPTURE_LARGE_TOWNS=1` for the graphical sheet. All three overlays repeated byte-for-byte; neither original catalogue changed. All buildings streamed, seven districts had assigned residents, the route graphs were connected and the maximum measured tread error was 1.53 mm or less. The 350-home save restored successfully. 182 native tests and three selected graphical Godot regressions passed.

- [x] **S8b.12 — Planet-wide acceptance.** Terrain-first passes the three-seed candidate checks; proceed to S9.1, not automatic promotion. Keep the default S8 world and save roots unchanged. [Full measurements, hashes, rejected site IDs and failure details](docs/settlement_acceptance_s8b12.json) · [Northern and southern resident and flight views](docs/images/settlement_s8b12.jpg).

| Village seed, 3× | Candidates | Placed S8 → candidate | Rejected | Homes | Industry fitted / drawn | Two S8 bakes (s) | Two candidate bakes (s) |
|---|---:|---:|---:|---:|---:|---:|---:|
| 21 | 924 | 851 → 857 | 73 → 67 | 32,068 → 32,573 | 478 → 493 / 547 | 101.54, 101.27 | 39.24, 41.95 |
| 42 | 950 | 877 → 879 | 73 → 71 | 32,940 → 33,458 | 509 → 523 / 581 | 79.21, 78.89 | 35.56, 35.52 |
| 83 | 931 | 866 → 868 | 65 → 63 | 31,024 → 31,109 | 486 → 500 / 556 | 105.99, 106.13 | 34.26, 34.37 |

**Method.** Run the editor bake tool with `-- acceptance 21`, then `-- audit 21` (also 42 and 83). Each comparison requires its matching isolated S8 control. Candidate timings exclude making that prerequisite. The six repeat pairs matched byte for byte, all summaries matched reloads, and both seed-21 files matched the shipped catalogues. Summary reloads took 0.20–0.21 s for S8 and 0.58–0.62 s for terrain-first, not full scene startup. The five shipped catalogues were unchanged.

**Distribution.** Combined S8 → candidate categories (hamlet through small town): 715/602/516/413/348 → 802/514/518/413/357. Neighbourhood counts (one through seven): 1563/410/139/214/90/80/98 → 1590/375/141/234/106/72/86. More hamlets and fewer small villages; no net loss of homes or industry on any seed. No previously placed settlement or fitted industrial site ID disappeared. Of 2,604 candidate settlements, 2,536 are adaptive and 68 retained S8. 1,189,491 walking paths connected within their adaptive towns. The candidate has 1,138 original factories, 321 solar thermal stations, 679 nuclear plants and 1,180 wind farms including fixed sites. Of 5,729 adaptive landmarks, 4,887 have trails, including all 785 mills.

**Agriculture.** Within ±20% of planted area: warm 320/329, temperate 358/367, cold 112/117, snowy 150/156. The 29 shortfalls outside tolerance are recorded by site. Total local deficit across all 969 measured requests is about 59 ha, without offsetting by other farms’ surpluses. Exclude 20 retained-layout and 83 rejected farm requests from this coverage denominator. No cold outdoor crop, uncovered snowy farm, non-civilian industry, failed crop recount, protected footprint or industrial setback violation was flagged in the adaptive checks. Shared heat is a world rule, not a simulated utility balance.

**Exception and scope.** S8 control seed 21, site 3381006907 (9.668015° N, 51.011305° W), fails the foundation support check both alone and in the final terrain. The candidate passes at the same point with 71 homes. The paired audit returns a nonzero result for this control; retain the exception until resolved rather than weakening its threshold. All candidate audit flags were clear. These are sampled surface, profile, graph and footprint checks, not exhaustively flown routes or an export test.

**Gameplay.** Seed 21, Godot Forward+ 960 × 540: 19 graphical tests, 308,620 checks; 182 native tests. `test_acceptance_hemispheres` with `IGN_CAPTURE_ACCEPTANCE=1` checks natural ordinary and fox casts, seasonal outfits, ground contact and aerial discovery in each hemisphere. The 350-home experimental arrival took 5.32 s and restore 1.64 s in this run, with 94 unique residents. No category or crowd limits changed. Standalone packaging, missing or stale files and cross-restart checks remain S9 work.

**Bake and save policy for every step.** Keep generation offline. Version the catalogue and include changed geometry, rules and settings in its key whenever they affect the layout. Verify fresh versus cached plans and ship a matching bake for each playtest. Preserve layout-key save isolation, fail clearly on a missing or stale required catalogue and never regenerate synchronously during startup. Record counts and fingerprints for each approved bake; the S8 reference totals are not permanent quotas.

##### S9 — Release verification and rollout decision

- [x] **S9.1 — Standalone Windows build.** Windows x86-64 release 0.3.3, Godot 4.8, seed 21. All five exported catalogue files matched the source bakes byte for byte. The two full catalogues loaded from the package without an editor or development cache. Both contained 924 candidates.

| Layout | Placed | Homes | Metrics fingerprint | Save key |
|---|---:|---:|---:|---|
| S8 compatibility | 851 | 32,068 | 3205717785 | `cd71c9dccc53603bd41bb6b1c1438da9a26d88a6e860d2ddaa119ad33d3d3db2` |
| S8b terrain-first (default) | 857 | 32,573 | 742164172 | `ed4faad1f41cbb156a29a601d6e02334e167b82be098c08b84db15942689ac54` |

**Recovery.** In a disposable installation, separately remove each full catalogue from the package index, change its key, and damage its payload. All six launches exited 1 with the catalogue error before flight setup. Both missing-file checks also failed safely with valid local caches present. Standalone startup requires the bundle; a local cache cannot hide a broken installation. Restore the matching package, not the save folder. The restored package matched the original, and normal `-- --check-startup` launches of S8, terrain-first and the 350-home trial exited 0. All isolated save JSON files remained byte-identical after each failure and recovery launch.

- [x] **S9.2 — Gameplay regression.** The standalone game passed 33 tests (310,303 checks): 26 headless and seven graphical at 960 × 540, Forward+ on RTX 4070. The release runner resolves remapped scripts and rejects an empty run. [Standalone ground, flight and landmark views](docs/images/settlement_s9.jpg).

**Coverage.** Checked the first visible frame, base and satellite arrival and restore, on-foot and low-flight discovery, navigation, crowd gatherings and landed-craft restoration. The S8 discovery sweep covered 1,761 district approaches. All 396,557 pedestrian paths in the 835 adaptive towns connected. Checked ordinary and fox residents in each hemisphere, seasonal clothing, day/night, winter and precipitation, industrial setbacks, farms, greenhouse climates and all eight landmark types, including moving mill sails and turbine collision bodies. The 150-, 220- and 350-home trials stayed separate. In this run the 350-home site took 5.38 s to enter and 1.56 s to restore with 94 residents. These are individual observations, not performance guarantees. The high-altitude nuclear approach was cloud-obscured; the closer view showed the plant.

**Separate-process saves.** In addition to the 33 tests, four headless launches wrote and restored isolated saves. S8 site 416514628 retained 85 residents (cast hash 1900582144); terrain-first site 3090523990 retained 93 (2970399418). Both restored the player position, town, resident IDs and selected destination. The mismatched-key test rejected the wrong layout. To repeat, use a disposable export copy with an isolated app-data directory and set `application/run/main_scene` to `res://tests/run_tests.tscn` in the copy's override only. Run `-- test_arrival_new_game_and_town_restore` twice per `IGN_S9_WORLD` (`s8`, `terrain-first`), setting `IGN_S9_RESTART` first to `write`, then `read`. Compare the two cast hashes for each world. Remove the override before testing normal startup.

- [x] **S9.3 — Release decision (revised after visual review).** Use **S8b terrain-first** for normal launches. Existing `-- --terrain-first` shortcuts still select that same layout. Use `-- --s8-settlements` for the previous clustered world or `-- --legacy-settlements` for original saves. No layout keys changed, no saves were migrated and town trials remain opt-in. Terrain-first retained every previously placed site in the three-seed audit and passed the support check at the problematic S8 site.

**Open issues, not waived.** Resolve or explicitly accept the S8 foundation failure at site 3381006907 before unconditional release sign-off. Track the 29 terrain-first crop-area shortfalls out of 969 measured requests and the 68 retained S8 layouts across the three seeds. The packaged checks cover seed 21 and selected playable locations, not every terrain contact or a new frame-time benchmark. Recheck affected bakes, save access and gameplay before changing the default.

#### Terrain cost per chunk

Calculated example, craters of 20 m to 40 km covering 3 % of the ground in each size class:

| Planet radius | Craters on the planet | Craters affecting one 64 m chunk |
|---:|---:|---:|
| 200 km | 33 million | 1.7 |
| 1,737 km (Moon) | 2.5 billion | 1.7 |
| 6,371 km (Earth) | 33 billion | 1.7 |

**So the cost per chunk does not depend on the size of the planet or the number of objects.** Your idea scales to real planets.

**Building the ground** (`TerrainTree`, `build_terrain_mesh`):

- One octree of cubes for all distances, each with 32 cells along an edge, from 0.5 m per cell at your feet to the whole planet in one cube. A cell covers about 8 pixels.
- Dual marching cubes: one point per cell, moved onto the exact ground, with the exact slope as normal. Equal neighbours fit exactly; different sizes overlap by half a cell and have a skirt.
- Everything is calculated on worker threads. The coarser cube stays visible until the finer ones are ready, so there are no holes and nothing waits.
- What lies below the horizon or deep under water stays coarse.
- After a change, only the cubes that the object touches are built again. A new small crater was visible after about 0.05 s.

**Measured** on this computer (24 threads, GeForce RTX 4070, full HD):

| | |
|---|---:|
| Graphics card, whole picture | 0.9 to 4.2 ms |
| Slowest frame, descent from 60 to 10 km and low flight at 300 m/s, limited to 60 pictures per second | 17.1 ms |
| Complete view after a jump to another place, coarse picture first | 0.1 to 7 s |
| Holes in 16 test views | 0 |

The budget is met for the picture. **Not done yet:** a test of the solid ground at 300 m/s (60 m/s works), digging by hand (engines and crashes do it, section 6.19), choosing the order by where the vessel will be, and soft transitions between levels of detail.

The sea is an exact sphere of water through which the ground shines. From high above, the ground draws the water itself: the depth of the water is then a small difference of large numbers, which the graphics card cannot calculate, but every point of the ground knows its height.

### 6.7 Ground texturing

**Implemented** (`terrain_surface.gdshader`, `ground_materials.gdshaderinc`):

![A resident on different ground](docs/images/walking.jpg)

- **Ten materials** from ambientCG (free, CC0), packed by `tools/ground_textures.py`: grass, meadow, sand, ripples, gravel, dust, rock, layered rock, scree, snow. Colour, relief and height, 2048 pixels on 2 m: 1 mm per pixel, against 13 cm before.
- **The planet gives the colour, the material the structure.** The pictures are stored relative to their average colour, so one library serves all planets, and nothing changes colour between near and far. Colours and materials are chosen in `IgnTerrainDef`.
- **Material chosen by the terrain:** slope, altitude, latitude, distance to the sea, and noise. The two strongest are drawn; where they meet, the higher one covers the other, so grass grows between stones.
- **Sharp at every distance:** pictures of 2, 16, 128 and 1024 m follow each other.
- **No visible repetition:** each picture is mixed from two offsets that change from place to place.

It costs up to about 1.5 ms more than plain colours, at full HD on a GeForce RTX 4070. Later: materials painted by stamps, for example dark crater floors, and wet, shining sand.

### 6.8 Surface objects: everywhere, but only near the player

![Forest, meadow, Mars, Moon](docs/images/nature.jpg)

**Implemented** (`core/surface`, `SurfaceView`, `IgnSurfaceRule`). Rocks and plants seem to cover the whole planet, but exist only in cells near the player. A planet has a list `things` of rules; each says which shapes, how many, how large, at which heights and slopes, in which patches, and how far they are visible.

| Rule | Per 100 m² | Visible to | Solid | Can move |
|---|---:|---:|---|---|
| Grass, flowers | 750 and 60 | 40 m | No | No |
| Pebbles | 130 | 28 m | No | No |
| Stones, 12 to 75 cm | 1.1 | 170 m | Near bodies | **Yes** |
| Boulders, 1 to 5 m | 0.04 | 1.2 km | Near bodies | No |
| Bushes | 0.55 | 260 m | No | No |
| Broad-leaved trees, spruces, palms | 0.2 to 0.9 | 1.6 to 2.6 km | Trunk | Not yet |

- **Evenly spread and always the same:** a cell is a cube in space; its things follow from the rule and the number of the cell. The test compares repeated cells and the density in several directions.
- Things are drawn in groups with `MultiMesh`. Trees beyond 170 m are pictures taken from eight sides, which are lit like real ones.
- Grass takes the colour of the ground below it and grows only where the ground shader shows grass.
- About 90,000 to 140,000 things around the player in a forest: 7 to 8 ms for the whole picture at full HD on a GeForce RTX 4070, slowest frame 18.1 ms while running or flying at a limit of 60 pictures per second.
- **A kicked stone cannot fall through the ground.** Stones lie half buried, and for the physics the ground is only a thin skin: without help, almost half of them were pushed out at the wrong side. Now a stone is lifted out of its hole when it comes loose, and is compared with the exact shape of the ground at every step.
- All shapes are made by code: `tools/surface_assets` draws the leaves, builds stones and plants, and takes the pictures of distant trees.

Still missing: predefined things at fixed places (hangar, ruins), trees that fall, sounds.

**Rocks that obey physics (implemented):**

1. A rock is part of the group drawing, with a fixed collision shape when a body is near.
2. When something hits it, or an engine blows at it, it becomes a real rigid body.
3. When it has come to rest for a few seconds, it becomes a group member again, at its new place.

So only a handful of rocks are simulated at any time.

**Saving only what changed (implemented).** Each thing has a permanent identity: planet, rule with its version, cell, and number within the cell. The generator always produces the same cell. The save game stores only the things that lie elsewhere now, each exactly once, with its identity and its new place. When a cell is filled, it leaves out its own moved things and adds those that came to rest in it. So nothing can be lost or doubled, and an untouched place stores **nothing**. F5 saves and F9 loads.

Details that must be right:

- If a cell unloads while a rock is rolling, the rock is first set down on the ground.
- Changing a rule can change the numbering. Then its `version` is increased, and changes saved for the old version are forgotten.
- If the ground below is dug away, the objects on it are woken.
- Cells are also loaded around vessels that are simulated without the player.

**Animals (implemented)** (`world/nature/animals`, `Wildlife`).

![Birds, a butterfly, a visitor on the capsule, a seagull](docs/images/animals.jpg)

| Animal | Where | What it does |
|---|---|---|
| Seagulls | Over the sea, and within about 2.6 km of it | Circle in long glides, swim, sit on the tower, the hall and quiet ships |
| Birds | On land up to 1.5 km high, by day | Fly as a flock, land and look for food |
| Butterflies | Only where a flower of the rules above grows, by day | Flutter around it |
| Dolphins | In water deeper than 9 m | Swim as a group, breathe, jump, and visit whatever floats |

- They exist only around the camera, below 600 m and slower than 75 m/s, and are never saved. They live in the coordinates of an anchor on the ground that goes along with the camera, like the launch site, so nothing jumps when the world moves.
- Each kind is one `MultiMesh`; wings and tails beat in the shader. All together take about 0.3 ms per picture.
- Nobody is hurt: they flee from the storm of an engine, from explosions, and from people who come closer than 7 m.

**Walking caves (implemented)** (`core/cave`, `TerrainStamp::Kind::Cave`).

- The stamp marks the entrance. Its turn points inward. Seed and size belong to the placement. Its optional `IgnCaveSettings` resource controls the cross-section, winding, chambers, slope, roof cover, branching and loops. Complexity sets how many chances there are for branches and returning galleries. A shared ramp, limited to 12° by default, becomes a level floor. Only the rock walls and ceilings are rough.
- A single plan per cave is used for carving, terrain and collision meshes, exposed rock and shelter from daylight. Rock and shelter are sampled in three dimensions, so plants can grow above the roof. Darkness is estimated from distance inward, not a light simulation. The walker's lamp also switches on underground by day.
- One cave by hand on Earth and three on Mars; press **0** in the planet explorer to visit the hillside north-east of the launch pad. The listed rules also find uphill entrances and sample roof cover before accepting a site. With the current seeds: 197 more on Earth (walking caves) and 354 on Mars (lava tubes). The plan indexes passages in 16 m slices along the inward axis for local SDF queries, including on kilometre-scale networks.

**Next, after trying the walking caves: tunnels made by water.** Winding passages from a sinkhole to a cliff or the sea. The sea is one sphere, so they fill with water below its level by themselves; rivers above it would need another kind of water.

Old save games need no care for now: the user deletes them.

### 6.9 Air: lift, drag and vapour from the visible model

**Decided: no separate air mesh.** The visible model is enough, if the question is asked differently: *which surfaces does the wind see?*

![Air forces from the visible model](docs/images/aero_prototype.png)

**The wind view.** The core looks at the whole vessel from the direction of the wind, through a grid of about 48 × 48 cells. Each cell finds the first surface it hits. From this one picture follow:

| Result | How |
|---|---|
| Drag, lift and turning force | Pressure on each cell depends on how directly the wind hits it; the rear side adds suction |
| Parts hiding behind others | Automatic, because only the first surface counts |
| Heat when returning | The same cells show which part takes the hot air |
| Vapour and plasma | They start where the outline, seen along the wind, stops widening |

Tests with the old part models, in Python:

- **Visible models work directly**, although they have 5 to 12 times more triangles than the hand-made air meshes, and holes. For the 3 m tank, both agree within 16 %; for closed shapes seen from the side, within 4 %.
- **Hiding is essential.** For a rocket flying straight, adding up its parts separately gives 21.2 m² of drag area. The whole rocket has 2.0 m².
- **A coarse grid is enough.** Grids of 24 to 96 cells across agree within 3 % with one of 200 cells.
- **It is calculated rarely.** Results are stored for a set of directions, and only updated when the vessel changes. With 200 directions the average error was 4 %, the worst 18 %; more directions or a direct calculation several times per second improve this. The choice is made by measurement in M2.

**Fins and wings need one extra rule.** The pressure method hardly lifts thin surfaces at small angles: at 5° it gives 0.015, wing theory 0.27, which is 18 times more. So a part can contain a `FinModule`. For rocket fins the module supplies the area and steering limit; its placement sets the centre and normal. It uses a simple curve: lift grows with the angle until it stalls.

More rules:

- Drag rises around the speed of sound, by a curve that is a resource and can be adjusted for fun.
- Air density: \(\rho = \rho_0 e^{-h/H}\), instead of the quadratic formula.
- The hangar shows centre of mass and centre of air force. In the picture above, the air force acts slightly *in front of* the mass, so this rocket wants to turn around. Adding fins solves it, and that is a nice thing to discover.

**Vapour, shock and plasma** are one effect per vessel, no longer six ribbons per part. Smooth rings and stripes are generated along the outline found by the wind view, and drawn by one shader: white vapour near the speed of sound in humid air, glowing plasma at high speed. Parts need no preparation for it.

**As built (M2).** The wind view is calculated in the core from all visible meshes, for a table of directions, in about 0.07 s in the background whenever the vessel changes. Fins follow the wing curve, drag rises around the speed of sound, and spacecraft recovery parachutes open by themselves when it is safe, half at first.

What the air shows follows from the same visible shape, without preparation of parts (`vessels/effects`):

![Exhaust, vapour and plasma](docs/images/air_effects.jpg)

| Effect | How |
|---|---|
| Exhaust | A volume of gas. Its spread follows from the logarithm of nozzle pressure over outside pressure: narrow with shock diamonds at sea level, a wide bell in space |
| Vapour | Clouds behind every shoulder of the outline, close to the speed of sound, in humid air |
| Trail | Clouds that stay in the air behind a running engine, up to about 18 km |
| Plasma | Bow shock and wake, from about \(\sqrt{\rho}\,v^4\). Component glow and heat-shield sparks use the separate thermal simulation below |

These are pictures only. Heat does not damage anything yet. The rocket hangar now marks the centre of air force.

#### Aircraft: one vessel, several wing patterns

Keep the vessel axes (+Y nose, +X right, +Z up), rigid body, visible shape, atmosphere and flight integrator. Build horizontally by turning the hangar view, not by giving aircraft a second set of physics. Wings should work on a rocket too.

**A0 — wind tunnel and free glide (core).** Run the core tests with `--test-case=aircraft:* --duration` to print the measurements. The test aircraft has a 7.5 m body, two 5 m by 1.7 m exposed rectangular wings with 5° dihedral, a 3.4 m² horizontal tail and a 1.6 m² vertical tail. Symmetric 10% sections, 1,200 kg including both wings; tail mass lumped into the body. These numbers describe a test fixture, not a finished aircraft.

![Measured lift, dihedral response and pitch stability](docs/images/aircraft_a0.png)

- At 40 m/s, density 1.225 kg/m³ and 5° angle of attack, with controls centred, the **whole aircraft** gives \(C_L = 0.048\) with the normal wind table, 0.041 and 0.054 with direct views at 40 and 400 cells across, and **0.380** with the table and existing fins together. All coefficients refer to the same 17 m². Mesh pressure and suction alone are not enough. The fins add to the mesh force; this is not a calibrated airfoil model.
- In a 3° sideslip towards +X, the **main fin pair alone** contributes −719 N m of roll at +5° dihedral, zero with flat wings and +719 N m at −5°. The sign reverses with sideslip. The whole aircraft can still roll with flat wings because the vertical tail acts above the centre of mass. Do not add a magic return-to-level torque.
- At 5° the pitch neutral point is 0.654 m aft of the wing mid-chord, compared with 0.797 m for the rocket's combined pitch/yaw marker. Estimate the former from changes at fixed controls, \(y_N = y_{CM} + \Delta M_x / \Delta F_z\), using ±2° around the chosen angle. Moving mass from 0.25 m ahead to 0.25 m behind this point reverses the pitch response. The horizontal hangar should suppress the marker for a near-zero denominator and check yaw, sideslip response and available trim separately.
- Solve for a fixed elevator input at 5°, then balance lift and drag against weight. Release at 1,000 m on a nonrotating Earth-sized game body, uniform air, 60 steps/s, no thrust, wheels, hold or feedback. Test undisturbed and with ±2° pitch offsets. The paired table with fins trims at 59.0 m/s, 9.58° down, **5.93:1** glide. It loses 294 m in 30 s. After 5 s, angle of attack stays within 0.01° of trim in all three trials. This checks short-term pitch recovery, not every lateral mode or stall recovery.
- A symmetric craft slowly banks with the normal 220-direction table (2.66° in 30 s). `WindTable::paired` also samples the reflected grid and directions, transforming the measured forces and moments back. Bank was below 0.001° in this trial. A one-wing airframe still rolls. This costs twice the samples. A2 opts in for wing-equipped vessels and includes the sampling mode in the cache key. Rockets still use the original table.
- Diagnostic only: removing the wings and tail from the wind view but keeping their fins gives 8.97:1 at its own trim speed, not a prescription to omit visible parts. Before balancing engine power, examine drag: the fin force is normal to the surface, so it already opposes forward travel at incidence. Do not simply add a second full drag or lift model. Compare any change against both the glide and the existing rocket tests.

**A1 — geometry (core).** `build_wing` joins ordered sections into one closed mesh per side, including a true pointed tip. Each section has a span station, mid-chord offset, chord, relative thickness, incidence and camber. Moving the mid-chord back gives sweep; varying incidence gives twist. Dihedral and port/starboard reflection apply to the whole wing. The same sections give panel areas, centroids and normals for the A0 fins. Camber currently changes the shape, not the fin lift curve. The centroid is not a claim about the actual centre of pressure.

**A2 — playable parts.** Three wall-mounted half-wings under *Air*. A rectangle keeps a constant chord, a tapered wing has a separate tip chord and mid-chord sweep, and a delta has a tip fraction and trailing-edge sweep. All allow thickness, incidence and dihedral. The hangar shows top and front outlines, sliders, numeric entry and per-wing figures. Pick up an existing wing to resize its group in place or move it. The existing radial tool corrects the upper side on opposing mounts; it does not mirror arbitrary branches.

![Wing patterns on the same vehicle](docs/images/wing_patterns.jpg)

One stored set of dimensions supplies the visible triangles, convex contact hull, fixed lifting panel, area centroid, mass and price. Provisional game balance: 18 kg/m² at 10% thickness, with a linear thickness adjustment. The core still approximates inertia by a cylinder, now aligned with the span. The wind view includes wing meshes. The balance markers and launch checklist are still the rocket ones. The launch test fits a wing pair to the Sparrow, checks tower clearance, reloads the flight and lifts off. This is not yet a piloted horizontal takeoff test.

**A3 — horizontal building and mirror symmetry.** Horizontal is a saved editor view, not a different vessel or launch mode. Only the displayed assembly rotates: the nose faces the door and +Z is up. Seat markers, attachment hints, balance markers, focus, ghosts and picking follow the display transform. Pan along the fuselage in this view. Upright remains the default for earlier designs.

Mirror reflects across the vessel YZ plane, distinct from radial 2x. A centreline mount stays single. Opposite copies link corresponding descendants for further placement, stage moves and edits. Each reflected part keeps a right-handed basis: reverse local Z in its geometry as well as reflecting global X. Ordinary meshes reverse triangle winding and tangent handedness; wings use the generator's port variant. Reflect module placements, nozzles and collision shapes, not the scale of a physics body. Save the links and handedness with the design.

In horizontal view the wing handles snap to the numeric editor's steps. Preview the pair during a drag, then check fit and commit one undo step. The launch regression builds a mirrored high wing horizontally, checks the mass on the upright pad and flies the vehicle clear. Runway launch is separate from the editor view.

**A4 — trailing-edge controls and aircraft balance.** One optional hinged section per half-wing. Fixed is the default, including for old designs. Span limits and chord depth cut the actual skin into two closed meshes. Split the original lifting panel into a control and the remainder, conserving neutral area and first moment. The hinge rotates both the animated skin and the moving panel's normal and force application point. Mass, contact hull and the cached mesh-pressure table stay at the uncut neutral geometry. This is a game approximation, not a simulation of the hinge gap or flow separation between surfaces.

Ailerons mix roll, elevators pitch, rudders yaw, and elevons pitch plus roll. Use the sign of each panel's moment arm about the current centre of mass. Add trim and clamp the combined command to the travel limit. In flight the existing manual/attitude controller provides the demand. Manual pitch up and right roll use +X and +Y on craft with these controls; old rockets retain their original steering conventions. The hinge can move in vacuum but produces no aerodynamic force there.

Horizontal balance uses the A0 pitch neutral point instead of the rocket's combined marker. The wind tunnel tests a copy at 40 m/s, 1.225 kg/m³ and 5° angle of attack. Keep trim, vary angle of attack by ±2° and sideslip by ±3°, and use the same wind and fin forces as flight. No thrust, wheels, jets, rocket steering, spin or hold. The stick test reports the change in moment along the requested axis. Pitch balance checks whether the full nose-up and nose-down commands bracket zero pitching moment. Scale all tank fuel together for a preview, not a staging or consumption simulation.

The hangar regression with a tapered main pair, rectangular tail pair and single clipped delta rudder illustrates the distinction: at full tanks the mass centre is 0.39 m ahead of neutral and the elevators can balance the pitch moment. At 10% fuel it is 0.91 m ahead, still restoring but beyond elevator authority at this test point. This does not demonstrate level flight or takeoff.

**A5 — powered flight and rolling gear.** A cockpit and wheeled gear select the runway independently of editor orientation. The ready-made **Skylark** uses the same sockets, mirror links and control settings as user designs. One seat, no reaction wheels. The 4.8 m fuselage holds 130 kg of fuel; a tractor propeller pulls from the nose. The tail cone is a separate fairing. Airframe and tyre dimensions, masses, tyre forces and power are game tuning, not specifications for a real aircraft.

![Skylark on the runway](docs/images/skylark_runway.jpg)

- The fixed-pitch propeller uses a smooth falloff from 8.2 kN static thrust to zero at 130 m/s forward through the air. Throttle and density scale available power. Fuel is charged for power rather than useful pull; the existing effective exhaust-speed field encodes rated consumption, not a rocket specific impulse. No thrust in vacuum or underwater. Propellers do not earn orbital delta-v, rocket plumes or blast. Only the cowling and spinner enter the wind table. A separate swept disk protects the rotating blades in ground collisions.
- **Propeller wash** lifts dust and pushes people, separately from rocket smoke. Spectators, villagers and the player lean into the outer wash or tumble in the stronger stream. There is no crater or debris jet. The disk projects a widening cone backwards. The runway and terrain are sampled along and across it; only points inside that cone lift dust. Nose-up brings the wash down; nose-down lifts it away. The effect follows actual propeller thrust. Dust stays in the local ground frame and disperses after shutdown. There is no material lookup.
- In the flight scene select **PropellerWash**. **Wash Cone** controls half-angle (12°), reach (35 m), sampling stations (8) and wind speed for people (36 m/s at the disk at full Skylark power). **Dust** controls turbulence (0.25), lifetime (2.5 s), drift speed (55 m/s), drag (0.7/s), lift speed, puff size, opacity, tint, particle limit and emission rate.
- The single 500 m by 34 m runway is fixed to the home launch site. Each deployed wheel ray samples the physical surface under the axle. A spring and damper carry the load; forward rolling resistance, side grip, nose steering and brakes act at the contact point. A solid bump stop limits suspension travel. The Skylark cockpit keeps its gear fixed. The aircraft remains a normal vessel using the same atmosphere, moving world and flight core.
- **Two-stage wheel bump stops.** Each main and nose wheel has a fixed, 160 mm wide convex prism instead of the small spherical hub. The flat underside stays 5 mm beyond full spring travel. The forward ramp rises at 3.5° for 950 mm, then 7° for 360 mm, ending 1.35 m ahead of the axle. Both mirrored wheels face forward. This invisible extension lets a small obstacle push the aircraft up before it reaches the axle. It can contact objects ahead of the visible tyre. No stone activation, extra rays or change to crash limits.
- **Rock rollout checks.** Place a fixed field-stone hull on the runway to isolate the strike from terrain slope. Skylark starts at 30 m/s with 180 mm exposed under one main wheel or the nose wheel; Peregrine starts at 50 m/s with 140 mm exposed under the opposite main wheel. Check the velocity change, hub and mass-centre rise, and sustained three-wheel contact after rolling clear. These are not rough-field touchdown tests.
- The test pilot in `test_skylark_runway_circuit` commands only throttle, normalised stick axes and brakes. No attitude hold, autopilot, direct pose updates or corrective forces. The test checks a three-wheel roll, climb before the end of the runway, two left turns with a downwind leg to the west, touchdown and a stop on the strip. The nearby hills to the northeast make a low right turn a poor choice. A separate test checks launch from the hangar, saving and loading, nose steering and braking. This is a reference flight, not an aircraft autopilot.

**A6 — jet aircraft.** Open **Peregrine** for an editable single-seat example. The 5.6 m body holds 650 kg of fuel. The pointed nose, raised canopy, side intakes and exhaust petals are modelled parts of the wind mesh. The integral scoops retain the original performance unless separate intake parts are mounted. These are game curves, not a simulation of a particular engine.

![Peregrine in the horizontal hangar](docs/images/peregrine_hangar.jpg)

- **Swept wing** uses leading-edge sweep (15–65°), independently adjustable tip chord and a sharp biconvex section (3–10% thickness). It shares the existing mirror, mount, area, mass, control-surface and force paths. The forward tip handle adjusts sweep and the aft one adjusts chord. A2 patterns keep their original settings and profiles.
- **Turbojet** has a fixed nozzle. Throttle, air density and forward Mach number set mass flow. Integral intake recovery builds through Mach 1.2, tails off past Mach 1.6 and reaches zero at Mach 2.2. No power in vacuum, underwater, in very thin air, above 25 km or in strong reverse flow. No vacuum delta-v or rocket blast. Exhaust can raise dust and push bystanders. The existing mesh drag rise through Mach 1 still applies.
- **Afterburner** is an optional, aligned child on the turbojet exhaust. It is not another engine or stage. The shared switch arms all fitted jets. From 85% throttle it gives 55% more thrust for 2.4 times the fuel flow. At full static power in sea-level air: 40 kN and 1.25 kg/s dry; 62 kN and 3 kg/s boosted. The moving aircraft uses actual inlet conditions.
- **Hangar propulsion comparison (A6.1).** Air-breathing stages show full static thrust, thrust / weight, initial fuel flow and endurance. Compare dry and boosted estimates side by side when the stage gains thrust from a fitted afterburner. The wind tunnel fuel slider scales all tank loads for the preview only. This neither powers the wind tunnel nor changes the launch configuration.
- **A6.2 — modular intakes.** The first external intake replaces integral supply on its ship. One unit per running jet. Direct axial connections take priority. Average the remaining supply curves over the greater of available intakes and unsupplied engines. Docked ships do not share air. A fixed cone trades 5% static power for recovery to Mach 2.8. The 160 kg adjustable unit trades 10% for automatic compressor bypass and a Mach 3.6 cutoff. Its separate spike retracts 0.56 m over Mach 1.2–3.2 in flight and during preview. The collision envelope stays extended. Apply effective inlet drag at each part centre, including side exposure and Mach correction, instead of treating a duct as a blocked wind mesh. The preview uses the home density profile and the flight engine model at the selected Mach, not a forecast of reachable speed.
- **Jet cockpit** reduces manual stick travel as dynamic pressure rises. It also allows the standard wheels to retract above 4 m when unloaded. Stowed wheels keep their mass but no longer contribute visible geometry, tyre contact, hub collision or aerodynamic drag. Deployment is instantaneous; there is no animated wheel well. The HUD indicates Mach, boost, wheel position and a low descending gear-up warning. Gear position and the armed switch survive saving.
- **Flight checks.** The automated Peregrine test rolls on dry thrust, arms boost, lifts off before the end of the strip, retracts the wheels, climbs over the hills and exceeds Mach 1.02 near level using stick commands. A separate test starts on short final at 60 m/s, glides to touchdown and brakes to rest on the runway. These are separate checks, not a complete jet circuit or an aircraft autopilot.

**A7.1 — procedural planforms and vertical profiles.** Double delta, cranked arrow, compound taper, elliptical and ogival delta join the original four patterns. Signed leading-edge sweep on the swept wing allows forward sweep. All nine have straight, gull and inverted gull profiles. Sweep and vertical breaks are independent percentages of developed span. There is no station editor. Curves use sampled sections; each interval supplies a local force, moment arm and convex contact hull. Remove internal end caps from the rendered and wind skins. A single control assignment drives local hinged pieces along the trailing edge. Mass follows developed area and thickness, not projected span. Existing designs default to straight. The entire aircraft remains a single rigid body with unchanged impact destruction rules.

**A7.3a — exposure to airflow.** The hangar and flight give each wind triangle a part owner. In each wind view, only the first triangle hit in a cell gets its projected area. A shield can therefore cover another part fully or partly, depending on orientation. This uses the existing wind grid, without changing drag or torque. Exact sampled directions, including both ends of a rocket, take their own measurement without blending in side views. Other directions interpolate nearby samples.

`IgnVessel.get_exposed_areas(flow)` takes the direction the air moves in vessel coordinates and returns projected square metres by part name. Zero flow gives zero areas. Stowed wheels and propeller blades contribute no triangles. Deployed wheels do. Open intakes contribute thermal faces but no pressure triangles (A8.2d). A replacement table never reports the previous assembly's areas: the dictionary is empty while a replacement is pending. Exposure alone does not change temperature or destroy parts.

**A7.3b — part temperatures.** Every part has one effective skin temperature in kelvin. In the Godot inspector, *Thermal* sets the heat capacity, initial and failure temperatures, and emissivity. These are game tuning values, not material specifications or hangar upgrades. A zero capacity setting uses \(80\,\mathrm{J/(kg\,K)}\) times dry mass (minimum one kg). The two capsules and shields have their own presets. Fuel consumption does not change the capacity. Saves carry the current temperature, not the material settings. Staging and docking carry each part's temperature with it.

- Direct aerodynamic heating uses the A7.3a front area and **air-relative** speed. At ambient temperature the input scales as \(A_{front}\sqrt{\rho}\,v^3\), limited by the intercepted kinetic power in thin air. It falls to zero at a speed-dependent recovery temperature. A shield protects whichever parts it actually covers; it is not a special immunity flag.
- The whole skin exchanges heat with air at \(293.15\,\mathrm{K}\), more strongly in dense or fast air. Net radiation uses \(\epsilon\sigma A_{skin}(T^4-T_{bg}^4)\), with a simplified effective background from \(230\,\mathrm{K}\) in space to room temperature in dense air. Skin area is estimated from the part cylinder or both faces of a wing. No heat flows between parts. Cooling continues when parked, off camera and during time warp.
- `get_part_state` reports `temperature`, `heat_capacity`, `failure_temperature`, `emissivity`, `heat_load` and `overheated`. Plasma effects, impact destruction and the existing cleanup of discarded debris remain separate.

**A7.3c — thermal breakup.** Stop live atmospheric flight at the first integration step at which a part reaches its limit. Remove all failed parts together. The surviving connected groups each become a rigid body with their own wind, contact and mass properties. Each centre inherits the original velocity at that point, including rotation. There is no decoupler kick. Predictions and isolated thermal probes do not destroy scene nodes.

- The most endangered part appears at 70% of the interval from initial to failure temperature, turns orange at 85%, and flashes and stops acceleration of time at 95%. Failure is immediate at 100%, with no structural solver, grace period or accumulated damage.
- A dry part sheds sparks. Remaining fuel contributes the same energy per kg as a crash, without adding the kinetic energy of orbital flight. A small game-tuned fraction drives a radial impulse on surviving pieces and nearby vessels. Projected area, distance and effective mass govern the kick. Its application point is approximated by the weighted centres of exposed parts. The blast can make a ship spin but cannot itself break an attachment.
- Keep the controlled vessel with the pilot's seat if possible. If that seat fails, follow another surviving crew member, including in a separated piece. Remember earlier crewed separations across saves so they can also take over. Occupants of failed seats return to base hurt under the existing crew rules. With nobody left to fly, return to base.

**A7.3d.1–4 — inspection and heat effects.** Holding the flight map-focus key (Tab by default) outside the map picks the nearest visible triangle on the controlled vehicle. This does not require active collision shapes. A quarter-second hover gives a subtle highlight and a card with name, live mass and current/limit temperatures. The arrow follows net temperature change; colour follows the same load as the warning, not visual brightness. No permanent panel or thermal map.

- `FirstFlight` exposes an **Incandescence** gradient in linear colour from 0 to 1000 °C. The exaggerated ramp starts at 80 °C and saturates at yellow-white. Stored glow depends only on temperature. A separate wind-facing accent uses incoming aerodynamic power averaged over the part skin, not net temperature change or the plasma strength.
- The two shields opt into cosmetic ablation. Intense direct heating drives the rim and downstream particles; a cumulative cosmetic dose leaves irregular marks in shield coordinates. Saves retain `scorch` on the part; old saves start clean. There is no ablator inventory, mass loss, erosion, change to heat capacity or reduction in protection.

**A8 — aircraft instruments, aerodynamics and handling (agreed plan).** Performance must come from the parts, their placement and the resulting forces. Do not set speed limits, thrust bonuses or steering multipliers by aircraft name. Use the ready-made aircraft as test cases, not as special cases in the simulation.

| Step | Scope and acceptance checks |
|---|---|
| A8.1 | **Implemented:** aircraft use local +Z at the top of the ball, rockets retain -Z. The horizon, velocity, retrograde, guidance, vessel target and surface destination use the same frame. Checked level flight, pitch, bank and inversion; no change to steering or physics. |
| A8.2 | **A8.2a–e complete:** nacelle geometry, connection-aware openings, effective resistance, thermal shielding and comparative flight testing. Longer-run handling issues are tracked separately in A8.3. |
| A8.3 | **A8.3a–b accepted in play; A8.3c reviewed:** keep current ATT behaviour. Next: Skylark handling and extended regression tests. Retain stalls and natural turning inertia. |
| A8.4 | Add flight-envelope regression tests using the player input path, not just direct core commands. Cover level acceleration, banked turns, rudder response, stall recovery and pull-outs from 10–15° descents with measured altitude loss. Retain takeoff, landing and rocket checks. |

**Why this order.** At 1,500 m, gear up and full throttle, the initial force comparison found the Ravens close to zero net forward force near Mach 0.7 dry and 0.84 boosted. Removing the engine-stack meshes only from a diagnostic wind calculation greatly reduced frontal resistance. These are observations, not target speeds. Isolate the cause before tuning handling: a drag correction changes the flight envelope. The existing jet takeoff tests bypass the manual pressure limiter.

##### A8.2 — nacelle drag: findings and decisions

**Measured before the fix.** Godot force samples, 1,500 m above sea level, gear stowed, full throttle. The first table is head-on resistance at Mach 0.7 and zero angle of attack. Each row removes more of the engine-stack triangles from the wind calculation only. The last row is a diagnostic, not a proposed model.

| Wind geometry | Peregrine | Raven | Raven Mk II |
|---|---:|---:|---:|
| Original | 10.76 kN | 55.74 kN | 55.09 kN |
| Turbojet front caps removed | 10.76 kN | 44.50 kN | 44.03 kN |
| Also omit recessed disks, bores and mating caps | 11.16 kN | 29.22 kN | 29.34 kN |
| Also omit flat lips, keeping exterior petals and jackets | 11.08 kN | 17.52 kN | 16.86 kN |
| Entire stack omitted | 11.65 kN | 14.09 kN | 13.90 kN |

**Cause.** The dedicated intake model excludes its visual triangles. On the twin jets this exposed the next part’s solid cap to the wind grid: together the two turbojets presented 1.753 m² on Raven and 1.734 m² on Raven Mk II head-on. Peregrine’s fuselage shields its single turbojet. Opening just the cap leaves the recessed turbine face and flat annular ends in the flow. The grid presses on the first surface and pulls at the last, irrespective of triangle winding. Hiding the whole stack would also discard real side forces and moments.

**Decision and scope.** Keep the visual meshes and contact hulls. Derive the wind mesh from the same part profiles and use it in both the hangar and flight. Model intake resistance separately from the wind mesh. Do not change thrust, recovery, fuel use, boost, Mach factor, lift, stall or controls to compensate. No named-aircraft exceptions.

| Step | Scope |
|---|---|
| A8.2a | **Implemented:** the hangar and flight use cached exterior faces from the turbojet and afterburner profiles, including mirrored petals and jacket. Caps, bores and flat lips are absent from the wind mesh, not the visual mesh. Collision hulls are unchanged. |
| A8.2b | **Implemented:** resolve open mounting faces from the current part tree, socket positions, axes and docked-ship membership. Shared air supply is not a hole through the engine face. |
| A8.2c | **Implemented:** charge effective inlet and rim losses per open intake, and outlet and rim losses once at the terminal nozzle of each turbojet. |
| A8.2d | **Implemented:** separate thermal exposure for open intakes and terminal nozzles. Verified drag isolation, hangar/flight agreement, shielding and loss of an intake. |
| A8.2e | **Complete:** 30 matched flight profiles and permanent regression coverage. See the extended-run finding below. |

The diagnostic exterior-only geometry changed **net forward force** at Mach 1 with afterburners from +12.1 to +10.8 kN (Peregrine), −104.4 to +41.9 kN (Raven) and −101.3 to +44.9 kN (Raven Mk II). These samples balance vertical force and pitch moment independently at each speed. They are not attained speeds or an end-to-end flight test.

**A8.2a verification.** The production wind meshes reproduced the exterior-only samples above. At Mach 0.7 and 10° sideslip, Raven and Raven Mk II still opposed the slip with 72.0 and 77.6 kN of total lateral force, respectively. In a separate short flight-core check starting at Mach 0.70 and 1,500 m, gear stowed and afterburners active, a scripted pitch/bank controller limited to the manual input envelope crossed Mach 1 in 10.09 s (Peregrine), 5.75 s (Raven) and 5.58 s (Raven Mk II). Both Ravens went on to Mach 1.20 while climbing slightly. This is not a maximum-speed measurement or a test of manual handling. These A8.2a results predate connection checks and opening losses. A8.2d below describes the subsequent thermal correction.

**A8.2b — which faces are open.** `Vessel::intake_owner`, `open_intake` and `exhaust_extension` inspect the current assembly, not the original blueprint or the scene-node hierarchy. A direct joint must be within the same docked member, the two axes must have a dot product greater than 0.999, and the axial socket centres must be less than 0.05 m apart. These are assembly tolerances, not criteria for the engine to be running.

| Installation | Treatment in the wind model |
|---|---|
| Direct intake on the jet nose, either parent order | Open the motor front. Omit the intake skin and spike from the pressure mesh; account for the duct separately. |
| Separate wall intake with a jet on the same member | Keep shared supply and analytical intake resistance. Do not open an unrelated motor front. |
| Turbojet without a direct intake | Restore the front disk, which the fuselage can shield. Keep the exterior jacket and open nozzle. The existing integral supply rule still applies when no intake is fitted. |
| Invalid direct intake joint or intake without a jet on its member | Use the solid visual mesh, without a second analytical intake charge. A failed direct joint does not become a shared intake. |
| Aligned afterburner attached as a child at the jet’s aft socket | Use the exterior jacket. Move the terminal outlet to the extension, whether reheat is on or off. |
| Detached, reversed or misaligned afterburner | Use its solid mesh. No reheat or separate outlet credit; the jet retains its own nozzle. |

`IgnVessel.get_open_nacelles()` gives the hangar and flight the same set of part names when building the wind mesh. Changes in assembly require a fresh lookup and shape rebuild. The open jacket remains cached separately from the capped version, so one instance cannot alter another. Rendering and collision geometry do not change.

**A8.2c — resistance at the openings.** The part profile supplies the inner mouth radius \(r\) and outer lip radius \(R\). For local unit airflow \(\hat f\), part axis \(\hat a\), and housing radius \(b\), let \(c=|\hat f\cdot\hat a|\). The effective drag area is

\[
A_{\rm eff}=\pi\left[\left(C r^2+0.08(R^2-r^2)\right)c^2 + S\right],
\qquad S=\begin{cases}0.5 b^2(1-c)&\text{intake},\\0&\text{outlet}.\end{cases}
\]

The force is \(q\,f_{\rm Mach}\,A_{\rm eff}\,\hat f\), using the existing dynamic pressure and Mach correction. Apply it at the intake centre or terminal exit plane so it also contributes a moment about the centre of mass. Only intakes get a separate side term: the engine and extension jackets already contribute crossflow resistance. These coefficients are game approximations, not a calculation of internal nozzle flow or measured engine data.

| Opening | Mouth radius (m) | Outer lip radius (m) | Coefficient \(C\) |
|---|---:|---:|---:|
| Standard intake | 0.47 | 0.54 | 0.035 |
| Fixed cone | 0.50 | 0.53 | 0.041 |
| Adjustable cone | 0.50 | 0.53 | 0.048 |
| Bare turbojet outlet | 0.410 | 0.462 | 0.020 |
| Afterburner outlet | 0.430 | 0.478 | 0.020 |

**A8.2b–c verification.** Head-on Godot samples at Mach 0.70, 1,500 m, gear up, zero angle of attack and full afterburner. The change from A8.2a includes both the connection rules and the revised opening losses. The earlier acceleration times must not be treated as measurements of this revision.

| Aircraft | A8.2a resistance | A8.2b–c resistance | Boosted thrust |
|---|---:|---:|---:|
| Peregrine | 11.08 kN | 11.54 kN | 43.75 kN |
| Raven | 17.52 kN | 18.08 kN | 81.67 kN |
| Raven Mk II | 16.86 kN | 17.42 kN | 81.67 kN |

Targeted checks covered both intake parent orders, shared supply, bad joints, separation, docked-member isolation, nozzle selection with reheat on and off, crossflow, vacuum, mirrored geometry and hangar/flight exposure. Thermal verification and flight-envelope comparisons are separate from these A8.2b–c checks.

**A8.2a–c verification after integration.** All 117 core tests and 22 targeted Godot tests passed. In 16 additional connection cases the expected sockets opened or closed. For seven assembly configurations, the hangar and flight reported the same part exposures in all 24 directions sampled. Independent checks of the opening law covered 288 combinations of inlet, exhaust, speed and flow direction. Maximum differences were 0.0065 N and 0.0070 N·m. These check implementation against the game equations, not real engine performance.

**Acceleration with the revised losses.** The flight core started at Mach 0.70, 1,500 m above sea level, gear retracted, full throttle. A scripted controller kept pitch and bank inputs within the manual limits. The northbound route ran into rising terrain, not overheating. The comparison below uses the clear southbound route, with at least 1,455 m terrain clearance. Speeds after 20 s are not maximum speeds.

| Aircraft | Dry: time to Mach 1 | Dry: Mach at 20 s | Boosted: time to Mach 1 | Boosted: Mach at 20 s |
|---|---:|---:|---:|---:|
| Peregrine | Not reached | 0.926 | 10.72 s | 1.054 |
| Raven | 16.52 s | 1.011 | 5.88 s | 1.283 |
| Raven Mk II | 14.29 s | 1.026 | 5.70 s | 1.321 |

Both Ravens passed Mach 1 dry and entered the adjustable spike’s operating range under boost. This does not replace testing user-built designs or the player input path.

**A8.2d — thermal exposure and shielding.** The original open intake had no pressure triangles and therefore received no direct aerodynamic heating, even in crossflow. The fix keeps pressure and thermal visibility separate. For parts with analytical opening drag, the hangar and flight supply extra heat-only triangles to `IgnVessel.set_shape`. The thermal projection compares them with the rest of the craft in a single depth buffer. The first surface along the airflow owns the projected area, so a cell cannot heat two parts. The pressure pass retains its original triangles and grid bounds; no change to thrust, drag coefficients or the temperature law.

- Open intakes include the housing, rolled lip, spike and recessed compressor face for heat. The cached spike stays extended, even when the visual spike retracts. This is an exposure approximation, not a simulation of internal airflow or combustion.
- The terminal outlet includes its rim, bore and recessed disk for reverse flow. A fitted afterburner replaces the motor outlet; the buried outlet is not counted again. Disconnected parts that already use their full visual mesh need no duplicate thermal surface.
- Both the thermal geometry and the split between pressure and heat-only triangles participate in the wind-table cache key. A rebuild drops stale ownership. In a Raven Mk II intake-loss test, the exposed motor acquired the frontal area, the opposite motor remained shielded and the prediction copy retained its original table.

**Measurements.** At 1,500 m, gear up, Mach 1 head-on, each Raven intake intercepted 0.876 m² and received about 1,187 W/m² of initial skin-averaged heating, up from zero. For Raven Mk II the corresponding readings were 0.867 m² and 1,174 W/m². The motors and extensions behind the intakes received no direct head-on heating. Side flow heated exposed casings and reverse flow heated the terminal outlets. Hangar and flight exposure agreed across seven configurations and 24 directions per configuration. At Mach 0.70 the measured head-on resistance stayed at 11.541, 18.075 and 17.423 kN for Peregrine, Raven and Raven Mk II respectively.

##### A8.2e — comparative flight tests (complete)

**Method.** `test_jet_comparative_flights` runs 30 southbound profiles in the actual flight core: five hangar-validated, serialised and reloaded designs, three starting altitudes above sea level, dry and boosted. These are airborne starts at Mach 0.70, full tanks, full throttle, wheels stowed and attitude hold off. For 60 seconds at 120 Hz, a test pilot adjusts pitch and bank within the current jet input envelope and makes no rudder inputs. Trim is estimated on a copy every half second. Only the initial state is set; the real trajectory, heating and fuel use evolve freely. The comparison does not test keyboard handling. No aircraft performance or control settings changed.

**Mach after 60 seconds, dry / boosted.** The two edited designs replace both adjustable intakes with fixed cones on Raven, or add a single adjustable intake to Peregrine’s fuselage wall. They are test fixtures, not new stock aircraft.

| Aircraft | 1,500 m | 3,000 m | 5,000 m | Fuel used in 60 s at 1,500 m (kg) | Peak skin temperature at 1,500 m (K) |
|---|---:|---:|---:|---:|---:|
| Peregrine | 0.939 / 1.072 | 0.935 / 1.067 | 0.896 / 1.032 | 59.1 / 152.5 | 308.2 / 314.4 |
| Raven | 1.025 / 1.374 | 1.023 / 1.362 | 0.981 / 1.236 | 118.6 / 324.5 | 318.1 / 342.1 |
| Raven Mk II | 1.045 / 1.426 | 1.041 / 1.408 | 0.986 / 1.260 | 119.8 / 326.5 | 319.0 / 346.0 |
| Raven fixed | 1.050 / 1.408 | 1.048 / 1.403 | 1.011 / 1.305 | 126.7 / 337.7 | 326.7 / 357.1 |
| Peregrine wall | 0.910 / 1.023 | 0.904 / 1.019 | 0.841 / 0.983 | 55.2 / 142.2 | 310.8 / 316.9 |

**Results.** All 30 runs finished without thermal failure, fuel exhaustion or ground contact. Maximum altitude error was 1.64 m. Both stock Ravens crossed Mach 1 dry at 1,500 and 3,000 m and passed Mach 1.2 boosted at all three altitudes. At 1,500 m the boosted crossings of Mach 1 took 10.71 s (Peregrine), 5.82 s (Raven) and 5.65 s (Raven Mk II). Fixed cones improved the Raven’s acceleration in this speed range; adding the wall intake to Peregrine reduced it. This does not establish which inlet is better outside the tested envelope.

**Limits and follow-up.** Timed speeds are not top speeds. At 1,500 m the initial full-fuel estimates of the first level-flight thrust/drag balance under boost were Mach 1.072, 1.375 and 1.427 respectively. Separate extended runs lasted 140 s at 3,000 m and 240 s at 5,000 m. At 5,000 m both Raven and the fixed-cone Raven developed growing bank and sideslip oscillations, then lost height and speed, with fuel remaining and no overheat. Under boost, Raven peaked near Mach 1.344 at 112 s and exceeded 5 m altitude error at 120 s. Raven Mk II remained within 2 m of its assigned altitude. Do not treat the unstable runs as sustainable level-flight speeds.

##### A8.3a — manual jet pitch (implemented)

**Cause.** The common pressure multiplier reduced all three axes to 12% travel above 35 kPa. With ATT on this small pitch input also reduced the requested angular rate before the controller calculated torque. At Mach 1 and 1,500 m, Peregrine could still be diving after 12 seconds of full pull. Simply doubling all inputs produced peaks around 25 g in the recovery grid.

**Change.** Only manual jet controls opt into the new pitch law. Keep the normal response through 4.2 kPa; over the next 8 kPa blend towards direct, pressure-limited pitch torque. At 14 kPa above the threshold the direct command uses half travel before rate damping. As pitch rate builds in the commanded direction, soften the command using airspeed times pitch rate (a steady-turn acceleration estimate, not a measured load or a hard 9 g limit). Do not damp a reversal this way. ATT retains more of its servo response near stick centre; a full high-speed pull has the same pitch authority in either mode. Releasing the stick leaves ATT available as before. No changes to trim, surface stops, lift, stall, thrust, or lateral limits. The A8.2e test pilot keeps its original envelope for comparison.

**Verification.** Full fuel, reheat, gear up, Mach 1 at 1,500 m ASL. From level trim rotated into a 15° descent, hold pitch-up immediately until vertical speed becomes nonnegative. For bank tests start at 60° bank in level flight and pull for two seconds without correcting bank. Measure change of ground track, not nose direction; this is not a sustained level turn.

| Aircraft | Height lost before, ATT off / on | After, either mode | Track change before, ATT off / on | After, ATT off / on |
|---|---:|---:|---:|---:|
| Peregrine | 244 m / still descending at 1,270 m lost | 112 m | 6.9° / 2.0° | 12.8° / 12.7° |
| Raven | 138 m / 483 m | 96 m | 10.8° / 4.1° | 14.8° / 14.8° |
| Raven Mk II | 153 m / 564 m | 103 m | 10.0° / 3.7° | 14.1° / 13.8° |

All 72 original 10°/15° dives per mode recovered (previously 69 off and 23 on). The expanded 864-dive sweep included 30° descents, Mach 0.5–1.35, 150–5,000 m ASL and full/quarter tanks. Peak resultant load was 9.93 g. At 150 m ASL only two of 72 steep dives recovered. These are simulated airborne starts without reaction delay, not minimum safe altitudes. `test_jet_manual_pitch` keeps representative dives, banked pulls, partial input and release in regression coverage.

##### A8.3b — manual jet roll and yaw (implemented)

**Change.** Send unscaled lateral input to the flight core. As for pitch, blend each commanded axis independently from the normal response to direct control. Roll and rudder use different travel scales (18 and 13 kPa) and soften as the aircraft rotates with the command (half scheduled travel at 1.6 and 0.32 rad/s respectively). Opposite inputs retain reversal authority. In thin air, use a minimum reference density of 0.75 kg/m³ for the lateral travel schedule only: air forces and torque authority still come from the real atmosphere and fitted parts. Preserve the nosewheel's separate high-speed steering limit.

**Rudder coupling.** While the pilot presses a pedal, use up to 15% of available roll authority to damp induced roll rate. This fades out with deliberate roll input; it does not seek wings-level or continue after pedal release. Rudder is for course corrections, not a substitute for banking and pulling.

**Verification.** Start in level trim at Mach 1 and 1,500 m ASL, full tanks and reheat, gear up. Apply full right roll or right rudder separately for one second. Pairs show ATT off / on. Track is the direction of surface velocity, not nose heading.

| Aircraft | Bank before | Bank after | Rudder track change before | Rudder track change after |
|---|---:|---:|---:|---:|
| Peregrine | 30.0° / 2.1° | 57.0° / 57.0° | 0.27° / 0.20° | 0.56° / 0.59° |
| Raven | 81.5° / 2.9° | 98.3° / 99.2° | 0.34° / 0.18° | 0.57° / 0.56° |
| Raven Mk II | 77.8° / 3.5° | 95.9° / 97.5° | 0.54° / 0.30° | 0.78° / 0.76° |

`test_jet_manual_lateral` checks both directions, partial roll, release, rudder coupling and light-fuel roll at 5,000 m. The thin-air guard limits the commanded roll, not subsequent coasting: with ATT off, a quarter-fuel Raven at 170 m/s and 5,000 m went from 91° at release to 160° a second later. At that altitude and speed Peregrine's nose moved right on right rudder but its track initially moved slightly left. These short pulses do not establish sustained stability.

##### A8.3c — ATT review (no further tuning needed)

**Playtest decision.** After the pitch, roll and rudder changes in A8.3a–b, the player found the aircraft much easier to control and reported no handling problems with ATT enabled. Keep the current balance between manual control and attitude stabilization. No separate ATT change is planned unless a reproducible issue appears.

**Remaining A8.3:** (d) Skylark trim and control authority; (e) extended handling regression. Check high-altitude roll after release with ATT off separately from the sustained Raven oscillation noted in A8.2e. Separate aircraft dynamics from test-pilot feedback and run beyond two minutes.

**Later:** Structural failure (A7.2) remains deferred. Wing fuel storage, engine groups and spaceplanes remain future work.

**A9 — reusable aircraft braking parachutes (complete through A9.7).** Press **C** to deploy all fitted brake chutes on final approach or during rollout. Hold **B** independently for wheel brakes. At `Vessel.State.RESTING`, the same condition that lets the pilot get out, the chutes automatically repack for the next landing. The pilot need not leave the aircraft or return to the hangar.

| Step | Scope and acceptance checks |
|---|---|
| A9.0 | **Complete:** six coast and wheel-brake runs from 50 m/s with three wheels loaded. See the measured baseline below. |
| A9.1a | **Complete:** wall-mounted brake chute pod with a separate rear hatch. Checked the fin and exhaust clearance on Peregrine's upper shoulder. |
| A9.1b | **Complete:** brake chute tail cone with a recessed circular hatch. Fits both Ravens' existing forward socket and retains the plain cone's 1.20 m length and 1.20 m base diameter. The lighter plain cone remains available. |
| A9.2 | **Complete:** shared `BrakeChuteModule`, local tether drag and torque, timed inflation, abort lockout and automatic repacking. See A9.6 for the final balance. |
| A9.3a | **Complete:** shared orange-and-white vented canopy, reinforced seams, suspension lines and central tether. |
| A9.3b | **Complete:** animated hatch, extraction, inflation, airflow alignment, low-speed sag and automatic retraction. One second each for deployment and repacking. |
| A9.4 | **Complete:** remappable **C** to deploy or retract, deployment limits, a dedicated HUD line, blocked-command feedback and save/load checks. |
| A9.5 | **Complete:** mirrored pods on Peregrine and a centreline chute cone on both Ravens. Skylark and existing saves retain their original hardware. |
| A9.6 | **Complete:** matched four-mode rolls, tuned braking, short finals, field and stone checks, powered go-arounds, reuse, reboarding, save/load and flight regressions. See results below. |
| A9.7 | **Complete:** [flying guide](docs/playing.md#landing-a-jet-with-brake-chutes), measured results by jet and a scripted short-field stop-and-go with two landings on the same packs. |

**Original settings before A9.6** (current effective areas: 10.5 m² per pod and 26 m² per cone):

| Part | Mass | Effective drag area | Canopy diameter | Tether length |
|---|---:|---:|---:|---:|
| Side pod (0.90 m long, 0.32 m diameter) | 25 kg | 6 m² | 3.2 m | 7 m |
| Brake chute tail cone (complete part) | 50 kg | 10 m² | 4.2 m | 9 m |

**Stopping targets.** From 50 m/s, aim for 100–150 m with chute and wheel brakes together and at least 35% less distance than wheel brakes alone. Measure from the brake command, including inflation time. Check that the aircraft remains controllable and the canopy clears the tail.

**Scope:** A10 below covers conventional airbrakes. A9 does not include automatic touchdown deployment, manual repacking, consumables, canopy damage, flaps, spoilers or thrust reversers.

##### A9.0 — jet rollout baseline (complete)

`test_jet_rollout` uses fresh, fully fuelled stock jets at the home airfield, with engines and ATT off, neutral controls and no steering corrections. Roll from 51.5 m/s to settle the suspension. Start measuring on the first physics tick at or below 50 m/s (within 0.01 m/s), with all three wheels down. Either apply and hold the wheel brakes then or coast without braking. This measures ground roll, not approach or touchdown.

| Aircraft | Mode | Distance (m) | Time to parked (s) | Peak, one tick (m/s²) | Peak, 250 ms (m/s²) | Max sideways drift (m) |
|---|---|---:|---:|---:|---:|---:|
| Peregrine | Coast | 3,002.97 | 163.05 | 0.79 | 0.79 | 3.305 |
| Peregrine | Wheel brakes | 243.10 | 11.75 | 13.15 | 5.56 | 0.026 |
| Raven | Coast | 2,938.19 | 161.32 | 0.82 | 0.81 | 21.185 |
| Raven | Wheel brakes | 232.41 | 10.87 | 12.73 | 5.61 | 0.096 |
| Raven Mk II | Coast | 2,764.76 | 155.01 | 0.90 | 0.90 | 9.827 |
| Raven Mk II | Wheel brakes | 230.24 | 10.82 | 16.79 | 5.73 | 0.043 |

Distance and drift track the centre of mass along and across the strip. Time ends at `RESTING`, including the game's 1.5 s stillness check. The two peaks measure forward speed loss over one 120 Hz physics step and over a rolling 30-step window respectively. The highest instantaneous spike is not sustained braking.

All three braked runs fit the original runway. For the much longer coasts, the test repeats the central 400 m by translating only along the runway, retaining velocity, orientation, spin and lateral displacement. Only the test collision surface is widened to 100 m. Raven drifted beyond the normal 17 m half-width during its unsteered coast. All six runs reached `RESTING` on three wheels without losing all wheel contact or waiting for terrain. Use the same measurement gate and endpoint for A9.6; remeasure wheels alone with the new parts fitted to isolate chute performance.

##### A9.1a–b — brake chute housings (complete)

![The side pod and replacement cone, loose and fitted to test copies of Peregrine and Raven](docs/images/brake-chute-housings.jpg)

- **Landing → Brake chute pod** (`brake_chute_pod`): 25 kg, 0.90 m long, 0.32 m diameter. Two shoes hold the shell 25 mm off the wall. On Peregrine the vertical fin occupies the rear centreline. In the fit test the hatch is 0.25 m forward of the fuselage's aft end, 30° off the top towards the right shoulder (60° wall angle). The afterburner stays attached.
- **Air → Brake chute tail cone** (`brake_chute_tail`): 50 kg complete, replacing the 20 kg plain cone. The same `Top` socket seats on the fuselage `Bottom` with no change in position. On both Ravens the hatch is on the centreline between the engines.
- Both parts have a closed convex collision hull, a recessed storage well and a separate `Hatch` mesh whose origin marks the outlet. Local −Y points aft. The housing contributes mass and wind geometry, not a recovery stage. The pictures show the original test fits. See A9.5 for the stock installations.
- `test_brake_chute_housings` and `test_brake_chute_fit` check dimensions, mass, sockets, saved-design round trips, hangar conflicts, afterburner connections and aft exposure. The flight collision check probes a 4 m cylinder starting 40 mm behind the closed hatch (radius 120 mm for the pod, 200 mm for the cone). This checks the initial exit path, not an inflated canopy or exhaust plume.

##### A9.2 — shared brake chute physics (complete)

`IgnVessel.set_brake_chutes(true)` starts all ready packs. This is the low-level command; the player key and deployment envelope belong to A9.4. Staging never opens a brake chute. Each pack extracts for 0.2 s, then smoothly increases its radius fraction from zero to one over 0.8 s. The part state exposes `brake_chute_state`, `brake_chute_progress` and `brake_chute_open` (radius fraction). A `false` command cuts the pull immediately and leaves the pack spent. Entering `RESTING` starts a one-second repack for used chutes, including aborted deployments. Core snapshots preserve state and progress; the full player save/load workflow remains for A9.4.

Each attachment sees the air-relative motion of the mass centre plus the local velocity from spin. Drag opposes this motion and scales with air density, squared speed and squared radius fraction, initially using 6 m² per pod and 10 m² per cone before A9.6 tuning. The full lever arm acts about the current mass centre. There is no recovery-chute spin damping, vacuum drag or underwater pull. An oversized combined linear and angular impulse is limited so drag alone cannot add kinetic energy.

**First measurements, not final balance.** `test_brake_chute_rollout` repeats the A9.0 gate at 50 m/s with identical hardware in each pair. Wheel braking starts at the gate in both runs. The second run also commands deployment then, including the full inflation delay. No steering or ATT. Distances are to `RESTING`.

| Test installation | Wheels only | Wheels + chute | Reduction | Max lateral drift with chute |
|---|---:|---:|---:|---:|
| Peregrine, right shoulder | 243.23 m | 196.71 m | 19.1% | 6.581 m |
| Peregrine, mirrored shoulders | 243.28 m | 170.45 m | 29.9% | 0.025 m |
| Raven, centreline cone | 233.28 m | 183.28 m | 21.4% | 0.078 m |
| Raven Mk II, centreline cone | 231.11 m | 182.17 m | 21.2% | 0.035 m |

**Decision for A9.5–6:** prefer the mirrored pair on Peregrine over the unbalanced single shoulder pull. The pair tracks straight and the level deployment check below shows room for both canopies. None of the initial fits meets the 100–150 m and 35% targets. Keep these measurements for tuning rather than applying an aircraft-specific correction. `test_brake_chute_in_flight` checks extraction, partial inflation, abort, snapshot restore and one second of free flight, not a complete airborne approach.

##### A9.3a–b — canopy, lines and animation (complete)

![Brake chute cycle on test fits of Peregrine and Raven, with a close-up of each hatch](docs/images/brake-chute-cycle.gif)

The preview uses Godot renders at a fixed aircraft position, with a shortened slowdown and pauses for inspection. It shows the sequence, not a timed ground roll or a stock loadout.

- **A9.3a:** Both packs share a vented, scalloped canopy with 16 orange and ivory panels. Each reinforced seam has a suspension line leading to the central tether. The lines and cloth are procedural visuals, not additional physics bodies. The moving lid does not change the housing's wind mesh.
- **A9.3b:** The hatch lifts and swings clear before the folded bundle emerges. The skirt opens with the core's radius fraction, reaching full size one second after deployment at speed. The canopy trails the relative wind and loses shape below 14 m/s. At `RESTING` the fabric gathers, the lines reel in and the lid closes over one second. An aborted pack stays hidden during repacking.
- **Clearance:** Mirrored pods fan out to opposite sides without changing the A9.2 forces. At 20 samples per second in the level, straight-ahead preview, Peregrine's fully open skirts had about 0.78 m between their rims. The sampled lines cleared the tail beyond the first 40 mm at the outlet. Both test aircraft's canopies stayed above the strip. This does not establish clearance for arbitrary installations, banked approaches, uneven ground or exhaust plumes.
- **Regression:** `test_brake_chute_visuals` exercises the core timers on Peregrine and both Ravens, including partial opening, sideslip, sag, retraction, reuse and abort. A9.4 adds player controls; A9.5 changes the ready-made designs.

##### A9.4 — controls, HUD and saves (complete)

![The flight HUD during opening, full deployment and automatic repacking on Peregrine](docs/images/brake-chute-hud.png)

- **C** deploys all fitted brake chutes. The binding is under In flight → Deploy / retract brake chute. Hold **B** separately for wheel braking. A second press of **C** during opening or while open immediately cancels the pull, even outside the deployment limits. The packs then stay **SPENT** until the aircraft stops and repacks them. No throttle, altitude or wheels-down prerequisite.
- **Deployment limits for playtesting:** moving in air at no less than 5 m/s airspeed, density at least 0.05 kg/m³ and dynamic pressure no greater than 5 kPa. The HUD uses air-relative speed, not ground speed. These are game tuning values, not a damage rating. A blocked command explains why and does not use the pack.
- **HUD:** One row below the jet wheels, or below the primary readings without the jet panel. The row shows the current binding, **READY**, **OPENING**, **OPEN**, **SPENT** or **REPACK**. Percentages show elapsed time in the one-second sequence, not drag. While moving with a ready pack, a blocking reason replaces **READY**. No fitted pack, no row.
- **Saving:** Flight saves retain the core state and elapsed time. Loading during a normal repack resumes the visual retraction; loading after a go-around does not make the canopy reappear. Existing restrictions on saving while sliding on the ground still apply. `test_brake_chute_binding`, `test_brake_chute_controls` and `test_brake_chute_rollout_controls` cover remapping, deployment limits, the HUD, flight and parked saves, abort and reuse. The screenshot shows the paired pods now fitted to stock Peregrine.

##### A9.5 — ready-made aircraft (complete)

![New ready-made jets and their brake chute housings, viewed from aft](docs/images/brake-chute-stock.jpg)

- **Peregrine:** Two linked, mirrored brake chute pods on the upper shoulders, 30° to either side of the fin. Each mounts 0.25 m forward of the rear of the fuselage with the catalogue's 25 mm standoff. Both deploy with one keypress. The centreline jet and afterburner stay in place. Added dry mass: 50 kg.
- **Raven and Raven Mk II:** One brake chute tail cone replaces the plain cone at the same centreline socket between the nacelles. Both afterburners remain connected. Added dry mass: 30 kg per aircraft.
- **Hangar and saves:** Choose a fresh ready-made design for the new equipment. The pods are editable as a mirrored pair, and the plain cone is still available. Skylark is unchanged. Loading an existing blueprint or flight keeps its original hardware, including the fallback for legacy saves without a blueprint.
- **Checks:** `test_brake_chute_fit` checks the stock designs after a hangar round trip, including the aft clearance of all four outlets. `test_brake_chute_legacy_saves` checks older flights. With wheel braking and chutes from 50 m/s, the stock aircraft reproduced the A9.2 results: Peregrine 170.45 m, Raven 183.28 m, Raven Mk II 182.17 m. These are pre-tuning measurements. The A9.0 baseline still uses the original aircraft.

##### A9.6 — flight tests and braking balance (complete)

**Balance.** Only the two parts’ effective drag areas changed: 6 to 10.5 m² per shoulder pod and 10 to 26 m² per tail pack. These are gameplay coefficients, not cloth dimensions. The canopy geometry, one-second deployment, pressure limit, wheel friction, crash limits and spacecraft recovery system are unchanged. There are no aircraft-specific force multipliers. A 22 m² tail pack left both Ravens above 150 m. The 28 m² trial shortened the roll a few metres further but increased peak deceleration.

**Matched rolls.** `test_brake_chute_rollout` uses the A9.0 gate and endpoint with all A9.5 hardware installed, including while coasting. From 50 m/s on three wheels, no steering, engines or ATT. Distances include deployment time. The reduction compares both brakes with wheels alone on the same jet. The coast and wheels-only measurements reproduced their pre-tuning values.

| Jet | Coast (m) | Wheels (m) | Chute (m) | Both (m) | Reduction | Both: time to parked (s) | Both: drift (m) | Both: peak over 250 ms (m/s²) |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Peregrine | 2,991.20 | 243.28 | 417.85 | 145.34 | 40.3% | 8.67 | 0.021 | 14.02 |
| Raven | 2,928.49 | 233.28 | 454.84 | 145.13 | 37.8% | 8.16 | 0.061 | 13.58 |
| Raven Mk II | 2,765.50 | 231.11 | 452.52 | 144.54 | 37.5% | 8.15 | 0.028 | 13.63 |

Both targets now pass for all three jets. Chutes alone are weaker than wheel brakes at low speed; hold **B** through the stop. The long-roll test repeats the middle of the strip, not a real landing distance available from every touchdown point. In particular, unbraked Raven drifted 22.49 m on the widened test surface. The single-pod Peregrine diagnostic drifted 8.50 m with both brakes, versus 0.021 m with the stock pair.

**Short finals, not the 50 m/s benchmark.** Each starts 5 m above the runway datum, at 60 m/s forward speed, 1.7 m/s downward and 5° nose up. The test pilot uses more back stick on the twins: using the Peregrine flare gave them sink rates over 5 m/s. Airborne commands occur below 4.5 m; touchdown commands occur on first wheel contact. Wheel braking starts on contact in both cases. The table measures ground roll only, from contact to parking, with different speeds at contact.

| Jet | Deploy in air: contact (m/s) | Ground roll (m) | Deploy on contact (m/s) | Ground roll (m) | Off-strip, deploy in air: roll (m) |
|---|---:|---:|---:|---:|---:|
| Peregrine | 52.87 | 123.59 | 57.74 | 161.89 | 116.17 |
| Raven | 55.89 | 130.47 | 57.01 | 158.39 | 124.26 |
| Raven Mk II | 56.12 | 130.48 | 57.11 | 157.00 | 123.28 |

- **Repeat use:** `test_brake_chute_approaches` lands twice on the same packs, then again after the pilot steps out and reboards and once more after a parked flight save/load. Only the short-final starting pose and velocity are set between passes; no manual pack reset, new hangar design or simulated takeoff. All 12 runway landings stopped on three wheels, repacked and stayed within 0.21 m of the centreline in this run. A9.7 below covers the uninterrupted takeoff between landings.
- **Field and rock:** `test_brake_chute_field` uses terrain 34 m beside the centreline, not the runway slab. All three stopped; these are samples of level airfield soil, not arbitrary rough terrain. In `test_brake_chute_small_rock` Peregrine deployed 27 m before the 140 mm A5 main-wheel strike at an initial 50 m/s. Peak velocity change was 2.31 m/s in one tick, hub rise 0.51 m and centre rise 0.22 m. The jet settled, then stopped with wheel braking. The chute was still opening at the strike.
- **Go-around:** `test_brake_chute_go_around` starts at 20 m and 60 m/s. After full inflation, retract, apply full power and afterburner, and try to deploy again. The packs stayed spent. All three climbed above 35 m without touching down. Minimum reference heights were 17.96 m, 8.63 m and 8.20 m respectively. This is not evidence that a last-second abort will clear the ground.
- **Regression:** Stock runway landings and takeoffs, supersonic Peregrine flight, the original small-rock cases, pack controls and visuals, and the guided spacecraft flight to orbit and capsule recovery passed. The 50 m/s result is not a guaranteed landing distance from a faster approach.

##### A9.7 — continuous short-field stop-and-go (complete)

`test_brake_chute_stop_and_go` uses the normal 500 m runway in headless Godot. The scripted pilot starts Peregrine 5 m before the threshold at 34 m/s and 3.0 m above the runway datum. Both Ravens start 8 m before it at 46 m/s and 3.2 m. After this initial placement the pilot uses only flight controls. No repositioning, refuelling, reboarding, pack reset or hangar visit.

The pilot deploys on short final, applies wheel brakes on contact and waits for **Parked → REPACK → READY**. It then releases the brakes, takes off with afterburner, cuts power, deploys again in the air and brakes to a second stop. Both passes must reach full inflation and automatically repack on three wheels. The powered hop must last at least one second airborne and reach more than 3 m above the runway datum.

| Jet | First roll (m) | Liftoff (m/s) | Peak height (m) | Second roll (m) | Runway left (m) |
|---|---:|---:|---:|---:|---:|
| Peregrine | 68.39 | 68.04 | 3.18 | 90.92 | 25.46 |
| Raven | 103.13 | 75.57 | 3.50 | 121.28 | 47.13 |
| Raven Mk II | 103.56 | 72.40 | 3.64 | 119.72 | 56.19 |

These are measurements from one run. Roll starts at wheel contact. Height and runway left use the aircraft reference point, not tyre or nose clearance. The lower first approach speeds leave room for a short hop; use A9.6 for matched braking comparisons. This checks reuse, not a full circuit or human handling. For a manual check, taxi back if needed, fly a normal circuit, then confirm **C** deploys again and **READY** returns after the second stop.

##### A9.7 follow-up — spin on takeoff after reboarding (fixed)

**Cause.** After landing, the pilot could get out and board again from a spot in front of one main wheel. Boarding hid the walking character but left its collision capsule solid at that spot. On the next takeoff the jet hit the invisible capsule and pivoted as if one wheel had locked. The continuous stop-and-go above kept the pilot aboard, so it missed this case.

**Fix.** `Walker._set_on_foot()` now switches the collision shape, visibility and input processing together. The capsule starts disabled, becomes solid when the pilot steps out and is disabled again on boarding. Landing gear, wheel friction and brake chute behaviour are unchanged.

**Regression.** `test_jet_restart_after_reboarding` lands each jet, places the pilot 3.5 m ahead of one main wheel and checks that a ray hits the pilot before boarding and the runway afterwards. With no steering input, the jet must roll 50 m with less than 1° of heading change and less than 1 m of lateral drift.

| Jet | Peak heading change before fix | After fix | Forward travel after fix |
|---|---:|---:|---:|
| Peregrine | 172.71° | 0.01° | 50.24 m |
| Raven | 179.92° | 0.01° | 50.34 m |

**A10 — retractable fuselage airbrakes (complete through A10.5; flight balancing next).** Give the pilot a way to slow down throughout descent and final approach without committing to a brake chute. Hold the existing remappable **B** brake key to extend all fitted panels, release to retract and tap to modulate drag. **C** remains independent. Airbrakes can cycle repeatedly without stopping to repack.

| Step | Scope and acceptance checks |
|---|---|
| A10.0 | **Complete:** measured power-off deceleration from 120 to 70 m/s for all three stock jets. See the matched flight conditions and results below. |
| A10.1a | **Complete:** AB-1 cylindrical segment, axial sockets, recessed bay, curved panel, forward hinge and telescoping actuator. Verified flush fit and full travel. |
| A10.1b | **Complete:** AB-2 and AB-4 share the AB-1 mechanism. Verified opposing and quad layouts, rotation, save/load and travel within each bay. |
| A10.2 | **Complete:** reversible travel, local drag and torque. Tested partial extension, symmetry, stacked segments, spin damping and vacuum. |
| A10.3 | **Complete:** panels and hydraulic actuators follow actual extension. Verified mid-stroke reversals, both stops and restoration at half travel. |
| A10.4 | **Complete:** shared remappable brake input, immediate wheel braking, independent chute, live panel travel and mid-stroke save/load. |
| A10.5 | **Complete:** AB-2 on Peregrine and diagonal AB-4 on both Ravens. Checked sweep, balance, trim, runway departures and save compatibility. |
| A10.6 | **Flight tests and balance.** Compare closed, partial and full deployment. Measure deceleration, pitch, yaw and roll on approach and at high speed. Tune drag and travel times. |
| A10.7 | **Combined braking and documentation.** Test touchdown with B held, wheel braking with and without the chute, go-arounds and takeoff after a stop and reboarding. Repeat A9 regressions, publish results by jet and update the flying guide. |

**Segment family.** Start with a 1.2 m diameter and 1.2 m length to match the aircraft fuselage diameter. All dimensions, masses, angles and timings below are provisional tuning values, not measured results.

| Part | Panel arrangement | Dry mass | Proposed use |
|---|---|---:|---|
| AB-1 | One large dorsal panel | 35 kg | Light aircraft and custom builds. Measure the pitching moment from the offset drag. |
| AB-2 | Two opposing panels, normally left and right | 55 kg | Peregrine, between the jet fuselage and turbojet. |
| AB-4 | Four panels spaced at 90° | 90 kg | Both Ravens, between the jet fuselage and brake chute tail cone. Try rotating the segment 45° to clear the nacelles. |

Keep stock Skylark unchanged. The segment adds length rather than replacing the existing fuel and intake section. Check the full opening arc against wings, fins, nacelles, gear, ground and deployed chute lines before adopting any stock layout. Use flush white panels, fine seams and orange safety markings. The rear edges lift into the airflow, exposing dark bays, metallic ribs, hinges and actuators.

**Control response.** Start with linear travel from closed to 65° in 1.0 s and back in 1.5 s. From closed, a 0.2 s press gives 20% extension and a 0.5 s press gives 50%. Releasing or pressing again immediately reverses travel from the current position. Slower retraction lets repeated taps sustain partial braking. No toggle, minimum cycle or cooldown. Holding **B** through touchdown keeps the panels extended and applies wheel brakes as soon as the tyres make contact. Releasing **B** releases wheel braking immediately while the panels retract. Aircraft without panels retain ordinary wheel braking.

**HUD.** Only when fitted, show the current binding and **Airbrakes** between the wheels and brake chute rows. Display **CLOSED**, the current percentage of mechanical travel or **FULL**. Highlight any nonzero extension in orange. The percentage describes panel travel, not braking force.

**Aerodynamics.** For the first model, use projected panel area \(A_{\mathrm{eff}} = A_{\mathrm{panel}}\sin\theta\) and drag magnitude \(F_D = \tfrac{1}{2}\rho v^2 C_D A_{\mathrm{eff}}\), where \(\theta\) is the opening angle and \(v\) is local airspeed. Apply drag opposite local airflow-relative motion at each panel, including its moment about the centre of mass. Sum the contributions from all panels without counting the closed fuselage drag twice. Do not directly reduce velocity or add aircraft-specific braking bonuses. Start without deployment locks, damage or jams. Consider pressure-dependent travel limits only if high-speed tests show excessive loads or loss of control.

**Initial targets.** With power off, each fitted stock jet should cover at least 25% less distance slowing from 120 to 70 m/s with panels fully extended than with them closed on the same aircraft under matched conditions. Record deployment time separately. Compare closed drag with an equivalent plain segment; the difference should be negligible. Symmetric installations should introduce no significant yaw or roll, and pitch changes must remain controllable through the flare. Verify smooth modulation by tapping **B** and a clean go-around when the pilot releases **B**, retracts any open chute with **C** and reapplies power.

##### A10.0 — power-off flight baseline (complete)

`test_airbrake_baseline` uses the stock A9 jets **without airbrake segments**. Start over the home launch site at 300 m above sea level, with 25% fuel (162.5 kg), wheels up, chutes packed, throttle at zero, afterburner and attitude hold off. Start in level trim at 120 m/s airspeed. The scripted pilot corrects pitch and bank at 120 Hz and recalculates trim on a copy every 0.25 s. The measured aircraft flies continuously with no position or velocity corrections.

| Jet | Mass (kg) | Time to 70 m/s (s) | Horizontal distance (m) | Mean deceleration (m/s²) | Max altitude error (m) |
|---|---:|---:|---:|---:|---:|
| Peregrine | 1,900.99 | 24.233 | 2,258.90 | 2.063 | 0.915 |
| Raven | 2,809.01 | 19.026 | 1,813.15 | 2.628 | 1.426 |
| Raven Mk II | 2,808.76 | 18.268 | 1,748.11 | 2.737 | 1.576 |

Integrate horizontal ground speed between ticks and interpolate the final tick to 70 m/s airspeed. Require a continuous slowdown, zero thrust, unchanged fuel, less than 5 m altitude error and more than 100 m terrain clearance. The regression allows 1% variation in time and distance. These are airborne distances, not landing rolls.

**Why this condition?** At 1,500 m with full tanks, both Ravens reached the nose-up control limit before 70 m/s. Raven lost nearly 39 m of altitude and Raven Mk II began accelerating in the descent. The lighter, lower run keeps all three nearly level. For A10.6, repeat these conditions with the **same fitted jet** closed and fully open to judge the 25% target. The original airframes above are a reference for the installation change, not the closed-panel comparison.

##### A10.1a–b — airbrake segments (complete)

![AB-1, AB-2 and AB-4 in Godot, closed and posed at 65 degrees](docs/images/airbrake-segments.png)

**Hangar → Air.** All three segments are 1.2 m long and 1.2 m in diameter, with forward and aft stack sockets. Keep the sides clear: the bays cannot accept wall-mounted parts. A single mechanism is repeated about the fuselage axis. Each curved panel pivots about its forward hinge and a telescoping ram follows the moving pin without stretching the fittings. The shared `pose_panels()` function sets a mechanical position for tests and previews; it has no timer or pilot input. The collision hull and wind table still use the closed cylinder. A10.2 supplies the extension and A10.3 drives the visible mechanism. No stock aircraft changed.

`test_airbrake_segments` builds and reloads a fuselage, segment and tail cone with the segment rotated 45°. It checks the axial fit, tail orientation, bay spacing and full opening of every panel. At 1° intervals through 65° it checks the shared mechanism against the bay walls, floor and ends, verifies the pins and piston overlap, and checks return to the flush position. See A10.5 for installed clearance checks.

##### A10.2 — reversible airbrake physics (complete)

The `airbrakes` command on `IgnVessel` extends all fitted segments in 1.0 s and retracts them in 1.5 s on release, reversing from the current position. Each segment reports `airbrake_extension` from 0 to 1. Ground physics and free flight advance it with simulation time; parked vessels use elapsed time. Force sampling alone does not move a panel. Saves retain the position, not a held input. The visual mechanism and HUD use this position directly.

The model supplies each hinge and the projected centroid of the closed sheet. The core rotates that centre with the panel and uses the local relative air velocity there, including body rotation. Panel forces and moments add to those of any open brake chutes before the existing excessive-impulse safeguard. Closed panels add no extra drag. Vacuum and immersion produce no panel force. The initial shared drag coefficient is 1.2, pending A10.6.

**Isolated segment measurements.** `test_airbrake_physics` compares each segment with itself closed at 100 m/s, 300 m above sea level, axial flow and zero spin. These are additional forces, not whole-aircraft stopping distances.

| Segment | Half travel, 32.5° (N) | Full travel, 65° (N) | Full-travel moment about segment centre |
|---|---:|---:|---|
| AB-1 | 1,794.0 | 3,026.1 | 2,919 N·m nose up |
| AB-2 | 3,588.0 | 6,052.2 | Below 0.01 N·m |
| AB-4 | 7,176.0 | 12,104.4 | Below 0.01 N·m |

##### A10.3 — synchronised airbrake animation (complete)

![AB-1, AB-2 and AB-4 reversing partway through travel, opening fully and closing](docs/images/airbrake-motion.gif)

Each visible segment reads its own `airbrake_extension` from the flight core. The panel angle and the ram position use that same value, not the brake command or a separate timer. A skipped frame or restored save therefore resumes at the current mechanical position. The readout in the preview is for verification, not the flight HUD.

`test_airbrake_visuals` exercises the vessel render pass on all three variants. It opens to 50%, reverses to 30%, extends fully, closes and reloads the half-open state. It checks every panel angle, hinge, actuator pin and rod alignment.

##### A10.4 — shared brake control and HUD (complete)

![Airbrakes closed, halfway out and fully extended with the chute open on a custom Raven](docs/images/airbrake-hud.png)

**B** retains the existing `wheel_brake` action so saved bindings still work. Hold to extend every fitted segment even with wheels up, release to retract, and tap again to reverse mid-stroke. A fitted airbrake command cancels time warp. Wheels brake immediately on contact while held and release immediately, independently of the slower panel movement. **C** controls only the chute.

The HUD shows the current binding and **CLOSED**, **1–99%** or **FULL** between Wheels and Brake chute. Orange indicates any nonzero travel. If joined segments differ, the most open one sets the reading. No segment, no row. A flight save restores extension but not a held control.

`test_airbrake_binding`, `test_airbrake_controls` and `test_airbrake_wheel_release` cover remapping, unfitted aircraft, gear-up taps, a half-stroke flight reload, independent chute operation and release on a three-wheel roll. The HUD capture predates the A10.5 stock installation.

##### A10.5 — stock installations (complete)

![Stock Peregrine, Raven and Raven Mk II with panels fully extended](docs/images/airbrake-stock.jpg)

- **Peregrine:** AB-2 between fuselage and turbojet. The side panels intersected the original tailplanes, so the elevator roots now mount on the turbojet. The main wing moves 0.32 m aft and the axle 0.40 m aft to account for the engine moving back. Limiting rudder travel to 16° instead of 18° brought the manual left-rudder test from 15.01° to 13.58° bank without attitude hold. Both shoulder chutes remain in place.
- **Raven and Raven Mk II:** AB-4 ahead of the centreline brake chute cone. Rotate the segment 45° to clear the nacelles and counter-rotate the cone. The original 45° main leg angle put the lower panels 44 mm below the test ground plane. Mounting the legs at 51° below horizontal gives 77 mm clearance in the same test.
- **Compatibility:** only new ready-made jets change. Skylark, old name-only saves and saved blueprints retain their layouts. The A9 roll and A10.0 reference tests request the earlier airframes explicitly.

| Jet | Full mass (kg) | Panel clearance (mm) | Full-tank trim pitch | Runway left at 12 m height (m) |
|---|---:|---:|---:|---:|
| Peregrine | 2,443.49 | 783 | 1.33° | 200.4 |
| Raven | 3,386.51 | 77 | 1.17° | 228.1 |
| Raven Mk II | 3,386.26 | 77 | 1.26° | 227.9 |

`test_stock_airbrake_fit` sweeps the panel hulls against the other parts’ collision shapes in 1° steps, checks the aft chute exit paths and measures panel clearance above a flat runway at 5° nose up with fully compressed main struts. This is not a guarantee on uneven terrain or at higher pitch. `test_stock_airbrake_trim` checks power-off trim at 120 m/s and 300 m with gear up. The centre of mass stayed ahead of the main axle at full, quarter and empty tanks. Runway figures are from scripted boosted departures on the 500 m strip, not minimum takeoff distances. All three also completed the two-stop test; the test pilot eases off during the twins’ initial climb to keep the hop low. A10.6 will compare braking performance on the fitted jets.

**A11 — modular jet air intakes (complete through A11.14).** Separate the side scoops from the jet fuselage so players fit only the intakes their engines need. Peregrine keeps its familiar outline with a mirrored pair of SI-1s. Raven and Raven Mk II already feed each turbojet through its own adjustable shock cone; neither needs the fuselage scoops. A10.6–7 remain separate; the A11.0 snapshot preserves the pre-conversion control group.

| Stage | Work and acceptance checks |
|---|---|
| A11.0 | **Complete:** saved all three A10.5 blueprints and measured head-on drag, trim, acceleration, speed and fuel use. See matched conditions below. |
| A11.1a | **Complete:** clean jet fuselage with cylindrical skin, wind mesh and collision shape. Preserved sockets, wall mounting and the original integral-scoop part for existing aircraft. |
| A11.1b | **Complete:** SI-1 wall scoop with recessed duct, orange lip trim and independent convex hull. Verified mirrored installation, independent removal and blueprint reload. |
| A11.2 | **Complete:** SI-1 half units, dedicated and shared supply, capacity-weighted recovery, proportional fuel and thrust. Tested shutdown, starvation, surplus, separation, docking isolation and reload. |
| A11.3 | **Complete:** analytical SI-1 mouth, rim and crossflow losses with separate thermal exposure. Verified mirrored moments, asymmetric thermal breakup and solid resistance on disconnected scoops. |
| A11.4 | **Complete:** stage demand, capacity, supply and Mach-dependent recovery. Pilot warnings follow intake loss under power. No extra controls. |
| A11.5 | **Complete:** mirrored SI-1s on Peregrine and only the existing nacelle cones on both Ravens. Checked fit, trim, control authority and runway operation. Skylark unchanged. |
| A11.6 | **Complete:** matched drag and powered flights, Peregrine intake-only and tail comparisons, and left/right scoop failures. Retained the current tuning. |
| A11.7 | **Complete:** verified name-only saves, custom jets, damaged in-flight reloads, takeoff, approaches, braking and reboarding. Published comparisons and updated both guides. |
| A11.8 | **Complete:** SI-4 heavy scoop geometry, recessed duct, collision hull and Engines catalogue entry. Verified centreline and mirrored wall placements and blueprint reload. |
| A11.9 | **Complete:** SI-4 supplies one full unit on the standard curve. Verified inlet and crossflow losses, heating, mixed supply, loss of the sole scoop and reload. |
| A11.10 | **Complete:** Peregrine Mk II with a single SI-4 behind the nose gear. Original Peregrine retained. Checked installation, trim, powered departure and reload. |
| A11.11 | **Complete:** matched both Peregrines, tested powered handling, simulated SI-4 loss, and checked full compression, flare, stone crossings and field landings. Retained current tuning. |
| A11.12 | **Complete:** SI-2 automatic supersonic ramp, 22 kg and half a unit per scoop. Compared paired SI-1 and SI-2 installations, verified recovery through Mach 3, damage and reload. |
| A11.13 | **Complete:** SI-3 recessed wall duct, 8 kg and a quarter unit each. Verified four-duct fit, lower drag, heating, mixed supply and sequential losses through reload. |
| A11.14 | **Complete:** verified staging, damage, saves and landings for SI-1 through SI-4 and a mixed SI-2/SI-3 installation. Published the comparisons and updated both guides. |

**Sizing assumptions for testing.** Start with a 245 kg dry fuselage and 15 kg per SI-1. This preserves Peregrine’s original 275 kg combined dry mass but moves some mass to the scoops. Each Raven would shed 30 kg. Verify balance rather than assuming the centre of mass stays fixed.

**Air supply rules for new builds.** One running turbojet needs one unit. An SI-1 supplies half a unit on the standard recovery curve (Mach 2.2 cutoff). Existing circular, fixed-cone and adjustable intakes each supply one unit and retain their own recovery curves. Capacity describes how much engine demand can be met, not a guaranteed flight speed.

- Give a valid direct axial intake priority for its own running jet. Share available wall capacity proportionally among remaining running jets on the same vessel member. Never share air across a docking joint or count an intake twice.
- At the same flight conditions, one SI-1 gives a single jet half the standard pair’s available thrust. A second restores full supply; additional scoops add mass and drag, not extra power. Two SI-1s shared by two jets give each half supply. Losing the last intake leaves no sustained jet thrust.
- **Compatibility:** confine the A6 integral-supply fallback to legacy designs. Preserve their original geometry and behaviour through a legacy configuration or explicit migration. Removing the last intake from a new build must never activate that fallback, including after save/load.

##### A11.0 — pre-intake flight baseline (complete)

`test_modular_intake_baseline` loads the three saved A10.5 blueprints from `res://tests/a10_jets.json` rather than rebuilding the latest stock designs. All retain the integral scoops, fitted airbrakes and chutes. Start over the home launch site at 1,500 m above sea level with 650 kg fuel, gear up, wheels released, panels closed and chutes packed. A10.6–7 remain open. Rerun this control group alongside the A11.6 jets under the same physics; record any intervening changes separately.

**Head-on resistance.** Sample the whole aircraft with zero thrust, level nose, neutral controls and horizontal airflow at 238 and 408 m/s. No time passes. These are drag measurements, not the power required for level flight or the drag of the scoops alone.

| Jet | Full mass (kg) | Mach 0.70 drag (kN) | Mach 1.20 drag (kN) |
|---|---:|---:|---:|
| Peregrine | 2,443.49 | 12.009 | 71.103 |
| Raven | 3,386.51 | 17.606 | 99.038 |
| Raven Mk II | 3,386.26 | 17.606 | 99.044 |

**Powered level flight.** Start each run independently at Mach 0.70 in pitch trim. Fly the A8.2e test pilot for 60 s at 120 Hz, full throttle, with afterburner off (dry) or on (boost). Acceleration is the mean change in surface speed per second over the first 5 s. Final speed is not a top-speed estimate.

| Jet | Power | Entry pitch (°) | Pitch input | Accel. (m/s²) | Mach 1 (s) | Speed at 60 s (m/s) | Final Mach | Fuel used (kg) |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| Peregrine | Dry | −0.225 | 0.0273 | 6.292 | Not reached | 315.44 | 0.928 | 58.80 |
| Peregrine | Boost | −0.226 | 0.0245 | 11.998 | 12.21 | 356.67 | 1.049 | 150.80 |
| Raven | Dry | −1.112 | 0.0327 | 10.275 | 16.53 | 348.77 | 1.026 | 118.54 |
| Raven | Boost | −1.093 | 0.0332 | 17.807 | 6.02 | 466.91 | 1.373 | 324.13 |
| Raven Mk II | Dry | −1.078 | 0.0431 | 10.377 | 15.17 | 352.82 | 1.038 | 119.26 |
| Raven Mk II | Boost | −1.063 | 0.0427 | 17.979 | 5.92 | 478.19 | 1.406 | 325.38 |

All six runs finished without impact, overheating or fuel exhaustion. Maximum altitude error was 1.17 m. The Ravens have almost identical head-on resistance but different trimmed acceleration. Compare each new jet with its own reference, not with the other variant. The regression allows 1% for drag, acceleration, final speed and fuel burn, 0.03° for entry pitch and 0.05 kg for mass.

##### A11.1a–b — clean jet fuselage and SI-1 (complete)

![Clean fuselage, separate SI-1 and experimental fits on Peregrine and Raven](docs/images/modular-intakes.jpg)

**Hangar → Tanks.** The clean jet fuselage (`jet_fuselage_clean`) is 5.6 m long and 1.2 m in diameter. It holds 650 kg of fuel and weighs 245 kg empty. The cylindrical wind surface matches the original body vertex for vertex, without either scoop. The existing `jet_fuselage` ID still supplies its integral scoops, collision shapes and original mass. No blueprint migration or stock substitution is needed at this stage.

**Hangar → Engines.** The 15 kg SI-1 (`intake_side`) mounts on a wall, not a stack socket. For the original Peregrine fit, enable Mirror and place the right scoop 4.70 m forward of the clean tank’s aft socket, on the horizontal side centreline. Both contact hulls match the integral pair. The tank and two scoops together retain the original 275 kg dry mass and price of 390. Mirrored parts move and come off together; place with Mirror off for independent removal.

**Scope.** The installed views are fit checks, not new stock aircraft. The SI-1 has independent mass and collision. A11.2 supplies the engine; A11.3 separates opening resistance from thermal exposure. The A11.0 reference fleet reproduced all six powered runs with the original parts.

##### A11.2 — fractional intake capacity and engine air supply (complete)

Each running turbojet demands one unit. An aligned nose intake serves its own engine only, even if that engine stops. Other running jets share the wall intakes on their own docked member. A failed axial joint is not a wall mount. SI-1 is always a wall scoop and cannot open a motor face. No manual duct connections or switches are needed.

Each SI-1 provides 0.5 units on the standard curve. Standard circular, fixed and adjustable intakes each provide one unit. Sum the recovery of each shared intake weighted by its capacity, then divide by the larger of total shared capacity and remaining demand. A shortage reduces thrust and fuel flow together. Surplus cannot multiply rated power. The hangar supply percentage represents capacity, not recovery at the selected Mach.

| SI-1s on a clean single jet | Supply | Dry thrust (kN) | Dry flow (kg/s) | Boosted thrust (kN) | Boosted flow (kg/s) |
|---|---:|---:|---:|---:|---:|
| None | 0% | 0 | 0 | 0 | 0 |
| One | 50% | 20 | 0.625 | 31 | 1.5 |
| Two or more | 100% | 40 | 1.25 | 62 | 3 |

These are full-throttle, static sea-level values with an aligned afterburner. Core tests cover up to four scoops, mixed curves, separate members, shutdown and loss of the final scoop. `test_modular_intake_supply` checks the dry figures and compares the hangar prediction at 300 m with thrust and actual fuel drain after reloading two, one and zero surviving scoops.

Only the original `jet_fuselage` carries the integral-supply flag. On its member, fitting a separate system replaces the original supply as before. The clean body and bare turbojets never gain free air on removal or reload. Existing custom builds that relied on free air without either the original body or an intake now need an intake.

##### A11.3 — SI-1 aerodynamics, heating and damage (complete)

An SI-1 connected to a turbojet on its own vessel member uses the A8.2 inlet model even with the engine off. Project the rounded throat and widest lip rings along the duct axis, clipping their inboard vertices to the fuselage skin. Their equivalent areas are 0.10497 and 0.15370 m². Use the standard 0.035 inlet coefficient, 0.08 rim term and existing housing crossflow model. Apply the force at each part centre. Half-unit engine capacity does not halve drag again. Mirrored scoops cancel axial yaw; a lone scoop produces a moment toward its side.

The open scoop contributes its mirrored skin and recessed duct to the thermal projection only. Without a connected motor it returns to ordinary solid pressure and thermal geometry, with no analytical inlet charge. The hangar and flight tests compare identical gear positions because wheel geometry changes the bounds of the exposure grid. At 1,500 m and Mach 1 head-on, the gear-up test pair intercepted about 0.235 m² per scoop with initial skin-averaged heating of 1,963 W/m² each. In crossflow the windward scoop received more exposure.

**Forced thermal failure test.** On a modular Peregrine fixture, raise one scoop at a time above its existing failure threshold and run the normal breakup and shape rebuild. Sample at 1,500 m, Mach 0.70, gear up, neutral controls and zero pitch. Measure resistance with throttle closed and thrust separately at full dry power.

| Surviving SI-1s | Whole-aircraft resistance (kN) | Dry thrust (kN) |
|---|---:|---:|
| Two | 8.719 | 28.228 |
| One | 8.565 | 14.114 |
| None | 8.411 | 0.000 |

Each loss removed 15 kg and about 154 N of drag, leaving the cockpit intact. This verifies the failure response, not that normal flight at Mach 0.70 causes overheating. A separate cockpit and tank without a motor gained 1.743 kN of head-on resistance from one solid scoop at the same speed and altitude. Stock designs are unchanged.

##### A11.4 — intake feedback (complete)

![Hangar supply and recovery above, flight warnings below](docs/images/intake-feedback.png)

**Stages.** Demand counts running turbojets. Capacity counts connected units, including surplus wall capacity, not dedicated ducts on stopped engines. The integral fuselage displays its effective supply. Actual supply is capped per engine before averaging. A zero-power stage stays visible for diagnosis but does not qualify as a powered stage for launch. Shortages include advice on how many scoops to install.

**Jet preview.** Recovery is the mean inlet power multiplier at the selected Mach, after supply limits and before density and boost. It can exceed one. A single SI-1 and a shared adjustable cone on one jet give full supply with 0.93× recovery at rest and 1.17× at Mach 2.4. A lone SI-1 instead shows an intake cutoff there. The static launch figures remain unchanged.

**Flight.** The right panel shows an orange `LOW` percentage or red `NO SUPPLY` when a running, fuelled jet requests power in usable air. The row disappears at full supply or zero throttle. A Mach cutoff alone does not indicate missing hardware. Tested after successive thermal failures, alongside the airbrake and chute rows. Stock aircraft were unchanged at A11.4.

##### A11.5 — stock installations (complete)

![Stock Peregrine, Raven and Raven Mk II with their modular intakes](docs/images/intake-stock.jpg)

New ready-made jets use the clean 650 kg fuel tank. Peregrine mounts two linked SI-1s at the 4.70 m station. Each Raven retains one adjustable cone directly on each turbojet, with no fuselage scoops. All three have 100% supply with no excess. Skylark, saved blueprints and older name-only layouts are unchanged.

| Aircraft | Full mass (kg) | Change (kg) | Static dry / boost (kN) | Full-tank trim pitch | Runway left at 12 m |
|---|---:|---:|---:|---:|---:|
| Peregrine | 2,443.49 | 0 | 40 / 62 | 1.43° | 215.1 m |
| Raven | 3,356.51 | −30 | 72 / 111.6 | 1.31° | 229.0 m |
| Raven Mk II | 3,356.26 | −30 | 72 / 111.6 | 1.42° | 230.4 m |

**Handling.** With the original control settings the new Peregrine lost 581 m recovering from a 30° dive at 340 m/s and retained 12.7°/s left roll one second after release. Increasing elevator travel from 22° to 26° and reducing main-wing dihedral from 3° to 1° gave 444 m and 8.9°/s with attitude hold off. Both manual test groups passed with and without attitude hold. No shared control law or global coefficient changed. A11.6 should distinguish these layout changes from intake-only drag changes.

**Checks.** At 300 m and 120 m/s, all three trimmed power-off with gear up and their centres of mass ahead of the main axle at full, quarter and empty tanks. The hangar found no conflicts after blueprint reload. Airbrakes swept clear of the airframes and chute outlets; minimum ground clearances at 5° flare and full strut compression remained 0.783 m on Peregrine and 0.077 m on both Ravens. Runway figures are scripted boosted departures on the 500 m strip. All three passed the two-stop test. Peregrine and Raven also restarted straight after reboarding.

##### Peregrine tail revision before A11.6

![Peregrine before and after moving its fin and brake chute pods aft](docs/images/peregrine-aft.jpg)

The current ready-made Peregrine moves the vertical fin and mirrored chute pods 2.40 m aft onto the fixed turbojet jacket behind the AB-2. The fin mounts 1.35 m forward of the jacket’s rear socket, the pods 0.65 m forward at the original shoulder angles. The airbrake sweep and both chute exit corridors remain clear. Saved aircraft and the A11.0 control group retain their original mounts.

At 340 m/s the original 16° rudder travel no longer met the manual track-change test. With 24° travel, both directions pass with attitude hold on and off. Full-tank centre of mass moved 0.103 m aft; the centre remains ahead of the main axle even when empty. Full-tank trim pitch is now 1.37° and the boosted departure reached 12 m with 237.1 m of runway left. Use this revision for A11.6, distinguishing the tail change from the intake-only comparison.

##### A11.6 — matched flight testing and balance (complete)

`test_modular_intake_comparison` runs the saved A11.0 controls and the new stock jets under the same physics, including the revised Peregrine tail. Start at 1,500 m with 650 kg fuel, gear stowed, panels closed and chutes packed. The head-on samples use zero throttle, pitch and control input. They measure whole-aircraft resistance independently of acceleration. Each cell lists the old value first.

| Jet | Mass (kg) | Mach 0.70 drag (kN) | Reduction | Mach 1.20 drag (kN) | Reduction |
|---|---:|---:|---:|---:|---:|
| Peregrine | 2,443.49 → 2,443.49 | 12.009 → 8.613 | 28.3% | 71.103 → 50.707 | 28.7% |
| Raven | 3,386.51 → 3,356.51 | 17.606 → 14.352 | 18.5% | 99.038 → 79.489 | 19.7% |
| Raven Mk II | 3,386.26 → 3,356.26 | 17.606 → 14.118 | 19.8% | 99.044 → 78.092 | 21.2% |

**Powered runs.** Same A11.0 test pilot and 120 Hz integration. Start each run trimmed at Mach 0.70. Acceleration is the first five seconds; final speed and fuel used are measured at 60 seconds. Dry and boost are both full throttle. The 16 runs, including intermediate configurations, stayed within 1.17 m of target altitude. These are timed speeds, not maximum speeds or range tests.

| Jet | Power | New trim (°) | Acceleration (m/s²) | Mach 1 (s) | Final speed (m/s) | Final Mach | Fuel used (kg) |
|---|---|---:|---:|---:|---:|---:|---:|
| Peregrine | Dry | -0.165 | 6.29 → 7.78 | Not reached → 25.48 | 315.44 → 345.03 | 0.928 → 1.015 | 58.80 → 61.22 |
| Peregrine | Boost | -0.166 | 12.00 → 13.74 | 12.21 → 8.33 | 356.67 → 449.04 | 1.049 → 1.321 | 150.80 → 162.88 |
| Raven | Dry | -0.941 | 10.27 → 11.43 | 16.52 → 11.00 | 348.77 → 401.76 | 1.026 → 1.182 | 118.54 → 126.70 |
| Raven | Boost | -0.925 | 17.81 → 19.41 | 6.02 → 5.32 | 466.91 → 544.21 | 1.373 → 1.601 | 324.13 → 332.37 |
| Raven Mk II | Dry | -0.896 | 10.38 → 11.56 | 15.17 → 10.61 | 352.82 → 416.98 | 1.038 → 1.226 | 119.26 → 128.79 |
| Raven Mk II | Boost | -0.885 | 17.98 → 19.63 | 5.92 → 5.24 | 478.19 → 560.82 | 1.406 → 1.649 | 325.38 → 333.89 |

**Isolating Peregrine changes.** All four configurations weigh 2,443.49 kg fully fuelled. The clean body and SI-1 pair alone reduced Mach 0.70 resistance by 27.4% and enabled dry supersonic flight. The intermediate builds are test fixtures only.

| Configuration | Mach 0.70 drag (kN) | Mach 1.20 drag (kN) | Dry Mach 1 (s) | Boost speed at 60 s (m/s) |
|---|---:|---:|---:|---:|
| A11.0 original | 12.009 | 71.103 | Not reached | 356.67 |
| Clean body and SI-1 pair only | 8.719 | 51.341 | 27.45 | 445.88 |
| Also revised dihedral and elevator travel | 8.766 | 51.623 | 28.61 | 444.20 |
| Current stock, including aft fin and pods | 8.613 | 50.707 | 25.48 | 449.04 |

**Single-scoop handling.** `test_modular_intake_handling` compares intact, forced left failure and forced right failure at each entry speed. Both failures remove 15 kg and halve thrust immediately. Hold the original pitch trim for one second, then correct pitch and bank without rudder or attitude hold for the rest of the 20 s dry run. The automatic test pilot restores commanded throttle after breakup of the uncrewed fixture. Peak figures below are the worse of the two damaged runs.

| Entry (m/s) | Intact final (m/s) | Left lost (m/s) | Right lost (m/s) | Peak bank | Peak track change | Height error (m) |
|---:|---:|---:|---:|---:|---:|---:|
| 120 | 284.67 | 188.74 | 188.74 | 0.76° | 0.80° | 1.04 |
| 238 | 334.69 | 275.80 | 275.80 | 0.39° | 0.34° | 0.23 |
| 340 | 344.68 | 297.76 | 297.76 | 0.59° | 0.44° | 0.42 |

Separate boosted Mach 1 rudder pulses from trimmed flight turned the damaged jet both ways. Peak sideslip stayed below 2.83° and bank magnitude below 4.65°. Right scoop lost, right rudder gave a 0.437° track change, slightly below the intact 0.45° target. The intact jet still passes that test. Accept the slight reduction rather than increasing healthy rudder authority. The damaged jet could not sustain Mach 1 dry; no emergency landing claim is made.

**Balance decision.** Keep the current inlet losses, recovery curves, engine ratings and controls. All three jets accelerate faster, but the twins retain a clear advantage over Peregrine. Fuel burned over the faster 60 s runs rose by 2.5–8.0%, below the 15% regression guard. This is not a comparison at equal cruise speed.

##### A11.7 — final regression and compatibility (complete)

**Save compatibility.** The scene-level tests upgrade name-only flights for all three jets and restore the original part identities, including the integral fuselage. A9 chute-only saves keep their old layouts. In-flight round trips cover a renamed integral Peregrine, a custom Raven Mk II with one fixed and one adjustable cone, and a current Peregrine with two, one or no surviving SI-1s. The tests serialize and restore the game scene in memory, checking fuel, thrust, gear, intake supply, HUD warnings and surviving open ducts. Reloading a damaged flight does not restore lost scoops or modify the undamaged launch blueprint. Older custom jets that never had a physical intake or integral tank still require a retrofit.

**Landing regression.** Start short final at 60 m/s. Deploy the chute below 4.5 m or at first wheel contact, then hold B after contact for wheel brakes and airbrakes. Distances below are metres from first contact to parking, not from chute deployment. Repeat the early deployment after reboarding and the touchdown deployment after reloading. The field lane is 34 m off the runway on level airfield soil.

| Jet | Before contact | At contact | Reboarded | Reloaded | Field, early |
|---|---:|---:|---:|---:|---:|
| Peregrine | 121.99 | 161.16 | 121.22 | 161.12 | 116.76 |
| Raven | 129.35 | 150.50 | 126.82 | 150.14 | 123.70 |
| Raven Mk II | 129.99 | 149.64 | 126.55 | 149.39 | 124.74 |

All 15 approaches ended parked on three wheels, followed by automatic repacking. Touchdown speeds differed, so these are examples rather than a controlled measure of chute efficiency. Each jet also completed a boosted departure, a go-around and a two-stop runway trial. After reboarding, each rolled at least 50 m with no more than 0.01° reported heading change. These checks do not establish clearance on arbitrary rough terrain or replace the separate A10.6–7 airbrake work.

**Verification.** All 130 simulation core tests passed. The 51 selected Godot tests passed with 9,942 checks and no reported script errors. These were headless game regressions, not an exported-build test. See the [building guide](docs/building.md#jet-intake-regression-checks) for repeatable checks and the [flying guide](docs/playing.md#jet-intakes) for setup, warnings and landing examples. The additional variants below extend this milestone without changing its reference fleet.

##### A11.8–A11.14 — additional intake variants

Keep wall mounting and automatic air sharing. A single SI-4 should match a pair of SI-1s in mass and capacity while leaving the flanks clear. The trade-off is loss of all intake air if the sole scoop fails, plus reduced clearance when belly-mounted. Side, dorsal and mirrored layouts are also valid. No new controls or manual plumbing. Masses and prices are provisional until flight balancing.

##### A11.8 — SI-4 heavy scoop (complete)

![SI-4 heavy scoop and underside fit on the clean jet body](docs/images/si4-heavy-scoop.jpg)

**Hangar → Engines.** The SI-4 (`intake_heavy`) is a wall-only part, not an axial nacelle. The 1.55 m fairing has a broad 0.88 m D-shaped opening, a rolled metal lip, a dark recessed duct and a saddle that blends into the clean jet tank. The mass of 30 kg and catalogue price of 80 match two SI-1s. A single convex hull follows the external envelope.

**Fit check.** Mount 3.95 m forward of the clean tank’s aft end. On a belly or dorsal centreline, Mirror places one part. On the flank it places a linked pair. The mouth roof clears the tank by 45 mm and the lower lip extends 477 mm beyond the wall tangent. The cockpit, nose gear and tank fixture passed the hangar conflict check. Blueprint reload retained station, orientation, attachment and mirror links.

The pictured body is a fit preview, not a new stock design. Full aircraft fit, gear compression and rough-field clearance remain for A11.10–11.

##### A11.9 — SI-4 engine supply, drag and heating (complete)

One SI-4 supplies one unit to the shared wall system. It cannot own an axial engine socket. It uses the standard recovery curve with a Mach 2.2 cutoff. A single jet at sea level and rest develops 40 kN dry or 62 kN boosted. With two running jets sharing an SI-4 and one SI-1, each gets 75% supply. Direct nose intakes retain priority. Docked vehicles do not exchange intake air.

**Aerodynamics.** Project the D-shaped throat and widest outer lip along the inlet axis. Their areas are 0.22697 and 0.31986 m². The A8.2 model uses the standard inlet coefficient, the exposed rim difference and the housing crossflow term. The open scoop contributes no solid pressure triangles. On the unpowered test assembly at 1,500 m and Mach 0.70, adding the SI-4 increased head-on resistance by 312.07 N. This is the scoop increment, not total aircraft resistance or a flight comparison.

**Heating and failure.** The open housing and duct remain in the thermal projection. At 1,500 m and Mach 1, the belly-mounted test scoop intercepted 0.39160 m² head-on and received an initial skin-averaged heat flux of 963.1 W/m². The fuselage shielded it from above. A disconnected scoop returns to ordinary solid geometry. Forcing the sole SI-4 above its failure threshold removed 30 kg and stopped thrust. A full scene reload retained the loss and the NO SUPPLY warning. This is not a claim that normal Mach 1 flight overheats the scoop.

**Checks.** 32 aircraft core tests and 20 selected Godot tests passed. The stock fleet was not changed.

##### A11.10 — Peregrine Mk II (complete)

![Peregrine Mk II with a centreline SI-4 behind the nose wheel](docs/images/peregrine-mk-ii.jpg)

Open **Peregrine Mk II** beside the original Peregrine. Both use the same airframe, wing settings, aft fin, AB-2 and shoulder chute pods. The Mk II replaces the linked SI-1 pair with a single SI-4 underneath the clean tank at the 3.95 m station. Full mass (2,443.49 kg), price and rated air supply are unchanged. Losing the sole intake stops thrust, including after reload.

**Fit and balance.** On a level plane the scoop retains 238 mm clearance with fully compressed suspension. The lip is 890 mm aft of the conservative nose-wheel steering envelope. Airbrake travel and chute exit paths are clear. At 120 m/s and 300 m, power-off trim pitch was 1.37°, 0.80° and 0.61° at full, quarter and empty fuel respectively. The centre of mass remained ahead of the main axle. The scripted boosted takeoff reached 12 m with 233.5 m of runway remaining. Gear retraction, supersonic climb, in-flight reload and gear extension passed. See A11.11 for the matched profiles, flare clearance and stone trials.

##### A11.11 — Peregrine comparison and balance (complete)

**Decision:** keep both installations and their existing coefficients. The SI-4 frees the fuselage sides but gives no head-on drag advantage. Its measured penalty was about 0.055% at both speeds. Both jets passed the manual pitch and lateral checks with and without attitude hold. No global flight-model, control or collision changes were needed.

**Matched conditions.** At 1,500 m with 650 kg fuel and a full mass of 2,443.49 kg, stow the wheels, close the airbrakes and pack the chute. Measure axial drag separately at zero pitch, neutral controls and zero thrust. For each powered run, start in level trim at Mach 0.70 and use the A11.6 pilot for 60 seconds. Acceleration is the average over the first five seconds. Speeds are not maxima. The greatest altitude error was 0.33 m.

| Measurement | Peregrine, paired SI-1 | Peregrine Mk II, one SI-4 |
|---|---:|---:|
| Mach 0.70 drag (kN) | 8.6131 | 8.6178 |
| Mach 1.20 drag (kN) | 50.7070 | 50.7352 |
| Entry pitch, dry / boost (°) | −0.165 / −0.166 | −0.162 / −0.162 |
| Acceleration, dry / boost (m/s²) | 7.776 / 13.739 | 7.773 / 13.734 |
| Mach 1 crossing, dry / boost (s) | 25.48 / 8.33 | 25.61 / 8.34 |
| Final speed, dry / boost (m/s) | 345.03 / 449.04 | 344.91 / 448.75 |
| Fuel used, dry / boost (kg) | 61.22 / 162.88 | 61.21 / 162.87 |

**Power loss.** Force the SI-4 above its thermal limit through the existing breakup path. With throttle commanded, the Mk II lost 30 kg, delivered zero thrust and consumed no more fuel. After one second on the original trim, the level-flight controller exchanged speed for altitude control. After 20 seconds, entries of 120, 238 and 340 m/s had slowed to 90.07, 183.74 and 231.37 m/s. Peak bank was 0.271° and height error at most 1.38 m. The rudder still worked in both directions. This short deceleration check does not establish sustained level flight or a safe engine-out landing. The original retains half thrust after one scoop fails.

**Ground tests.** With fully compressed suspension, the Mk II chin cleared the level plane by 238 mm. The geometric sweep in one-degree steps about the compressed main wheels remained clear through 5° nose-up, reaching 554 mm. In separate 50 m/s runway tests the nose and main wheel each crossed a stone protruding 140 mm. The main-wheel trial included an open chute and braking to a stop. Peak centre rise was 0.02 m on the nose pass and 0.26 m on the main pass.

Both jets also landed from a 60 m/s short final on airfield soil 34 m off the runway. After touchdown a fixed 140 mm stone was placed six metres ahead on the projected nose-wheel track, at the measured terrain height. The tyre ray confirmed a crossing on both passes, at 35.3 m/s for Peregrine and 33.6 m/s for Mk II in the final run. Both parked on three wheels and repacked. This tests a small obstacle on level soil, not steep slopes, large rocks or a guaranteed clearance at every pitch.

**Regression:** 12 selected Godot tests, 1,678 checks. The comparison, failure, flare and field-stone scenarios are repeatable alongside the existing jet controls and landing tests.

##### A11.12 — SI-2 supersonic ramp (complete)

![SI-2, mirrored test installation on Peregrine and automatic ramp travel](docs/images/si2-ramp.jpg)

**Hangar → Engines.** The SI-2 (`intake_ramp`) is a swept wall intake with a recessed rectangular duct. Each costs 85, weighs 22 kg and supplies half a unit. For the test aircraft, remove Peregrine’s SI-1 pair and use Mirror at the 4.40 m station, 30° above the horizontal on each side. The longer housings foul the wing roots on the horizontal centreline. No stock design changed.

**Capacity and recovery.** Two ramps meet one jet’s full demand, but deliver 94% static power. Each internal plate swings from 0° at Mach 1 to 16° at Mach 2.2, following the same smooth transition in the hangar and in flight. Recovery peaks at full travel, then falls to zero at Mach 3. The cutoff is a limit on engine operation, not a predicted top speed.

| Full-supply recovery | SI-1 pair | SI-2 pair |
|---|---:|---:|
| Static | 1.000× | 0.940× |
| Mach 1.2 | 1.605× | 1.600× |
| Mach 1.3 | 1.605× | 1.613× |
| Mach 1.6 | 1.605× | 1.668× |
| Mach 2.2 | 0 | 1.748× |
| Mach 2.6 | 0 | 0.874× |
| Mach 3.0 | 0 | 0 |

**Aerodynamics and heat.** The projected opening uses the fixed cone’s loss coefficient of 0.041, with separate rim and crossflow drag. An open duct does not also receive solid-face pressure drag. The hull follows the housing and the thermal mesh includes the retracted plate, so moving the ramp does not rebuild the exposure table. The standard thermal breakup path removes each scoop independently. Supply falls to 50% after the first loss and zero after the second, including after flight reload.

**Matched Peregrine runs.** Repeat A11.11 at 1,500 m with 650 kg of fuel, starting in level trim at Mach 0.70. Drag is measured separately with no thrust. Sample high-Mach thrust at imposed speeds and compare with the hangar preview, independently of the 60-second acceleration runs.

| Measurement | SI-1 pair | SI-2 pair |
|---|---:|---:|
| Full mass (kg) | 2,443.49 | 2,457.49 |
| Sea-level static thrust, dry / boost (kN) | 40.00 / 62.00 | 37.60 / 58.28 |
| Drag, Mach 0.70 / 1.20 (kN) | 8.613 / 50.707 | 8.653 / 50.946 |
| First 5 s acceleration, dry / boost (m/s²) | 7.776 / 13.739 | 7.335 / 13.123 |
| Mach 1 crossing, dry / boost (s) | 25.48 / 8.33 | 31.63 / 8.82 |
| Speed after 60 s, dry / boost (m/s) | 345.03 / 449.04 | 342.33 / 449.19 |
| Fuel used, dry / boost (kg) | 61.22 / 162.88 | 59.52 / 161.87 |

**Decision:** retain the SI-1 on Peregrine. The SI-2 delivers more thrust by Mach 1.3, but its 14 kg mass penalty, higher drag and weaker launch thrust leave the two aircraft nearly tied after a minute on boost. Choose the ramp for sustained high Mach rather than a quicker takeoff.

**Regression:** 33 aircraft core tests and 22 selected Godot tests passed. Coverage includes mixed intake supply, mirrored mounting and blueprint reload, plate travel, thermal geometry, failure and flight reload, matched acceleration runs and preview agreement through cutoff.


##### A11.13 — SI-3 recessed duct (complete)

![SI-3 recessed channel, forward opening and mirrored pairs on Peregrine](docs/images/si3-recessed.jpg)

**Hangar → Engines.** The SI-3 (`intake_recessed`) weighs 8 kg, costs 25 and supplies a quarter unit. The channel widens from a narrow entry into a shadowed throat under the aft lip. The recess is in the removable fairing, not a cut through the fuel tank. Its curved saddle seats 10 mm into the clean fuselage and the outer lip rises 74 mm above the skin. The housing is 0.94 m long and 0.31 m wide.

**Test fit.** Remove Peregrine’s SI-1 pair. Using normal snap and Mirror, place one pair 30° above the horizontal and another 30° below, both 4.60 m forward of the tank’s aft socket. The two mirror groups clear the cockpit, wings and each other. Both survive blueprint reload. No stock design changed.

**Supply and balance.** Four ducts deliver full static power (40 kN dry, 62 kN boosted) at 32 kg and a total price of 100. Their recovery peaks at 1.24× at Mach 1, then falls linearly to zero at Mach 1.6. Choose them for a low profile and partial redundancy, not high-speed thrust. One SI-1 and two SI-3s also supply a full unit; recovery is weighted by capacity. Extra ducts cannot raise static power above the engine rating.

**Measured axial drag.** Compare otherwise identical Peregrines at 1,500 m, gear up, zero thrust and zero pitch. The clean control has no intake hardware. The last column subtracts that control to isolate intake losses.

| Speed | Clean control | SI-1 pair | Four SI-3s | Intake drag reduction |
|---|---:|---:|---:|---:|
| Mach 0.70 | 8.306 kN | 8.613 kN | 8.400 kN | 69.5% |
| Mach 1.20 | 48.860 kN | 50.707 kN | 49.424 kN | 69.5% |

That is about **2.5% less whole-aircraft drag** at each sample. The SI-3 uses the standard open-duct coefficients with a smaller projected throat (0.01165 m²) and lip (0.02100 m²). The separate thermal mesh remains exposed: all four measured 0.0588 m² frontal exposure and 746 W/m² aerodynamic heat flux at Mach 1. Forced thermal failures left 75%, 50%, 25% and finally zero supply, preserved after each flight reload.

**Regression:** 34 aircraft core tests and 25 selected Godot tests passed (5,410 Godot checks). Coverage includes the snapped fit, mirrored thermal geometry, mixed and excess capacity, hangar and flight thrust agreement, drag, heat and sequential loss.


##### A11.14 — final regressions and guides (complete)

**Installation choice.** Each row supplies one turbojet. Use SI-1 for general flight, SI-2 for higher Mach, SI-3 for low drag and smaller losses per failure, or SI-4 to keep the sides clear. The last row mixes one dorsal SI-2 at the 4.40 m station with two SI-3s 30° below the sides at 4.60 m. These are test fits, not new stock aircraft. Raven and Raven Mk II still use only their dedicated cones.

| Peregrine fit | Intake mass | Price | Static dry / boost (kN) | Supply after one loss | Mach cutoff |
|---|---:|---:|---:|---|---:|
| Two SI-1s | 30 kg | 80 | 40.00 / 62.00 | 50% | 2.2 |
| Two SI-2s | 44 kg | 170 | 37.60 / 58.28 | 50% | 3.0 |
| Four SI-3s | 32 kg | 100 | 40.00 / 62.00 | 75% | 1.6 |
| One SI-4 (Mk II) | 30 kg | 80 | 40.00 / 62.00 | 0% | 2.2 |
| SI-2 and two SI-3s | 38 kg | 135 | 38.80 / 60.14 | 50% without ramp; 75% without one duct | 1.6 for ducts, 3.0 for ramp |

**Staging and damage.** Separate a branch carrying each wall intake type in turn. Check that the detached branch is unpowered with a closed inlet, and the retained engine sees only the remaining supply, dry thrust and boosted fuel flow. In flight, overheat the two recessed ducts and then the ramp on the mixed jet. Supply falls to 75%, 50% and zero. Round-trip the game scene after every failure, checking surviving parts, supply, thrust, fuel and HUD state. The separate launch design keeps its original hardware.

**Landing after reload.** Reload each intact jet under power with the wheels up, then cut throttle, lower the wheels and set up the same 60 m/s short final. Deploy the chute at first wheel contact and brake to rest. These are separate approach trials, not continuous flights from takeoff. Rollout is measured from touchdown to parking.

| Fit | Touchdown (m/s) | Sink (m/s) | Rollout (m) | Peak lateral drift (m) |
|---|---:|---:|---:|---:|
| SI-1 | 57.52 | 2.85 | 164.77 | 0.02 |
| SI-2 | 57.64 | 3.01 | 165.03 | 0.05 |
| SI-3 | 57.58 | 2.90 | 164.80 | 0.02 |
| SI-4 | 57.54 | 2.84 | 165.05 | 0.05 |
| Mixed | 57.60 | 2.96 | 164.65 | 0.04 |

All five parked on three wheels and repacked. The small rollout differences do not establish a braking advantage. The separate field test initially failed on the Mk II: the first trial left a stone on the persistent runway scene, where the next ground ray could hit it. Remove the fixture after each trial. Three consecutive repeats and the combined rerun confirmed nose-tyre contact with a single 14 cm stone and successful parking for both Peregrines. No changes to aircraft, collision thresholds or flight tuning.

**Verification.** All 134 simulation core tests passed. The initial headless aircraft run passed 70 of 71 tests, with the field-stone failure above. After isolating the fixture, the 10-test landing and reload run passed all 551 checks, including both new tests and the previously failing case. This covers 73 distinct Godot tests across runs, not a single clean rerun of the whole suite. No exported build was tested. See the [player guide](docs/playing.md#jet-intakes) for installation choices and the [building guide](docs/building.md#jet-intake-regression-checks) for the regression commands.

**A12 — progressive flight controls (complete through A12.7).** Give keyboard pilots fine control over pitch, roll and yaw without new bindings or settings. Start moving the surface as soon as the key is pressed. A short tap gives a small correction; holding the key gives the full available command. Apply this to aircraft including Skylark, not to rocket steering or wheel brakes.

| Phase | Planned work |
|---|---|
| A12.0 | **Complete:** recorded 150 keyboard response trials on five aircraft at approach and cruise speeds, including hinge motion, rates, overshoot, settling and reversals. |
| A12.1 | **Complete:** finite-speed hinges, partial commands, trim crossings and aerodynamic forces from actual positions. Recheck reversal lag in A12.3. |
| A12.2 | **Complete:** verified synchronised hinge poses at rest and in flight. Reload restores partial travel without held input. During development, saves from earlier builds need not load. |
| A12.3 | **Complete:** retained short-tap precision, accelerated centring and reversals, checked repeated taps, proportional input and mixed elevons. |
| A12.4 | **Complete:** independent manual takeover by axis, immediate attitude capture and stronger automatic corrections. Verified approach, high-speed and thin-air handoffs at 60 and 120 Hz. |
| A12.5 | **Complete:** compared all five aircraft with ATT off and on at full and quarter fuel. Recorded 900 responses and flagged slower settling and reversals for A12.6. |
| A12.6 | **Complete:** checked stock takeoffs, full- and quarter-fuel approaches, flare, braking, low go-arounds and emergency recovery. Retained flight tuning. |
| A12.7 | **Complete:** retained the tuned travel and ATT settings, repeated the control and runway regressions, and published pilot guidance and verification commands. |

##### A12.0 — keyboard response baseline (complete)

**Reference.** Run `test_aircraft_control_baseline` using the headless test filter `aircraft_control_baseline`. Preserve [the 150 pre-change measurements](game/tests/a12_control_baseline.csv) for A12.5. Compare the `A12.0,` output by aircraft, condition, axis and input, rather than overwriting the reference when the actuators change. The test reads actual hinge angles and body rates; it does not prescribe future response times.

**Entries.** Full stock fuel, ATT off, afterburner off, no brakes or chute. Approach starts at 300 m, gear down, idle, 5° nose up, 30 m/s for Skylark or 60 m/s for jets. Cruise entry starts at 1,500 m and zero pitch, 36 m/s for Skylark or 238 m/s for jets. Both original cases ran at idle because the vessel copy omitted the throttle setting. The reference CSV is unchanged. A12.1 also tests powered cruise separately at 70% for Skylark and 60% dry for jets. Skylark keeps its wheels down; jets retract them for cruise. These are horizontal entry velocities, not maintained trims or runway approaches. Subtract the body rates of a matching hands-off flight at each tick to remove background drift.

**Inputs.** The pilot samples full keyboard actions at 60 Hz and the simulation advances at 120 Hz. Each trial starts fresh. Press pitch up, roll right or yaw right for 6, 12, 30 or 60 ticks (50, 100, 250 or 500 ms). For `reverse`, switch directly from 30 ticks in the first direction to 30 ticks opposite. Record three seconds after release.

**Half-second press.** Peak absolute pitch / roll / yaw rates during the press, in degrees per second, from separate manoeuvres. Roll overshoot is additional rotation after key release, not the final bank angle.

| Aircraft | Approach rates | Roll overshoot | Cruise rates | Roll overshoot |
|---|---:|---:|---:|---:|
| Skylark | 8.22 / 10.53 / 2.89 | 2.36° | 7.94 / 14.94 / 2.87 | 4.54° |
| Peregrine | 15.03 / 35.18 / 6.76 | 8.79° | 21.51 / 65.81 / 11.93 | 6.73° |
| Peregrine Mk II | 15.07 / 35.20 / 6.76 | 8.75° | 21.57 / 65.95 / 11.95 | 6.74° |
| Raven | 32.00 / 78.67 / 5.96 | 21.18° | 34.64 / 113.24 / 10.96 | 14.89° |
| Raven Mk II | 31.78 / 73.51 / 5.76 | 16.59° | 35.34 / 110.18 / 10.79 | 13.78° |

**Reading the data.** Release rate is signed relative to the first response. Overshoot is the greatest cumulative rotation in the release-rate direction, integrating the selected body-axis rate relative to the hands-off run. Settling starts after the last excursion outside the larger of 1°/s or 5% of peak, with at least 250 ms remaining inside the band. A settling value of −1 means not confirmed in the three-second window (48 of 150 trials), not necessarily unstable flight. Reversal time counts ticks from the key switch to the first opposite rate while the opposite key is held; −1 means no crossing during that input or no reversal requested. Hinge columns give the largest absolute change from neutral across all surfaces on the first pressed tick, last pressed tick and first released tick.

**Implications for A12.1.** All 150 trials showed hinge movement on the first tick and a return to trim on the first released tick. A 50 ms approach roll tap already moved Raven’s elevons 24° on the first tick, versus 12° for Peregrine’s ailerons. Cruise roll reversed in five ticks on each Raven and six on each Peregrine. Compare both short-tap precision and reversal delay after adding finite motion. The two baseline runs agreed on every rate, overshoot and timing at recorded precision. The repeat with hinge sampling and the existing jet pitch and lateral tests passed 1,080 checks across three tests.

##### A12.1 — finite-speed surface physics (complete)

**Motion.** The core mixes the command, applies existing authority limits, then moves each hinged surface towards its target. The rates below use the nominal one-sided travel; trim shifts neutral, not motor speed. The physical stops stay fixed. A partial command stops at its target. If a reversal crosses trim during a step, only the time left after centring moves the surface out on the other side. Automatic rocket fins and airbrakes are unchanged.

Lift and moment use the actual angle and rotated centre of pressure. Ground and free flight advance once per simulation step; parked craft use elapsed time. Instrument and zero-time force probes leave the angle alone. Wind tunnel and trim calculations initialise an explicit steady pose. A 50 ms Peregrine elevator press gave 5.2° on both integration paths at 60 and 120 Hz.

**Matched approach roll trials.** Compare a 50 ms tap with the original keyboard response. The last column is a separate 500 ms hold, measuring continued rotation after release.

| Aircraft | Tap hinge angle, before → now | Peak rate during tap (°/s), before → now | Hold overshoot, before → now |
|---|---:|---:|---:|
| Skylark | 14° → 3.50° | 2.01 → 0.45 | 2.36° → 3.13° |
| Peregrine | 12° → 3.00° | 8.52 → 1.31 | 8.79° → 11.25° |
| Peregrine Mk II | 12° → 3.00° | 8.51 → 1.31 | 8.75° → 11.22° |
| Raven | 24° → 5.45° | 13.93 → 2.73 | 21.18° → 29.80° |
| Raven Mk II | 24° → 5.45° | 13.92 → 2.73 | 16.59° → 25.47° |

**Tuning follow-up.** Taps are gentler, but no aircraft reversed its approach roll rate within the 250 ms opposite input. At cruise entry speed Raven took 14 ticks instead of five. Revisit centring and reversal in A12.3 before treating these rates as final.

**Verification.** 37 aircraft core tests passed. Eight Godot tests passed with 1,730 checks, including the original 150 manoeuvres and 75 separate powered cruise trials. Skylark’s runway circuit and Peregrine’s landing passed another 13 checks. Both scene cleanups logged weather errors reading transforms after nodes left the scene tree.

##### A12.2 — synchronised surface animation and saves (complete)

**Pose and reload.** The renderer uses the actual angle of each movable panel without a second smoothing step. The save records these angles in radians, in hinge order on each named wing, omitting fixed panels. On load, apply the restored pose immediately, before the first rendered frame. Previous pitch, roll and yaw inputs are cleared. With no new command or attitude hold, the surfaces return from their saved positions towards trim at the normal rate.

**Verification.** Eight headless Godot tests passed (682 checks). All five aircraft moved and reversed at rest, retained intermediate angles across a JSON round trip and returned to trim as simulation time advanced. Mesh rotations matched the physical angles and the hinge lines stayed fixed. A separate test restored different inboard and outboard angles on both Raven Mk II wings. A full scene reload in flight also preserved the mixed elevon positions before the first frame. No control rates changed.

##### A12.3 — keyboard modulation, centring and reversal (complete)

**Decision.** Keep the initial outward rates for precision. Return to trim faster on release. When a target lies on the opposite side of trim, use 20 ms per nominal throw to cancel the old deflection, then use the usual outward rate. This is not a delay: a partially deflected surface crosses trim sooner. A target on the same side stops at its commanded angle. The following times are for zero trim and full available travel.

| Surface | Engage | Release | Full reversal |
|---|---:|---:|---:|
| Aileron | 200 ms | 45 ms | 220 ms |
| Elevator | 250 ms | 65 ms | 270 ms |
| Rudder | 300 ms | 70 ms | 320 ms |
| Elevon | 220 ms | 40 ms | 240 ms |

**Measured approach response.** Roll overshoot follows a 500 ms press. Reversal time is the aircraft’s roll-rate zero crossing after switching from 250 ms right to 250 ms left, not the hinge travel time. None crossed during that left input in A12.1. All five now do.

| Aircraft | Roll overshoot A12.1 → A12.3 | Roll reversal A12.3 |
|---|---:|---:|
| Skylark | 3.13° → 2.49° | 217 ms |
| Peregrine | 11.25° → 8.93° | 175 ms |
| Peregrine Mk II | 11.22° → 8.90° | 175 ms |
| Raven | 29.80° → 22.15° | 183 ms |
| Raven Mk II | 25.47° → 18.41° | 175 ms |

The 50 ms roll taps retain the A12.1 travel. Two such taps a 60 Hz frame apart reached equal deflections. Half input held half travel at low pressure. On both Ravens, equal pitch and roll cancelled on one wing and saturated the other, including both panels of the cranked wing. Some pitch and yaw responses still took longer than the opposite-input window, notably Peregrine approach pitch and Skylark yaw.

**Attitude hold.** After a 250 ms pitch-and-roll input, the peak angular speed in the fourth second was 0.45–2.24°/s across nine powered cases (Skylark at 36 m/s and the four jets at 238 and 340 m/s). No separate ATT rate was needed in this check. For A12.4, faster automatic corrections are permitted if instability appears. Keep manual tap response independent of any such change and verify manual takeover.

**Verification.** 37 core aircraft tests and 13 headless Godot tests passed, with 2,203 Godot checks. The run included 150 matched idle trials and 75 powered cruise trials. The A12.0 data remains unchanged.

##### A12.4 — attitude hold and manual takeover (complete)

**Finding.** The old controller dropped the entire attitude target on any manual command and waited for all rotation to slow before capturing a new one. Both Ravens descended into terrain in the 60 m/s handoff trial. With quarter fuel at 459 m/s, both Peregrines continued pitching down at about 4°/s well after release.

**Change.** In airflow, ATT on hinged aircraft captures the current orientation without waiting for low spin. It yields the axes being steered and keeps correcting the others. On release it dampens rotation around the new attitude instead of returning to the old target. Turning ATT off clears the remembered attitude. Uncommanded axes use stronger feedback; there is no bypass of hinge travel times. Pressure scheduling, manual rate damping and the A12.3 travel limits remain in place. ATT holds orientation, not altitude or airspeed.

**Checks.** Start with ATT, apply right roll and partial pitch, reverse to left roll, release, then apply a smaller right correction. Repeat at 60 and 120 Hz with 60 Hz pilot updates. Skylark starts at 30 and 36 m/s. The jets start at 60, 238 and 340 m/s with full fuel and at 459 m/s at 1,500 m and 340 m/s at 5,000 m with quarter fuel. All 44 ten-second runs stayed airborne and followed each roll command. The largest orientation change from the start of the final two-second window was 0.831°. A separate core check covers bank capture, pitch input during roll correction and cycling ATT off and on.

**Regression.** All 225 ATT-off response records matched A12.3 at recorded precision. 38 aircraft core tests and 14 headless Godot tests passed (2,379 Godot checks).

##### A12.5 — comparative flights (complete)

**Method.** [900 measured responses](docs/a12-control-comparison.csv), all five stock aircraft. Repeat the A12.0 inputs with ATT off and on at full and quarter fuel. Skylark carries 130 or 32.5 kg, the jets 650 or 162.5 kg. Use the same speed, gear, altitude and throttle for each pair. The approach and idle cruise entries match A12.0; powered cruise uses the same cruise entry with 70% throttle for Skylark and 60% dry for jets. Subtract a hands-off trajectory with the same ATT and fuel settings. These short flights measure control response, not maintained level flight or actual landings.

**Against the original baseline.** In the 150 comparable full-fuel, idle, ATT-off runs, all 30 short 50 ms taps produced lower peak rates during the input than A12.0. The three-second settling criterion was met in 114 cases, compared with 102 originally. With ATT on, 148 of those 150 settled. The original data was not replaced.

**Approach at full fuel.** Extra roll after releasing a 500 ms right input, in degrees. The peak rates in the last column are during that input; ATT can reduce the commanded response as well as the subsequent overshoot.

| Aircraft | A12.0 off | A12.5 off | A12.5 on | Peak rate off → on (°/s) |
|---|---:|---:|---:|---:|
| Skylark | 2.36 | 2.49 | 1.26 | 9.6 → 8.8 |
| Peregrine | 8.79 | 8.93 | 3.59 | 33.3 → 34.1 |
| Peregrine Mk II | 8.75 | 8.90 | 3.60 | 33.3 → 34.2 |
| Raven | 21.18 | 22.15 | 4.69 | 75.6 → 39.9 |
| Raven Mk II | 16.59 | 18.41 | 4.11 | 71.7 → 36.4 |

![Approach roll after release at full and quarter fuel, ATT off and on](docs/images/a12-approach-roll.png)

**Settling and reversal.** Across all three entries and both fuel loads, 334 of 450 ATT-off and 442 of 450 ATT-on cases settled. Five ATT exceptions involved Skylark (four pitch and one roll); the other three were quarter-fuel approach pitch on the Ravens. Failure to confirm settling in three seconds does not by itself establish instability. All 60 roll reversals crossed zero during the 250 ms opposite command. Eight pitch and 16 yaw reversals did not. Check these slower responses during A12.6 flare and alignment tests. Keep the current tuning pending those trials.

**Reproduction.** Run the Godot filters `aircraft_control_baseline surface_powered_cruise matched_controls` (five tests, 4,860 checks). The original output prefix `A12.0` denotes full fuel, ATT off. `A12.5` adds the ATT flag and fuel percentage. In the CSV, `att` is 0 or 1, `throttle` is a fraction, times are ticks at 120 Hz and the A12.0 metric definitions apply. The 225 full-fuel manual responses matched A12.4 at recorded precision.

##### A12.6 — runway and recovery (complete)

**Departure.** Skylark completed its runway circuit and parked. At 12 m above the runway, Peregrine had 235.3 m of strip remaining, Peregrine Mk II 231.7 m, Raven 228.8 m and Raven Mk II 226.3 m. The jet manual pitch recovery tests also passed. A12.0 measured control responses, not complete runway passes, so these are new runway measurements rather than a before-and-after comparison.

**Short final.** The scripted pilot starts aligned with the centreline, gear down, idle, ATT off, 7 m above the strip with a 1.7 m/s descent. Fork into separate landing and go-around trials at 5.5 m. For landing, raise the pitch target, brake at first contact and deploy the jet chutes. For a go-around, apply full power (boost on jets) and climb past 20 m with more than 2 m/s upward speed and no wheel contact. Only controls change after entry. Heights are the vessel origin above the strip, not tyre or chin clearance. These runs test straight-in tracking, not recovery from crosswind or large lateral offsets.

**Repeat results.** Each pair of values is full / quarter fuel. Speeds and control settings are game test inputs, not flight limits. Rollout is measured from first wheel contact to parking. All ten landings parked on three wheels. All ten go-arounds cleared the runway without touching down.

| Aircraft | Entry speed (m/s) | Touchdown sink (m/s) | Rollout (m) | Minimum go-around height (m) |
|---|---:|---:|---:|---:|
| Skylark | 36 / 36 | 3.13 / 3.11 | 56.67 / 61.26 | 4.70 / 4.40 |
| Peregrine | 60 / 60 | 2.35 / 2.16 | 164.05 / 137.62 | 4.29 / 4.81 |
| Peregrine Mk II | 60 / 60 | 2.27 / 2.21 | 164.12 / 137.35 | 4.29 / 4.82 |
| Raven | 72 / 65.25 | 2.51 / 2.50 | 172.22 / 145.18 | 5.23 / 5.25 |
| Raven Mk II | 72 / 65.25 | 3.12 / 2.94 | 179.12 / 152.51 | 5.05 / 5.09 |

**Technique matters.** With the initial 30 m/s entry and 4.5 m decision height, Skylark touched down during both go-arounds. Light Peregrines floated too far with the full-fuel back-stick bias. At 60 m/s, full-fuel Raven Mk II touched down at over 5 m/s sink. Move the decision earlier, carry more entry speed on Skylark and the twins, and ease back-stick pressure on the light Peregrines. No aircraft physics or actuator changes. The revised 20-case matrix passed twice. In separate emergency trials, Peregrine, Raven and Raven Mk II cut away inflated brake chutes and climbed without contact, reaching minimum heights of 17.47, 9.00 and 8.50 m respectively.

**Verification.** Eight headless Godot tests passed with 395 checks across the departure/recovery and final approach batches. Use filters `skylark_runway_circuit jet_peregrine raven_takeoff raven_mk_ii_takeoff jet_manual_pitch progressive_runway_finals brake_chute_go_around`. The existing weather cleanup error still appeared when sites left the scene tree; the flight checks passed before teardown.

##### A12.7 — final balance and verification (complete)

**Decision.** Retain the [A12.3 timings](#a123--keyboard-modulation-centring-and-reversal-complete) and A12.4 attitude hold. The faster return reduced roll after release while retaining short-tap precision. ATT improves settling but can also reduce peak roll response on the Ravens. It is not altitude hold. No additional gain, hinge or airframe changes were needed in this pass.

**Verification.** All 137 core tests passed. The two headless Godot batches passed 34 tests with 6,503 checks, including physical travel, animation, JSON reloads, manual takeover, 44 ATT handoffs, stock departures and all 20 short-final scenarios. All 900 rerun responses matched the [A12.5 comparison](docs/a12-control-comparison.csv) at recorded precision. The eight ATT cases outside the three-second settling window remain noted in A12.5. These were scripted in-game trials, not an exported-build or human handling test.

**Scene cleanup.** Weather cleanup now skips settlements that have left the scene tree. The previous transform errors did not recur in the final runs. See [pilot guidance](docs/playing.md#progressive-flight-controls) and [regression commands](docs/building.md#progressive-flight-control-regression-checks).

##### A12 — initial surface travel times (superseded by A12.3)

These are starting values for testing, not measured performance. Neutral means the trimmed position. Full reversal runs from one limit through trim to the opposite limit, without pausing. The existing airbrakes are shown for comparison only.

| Surface | Neutral to full | Full to neutral | Full reversal |
|---|---:|---:|---:|
| Aileron | 0.20 s | 0.15 s | 0.35 s |
| Elevator | 0.25 s | 0.20 s | 0.45 s |
| Rudder | 0.30 s | 0.20 s | 0.50 s |
| Elevon | 0.22 s | 0.17 s | 0.39 s |
| Airbrake (unchanged) | 1.00 s | 1.50 s | — |

**Example.** Starting at trim with full travel available, a 0.05 s elevator tap should reach 20% deflection, a 0.10 s tap 40% and a 0.25 s hold 100%. Release returns the surface towards trim. A new command starts from the current angle, even halfway through a return. These percentages describe surface travel, not the aircraft’s pitch response.

**Simulation rules.** Apply the travel limit once per physical surface after mixing inputs and applying the existing authority limits. Advance with elapsed simulation time, not render frames. Sampling forces for trim or preview must not move the surface. Verify equivalent travel across time steps, including reversals that cross trim within one step. Reject timing changes that compromise recovery or make attitude hold oscillate.

### 6.10 Map, manoeuvres and transfers

![Transfer planner prototype](docs/images/transfer_prototype.png)

This prototype calculates a real Earth-to-Mars flight. The four panels are the four questions a player has.

**As built (M2).** The map (M) shows the bodies with their real continents, painted from the terrain; the path with its highest and lowest point; the launch pad; and **where the capsule will land**, with time and daylight. The landing is found by flying the rest of the way in advance, with air and parachute; in the test the real landing was within 2 km.

![The map with the predicted landing](docs/images/flight_map.jpg)

**What is in the middle** (`FlightMap.center_on`). A body or a ship, by double click or by a button after a click; no buttons for each of them, because there will be more. Tab goes
between the own ship and its planet. Around a ship, up is away from the ground, and the path is seen from the side; around a body, steps of zoom and rotation
follow the height above the ground. During a launch the whole flight is only a scratch on the planet, so the map begins with the ship.

![The map during a launch](docs/images/map_launch.jpg)

**The guide.** One sentence at the top says what a pilot would do next, and an orange ring on the attitude ball shows where to point. It flies with the same controls as the player. A flight is a chain of goals (orbit, travel, land, home, return), and every step is finished before the next begins; judging each moment anew made it ask for the same burn again and again.

**Three switches**, shown as lamps beside the attitude ball (green: on, amber: used by the autopilot, grey: off; no red, which means a fault):

| Lamp | Key | Effect |
|---|---|---|
| ATT | T | Holds the attitude |
| AIM | 1, 2, 3 | Turns the nose along the flight, against it, or to the ring. Brings ATT along |
| AP | G | Flies by itself and uses the other two |

Nothing changes them unnoticed. Steering by hand ends AP and AIM; AP leaves only ATT behind; planning (N) touches none of them; when AP switches itself off, its lamp blinks.

**Burns (manoeuvre nodes).** A click on the path adds a burn; six handles pull it forward, sideways and outward, slowly near the handle and faster farther away; numbers can be typed. Every change calculates the path anew with the propagator of the flight, through all bodies. The burn is half done at its planned moment, and the engines stop by themselves when nothing is missing.

![A planned flight to the Moon](docs/images/burn_plan.jpg)

Ready-made plans in `core/src/plan.cpp`:

| Plan | How |
|---|---|
| All | Know how long the engines burn. A weak engine turns far around the planet while it pushes: 520 m/s with 4 m/s² take 130 s and 40° of the orbit, and planned as a sudden push the ship would miss the Moon completely. So a burn begins as a sudden one and is stretched step by step until it is as long as the engines need. The path on the map is drawn with the same length |
| Several pushes | A push that would turn farther than 45° around the planet is divided. All pushes happen at the same place, one revolution or more apart, and each makes the orbit longer. After every push the last one is calculated again |
| To the Moon | Lambert's problem for all departures of the next 60 hours, then exact corrections with all bodies until the lowest point fits. Takes about 0.06 s |
| Home | Smallest push from an orbit around the Moon whose path comes down to 7 km. About 0.17 s |
| Correction | Smallest change after which the lowest point fits |
| Round | At the next highest or lowest point |

**Landing without air.** The guide brakes out of orbit so that it lands in daylight, falls, and calculates ten times per second the thrust with which it stops 80 m above the real ground. Then it looks for the flattest place within 55 m and sinks slowly.

In the test flight, everything after the first stage takes about 1,750 m/s: the last part into orbit, to the Moon, down, up and home. About 500 m/s are left in the lander at the end.

**Orbit lines.** Smooth ribbons of constant pixel width, brighter ahead of the vessel and fading behind it, with more points where the curve is tight. The vessel's own position is always a point of the line, so it never floats beside it.

**Manoeuvre nodes.** Click the orbit, pull handles for forward, sideways and up, or type numbers. The path after the burn is calculated with the same integrator as the flight, so **the prediction is what will happen**. Several nodes in a row; burn time and start time are shown; an autopilot can hold the direction.

**Showing motion relative to the destination.** One flight, three ways to look at it:

1. *From the Sun:* a time slider moves pale copies of the vessel and of all planets to the same future moment. Lines connect vessel and target.
2. *From the target:* the target stands still and the path is drawn around it. This directly shows whether you will hit, miss, or orbit.
3. *Turning with the target:* for rendezvous, the Moon and Lagrange points.

Closest approach is marked with distance, speed and time in all views.

**Transfer planner.** Choose a target; a chart shows the cost for each departure date and flight time (Lambert's problem). A click on it creates the manoeuvre nodes, followed by suggested small corrections on the way. In the prototype the best flight costs 5.9 km/s in total and takes 220 days, close to real missions.

#### Surface destinations (N1–N5 implemented)

**Two independent selections.** A vessel target is for rendezvous and docking. A destination is a fixed point on a celestial body. A pilot can follow both at once. Selecting or clearing a destination must not change the vessel target, docking ports, manoeuvres or autopilot. Surface guidance is visual; it does not steer the vehicle.

**Getting home.** On foot or in flight, **H** selects the centre of the home base in one press. There is one point for everyone, including aircraft, not separate points for the launch pad and runway. Press **H** again to clear it. **K** opens the destinations window. Both actions are remappable (section 6.12). **Y** still cycles vessel targets and **N** still plans the next autopilot step. The hangar keeps its own controls.

**Destinations window.** Start on the current celestial body. Let the player choose another body and list names under *Bases*, *Discovered* and *My locations*. No distance or bearing columns. Select or clear a destination, mark the current location, and rename or delete personal waypoints only. The Inspector parameter `pause_on_navigation` defaults to `true`, so a jet does not fly on while the player types a name. When disabled, opening the window leaves simulation running. Closing it restores the previous pause state; it must not resume a game that was already paused.

**Guidance.** Keep pink for vessels. Use a small cyan outline square on a vertical stick for a surface destination, consistently in the view, on the navigation ball and on the planetary map. Show only the selected destination’s name, surface distance and bearing on the HUD. Use an edge arrow when it is off screen. Follow the shortest route over the sphere, with bearing clockwise from local geographical north. The navigation ball shows the horizontal course. The world flag and edge arrow point directly at the destination, even through the planet. Dim both when the line of sight crosses the planetary sphere. Crossing the horizon changes the tint, not the projection. Local obstructions such as mountains do not affect the tint.

**Discovery and saving.** The agency shares discoveries and personal waypoints across crew and vehicles in one saved game. Each vehicle remembers its own selection. Store a stable identifier, name, kind, celestial body identifier, latitude and longitude, not scene coordinates. A mark in flight records the ground directly below. Keep a destination selected across interplanetary travel; show local surface guidance only on its own body. A new game starts with known bases only. Older saves without navigation data must still load.

**Map integration.** *Show on map* opens the globe facing the chosen place without selecting it for guidance. The map follows that point as the body turns until the player drags the globe or changes focus. Only known places on the visible hemisphere have flags. At interplanetary scales, flag the selected destination’s body instead. Click a flag to set or clear guidance, or double-click to centre on it. K opens the list from the map too. Surface guidance resumes on reaching the destination body. No burn, transfer or vessel target is set by a landmark.

**Village discovery (implemented).** Approach within 170 m on foot, or fly within 1 km horizontally and below 1 km above local terrain in the active vehicle. Adjust these limits under *Village Discovery* on the FirstFlight root. No discovery while parked, taxiing, browsing the map or passing in orbit. The agency records the village centre, not the observer’s position. Body and terrain seed identify each village; repeated names get a suffix in the list. The first visit announces the discovery without changing guidance; later walks into the village still show its name. Fox villages have ordinary names and markers; navigation never reveals who lives there.

| Stage | Scope |
|---|---|
| N1 | **Implemented:** surface position and selection, home shortcut, HUD and navigation ball guidance. On-foot and per-vessel selections are independent. |
| N2 | **Implemented:** destinations window, optional pause, named personal waypoints and saved selections. The mark captures the location before the player types. Deleting a waypoint clears it for every vehicle and the walker. |
| N3 | **Implemented:** automatic village discovery and shared, saved, read-only destinations. |
| N4 | **Implemented:** surface flags on the rotating map, inspection and interplanetary destination selection. |
| N5 | **Implemented:** direct projection of the selected surface flag and edge arrow, dimmed beyond the horizon. |

### 6.11 Astronaut and residents

The old astronaut was a simulated body, held upright by a feedback torque. That is hard to tune and not much fun: he leans, wobbles and slides. **Decided: kinematic on the ground, simulated in space.**

| State | How it moves |
|---|---|
| **Walking** on ground or on a vessel | Kinematic. Moves exactly as commanded, always upright, stops at once |
| **Jump, jetpack** | Kinematic with a calculated arc and some steering in the air |
| **Ladder, seat** | Attached to the vessel |
| **In space** | Real physics for motion and collisions, with strong assistance |
| **Knocked over** | By the exhaust of an engine or an explosion: he tumbles, lies there for a moment, and gets up. This is funny, and nobody is hurt |

**Implemented:** walking, running, jumping and swimming (`world/walker.gd`, `world/player.tscn`). A jetpack too, but it is switched off (`has_jetpack`): perhaps something to be earned later. On bodies without breathable air he wears a suit.

- The ground is solid within 24 m of everything that asks for it (`IgnWorldView.keep_solid_near`), built in the background from the same finest cubes that are drawn, and independent of the camera. The same will carry vessels.
- After 1 km, the origin of the scene moves to the player (`move_origin`). A test checks that nobody notices.
- Between two physics steps the position is interpolated; without that, the speed seen on a 144 Hz screen changed between 0 and 9 m/s while running at 7.

Still missing: ladders, seats, walking on vessels, and moving about in space.

Tests in Godot 4.8:

- On a 30° slope in Moon gravity he stays exactly in place for 10 seconds.
- On a moving and turning deck, Godot's own platform logic lets him drift 4 cm in 5 seconds. Carried in the deck's frame, he drifts less than 0.1 mm. **So he always stands in the frame of what he stands on**, and can walk on a flying vessel.

In space, the keys give the **desired speed relative to a target**, usually the nearest vessel. Releasing them stops him relative to it. He turns by looking around. Nobody has to cancel spin by hand, but the assistance can be switched off.

Details:

- A kinematic body does not push others by itself, so he gives rocks a push when walking into them.
- Walking speed and jump height are chosen for fun. Low gravity shows in long jumps, but not in clumsy walking.
- "Up" turns smoothly from the ground to the vessel when stepping over.
- He becomes *knocked over* when a vessel hits him faster than a few metres per second.

#### Residents of the planet

![The people of the agency](docs/images/residents.jpg)

The people of the planet are friendly, slightly nerdy humans with big heads and big glasses. **They are generated by code**, not modelled by hand.

**Style rules**

| | Everyone | Men | Women |
|---|---|---|---|
| Character | Clever, curious, a bit clumsy | | |
| Shape | Head about one third of the height, mitten hands | Straight body, stronger jaw and nose | Three figures: *slim*, *hourglass*, *curvy*. Narrower shoulders and waist, wider hips, fuller thighs, visible bust, softer face |
| Hair | | Short | In clothes long: down to the shoulder blades, to the waist, or a braid to the thighs. In the helmet short, or one or two buns |
| Face | Large eyes, glasses in many shapes | Heavy eyebrows, beards | Eyelashes, fine eyebrows, coloured lips |
| Clothes | Lab coat, pens in the pocket, knitted things | Tie, bow tie, vest | Skirts, short jackets, colourful blouses |

Long hair ends between just below the waist (curls, waves) and the middle of the lower leg (braids); with these large heads, shorter hair looks too short. **Nobody looks old:** no grey hair and no bald crowns; men have a side parting, curls, hair swept back, a short crop, or short tufts. These are tendencies for the random choice, not walls: women wear trousers and lab coats, men can have long hair. Age, skin, hair and body shape vary freely.

**How it works.** Each person is a short list of settings: sex, skin, hair style, glasses, clothes, body shape, face. From it the generator builds smooth shapes, turns them into a mesh with the same method as the terrain, and binds it to the skeleton. A random number gives a complete person, in the same way as a rock or a crater, so a town needs almost no storage.

**One skeleton with 16 bones for all**, and 4 to 8 more for long hair, which swings by itself. Every animation works for everyone, also in a space suit. Small differences in sway, arm swing and posture give each person an own way of walking.

Clips: stand, walk, run, fall, wave, cheer, look up, lean against the wind, tumble, lie, get up. A test checks that everybody has them, and that no hair comes through the helmet.

| Detail | Triangles | Use |
|---|---:|---|
| People of the agency (6, each in clothes and in a suit) | 22,000 to 24,000 | The player and crews |
| Crowd (34 more people, 12 of them with a suit) | about 5,000 | Spectators at a launch, and volunteers |
| Villagers (14) | 5,000 to 6,000, in winter clothes 7,500 to 10,400 | People of the villages |

Belts, stripes and badges are thin shapes of their own. That keeps their borders sharp although the mesh is simplified.

##### Character generation — visual drawbacks and ideas to try

**Animal preview.** Run `world/residents/fox_preview.tscn` with F6. The original cast still starts with the 14 hand-designed fox residents in all 52 outfits. Uncheck *Foxes only* there to include the preview-only cats and wolves. Choose *Fox villagers* and filter by sex, season, hairstyle and clothing to inspect the 75 women and 19 men without loading the whole 338-model library at once. Choose a person and press O to compare the same identity across outfits. These collections use Japanese sample names from seed 42, distinct from internal model IDs. Fox women wear full fur, buttoned or vertically trimmed winter coats; *quilted* remains the internal key for full fur. Only the designated fox villages may use fox appearances. The base, launch crowd and ordinary villages remain separate.

**Review in motion.** Run `world/residents/parade.tscn` with F6 to see the 90 regular variants (55 everyday, 18 suits and 17 winter outfits) plus hairstyle previews. They use the regular crowd behaviour. Click to follow, right-drag to orbit, use the wheel to zoom, O to compare outfits and Space to pause. Home restores the overview.

These are observations from looking at the generated residents. Unless marked **implemented**, the ideas below are proposals, not changes to the style rules. Keep the large heads and small bodies as the starting point. Try one change at a time.

| What stands out | What to try |
|---|---|
| **Eyes.** The eyes stayed open, giving everyone a fixed stare. | **Implemented:** residents blink independently of one another and of their body animations. |
| **Women’s hair, seen from the front.** The face needed more framing. | **Implemented:** long side locks fall over the shoulders and follow the chest. They are slimmer with tied hair and tucked into high winter collars. |
| **Loose long hair.** It got thinner all the way down. | **Implemented:** full-length straight hair widens to mid-thigh, then tapers to a central lock at mid-calf. Waves and curls widen first, then taper. |
| **Braids.** The first thickening pass looked bulky and the crossings resembled beads. | **Implemented:** Ada’s approved tapered weave uses three interlaced strands, 21 crossings, subtle colour variation, a smaller tie and an uneven tuft. It retains fullness at the nape and narrows toward the tie. |
| **Ponytails.** They needed more volume along their length. | **Implemented:** the ponytail widens below the tie, then tapers gradually towards the tip. |
| **Heads and faces.** The cheeks, jaw and mouth lacked definition. | **Implemented:** flatter cheeks, a clearer jawline, a shaped chin and separate upper and lower lip contours. The large round crown stays. |
| **Lower belly.** The torso bulged forwards just above where the legs start. The original thighs were right. | **Implemented:** flatten only the front of the lower torso between the hip joints and waist, together with the clothing and belt. Keep the original thighs, hip width and rear profile. Leave bulky winter coats alone. |
| **Women’s silhouette.** Men and women could be hard to tell apart by body shape. | **Implemented:** a gentle forward curve from the pelvis through the waist that straightens towards the shoulders, with a fuller bust and seat. The three figure presets control these changes separately. Keep the approved lower belly and thighs. |
| **Eye makeup.** An optional detail for women. | **Implemented:** a short, tapered flick at the outer corner only. Avoid a fixed arch over the eye: it reads as a second eyebrow, especially during a blink. Set `eyeliner` to a hex colour in a resident’s preset or omit it for regular lashes. Maya, Nina, Priya, Ines, Freya and Imani wear it in all their outfits. |

**Helmet fit is required for every new or revised hairstyle.** Check the same resident with the helmet off and on. With the helmet on, tuck away side locks, loose hair, braids and ponytails using the short style or one or two buns. No hair may pass through the helmet or visor, even during animation.

**Helmet variants.** Straight hair becomes a bob, waves become two buns, curls stay short, and braids and ponytails become one bun. The hair and glass follow the same head bone. The test checks for at least 3 mm of clearance and no swinging hair on all 18 suited models.

**The monument guest is a generated resident.** Wernher von Braun uses the same `Person` generator as the other men, with a `GUEST` preset rather than a separate model generator. Apply shared male improvements to him too. Preserve his distinct jaw and nose, combed hair, dark buttoned suit, tie and badge. Check him separately alongside an ordinary male resident after each change. His special role stays the same: he belongs to the monument, not the crew, and needs no space suit.

**Facial geometry.** The cheeks blend into the eye sockets and taper towards the chin. Women have a softer jaw, men a broader one, and the monument guest keeps his stronger jaw. Both lips follow the face surface and the resident’s own smile or smirk. The crease between them is modelled even on the simpler crowd meshes. The mouth moves with the head; it does not speak yet.

**Side profile.** The generator shapes the mesh, not the skeleton. In `SHAPES`, `bow`, `chest_out` and `seat_out` are offsets in metres. Clothes and suits follow the body, hair hangs more loosely, and the backpack and control panel move as rigid pieces. Winter coats keep their original shape.

**Blinking.** The generator writes eye position, size, lid height, skin colour, iris colour and gaze to `world/residents/eyes.gd`. `blink.gd` attaches two thin shells to the head. Within 25 m, `blink.gdshader` draws the irises, pupils, highlights and eyelids per pixel so even the simpler crowd models have round, sharp eyes. Beyond that distance the original vertex colours take over. Portraits use the detailed eyes with blinking disabled. Both eyes close together in 75 ms, stay shut for 45 ms and reopen in 130 ms. The next blink follows after 2 to 5.5 seconds. All 55 residents blink, including the monument guest. The generator takes their names from the full list of models, with one fit per person across all outfits, even when rebuilding a single model.

##### Character review — second pass

**Review priorities.** The following observations and requested changes supersede the first-pass shape and length rules where they differ. Lin’s approved layered style now applies to all matching outfits. The fox wardrobe and hair changes are ready for review.

| Observation | Requested result | Implementation |
|---|---|---|
| **Straight hair, starting with Lin.** The original eight separate locks looked like ropes. The smooth replacement kept the desired outline but looked like a fin in motion. | Keep the expanding, tapering silhouette, fringe and front side locks. Make individual locks visible without separating them into tubes. | **Implemented (H1):** shallow grooves, uneven tips and highlights break up the smooth surface. Waves, curls, braids and ponytails are unchanged. |
| **Fox hair length.** Fox hairstyles were shortened to avoid the tail. | Use the same full lengths as ordinary residents with the corresponding styles, including the revised straight style. Minor hair and tail overlap is acceptable. | **Implemented:** the fox-only shortening offsets are removed, without changing the helmet rule. |
| **Fox leg warmers.** The visible cuffs should come up to the knees and look fluffier. | Knee-high cuffs with 1.5 times the current fur length in both seasons. Preserve visible boots and the ankle taper. | **Implemented for foxes only:** a turned-up cuff with 112.5 mm peak pile instead of 75 mm. The inner edge and ankle remain shorter for clearance. |

**Approved straight hair (H1).** The `waist` style uses nine overlapping locks on one continuous mesh. The full-length version follows seven hair bones, widens to mid-thigh (about 390 mm above the soles) and tapers to its longest lock at mid-calf (about 177 mm). Mina’s shorter cut uses the same pattern on four bones. The fringe, front locks and helmet bob are unchanged.

**Rollout and verification.** After approval on Lin, the style was applied to all 19 matching outfits across nine characters: Lin, Priya, Elsa, Judy, Anouk, Freya, Shiori, Kaede and Mina. Regenerating Lin reproduced the approved model byte for byte. All 19 models retained their 13 animation clips. The hair bone chains and mesh positions were checked, and all six targeted Godot regression tests passed.

**Deferred: independent strand animation.** The layered shape and shading addressed the fin-like appearance without separate motion for each lock. Keep the shared spring chain unless further playtesting shows a need for independent movement.

**Braided hair rollout.** The tapered weave is the default for all 20 braided outfits across Ada, Tess, Vera, Noor, Greta, Carmen, Sakura, Hana and Saki. The width reduction relative to the thick braid increases from about 15% at the nape to 35% near the tie. Front locks, hair chains and helmet buns are unchanged. Regenerating Ada matched the approved preview byte for byte.

**Ponytail bulge in motion (fixed).** The ponytail looked correct at rest, but a flat depth cutoff pinned part of its inner curve to the head. As the hair swung during walking and running, those vertices stayed behind and stretched the mesh. `weigh_ponytail` now uses distance from the scalp surface to blend from the head to the hair bones over a 20 mm transition. Both sides of the ponytail below the nape follow the same moving chain. The front locks keep their temple attachment.

**Rollout and verification.** Only skinning data changed across 17 outfits for Olga, Lena, Lotte, Aoi, Hina and Koharu. Resting geometry, skeletons and animation clips were unchanged. In sampled frames of Aoi’s walk and run with Godot’s hair springs enabled, the maximum stretch of mesh edges in the affected area fell from 32.9% to 1.5% while walking and from 92.6% to 2.4% while running. `test_ponytail_weights` checks all six characters for stray non-hair weights below the nape. It passed alongside `test_long_hair` and `test_figures` (624 checks in total).

**How to check a change.** Reproduce the issue in the relevant parade or in play. Compare the same pose and camera angle before and after, then watch the character walk and turn. Check other outfits that share the style, including helmets, winter collars, hats, ears and tails where applicable. Keep the helmet clearance rule above. Review one change at a time.

**Additional hairstyles (H2–H9).** Add variants, not replacements. Compare each new style on one existing resident in the parade before deciding where to use it. Preview entries are not new residents, volunteers or village selections.

| Stage | Style | First design |
|---|---|---|
| H2 | Twin ponytails | Preview on Olga: the high pair starts above the ears and ends just below the knees. The low pair starts near the nape and reaches just above the shoes when standing. Each tail fans out and moves independently behind its shoulder. |
| H3 | Twin rear braids | Preview on Ada: two independently swinging braids start behind the ears and taper to mid-calf. Each uses 70% of the single braid’s weave width, with its own tie and tuft. The original braid and helmet bun are unchanged. |
| H4 | Twin front braids | Ada has waist-length (14 crossings) and ankle-length (23 crossings) previews. Both replace the long front locks. The shoulder weave follows the head and chest; the ends swing independently. The long pair curves over the skirt and ends just above the shoes. |
| H5 | Loose hair over both shoulders | Straight and wavy previews on Lin. Aim for roughly 60% behind and 20% over each shoulder. Both front locks taper to mid-calf, matching the layered back when standing. The three sections move independently, with less swing in front. |
| H6 | Side braid | Four parade previews on Ada: left and right, each in upper-thigh and ankle lengths. A single tapered braid gathers at the nape, with a short loose lock opposite. The long cut adds two lower joints and sweeps forward during a run to clear the shoes. |
| H7 | Side-swept loose hair | Four parade previews on Lin: straight and wavy, each over the left or right shoulder. A side part leads into one broad, layered front section with a narrower fall down the back. Both taper to mid-calf and move independently. The shoulder section curves inward to clear the passing forearm. The original style and helmet bob are unchanged. |
| H8 | Half-up, half-down | Lin has three parade previews: straight with a blue tie, and waves with a blue ribbon in two lengths. The original ponytails end near the waist. The longer ponytail matches the loose layer at mid-calf. Each layer swings independently; the longer upper chain has extra damping and lifts clear of the ground when looking up. Keep the helmet bob. |
| H9 | Twin buns with loose hair | Two parade previews on Lin: straight or wavy hair to mid-calf. Small coiled buns with blue bands follow the head, while the loose back swings on its own chain. Short locks frame the face. Keep the helmet bob. |

Redistribute the hair volume rather than doubling it. Give separate hanging sections independent movement; keep front sections close to the chest. Review front, side and back at rest and during walking, running, looking up, waving and falling. Before wider use, check winter hats and collars, fox ears and tails, and compact helmet substitutions. Minor hair–tail overlap is acceptable.

##### Spectators

![Watching a launch](docs/images/spectators.jpg)

Implemented in `world/residents/crowd.gd` (what all people on the ground do), `spectators.gd` (the launch site), `villagers.gd` (the villages), `spectator.gd` (one person) and `tumble.gd` (being blown away; the player uses it too).

| When | What they do |
|---|---|
| The pad is empty | Stroll around, stop, look up, wave to the player |
| A rocket stands there | Go to their places: groups in an arc in front of it, 35 to 58 m away. They look at it, and talk a little |
| Somebody gets in | Wave and cheer |
| Launch, or a landing nearby | Cheer, wave, look up |
| Wind below 17 m/s | Lean against it, are pushed back |
| More wind, or an explosion | Fly, bounce and roll as one stiff body, waving arms and legs; lie there; get up with a black face; cheer again |

- The wind is that of section 6.19, but people feel 1.9 times as much of it, and never fly faster than 17 m/s. Otherwise either nothing happens or they fly out of sight.
- They live in the coordinates of the launch site, with their own small physics. So nothing goes wrong when the ground moves away below a flying rocket.
- Measured: 0.12 ms per picture for all scripts of the crowd, and still 60 pictures per second during a launch.
- **Hidden for now:** the monument, described below, appears only when `shows_monument` of `world/first_flight.tscn` is on. It is part of the story that is still to come; the missions decide when. While it is hidden, nothing stands in the way and no one avoids the place.
- **The monument** (`world/monument`): a stylised Saturn V, carved in stone, 11.7 m high, on a rectangular base with its name and years. It stands on carved smoke, so that nobody takes it for a rocket. Made by `tools/monument/make_monument.py` from smooth shapes, like the people; solid, and safe from craters.
- **Wernher von Braun** is one of the residents (`Spectators.GUEST`), in a dark suit with a badge, and in his thirties like everybody else. His name appears for whoever stands in front of him. Once the monument is there, he walks around it. He bears his real name, is no part of any crew, and is blown away like all others. **Decided against:** a uniform, the V2, and an alarm lever with a march; the first two are no matter for jokes, and the music would need licences.
- **Talk (implemented).** On foot, aim the camera at someone within 5 m and press **T** or **Pad Y**. The hint follows the binding in Settings and can appear alongside **F** to switch astronauts. Check the view from the camera and the player for obstacles. Base residents, villagers and crew standing away from base can answer. They stop, turn and wave, using the existing phrases and balloon duration (normally 4 seconds). Another press replaces the line and refreshes the time; it does not restart the wave. This bypasses the spontaneous greeting cooldown and speech probability, but respects the speech balloon setting. They resume their activity afterwards. A blast interrupts the reply; tumbling or recovering residents cannot answer.
- **Words above their heads** (`Phrases`, `balloons.gd`). Whoever begins to wave or to cheer rolls the dice once and says a line that fits the moment: `speech_chance_player` (1) for a wave at the player,
  `speech_chance_rocket` (0.1) for a wave or a cheer for a rocket. Whoever stands near the player greets him, also while a rocket is on the pad. Every line comes once before one comes back. Everybody can have a resource of his own; for now all share one.
  Each message has its full `balloon_seconds` (4), and only then the next one. A balloon finds its place once and keeps it: when the others moved into a place that had become free, one balloon seemed to run through many messages.
  If there is no room, it does not appear. *To be found by playing:* how often.
- **The view from the crowd** (`world/launch_camera.gd`): a launch begins behind their backs, 64 m from the pad, beside the tower and with the sun in the back. It stands still, shakes with thrust and distance, and hands over to the rocket 3 s after the lift-off (`LASTS`).
- They are not saved. A loaded game has new places for everybody.

**Planned: famous names among the residents.** First names only, without any hint in the look, and only for residents: no astronauts or volunteers, so that nobody makes jokes about real
people with crashes and radiation. Nobody who is still alive.

| Name | A line that needs the name |
|---|---|
| Prescott | A bald, clean-shaven resident: "Fly safe!" |
| Murphy (Edward A. Murphy Jr.) | "Anything that can go wrong will go wrong." |
| Albert (Einstein) | "I took a fast rocket. Now my twin is older than me." |
| Marie (Curie) | "One Nobel Prize is nice. Two are nicer." |
| Henri (Poincaré) | "Two bodies: easy. Three bodies: chaos." |
| David (Hilbert) | "I have 23 problems, but landing isn't one." |
| Bruno (Christoffel) | "Space is curved. I have the symbols to prove it." |
| Isaac (Newton) | "Every action has a reaction. So stand back!" |
| Johannes (Kepler) | "Circles are overrated." |
| Galileo | "And yet it moves." |
| Konstantin (Tsiolkovsky) | "To carry more fuel, you need more fuel." |
| Walter (Hohmann) | "The slow way is the cheap way." |
| Emmy (Noether) | "Something is always conserved. Not your fuel." |
| Hypatia | "I drew these curves long before you flew them." |
| Caroline (Herschel) | "I collect comets." |
| Katherine (Johnson) | "I checked the computer. It was right this time." |
| Vera (Rubin) | "Most of the universe is missing. Have you looked behind the hangar?" |
| Henrietta (Leavitt), Lise (Meitner) | To be written |

**Still missing:** voices, moving eyes to look at things, talking and expressions (joy, fear), hands that hold things, and clothes that do not touch the legs when walking.

**Why they are good for the game**

- The player is one of them and can design himself or herself.
- Crew members have a profession, a name and a face; that makes bringing them home matter.
- They watch launches, cheer, and are blown away.
- They give the *hints* of section 9.6: the professor who saw strange lights over the southern crater.

The generator is `tools/residents/generate_residents.py`; it makes the models and the eyelid fits. The faces for the panel come from `tools/residents/make_faces.gd`. A new person is one line in its list.

### 6.12 Controls

**Actions are named after what they do**, never after a key: `throttle_up`, `stage`, `jump`, `rotate_part`. A part never asks for a key.

Each situation has its own set of controls, so the same key can do different things:

| Set | Examples |
|---|---|
| Always | Menu, map, screenshot, quick save, time warp |
| On foot | Walk, jump, jetpack, use, enter |
| Flight | Pitch, yaw, roll, throttle, stage, stabilisation, action groups |
| Space walk | Move in all directions, turn, stop beside target |
| Hangar | Place, rotate, copy, symmetry, undo |
| Map | Select, add manoeuvre, focus |

- **Navigation, on foot and in flight:** H selects or clears the centre of the home base. K opens Destinations (section 6.10).
- **Every action can be reassigned** for keyboard, mouse, gamepad and joystick, with two entries each. The menu shows conflicts within a set, and offers presets and "reset".
- Axes have dead zone, curve and inversion.
- Holding or switching can be chosen, for example for sprinting.
- Hints in the game always show the key that is really assigned.
- Player, autopilot and stabilisation all write into the same small command (turn, throttle, move, stage). So an autopilot needs no special access, and multiplayer stays possible.
- Key presses are collected between physics ticks, so a short press is never lost.

### 6.13 Menus and settings

```
Main menu
├─ Continue               newest save
├─ New game               game mode, difficulty, name
├─ Load game              picture, date, place, time played
├─ Settings
│  ├─ Controls            section 6.12
│  ├─ Graphics            quality presets, resolution, window mode, frame limit,
│  │                      view distance, shadows, sky, clouds and terrain quality
│  ├─ Sound               master, music, engines, effects, interface; mute in background
│  ├─ Game                assistance, autosave, units, language
│  └─ Accessibility       text size, colours, camera shake, hold or switch
├─ Encyclopaedia          the old in-game wiki
├─ Credits                also needed for the licences of models and sounds
└─ Quit

Pause menu
├─ Resume · Quick save · Save · Load
├─ Back to launch / back to hangar
├─ Settings
└─ Main menu
```

- Settings are stored in `user://settings.cfg`, apart from save games, and take effect at once. A changed resolution returns by itself after 15 seconds unless confirmed.
- Save games: manual, quick and automatic, for example before launch and before landing.
- The whole interface works with mouse, keyboard and gamepad, and uses one theme.
- All texts go through Godot's translation system from the first day.
- Music starts quiet; testers found it too loud.

![Menus](docs/images/menus.jpg)

**As built** (`game/menu`, `game/ignition.tscn`):

- The main menu is a state of the game scene, not a scene of its own: behind it stands the real launch pad early in the morning, so a new game begins without loading. `world/first_flight.tscn` alone skips the menu.
- Settings: controls with two keys for each action, conflicts in red, reset; five volumes; three quality levels, or sharpness, edges, shadows, clouds, landscape and plants one by one; a separate cloud shadow switch; full screen, frame limit; guide, automatic saving, mouse, size of all texts, camera shake, hold or switch for running.
- `Graphics` and `Sound` are autoloads that turn settings into a picture and into volumes. Every sound names one of four buses: music, engines, effects, interface.
- The full-screen switch uses the resolution of the desktop; *sharpness* replaces a list of resolutions, so the 15-second question is not needed.
- Two quiet pieces of music, one for the main menu and one for space, are generated by `tools/music.py`.

*Missing:* encyclopaedia, game modes and difficulty, other languages, colours for colour-blind players, gamepad in the hangar and on the map, curves for the axes of a gamepad, hints with the drawn buttons of a gamepad.

**Loading picture and icon.** Godot shows `splash.png` while it loads: a launch from the game with a warning label on it. It fills screens of every shape; the label is far enough from the edges.
In exported games it stays for a while longer (`boot_splash/minimum_display_time.template`), about 3 s altogether. The icon is the sign from that label: a yellow rocket in a black triangle, with a yellow rim for dark backgrounds, and thicker in small sizes.
The words of the label are part of the picture: with other languages, it needs one for each.

**Texts.** `README.md` only says what the game is, with a film (`docs/images/ignition.gif`, recorded by `tools/film`). `docs/playing.md` is the manual, `docs/building.md` is for those who compile it. The README does not describe the residents, since they may change.

### 6.14 Prepared for technology and economy

Neither is built at first, but **six decisions now make them easy to add later**:

| Prepared now | Why |
|---|---|
| Each part, mission, planet and technology has a **permanent text name** (`tank_2m_3m`) that never changes | Saves, prices and technologies refer to it |
| `PartDef` has the fields *price*, *required technology* and *tags* | Data can be filled in later |
| The hangar always asks **`Progress.can_use(part)`** and **`Progress.can_pay(vessel)`** | In the sandbox both answer "yes". Later only this answer changes, not the interface |
| The game reports **events**: reached space, orbit, landing on a certain body and terrain, docking, sample taken, vessel lost, vessel recovered | Goals, technology, income, tutorial and achievements all listen to the same events |
| Money, science and materials are **resources in an account** with a list of bookings | Any number of currencies, and the player sees where they came from |
| Each system has **its own section in the save game**, with version number | Old saves can be loaded after an update |

Game modes are sets of rules: *Sandbox* (everything free), *Discovery* (technology), *Career* (technology and economy).

### 6.15 Saving

- Text format with a version number, under `user://`.
- Vessels store part list, connections, fuel and one state in one frame. No node paths.
- Planets store only changed cells (section 6.8).
- Vessel designs use the same format, so a rocket can be shared as one file.

**As built:** a save game is a JSON file with a small picture beside it, and says title, place and time played for the list. There are named ones, one quick one, and three automatic ones of which the oldest is overwritten: before a launch, after a landing, every few minutes, and when the player leaves. Saving takes about 20 ms. It is refused only while a rocket slides over the ground, and after a crash. A rocket that has just left the pad is saved as flying, so it does not hang in the air after loading.

### 6.16 One world, many missions

**Decided: one world and one clock.** Whatever the player leaves, goes on without him: ships, crews, people on foot, old stages.

![Mission control](docs/images/missions.jpg)

| What | Fate |
|---|---|
| In an orbit | Stays for years |
| Path into the air | Slowed down by the air; old stages burn up above about the heat of a return from orbit, or hit the ground |
| Comes down slower than 11 m/s | Stays there |
| Around the Sun | Stays; removed only if it leaves the system for good, and never with a crew |
| More than 100 old stages | The oldest ones disappear |

- **The player leads an agency** and can take over anybody: six residents, then recruits. Every rocket gets its own crew. Whoever is left on foot far from home waits there.
- **The clock** also runs in the hangar and on foot, and can be hurried there. It never jumps: *Wait for morning* lets the night pass quickly. It slows down and asks 60 s before a crew without autopilot comes down or misses a planned burn: *go there*, or *let it happen*.
- **The autopilot goes on alone**: with AP on, a crew does everything that it would do under the eyes of the player: climbs, burns, lands on the Moon. With AP off, a burn is missed.
- **Leaving** is possible at any moment: whoever lands the booster of a reusable rocket has to leave the upper stage while it climbs. With AP off, a ship carries on as it was left (`Pilot.carry_on`): thrust, ATT and AIM stay, stages are not dropped. Before, it silently lost its engines, and so leaving had to be forbidden in many situations.
- **The question** *go there, or let it happen* comes only when it matters. A ship that climbs under thrust is not asked about. Thin air is no danger: the fleet flies through the next pass with a copy (`Fleet._look_through_air`), and warns when three laps are left, or when the lowest point is below 70 % of the air.
- **To the base** instead of the hangar: on foot at its door, as somebody who can fly. The key `\` goes through all ships with a crew. **Undoing** is something else: *Back to before the launch* restores the whole world of that moment.
- A crash destroys the ship; its crew comes home. *(Assumption, for fun; a stricter mode can follow.)*

**As built.** `Fleet` knows all vessels and looks ahead for the crews; `Agency` knows the people; each `Vessel` moves itself. Without the player there is no Godot physics: `IgnVessel.drift()` takes long exact steps through space, short ones through air, and `settle()` puts it down on the ground, upright or on its side. A pilot stays on board as a copy with the same guide, and flies in steps as long as the situation allows (`Pilot.fly_alone`).

| Measured | |
|---|---|
| 100 old stages in orbit | 146 pictures per second in the hangar, at 1,000 times faster time |
| Loading them | 0.4 s, because vessels with the same shape share their wind table |
| Heron by itself from Earth orbit to a landing on the Moon | lands upright |

### 6.17 Assembly in orbit

**Decided: stations and large ships are there for interplanetary missions with a crew.** The ship is put together in a low orbit from several launches. At the other planet the heavy part stays in orbit, and only a small lander goes down. The way back works the same way.

A rough calculation for Mars and back (one stage per burn, 15 % dry mass, 46 days each way) shows that our small planets do not enforce this by themselves:

| Crew quarters | Landing the whole ship | Lander of 1.5 t, the rest stays in orbit |
|---:|---:|---:|
| 6 t | 79 t on the pad | 58 t |
| 3 t | 46 t | 37 t |
| none | 12 t | 16 t |

So the game gives two reasons, both agreed:

1. **Long flights need crew quarters**, because of the radiation. A capsule is enough for the Moon.
2. **An efficient engine that only works well in space**, too weak to land or to take off.

What it needs:

- **Cold gas thrusters**: small parts for any place on the hull, with their own gas. They push sideways as well as turn; the core finds out which of them to use for a wanted push and turn. Without them, vessels only turn, with nozzles, fins and reaction wheels.
- **Docking ports that carry thrust.** What is docked is one rigid body (section 6.3), so nothing wobbles.
- **Undocking gives two complete ships**, each with its name, fuel, stages, controls and crew.
- **Fuel transfer** between docked parts.
- **Target and closest approach** on the map. **With AP on, the autopilot does the whole rendezvous and the docking**, as it does landings, also without the player. By hand it stays possible.
- **Payloads in the hangar:** a ship is designed as a whole, cut at its docking ports, and each section goes onto a launcher.
- **Parts:** docking port, thrusters with a gas tank, crew quarters, capsule for three, space engine, lander cabin.

**As built: thrusters, docking, meeting.**

![Docking](docs/images/docking.jpg)

| Piece | How it works |
|---|---|
| Cold gas (`JetModule`, `GasModule`, `Vessel::choose_jets`) | Every nozzle can only push, between zero and full. The core looks for the openings that come closest to the wanted push and turn. The reaction wheels hold the attitude against small errors, so little gas is wasted. All blocks share all gas |
| Ports (`PortModule`, `Docking`) | From 1.3 m on, magnets pull both ports together and turn them front on front. Below 10 cm and 5° both vessels become one |
| One vessel, several ships (`Vessel::join`, `control`, `undock`) | Each ship keeps its axes, stages and engines inside the joined vessel; only the steered one is awake. Changing the seat turns the axes, undocking wakes the other one. Momentum and spin are kept, and an undocked ship is exactly what it was before (tested) |
| The way there (`plan_meeting`) | Two burns, found among some ten thousand paths, also with several revolutions in between. Waiting is weighed against fuel. On the way, `correct_meeting` repairs the path |
| The last kilometres (`Meeting`) | Around the other ship if necessary, to a point 12 m before its port, then slowly in |
| From the ground | The guide waits until the pad lies in the plane of the target, and launches into it |

Tested without pictures: from the launch pad into the port of a ship in orbit, and the same while the player is in the hangar. The ready-made *Swift* has everything that is needed.

*Limits:* all thruster blocks of a joined vessel work together, also those of the ships that sleep.

**As built: fuel, ports everywhere, payloads, the Moon.**

![To the Moon with a lander](docs/images/apollo.jpg)

| Piece | How it works |
|---|---|
| Fuel (`Vessel::tanks`, `pump`, `TankPanel`) | What lies between two ports shares its fuel. From one such group to another it is pumped, 40 kg/s |
| Ports | On top, below, and at the side (`side_port`). In the hangar two ports fit in any direction |
| Payloads (`VesselDesign.as_payload`, `get_ships`) | A whole ship hangs on the mouse by its free port. Every docked ship has a list of stages of its own. A port without a seat behind it is part of the same ship |
| Crew | Only the player comes along by himself. Everybody else is placed in the hangar, or goes from ship to ship |
| *Wren*, 1.5 t | Lander for two: 1,070 m/s; down, up and to the ship take about 830 |
| *Albatross*, 22 t | Three seats, four boosters, 3,700 m/s with *Wren* on its nose |
| The mission (`FlightGuide.next_step`) | Orbit, Moon, one goes over into the lander, away from the ship with cold gas, down, walk; up into the plane of the ship, dock, everybody over, leave the lander, home |

Tested without pictures, from the hangar to the parachutes: about 40 hours of game time, five minutes in the game with fast time. Of 9.6 t of fuel 1.4 t are left when the lander is back. The direct flight with *Heron* is cheaper, as the table above says; the big ship is worth it when it has something heavy to carry that need not land.

*Limits:* the lander sits on the nose from the start, upside down, and pushes the ship from above; there is no turning around under way as with Apollo. It is left behind in its orbit. Ships that are docked to the side pull the engines out of balance; the nozzles only correct a little. The guide sends down only the first lander that it finds, and only once per flight.

**As built: beds and the engine for space.**

![Stork](docs/images/stork.jpg)

The way to Mars and back, calculated from the orbits: 46 days there, 81 days of waiting until Earth is in the right place, 46 days back, **172 days in all**. From a low orbit it takes about 600 m/s to leave, 360 to stay at Mars and 360 to leave again.

| Piece | Numbers | Why |
|---|---|---|
| Crew quarters | 2.5 t, 3 places | Heavy enough that nobody wants to land them |
| Osprey engine | 20 kN, exhaust 7,000 m/s in space, 0.9 t | A ship of 10 t gets 0.2 g: enough in an orbit, far too weak on the ground. In the air of Earth it has a tenth of its thrust |
| *Stork* | 31 t on the pad, 10 t in orbit, 2,700 m/s | Goes to Mars and back, with a lander at one of its ports |

**The rule: radiation** (`Agency`). It replaces an earlier one, by which everybody without a bed wanted to go home after ten days. Every astronaut has a dose of his own, from 0 to the limit:

\[ \text{dose per day} = \frac{\text{place} \times \text{walls}}{20\ \text{days}} \]

| Place | Factor |
|---|---|
| Earth, and up to one radius of Earth above it (200 km) | 0: air and magnetic field |
| Between the planets | 1 |
| Near another body | The part of the sky that its ground does not hide: 0.5 on the Moon |
| In the air of Mars | The same, times 0.6: 0.3 on the ground |

- **Walls:** 0.05 in crew quarters, 1 in a capsule, a lander or a suit. It depends only on where somebody sits.
- **What it means:** the Moon and back 8 %, Mars in a capsule more than twice the limit, Mars and back in crew quarters at most 43 %. On foot or in a lander, somebody can stay on Mars for 67 days.
- **Before the flight** the hangar and the planner show the dose of everybody where he sits. The guide says a word about it and flies: it helps with burns and directions, and does not look after people.
- **On the way** a bar below each face; the clock slows down at 75 % and at 95 %.
- **At the limit** (`_bring_home`) only this person is at home at once, hurt, glowing blue and ticking (`residents/glow.gd`), and skips one flight. The others fly on, and the player continues as one of them. A ship without anybody flies on too, and another crew can take it over.
- **At home** the dose goes back to 0. In space nobody recovers.
- Glow and ticks exist only at the base: on a long flight they would be a nuisance. The crowd keeps three metres away.

![Too much radiation](docs/images/radiation.jpg)

**This is a game.** Really, such a flight raises the risk of cancer and kills nobody at once, walls help little against cosmic rays, and Cherenkov light needs something like water. *Later:* storms on the Sun, with a warning some hours before; belts of radiation around Earth; a dose for a whole life, as a part of the story.

*Assumptions, to be judged by playing:* twenty days, the 5 % behind the walls, three places, and the numbers of the engine.

Order: thrusters and docking over Earth, fuel transfer, the Moon as a dress rehearsal, crew quarters and the engine for space, the planner, and Mars: all done.

---

### 6.18 To another planet

![To Mars](docs/images/mars.jpg)

**The current planner.** A chart shows what a flight costs for every day of departure and every duration (Lambert's problem, about ten thousand flights in a tenth of a second). It takes the real plane of the ship's orbit into account: a wrong plane can cost more than the flight itself. Beside the chart, planets and ship move through the chosen flight, seen from above.

![The planner](docs/images/planner.jpg)

| Piece | How it works |
|---|---|
| In the hangar | The same planner for the rocket on the desk (`TransferPanel.open_for`), with its speed and its people. The date goes along (`Vessel.wish`) |
| Date selection (`MissionRoutes`) | **N** and **Plan next manoeuvre** find the nearest feasible departure. **Mission planner** compares that with earliest arrival, shortest transit, lowest Δv, Balanced and a custom date. The previous `best_transfer` score is the Balanced option for a planetary departure. |
| Leaving (`plan_transfer`) | Checked on acceptance in orbit and recalculated a day before departure, or immediately for nearby windows. Several pushes at the place of the orbit from which the last one points the right way. First roughly, until the path comes close to the planet (Newton's method for three numbers), then exactly, with the pull of all bodies and the real length of the burns |
| On the way | The map compares coasting with following the plan. The guide reviews the predicted encounter and only proposes corrections that improve it beyond the estimated control precision. A new solar intercept uses the vessel’s actual position and velocity. |
| Arrival | Braked by the engine into an orbit 12 km above the air. At Earth, the capsule goes straight into the air |
| Robin | Lander for Mars: 2,300 m/s. Down takes about 700, up and to the ship 1,100. Drops its launcher before it docks; its tanks are filled from the big ship before it lands, if that one keeps 700 m/s for the way home |
| Foil tank | As much fuel as the short wide tank with a third of the weight, for bigger ships |

Earlier reference flight, from two launches to the parachutes: 250 days, *Robin* returns with about 500 m/s and *Stork* with 800.

**Faults found on the way**, all with tests now:

- The orbit calculation could jump when a path aimed almost exactly at the centre of a planet from far away. It now searches inside an interval that always contains the solution.
- The magnets of the docking ports shook a long, thin ship up until it whirled around, above all with fast time. They took the inertia for pitching also for rolling.
- The collision shape of the side port stood upright and kept other ships 0.2 m away.
- The launch pad was only invisible, not gone, when a game was loaded on another planet.

*Limits:* only between planets of the same star, and from an orbit; launching directly into the plane of a transfer is not planned yet. Braking in the air of Mars is not used. Planning takes about a second, during which the picture stands still. The engines of landers push against the air of Mars without a parachute.

---

**Pushes and the clock.** A weak engine leaves in several pushes, each at the lowest point of the orbit. After every push the orbit is a little
longer or shorter than planned, and some hours later that is half a revolution. So the rest is planned anew after each push, and moved back to the
lowest point. Before that, 20 of 50 departures from random places of the orbit failed; since then none of 40. If a ship still does not get away, the
guide notices it and plans once more.

#### One person, one ship

**Decided:** the player is always one person, and steers the ship in which this person sits. Nothing else has to be chosen: getting into the lander is the
same as steering it. The panel (`vessels/ship_panel.gd`) shows ships, faces and empty seats; a click makes the player that person, or lets him walk over.
The autopilot follows the same rule: when it goes down with the lander, the player goes along.

**Places** (`Vessel.get_places`, `move_to`). Seats and beds are the same: a part has places, and may have thick walls. The ship can be steered from each of them.

| Where | How |
|---|---|
| Hangar, *People* | Six who can fly; whoever has a place, is hurt or away is replaced by a volunteer. Faces are dragged to places beside the rocket. They belong to one launch, never to the file of a rocket |
| In flight | A click on **+** moves the player, a dragged face somebody else |
| At the base | **[** and **]**, a click on a face, or **F** in front of somebody |
| Keys in flight | Only people on board. Other crews: mission control |

**Crew portraits.** `Figure.get_face` loads each portrait on first use and keeps a reference for the session. Removing a card from *People* after a drop must not release the texture before the hangar draws the occupied seat. This previously left a white square in place of Nina’s face.

**Regression coverage.** `test_crew_portraits_survive_card_removal` checks that every astronaut and volunteer retains the same portrait after the card is freed. `test_volunteer_seat_portrait` drops Nina into a Sparrow capsule and a Peregrine cockpit. It checks seat assignment and texture lifetime even headlessly; with a display it also checks the rendered portrait for the white-square regression.

**When a ship comes apart** (`_divide_people`), everybody stays in his half. A half with places is a ship with engines, stages and a number of its own; the player
goes along with his (`_go_along`), and the autopilot stays with the other one. Nobody is asked or moved: it may be on purpose, for a space
station, or a pilot who lands the lower stage. The list of stages shows the faces of those who would go, and a small key beside the stage that comes next. *Later:* an autopilot that brings a stage back to the base.

![Places, bars, somebody else, and two halves](docs/images/people.jpg)

**The clock without autopilot (current behaviour).** It slows down once for a planned burn. Missing the burn can clear the plan and end active guidance. MP2 and MP4 below will keep the destination and offer recovery instead.

**Docking ports.** Both can be chosen, by key, in the panel, or in the picture. Without a choice, the best pair is used: the port of the target that looks
this way, and the own nose. With one, only this pair has magnets. For a port at the side it is not enough to point the nose somewhere; the attitude
control can point any axis of the ship (`Controls::pointer`).

#### The end of a mission

| How | What happens |
|---|---|
| Landed on Earth, on ground or water | *Finish the mission*: ship and people go home, with a short report. The player stands at the base |
| Left behind on Earth | Mission control brings them home |
| Stuck on another planet | Another ship has to come |
| Too much radiation | Only this person comes home, hurt and glowing, and skips one flight. The ship goes on (section 6.17) |
| Crash, anywhere | The crew of this ship comes home **hurt** and skips `Agency.SKIPS` flights (1). A flight counts when something has lifted off after the accident and a mission has ended since, well or badly |

Everything is free as long as there is no economy (section 9.6). The report is the place where rewards will appear.

#### Flight and mission planning — implementation plan (F1–F6, MP1–MP8)

**F1–F6 and MP1–MP8 implemented.** A player can plan, fly and recover an interplanetary journey without ever enabling autopilot. The reference body answers *what am I orbiting?* The destination answers *where do I want to go?* A burn is just one step towards getting there.

**Starting point (tested).** In one outbound Stork–Robin flight, the guide still targeted Mars when the reference changed to the Sun, but the map hid the planet button and offered *Home*. The flight waited 62.8 days and travelled for 49.4 days. Three substantial departure burns were followed by corrections of about 0.50 and 0.17 m/s. The first correction was scheduled only 90 s after the reference changed. These are observations, not required burn counts or timings.

##### What each control promises

| Control | Decision |
|---|---|
| **N** or **Plan next manoeuvre** | The same command. Use the **nearest feasible opportunity**, not the cheapest or the earliest arrival. Respect an explicitly accepted plan first. Plan only: do not ignite engines, start time warp or change ATT, AIM or AP. |
| **M → Mission planner** | Compare alternatives, preview the route and explicitly accept one. Looking at a different date, moving map focus or closing the planner must not change the live plan. |
| **G** | Execute the accepted plan. If none exists, use the same nearest-opportunity rule as N. Keep the existing manual override. |

**Nearest means earliest departure.** Search forward from the earliest time the ship can prepare and execute the manoeuvre. Check the actual orbit, thrust, duration of any split burns, available Δv, arrival or capture requirements and the mission reserve. Choose the first feasible departure window and refine its earliest usable time. For the same departure, prefer the lower total Δv. Do not wait for a later fuel saving. If no option fits, explain the limiting constraint and offer the planner. If the vessel is already on course, report the encounter rather than inventing a burn.

**Acceptance check for N and the button.** Give both the same starting state and three departures: the first cannot leave enough for capture, the second is feasible, the third cheaper. Both must select the second, even if the third arrives sooner. Explicitly accept the third and verify that both honour it after launch and reload. Miss that date: explain why the plan is stale and offer a replacement, never silently move the date. Repeated requests must not duplicate burns or discard player edits.

##### Flight experience — independent changes

- [x] **F1 — Free space camera (issue 1).** **V** cycles from the surface camera to free orbit, then to the launch crowd within 5 km of the pad or straight back to the surface camera elsewhere. In free orbit, right-drag turns around the screen axes without a pitch stop. Middle-drag shifts the ship in the frame, leaving the navball fixed. The wheel still zooms. Switching back restores the local horizon while retaining the sightline where possible. The launch handover and on-foot controls are unchanged. Tests cover a pole crossing, roll, framing, zoom, the launch crowd and a change from Earth to the Sun as reference.
- [x] **F2 — Fade distant village lights (issue 4).** Use the apparent diameter of the globe, not a fixed distance. As it shrinks from 110% to 22% of the viewport height, smoothly reduce settlement brightness to zero and the minimum half-width from 3.4 to 0.9 pixels. Local building lights and runway lamps are unchanged. Compared in Forward+ at 1280 × 720 with 60° field of view and 960 × 540 with 76°. The latter views are below.

![Earth at night, previous lights above and distance fade below](docs/images/flight_lights.jpg)

*Top: previous. Bottom: with F2. From left: 180 m above a town, 35 km, 240 km and 1,100 km. The same night side and camera settings in each pair.*

- [x] **F3 — Steady atmospheric hiss (issue 5).** The wind has its own seamless 30 s filtered noise loop at native speed. Air pressure and heating still control the smoothed level. Engine and RCS samples are unchanged. At the old 1.18 s repeat interval, normalised autocorrelation dropped from 1 to about zero. Godot checks the full loop, pressure and heating response, and fade to silence in vacuum. A listening pass over several loops remains a subjective check.
- [x] **F4 — Faster interplanetary coasts (issue 2).** **500,000×** and **1,000,000×** follow **100,000×** for orbital waits and clear coasts. Check the predicted reference change and atmospheric or ground encounter before long steps. Keep the thrust, heat, nearby moons, other crews and event limits. A burn added by guidance limits time immediately, even before the next frame starts its countdown. A stalled frame shortens the step without changing the selected speed. Ground time limits are unchanged.

**F4 checks.** The Stork–Robin round trip to Mars and back and the lunar return passed. To isolate integration cost, coasted copies of the same Sun-relative flight to the same instant before Mars entry, in 0.05 s player steps without the automatic approach slowdown. At 100,000×, 500,000× and 1,000,000× the segment took 9.9, 2.0 and 1.0 player seconds respectively. Mean core coast cost per step was about 26, 28 and 30 µs (not whole-frame or rendering time). Predicted reference entry agreed within 0.006 s and periapsis within 3 cm. These are sample results, not a guarantee for a full mission; powered flight and the automatic slowdown still take time.

- [x] **F5 — A distinct impact for the player's vessel.** When the followed vessel explodes on impact, play a 3.2 s crash with a sharp onset, a stronger midrange and a rolling low tail. Preserve stereo direction and the Effects volume, but do not let zoom turn the player's own impact into a distant puff. Other vessels and failed parts keep their distance-dependent sounds. A splash without a fireball remains a splash.
- [x] **F6 — Let the camera settle after destruction.** The instruments stop updating on destruction. Neither the flight camera nor the launch crowd should keep shaking from that last thrust, pressure or heat reading. Fade the existing movement to zero, leaving the camera controls and the view of the crater available.

**F5–F6 checks.** Reproduced with a 150 m/s impact and non-zero final thrust, air pressure and heating. In an isolated Godot mixer capture, the first 250 ms of the original explosion measured −16.2 dBFS RMS at 23 m zoom and −36.7 dBFS at 450 m. The new impact measured −10.7 dBFS at both distances. These are signal levels, not a listening test. Both cameras still shook after 5 s before the fix. Both settled within 1 s in the regression case, and switching to free orbit did not restart the shake.

##### Mission planning — priority: keep the destination through escape and recovery

- [x] **MP1 — Current and planned trajectories (issue 6).** Predict twice from the same live state: coast without further burns, and execute all remaining burns as planned, including finite burn durations. Draw the current path as a subdued line and the planned path in brighter segments. Share the common arc; distinguish the paths with a legend and compare apsides or encounters where meaningful. Only the planned path owns burn handles. **Check:** edit and remove single and multiple nodes, including escape and capture. The no-burn path must not move with the handles; with no plan show one path.
- [x] **MP2 — Persistent celestial destination (issue 7).** On a planet or moon offer **Focus**, **Set as target**, **Plan transfer** and **Clear target** as applicable. Keep the destination, ship/port target and surface waypoint independent. Persist destination and accepted itinerary across reference changes, docking, vessel switching and save/load; read older saves sensibly. Removing or missing a burn invalidates dependent steps, not the destination. Only explicit change, clearing or completion ends the journey. **Check:** Robin can target Stork for docking without cancelling Mars; focusing the Sun never retargets the flight.
- [x] **MP3 — One mission planner in hangar and map (issue 7).** Give the map a permanent **Mission planner** entry rather than a destination-specific button. Reuse the transfer chart, animated preview and solver in both places. The hangar passes accepted dates and destination to the launched vessel. Allow inspection on foot without committing to a ship. In flight show the actual reference body, destination, encounter, closest approach, capture cost and remaining Δv. Keep local circularisation and deorbit commands separate.

  | Recommendation | Optimise for |
  |---|---|
  | Earliest departure | Least wait; the default for N and its button |
  | Earliest arrival | Least total time from now, including the wait |
  | Shortest flight | Least time in transit, independent of the wait |
  | Lowest Δv | Least departure and arrival Δv combined |
  | Balanced | A stated trade-off between time and Δv; start with the existing weighted calculation, not the N default |
  | Custom | Pick a point directly on the chart |

  Show wait, flight time, arrival date, departure and capture costs, remaining reserve and crew radiation forecast for comparison. Highlight each selection on the chart. Label estimates and unaffordable routes. **Accept plan** commits; **Cancel** leaves the original intact. No weighting slider initially. **Check:** use a case where earliest departure, earliest arrival and shortest flight differ. Compare the same inputs from both entry points.

- [x] **MP4 — Plan from the actual flight phase (issue 7).** In parking orbit find the next departure; during escape check the projected encounter. Around the Sun use the ship’s current position and velocity, not a new departure from Earth. Offer a course correction, a different arrival date or a fresh intercept after a miss. At the destination offer capture, then orbit adjustment or descent. If already on course, give time to encounter and the next review. **Check:** N remains useful after a manual burn error, a missed correction and a missed encounter; it must not substitute *Home* for Mars.
- [x] **MP5 — Useful, executable corrections (issue 3).** Retain multiple periapsis pushes for low-thrust departures and recalculate the remaining pushes after each. Treat midcourse corrections separately. Reassess after escape, during coast and before arrival. Compare the predicted miss with and without a correction against the desired approach corridor and achievable burn precision. Defer or combine marginal adjustments when safe; allow preparation time and act sooner if waiting would lose the encounter. Do not impose a blanket minimum Δv. **Check:** a good escape creates no needless sequence of tiny burns; a small but consequential correction is retained. Record lead time, cost and arrival improvement for each.
- [x] **MP6 — Manoeuvre and event list (issues 3 and 7).** List actual burns with purpose, start time, duration and Δv. Distinguish estimated events and future course reviews from executable nodes. Selecting a burn centres the map on it and opens its handles, even when markers overlap or lie outside the current view. **Check:** every queued burn can be found and edited. Replanning, execution and deletion update both list and map together.
- [x] **MP7 — Warp to event (issue 2; after F4 and MP6).** Offer departure, burn start, course review, reference transition, closest approach and apsides. Slow down before the event with enough time to orient and act. Honour fleet-wide limits, allow immediate cancellation and stop if the selected event changes or disappears. **Check:** a warning on another vessel interrupts a long coast; resuming never skips the selected event or executes a burn.
- [x] **MP8 — Manual Mars acceptance flight (issues 2, 3, 6 and 7).** Run the following with **autopilot off throughout**, then repeat the existing automatic expedition as a regression check.
  1. Reach Earth orbit, select Mars and compare the nearest opportunity from N with the planner’s alternatives. Accept a route and inspect both trajectories.
  2. Warp to departure. Fly the escape sequence manually with a deliberate small error. Confirm Mars remains selected in the Sun’s frame. Save and reload there.
  3. Request a correction with N. Deliberately miss it. Use **Plan next manoeuvre** to recover without reselecting Mars. Find the replacement in the list and on the map.
  4. Execute the correction, coast at high warp, slow before the encounter and plan capture. Establish a stable Mars orbit above the atmosphere without enabling G. Record burns, fuel margin and predicted versus actual approach.

**MP8 result — passed in Godot with AP off.** The test driver used the same AIM, staging, throttle and time controls as manual flight, not an instantaneous orbit change. With Stork alone, N found a departure on day 50.70. The planner showed the same opportunity; we accepted Balanced instead (day 62.88, 49.33 days in transit). The departure budget was 2,819 m/s. Two pushes called for 348.41 and 375.55 m/s. We cut the second short by 0.74 m/s using **X** followed by **End burn** on its map row. After entering the Sun’s frame the flight was serialised to JSON and loaded again. Mars and the chosen dates survived. We skipped the first correction and used the map button to recover, then selected the replacement from the list.

| Action in that run | Time to burn when proposed | Commanded Δv | Predicted low point before → after |
|---|---:|---:|---|
| Skipped correction | 6 h | 5.960 m/s | No encounter → 39.04 km if flown |
| Replacement | 6 h | 5.994 m/s | No encounter → 40.33 km |
| Coast review | 6 h | 0.158 m/s | 136.71 → 39.63 km |
| Final approach | 28 min 49 s | 0.122 m/s | 30.92 → 39.29 km |

At Mars entry the predicted low point was 39.39 km. During the 475.29 m/s capture, the measured minimum was 39.69 km. The resulting orbit ranged from 39.86 to 52.99 km above datum with 1,781 kg of fuel and about 1,613 m/s left. These are observations from one run, not required dates, manoeuvre counts or guaranteed margins. A separate miss with an expired arrival and no Mars leg produced a fresh intercept from the current solar state. The automated flight is a test of the controls and simulation, not a human playtest.

**Regression checks.** The two-launch Stork–Robin expedition passed again, including docking, Mars landing, ascent, redocking and return to Earth under parachutes. The map tests cover both burn rows and all six individual handles, preservation of the coast prediction, expired dates, destination persistence across ship changes, on-foot inspection, event cancellation and the fleet warning limit. The native suite passed 183 tests, including an independent finite-duration intercept from solar flight.

**Search limits.** A 150 by 84 chart screens candidate dates for roughly one synodic cycle, or 80 days of departures and up to 108 days of travel from a solar orbit. The first affordable chart boundary is refined to a five-minute interval, then the finite-burn solver checks preparation, the pushes and the budget. If an edge fails, the search tries later samples. “Earliest” is the first feasible solution found in this search, not proof of a global optimum. Arrival costs and radiation forecasts are estimates. The allowance is 5% of estimated manoeuvre cost plus 700 m/s for the return when heading to Mars. A change of mass or orbit can make an estimate infeasible. If the parking manoeuvre changes the budget, an automatically found window can be recalculated. A player-accepted date instead becomes stale and must be replaced explicitly.

### 6.19 Landing by hand, and craters

![Countdown and crater](docs/images/landing.jpg)

**Rocket countdown.** `Vessel::last_burn` in the core flies the rest of the fall in advance: first without thrust, then with full thrust against
the motion, with the mass that gets smaller and the air. It searches the latest start that still stops 2 m above the ground. One answer takes about 2 ms on the Moon and 4 ms on Mars.

| Shown | Meaning |
|---|---|
| Full thrust in ... s | Orange, then red with beeps for the last seconds |
| Full thrust now | Burn at once |
| Too late | With the speed at which the ship will hit the ground |
| A warning | Not enough fuel for it, or the engine is weaker than the weight |

A test falls onto the Moon and onto Mars, burns at zero, and stops above the ground. The countdown assumes that the nose points against the flight (AIM 2).

**Aircraft ground warning.** Instead of the rocket countdown, aircraft show a silent, single-line **Ground in 4.3 s** above the speed readout. Project a straight line from the centre of mass along the current ground-relative velocity. Use the first intersection with terrain or sea level, not the direction of the nose or the altitude divided by the sink rate. This can warn of a hillside in level flight. It is a projection, not a simulation of future lift, braking or pilot inputs.

Show the cue only for contact within 15 s. It is white above 5 s, orange from 5 s down to 3 s and red below 3 s. Hide it at or below 10 m above the surface, on any wheel contact and while parked. Fixed and retractable gear follow the same rule. The separate **LOWER GEAR** warning is unchanged.

![Peregrine on approach with the silent aircraft ground warning](docs/images/aircraft_ground_warning.jpg)

**Craters.** Each one is an SDF object like those of section 6.6, in a separate list `dug`, so that it is saved apart from the planet and never
mixes with its design. Only the cubes that it touches are built again. Until the new solid ground is ready, the old one carries.

| | Volume or radius |
|---|---|
| Engine | \(V = 2.5 \cdot 10^{-4}\,\mathrm{m^3/(N\,s)} \cdot \int F\,dt\), below 15 m, and flat enough to stand in |
| Crash | \(R = 0.5\,\mathrm{m} \cdot \sqrt[3]{E / \mathrm{1\,MJ}}\) with \(E = \tfrac{1}{2} m v^2 + 4.5\,\mathrm{MJ/kg} \cdot m_\text{fuel}\) |

- Both are larger than in reality, on purpose: they shall be seen.
- A new crater within three quarters of the radius of an old one makes that one larger: the volumes add up.
- Everything around is black with soot. Loose stones are pushed away, and new ones do not grow in it.
- **They stay forever.** The pad, the road and the hall are protected; beside them a crater only gets as large as there is room.
- The finest cells of the ground are 0.5 m, so nothing smaller than about 1 m can be dug. Small crashes only leave soot.

**The wind of an engine** (`vessels/effects/blast.gd`): the exhaust spreads over the ground, and its pressure falls with the square of the distance.
One function, `get_storm`, answers for stones, spectators and the player.

## 7. Editor integration

### 7.1 Why nothing is visible today

| Cause (read) | Fix |
|---|---|
| Frames derive from `Node`, not `Node3D`, so the editor has nothing to draw or move | Visible things are `Node3D`; frames are data |
| Meshes are created at run time and added to viewports owned by the `RootScene` autoload, which does not run in the editor | A part is one normal scene that contains its mesh, collision and attachment points |
| `RefFrameRootNode` returns immediately when it runs in the editor | `SpaceView` runs in the editor too |
| Only a few scripts are `@tool` | Native classes run in the editor by default |

### 7.2 What it should look like

**1. Parts are ordinary scenes.** Opening a tank shows the tank, its collision shape, and its attachment points as gizmos. The preview needs no plugin code.

**2. Planets are edited in the normal 3D viewport. Implemented** as an editor plugin (`addons/ignition/editor/planet_editor.gd`). When a `World` (`IgnWorldView`) is selected, the toolbar offers all objects: choose one, click on the ground, drag its handle, change size and height in the inspector, undo as usual. *Go here*, *Ground*, *1 km* and *Orbit* change the place you look from. Saving the scene also saves the planet. Noise layers are edited in the inspector, with immediate effect.

**3. An "Ignition" main tab**, next to 2D / 3D / Script. It contains a `SpaceView` with:

- the frame tree on the left; selecting a frame moves the view there;
- a time slider with warp, so orbits and day/night can be checked without running the game;
- orbits drawn with handles for periapsis, apoapsis and inclination;
- switches for terrain, orbits and atmosphere;
- *Play from here*, which starts the game with a chosen vessel at the current place and time.

The tab uses the same `SpaceView` as the game. That is what guarantees that the preview matches the game.

**4. Definitions are resources** (`CelestialBodyDef`, `TerrainDef`, `AtmosphereDef`, `PartDef`, `MissionDef`), edited in the inspector. Warnings appear directly on the node, for example "moon orbit lies outside the planet's sphere of influence".

### 7.3 Creating parts

**One part is one scene.** Everything is visible in the editor, and there is no separate mesh for air, no script and no catalogue file.

```
Tank2m3m            RocketPart     name, price, technology, dry mass, strength
├─ Model            your glTF model
├─ Collision        generated
├─ AttachTop        attachment point, shown as an arrow
├─ AttachBottom
└─ TankModule       fuel type, volume (calculated from the model)
```

**What a part can do comes from modules** that are added as child nodes: `TankModule`, `EngineModule`, `CommandModule`, `ReactionWheelModule`, `DecouplerModule`, `DockingModule`, `FinModule`, `LegModule`, `SeatModule`. They can be combined freely, for example a capsule with seats, reaction wheels and a small tank. New behaviour is a new module, not a new kind of part.

**As built (M2).** Parts are scenes in `game/parts` with the script `rocket_part.gd`; the modules `TankModule`, `EngineModule`, `WheelModule`, `FinModule`, `ChuteModule` and `LampModule` are in `game/parts/modules`. A rocket is a scene too (`game/vessels/sparrow.tscn`): a part that is a child of another part is attached to it, and `stage` says when it is activated. Both can be opened, seen and changed in the editor now. The tools below are still missing.

**Attachment points (M3).** `AttachPoint` nodes show arrows in the editor. *Title, description, category, price* and *required technology* are properties of the part; the hangar asks `Progress.can_use()` before it shows one.

**New part from a model.** A command in the editor takes a glTF file and suggests the rest:

- collision shape (cylinder, box or simplified hull);
- attachment points at the upper and lower end;
- mass and volume from the model and a chosen material;
- catalogue picture, rendered automatically.

Everything can be corrected by hand afterwards.

**Parts without a model.** Tanks, cones and adapters can be generated from length, diameter and shape. In the hangar the player can pull them to the desired length.

**Wind tunnel.** A panel in the inspector shows the part, or a whole rocket, in the wind: colours for pressure, arrows for the forces, the curve of drag and lift, and a preview of vapour and plasma. A slider changes angle and speed. It uses the same code as the game.

**Checks.** The editor warns about missing attachment points, zero mass, an unknown technology or a name used twice.

---

## 8. Reuse map

| Old | Decision | New place |
|---|---|---|
| `SE3`, `Vector3d`, `Quaterniond`, `Matrix3d` | **Port**, fix defect 3, add tests | `core/math` |
| `CelestialMotion`, `CelestialRotation` | **Port**, fix defects 1, 2 and 4; add the Kepler + RK4 propagator | `core/orbit` |
| `RefFrameNode` family | **Redesign**: keep the algorithm and the force equations (fix defect 5), drop the nodes | `core/frames` |
| `RefFramePhysics`, split/merge, clustering | **Redesign**: same idea, but only the assignment changes, not the scene (section 6.3) | `core/bubbles` |
| `ScaleDistanceRatio`, `DistanceScaler` | **Drop**: real distances everywhere (section 6.4) | – |
| Dual marching cubes, octree, bounding nodes | **Port**, change chunking and threading | `core/terrain` |
| `VolumeSourceTree`, `CubeTree` | **Port the idea**: smooth borders, thread-safe queries | `core/terrain` |
| Cube-sphere quadtree | **Drop** (height map) | – |
| `OctreeMesh`, `BroadTree` (drag occlusion), air-drag meshes | **Drop**, replaced by the wind view (section 6.9) | `core/aero` |
| `IgnRandom`, `pcg_random` | **Port** (stable placement of objects) | `core/util` |
| Foliage per cell, bodies per cell, `DataStorage` | **Rewrite**: size classes, group drawing, save only changes | `core/surface`, `game/world` |
| Triplanar and water shaders | **Rewrite** (section 6.7) | `game/world` |
| Atmosphere shader | **Drop**, replace (section 6.5) | `game/world` |
| Orbit drawing | **Drop**, replace (section 6.10) | `game/ui` |
| Exhaust, shock diamonds | **Port** | `game/parts` |
| Shock wave ribbons | **Keep the look**, one effect per vessel (section 6.9) | `game/world` |
| Thruster, tank, decoupler, reaction wheel, capsule | **Rewrite** as modules, same behaviour (section 7.3) | `game/parts` |
| `user_input.gd`, input actions | **Rewrite** (section 6.12) | `game/input` |
| Start and pause menu | **Rewrite** (section 6.13) | `game/ui` |
| `CreatableTechnology`, part catalogue | **Keep the idea** (section 6.14) | `game/progress` |
| Navball, trajectory summary, time control, wiki | **Port**, restyle | `game/ui` |
| Astronaut controller | **Rewrite** as a kinematic character (section 6.11) | `game/world` |
| Astronaut model | **Replace** by generated residents (section 6.11) | `tools/residents` |
| Construction mode and gizmos | **Rewrite** (section 9.3) | `game/build` |
| Part, astronaut, building and tree models | **Reuse after a licence check** | `game/parts` |
| Bullet port, engine fork | **Drop** | – |
| `VolMcGd`, `Iir2sRef`, `MarchingCubesGd`, `MarchingVolumeObjectGd`, `RefFrameStaticNode`, `HeightSourceTestRef`, `SubdivideSourceDistRef` | **Drop** (never used) | – |
| `_zzz`, `vault13`, `unused`, `tryouts/learning`, GDScript orbital motion | **Drop** | – |

### 8.1 Rights to check before any public release

- `assets/dn` contains textures named `duke_body_d`, `duke_head_d` and so on. They look like they come from a commercial game. Do not carry them over.
- The Digital-7 font readme says "freeware for home using". Replace it.
- `music_01.ogg` and the models in `osp_*` folders have no source or licence recorded.
- The old repository has no licence of its own.

---

## 9. From prototype to game

### 9.1 What testers already said

From `../ignition.git/docs/todo.md`:

- Building is "very annoying"; it should be "the top priority".
- "I really would like to test how rocket behave in atmosphere and space, staying on the ground is boring."
- "Why not provide the savegame you used?"
- No feedback when a part is added, so people add six in the same place.
- No way back to the menu; the music is too loud; the camera goes below the ground.

Conclusion: **the player must fly within the first two minutes, in a rocket that is already built.** Building comes after that, and must be good.

### 9.2 Core loop

```mermaid
flowchart LR
    goal["Choose a goal"] --> build["Pick or build a rocket"]
    build --> fly["Launch and fly"]
    fly --> result["Reach orbit, land, or explode"]
    result --> reward["New parts and new places"]
    reward --> goal
    result -->|"quick retry"| build
```

### 9.3 Building, and what makes the game different

**Decided: building happens in a hangar, as in KSP.** It gives a calm place, a free camera and no gravity.

- The hangar is a building on the planet. The astronaut walks in, building mode starts; *Launch* rolls the rocket to the pad.
- Parts snap to the attachment points under the mouse, with a ghost preview, a sound, and a clear refusal when the place is blocked.
- Symmetry (2, 3, 4, 6×), undo, copy, and exact values for those who want them.
- \(\Delta v\) and thrust-to-weight are always visible. Rockets are saved as files.
- The astronaut keeps the outside: walk, enter vessels, plant flags, take samples. Placing the existing houses and roads by hand can follow in M7.

**As built (M3).** The hall stands south of the launch pad, and its open door shows the pad and the mountain behind the rocket. It is part of the same scene, so there is no loading between building, flight and the next attempt.

![The hangar](docs/images/hangar.jpg)

| Piece | What it does |
|---|---|
| `VesselDesign` | The rocket as plain data: parts, places, attachments, stages. Everything else works on it: undo, files, calculation, building the vessel. Ready-made rockets are read from their scenes |
| `BuildDesk` | The hand of the player: takes, shows where a part fits, refuses if something is in the way, puts on |
| `RocketFacts` | Calculates with the core that also flies the rocket: speed and thrust of every stage, balance, and whether it can do what the player has chosen (orbit, or the Moon). It also gives the advice in the orange sentence |
| `BuildScreen` | Catalogue with pictures that are made from the parts, stages, files |

- **Three kinds of attachment:** *stack* (above and below), *skirt* (an interstage around an engine, as long as the engine needs), *side* (boosters). Fins, legs and side decouplers go onto any wall.
- **Parts put on together stay together:** what is attached to one side decoupler appears on all of its twins.
- **Stages by themselves:** the rocket is cut at its decouplers. The lowest section burns first, side boosters burn together with the section that carries them, and what is burnt out falls off when the next engines start. The player can change the order.
- The crew's part becomes the root, also if somebody starts with an engine and builds upwards.
- New parts: solid booster, side decoupler, nose cone, short wide tank, wide decoupler, plain adapter. A new scene in `game/parts` with an `AttachPoint` appears in the catalogue by itself.
- The launch tower grows with the rocket and swings its bridge aside.
- A test clicks around at random 400 times; the rocket always stays whole.
- **Free places** are green balls, drawn on the screen (`build_marks.gd`), so that no part can cover them. While something is in the hand, the rest hangs still and the camera leaves room for both.
- **Checking a rocket:** `VesselDesign.find_conflicts()` finds parts inside each other, `find_loose()` parts that touch nothing. They turn red, and the orange sentence names them first. Launching stays allowed: it is a sandbox. Strength and heat are not checked.
- **Ready-made rockets are checked by tests:** none may have such a mistake, and every single part of all seven is taken off and put back with the mouse, to exactly the same place. This found *Stork*, whose fins stood inside its boosters.

![Green balls and red parts](docs/images/hangar_check.jpg)

With a hangar the game sits close to KSP, so the difference must come from elsewhere. The points above offer it:

1. **Better physics:** true pull of all bodies, burns during time warp, predictions that match the flight.
2. **Planning that explains itself:** the views in section 6.10. This is what KSP players install mods for.
3. **Voxel planets** with caves, overhangs and digging.

#### Hangar H1–H4 — a workbench and reusable designs (complete)

**First use case.** Take the lower half off a rocket, put it aside, fit another tank and put the lower half back. Before H1, choosing a catalogue part discarded the section in the player’s hand. The same workbench should let the player keep a favourite booster for another rocket or bring in a complete lander without replacing the ship on the desk.

**Keep the workspace separate from the vehicle.** The hangar owns the active design, the assemblies on the workbench and the current edit. Each assembly is a connected `VesselDesign`, even if it has no command part. Only the active design contributes to cost, mass, balance, performance, staging and launch. Saving a vehicle does not save the bench inside it. Leaving and returning to the hangar restores the workspace. An old game starts with an empty bench.

**Essential — H1–H4 complete.**

- [x] **H1 — Put things aside.** Click or drag into clear space to park a section in the hall. Click the blue model to pick it up again. **Park** or a drop on **Bench** stores it out of sight. Open **Bench** beside the catalogue to see thumbnails of both kinds of assembly, including those hidden behind the vehicle. Use **Take**, **Copy** or **Delete**. To move a section, take it and park it elsewhere. A refused fit stays in the hand. Right-click in the hall, switch tools or leave to cancel a pickup and restore its source.
  - **What is kept.** The assembly retains its internal attachments, orientation, configured parts, symmetry and stages. Parked seats release their crew. Undo and redo cover both the vehicle and the bench during editing. A game save records parked assemblies separately from the vehicle, including during flight. Saving mid-pickup records the last committed workspace; loading does not resume a drag or restore undo history.
  - **Checks.** `test_workbench_split_insert_undo` splits a rocket, adds a tank, reattaches the lower stage and reverses and repeats the edits. `test_workbench_in_hall_and_panel` checks picking, copying, moving, deletion, rotation and, with graphics enabled, thumbnail rendering. `test_workbench_mirror_and_refusal` covers a configured wing pair and a blocked fit. `test_workbench_game_save_and_launch` covers leaving, saving mid-pickup, reattaching after reload, launching without the parked stage and loading an older save.
- [x] **H2 — Save and merge subassemblies.** Pick up a branch and choose **Save assembly…**, save a parked section from its bench row, or save the whole desk with an empty hand. No command part, engine or pilot is needed. The separate *Subassemblies* list uses the vehicle format without crew or a departure date. Replacing an existing assembly requires confirmation.
  - **Merge** takes an independent copy from *Subassemblies*, *Your vehicles* or *Ready-made*. Attach it or park it for later. The active vehicle keeps its name, mission and view. An orange ring marks the incoming mount. Click the mount selector or press **R** to cycle compatible free points; **Q/E** turn a stack, **X** changes radial symmetry and **B** toggles mirror. Choose symmetry at placement, not when saving. Right-click cancels. An assembly with no match can still go on the bench.
  - Only reverse ordinary socket joints to reach a different mount. Do not reverse through a wall mount, split a symmetry group or cross a docked-ship boundary. Use **Dock a ship** for port-to-port attachment. On a manually staged vehicle, compare the current and proposed firing sequences before accepting automatic staging, or cancel without changing the vehicle or consuming a parked section.
  - [x] **H2 acceptance test — Heavy liquid booster.** Save one commandless booster with a side decoupler, nose cone, fuel tanks, engine and three fins in a radial group. Open another rocket, merge the booster and hover over its central tank wall. Switch from 1× to 4× radial symmetry before placing: the preview must change from one complete booster to four evenly spaced copies. Block one copy and verify that none can be placed. Move clear and click once to attach all four.
    - Verify one outer group of four boosters, each with its own independent group of three fins. Check that all internal attachments and part settings survive, the four engines ignite together and the four decouplers release together. One undo removes all four boosters and restores the previous staging. The saved booster remains unchanged.
    - Repeat with the booster saved **without** its side decoupler. Snap it to one of four existing linked side decouplers. Expect one complete booster per decoupler, not four per decoupler. Undo leaves the original decouplers in place.
  - **Checks.** `test_merge_heavy_liquid_booster` and `test_merge_existing_side_decouplers` cover both fits above. `test_merge_mouse_and_independent_copies` checks pointer targeting and editing one copy. `test_merge_mounts_and_staging_review` and `test_merge_save_section_and_crew` cover alternate roots, rotation, parking, manual staging, cancellation, overwrite protection and crew isolation.
- [x] **H3 — Vehicle library and descriptions.** **Open**, **Merge** and **Dock a ship** use the same library. Switch between *Ready-made*, *My vehicles* and *Subassemblies*. Selecting a row only previews the design; the action at bottom right uses a copy. Dock shows only designs with a free port. Open starts in *My vehicles* and Merge in *Subassemblies* when there are saved entries.
  - **Notes.** Choose **Notes…** beside the vehicle name, enter a multiline description and apply it as one undo step. Save to keep the memo in the library. **Save assembly…** also accepts notes for a held or parked section. The optional `description` is plain text; earlier files load with empty notes. Merging keeps the host's description. Preview figures are calculated from the parts, not stored in the memo: mass, price, seats, powered stages, velocity change or static thrust and duration. Personal entries show the file modification time in UTC.
  - **Managing copies.** **Save As…** keeps the original. **Duplicate** makes a personal copy, including of a ready-made design. Only personal entries can be renamed or deleted. Confirm deletion, overwriting or discarding edits on New or Open. `Save *` marks changes since the last library save, including after undo, leaving and re-entering the hangar, or loading a game. Crew and launch dates belong to a flight and do not mark the design as edited.
  - **Checks.** The library tests cover old designs, multiline and Unicode notes, undo and redo, game saves, protected originals, rename and overwrite conflicts, previewing the stock designs, switching tabs and rows, assembly imports and docking. The picture below shows a personal copy of Peregrine in the game, not a new ready-made aircraft.

  ![Vehicle library showing an aircraft preview, calculated performance and multiline notes](docs/images/vehicle_library.jpg)

- [x] **H4 — Flight notes for all 12 ready-made vehicles.** Select a vehicle under *Ready-made* and choose **Read full notes**. Switch between vehicles to compare briefings, or choose **Show preview** to bring back the picture and calculated figures. Reading never changes the vehicle on the desk.
  - Each briefing covers the mission, equipment, companion craft where applicable, default controls, flight sequence, limits and advice for modifications. Flight results refer to the tested designs, not to edited copies. **Duplicate** carries the notes into an editable personal copy. Older saves do not acquire instructions for newer equipment.
  - **Checks.** `test_library_flight_notes` checks distinct briefings for the entire catalogue, reading across selections, the return to the preview, personal notes under a stock name and historical aircraft. `test_library_manage_copies` checks that a personal duplicate retains the original briefing and edits leave the stock design alone.

  ![Wren’s expanded flight notes in the vehicle library](docs/images/flight_notes.jpg)

**Three different library actions (H2–H3):**

| Action | What happens to the vehicle on the desk |
|---|---|
| **Open** | Replace the active design after protecting unsaved work. Leave parked assemblies alone. |
| **Merge** | Keep the active design. Fit the incoming assembly as ordinary parts, for example a complete booster on a side decoupler. No docking port is required. |
| **Dock a ship** | Keep the port-to-port operation from section 6.17. A docked lander remains a distinct ship with its own staging and can leave in flight. Explain when either side lacks a free port. |

Reuse `VesselDesign.copy_branch()`, `rooted_at()` and `put_in()` for ordinary construction; keep `as_payload()` for docking. For a merge, use automatic staging when the host already uses it. If the player arranged stages by hand, show any proposed changes and require a choice before replacing that order. Cancelling must restore both designs unchanged.

**Briefing subjects (H4).**

| Vehicle | What the player should learn before launch |
|---|---|
| Sparrow | First orbit, when to stage, how to deorbit and recover the capsule. |
| Heron | Direct lunar flight, descent on legs and the fuel needed to come home without an orbital carrier. |
| Swift | Rendezvous, matching velocities, aligning the ports and approaching slowly. |
| Albatross | Carry Wren to lunar orbit, transfer crew, recover the lander crew and return in the carrier. |
| Wren | Start from the carrier, undock and move clear, descend, take off into the carrier's orbital plane and reserve fuel to redock. |
| Stork | Plan the Mars departure, meet Robin in orbit and keep a return reserve when supplying the lander. |
| Robin | Launch separately, shed the launcher, dock and refuel, then enter, land and return to Mars orbit. |
| Skylark | Take off, trim, fly a circuit and land a propeller aircraft without reaction wheels. |
| Peregrine | Manage jet power and reheat, then use the airbrakes and braking parachute on approach and rollout. |
| Peregrine Mk II | Compare the chin intake with the original side scoops and explain what changes in flight. |
| Raven | Explain the propulsion layout, handling and recovery procedure for this airframe. |
| Raven Mk II | Identify the changes from Raven and their practical effect on power, handling and approach. |

**Acceptance checks (H1–H4).** Keep the existing random editing and ready-made vehicle checks.

1. Split a rocket, park the lower half, add a tank and reattach it. Undo and redo through the split. Repeat across leaving the hangar and reloading a game with the section parked. Verify that parked parts never appear in the launch or its figures.
2. Save a commandless booster, merge it twice and change one copy. Check independent names and symmetry groups, the chosen socket, manual staging and the unchanged library original. Dock Wren separately and verify crew, stage lists and undocking in flight.
3. Open an old design, add multiline notes, save a variant and reopen both. Check all 12 briefings in the library before opening a vehicle. Confirm that editing a copy leaves the ready-made entry untouched.

<details>
<summary>Retired hangar proposals (H5–H10) — not on the active roadmap</summary>

H1–H4 cover the original construction workflow. Park the rear section, attach a part or a second parked assembly to the exposed joint, then reattach the rear section to the new free end. H5 would automate these steps. Keep the ideas below for reference rather than scheduling further work now.

**Editing an existing vehicle**

- **H5 — Insert and replace.** Hover a part over an occupied stack joint to preview opening the joint, inserting the part and moving the far section to its new attachment. Start with unambiguous stack connections. *Replace* keeps compatible descendants and moves them to the new sockets. Show any obstruction or unmatched attachment before committing; offer to park incompatible branches rather than discard them. One undo restores the whole edit.
- **H6 — Choose the root and edit symmetry.** Choose which side of a joint stays put when splitting a vessel. Keep the crew-root and separation rules for flight. Highlight linked parts, unlink one member for individual editing, change the radial count or make a symmetric group from an existing branch. Check mirrored wings and their children as well as radial boosters.
- **H7 — Preview staging.** Hover over a stage to highlight ignition and separation, fade discarded parts and show what remains controllable, its mass and performance. For merges, compare automatic integration with keeping the player's sequence for review. Keep docked ships' stage lists distinct.
- **H8 — Compare before committing.** For a valid ghost placement, compare current and proposed mass, cost, \(\Delta v\) and launch thrust-to-weight. For aircraft include balance, stability, trim authority and endurance at the same wind-tunnel settings. Use `RocketFacts` and the existing aircraft calculations without changing the design or its undo history.

**Managing larger projects**

- **H9 — Construction tree.** Show branches, symmetry groups and docked ships in a collapsible tree. Select and focus a buried part from the tree; highlight the whole branch that a pickup would remove.
- **H10 — Variants, search and recovery.** Search names and descriptions, filter by tags, optionally record which design a variant came from and offer recovery of the last unfinished workspace without overwriting a saved design.

**Former acceptance check.** Exercise both upright and horizontal views. Cancel a blocked insertion, replace a part with children and resize a symmetry group. Check that nothing disappears, preview figures agree with the committed design and undo restores the prior attachments and stages.

</details>

#### Prebuilt vessel visibility — implemented

**Editor switch.** On the root of the main scene (*Ignition*, inherited from *FirstFlight*), toggle **Prebuilt Vessels → Enabled** in the Godot Inspector. The exported boolean `prebuilt_vessels_enabled` defaults to `true`. It belongs to the scene, not player settings or saves. A future game mode can override this default.

- **On:** the *Ready-made* library and launch choices are available. New games start with Sparrow on the desk.
- **Off:** **Open** and **Dock a ship** start in *My vehicles*, **Merge** in *Subassemblies*. There is no *Ready-made* tab or section in **Another rocket**, even with an empty personal library. New games start with an empty desk. The shortcut to return to the last rocket stays hidden until there is one.
- **Both:** Sparrow stands on the main menu launch pad. Existing saves, personal vehicles and subassemblies remain usable, including copies of prebuilt vessels.

**Checks.** `test_prebuilt_vessels_start_and_reload` checks the exported property, title display, empty start and save compatibility. `test_prebuilt_vessels_menus` checks all four selection paths with empty and populated libraries and opens a personal copy with a stock name.

### 9.4 Fun before accuracy

This is a game, not a simulator. The rule for each feature: **does the realism create an interesting decision?**

| Keep it real | Simplify it |
|---|---|
| Orbits, transfers, the pull of all bodies | Planet size: 200 km, so flights are short |
| Fuel, mass, balance of the rocket | Strong reaction wheels, no engine start-up delay |
| Heat and drag as a danger when returning | Docking with a magnetic pull |
| Consequences: a wrong burn means a rescue mission | Quick retry, and no permanent loss unless wanted |
| | Astronaut: easy to walk, jump and fly; no air or food to manage |

Assistance comes as switches, not as fixed rules, so experienced players can turn it off.

### 9.5 Scale and balance

The home planet gets a radius of **200 km (decided)**. It is a choice for convenience: flights are short. The engine supports real sizes (section 5.4), and a real-size system can be offered as a mode. Orbital speed at the surface is \(v = \sqrt{gR}\):

| Radius | Orbital speed | Orbit period | Horizon at eye level | |
|---:|---:|---:|---:|---|
| 500 m | 67 m/s | 47 s | 45 m | Current test planet |
| **200 km** | **1,401 m/s** | **15 min** | **894 m** | **Home planet** |
| 600 km | 2,426 m/s | 26 min | 1.5 km | Kerbin size |
| 6,371 km | 7,906 m/s | 84 min | 5 km | Earth |

(\(g = 9.0\) m/s² for the first row, 9.81 m/s² for the others.)

At 200 km a flight to orbit takes a few minutes, and staging starts to matter. The present parts need new numbers. One small rocket (capsule, reaction wheels, 3 m fuel tank, 3 m oxidiser tank, atmospheric engine) has:

$$v_e = \frac{960\ \text{kN}}{1.05\ \text{t/s}} = 914\ \text{m/s}, \qquad \Delta v = 914 \ln\frac{29.9}{1.65} \approx 2{,}650\ \text{m/s}$$

This assumes the old units are tonnes and kilonewtons, and that the engine has the default mass of 1 t. The tanks are unrealistically light and the engine unrealistically inefficient. The result would already reach orbit with one stage, which leaves nothing to discover. Balance will be handled in a table with a \(\Delta v\) calculator.

### 9.6 Technology and economy (later)

**Technology is discovered, not only bought.** The player does not see the whole tree at the start. Each technology goes through four states:

> hidden → **hint** ("strange signals from the southern crater") → **available** → **unlocked**

- Hints come from the world: a place seen from orbit, a sample, a wreck, a failed attempt.
- Unlocking needs an action more than points: "bring back ice", "fire an engine in vacuum", "survive a hot return". That gives reasons to fly somewhere.
- Several ways lead to important technologies, so nobody gets stuck.
- In the editor, the tree is a graph; each technology is a resource. Checks find loops and parts that can never be reached.

**Economy gives weight to decisions without becoming work.**

- Income: missions, first achievements, transport, later goods from bases.
- Costs: parts, fuel, extensions of hangar and launch pad.
- Landing a vessel safely returns part of its price, a real reason for reusable rockets.
- **The player can never be ruined:** a simple rocket is always affordable, and trying again costs nothing in the easier modes.

Details are designed after people have played the first version. Section 6.14 contains what must be prepared until then.

### 9.7 First playable version

> **"First Orbit"**: one planet, one moon, three ready-made rockets, five goals.
>
> Hop → reach space → reach orbit → return safely → land on the Moon.

Everything else (resources, bases, more planets, multiplayer) waits until people enjoy this.

---

## 10. Milestones

Each milestone ends with something that can be shown and tested, on the small and on the real-size system.

### M0. Foundation (finished)

- New repository; build with `uv run scons`; GDExtension that loads in the official 4.8 editor, with hot reload.
- Port math and orbits to `ign_core`; Kepler + RK4 propagator; tests for defects 1 to 6, for the accuracy table in 6.2 for the tumbling test in 6.3, and for joining and separating.
- Actions by meaning, settings file, permanent names and save format with sections (sections 6.12 to 6.15).
- One command that builds and runs all tests.

**Done when:** all tests pass, and a smooth orbit line drawn from C++ is visible *in the editor*.

![The small Solar System in the editor](docs/images/m0_editor.png)

Result: 30 tests of the core and 17 inside Godot. The small Solar System and the real one are resources that can be edited in the inspector, and both are drawn by the same node in the editor and in the game.

Learned, and to be kept in mind:

- **Hot reload works**, but signals must be connected by method name (`Callable(this, "name")`). With `callable_mp` the editor crashes when it takes over a new build.
- The editor and exported games use two different builds of the extension. An outdated one makes an exported game crash at once. Therefore every export builds it first (`addons/ignition/editor/export_module.gd`), and `tools/check.py` exports the game and starts it.
- Godot crashes at the end of the *first* command-line import of a project with an extension ([#111645](https://github.com/godotengine/godot/issues/111645)). `tools/check.py` avoids it.
- With Vulkan, the vertical axis of `PROJECTION_MATRIX` is flipped. Size calculations in shaders need `abs()`.
- **Stars leave dark dots in smoke by day** if the air hides them only after the smoke was drawn. `space_sky.gdshader` does not draw them any more where the sky is bright.
- **A far limit can be avoided completely.** Bodies and orbit lines calculate their own depth (`no_far_limit.gdshaderinc`) and are never left out because of their distance. This works with any camera, also that of the editor, and nearer things still cover farther ones. Section 6.4 uses the same for whole planets.
- Soft edges of screen-wide lines must be interpolated without perspective; otherwise long pieces near the camera look thin and dotted.
- Orbit lines get additional points where a viewer at the focus would see corners.

### M1. One planet, all scales (highest technical risk)

- **Done:** one planet in real scale from the ground to far away, sky and atmosphere (`IgnWorldView`, scene `world/first_planet.tscn`).
- **Done:** terrain from layers, stamps and rules for Earth, Moon and Mars, and for the Earth and Moon of the real Solar System; placing objects in the editor. Colours are provisional.
- **Done:** ground textures; solid ground; a resident who walks, runs, jumps, swims, and could use a jetpack.
- **Done:** rocks and plants in cells near the player; stones that can be kicked; saving what was moved.
- Left: a first version of the "Ignition" tab, and soft transitions between levels of terrain detail.
- Static rocks and plants in cells.
- The astronaut walks and jumps, which is also the best way to judge the terrain. He or she is a generated resident.
- Editing planets in the editor; first version of the "Ignition" tab.

![The same place in the editor](docs/images/first_planet_editor.png)

Learned so far:

- What the renderer needs only for drawing (tables, exposure, direction of the sun) is given to the `RenderingServer` directly. Set on the resources, it would be saved with the scene.
- In shaders, a uniform and a local variable of an included file must not have the same name; Godot 4.8 mixes them up.
- A library that starts at Godot's scene level must release the helper objects of singletons itself (`terminate` in `register_types.cpp`), otherwise Godot sometimes crashes when it closes.
- Noise from fractions of `float` shows seams between cells. Integer noise does not.
- Flat triangles of a planet seen from far away show up in the air above them, so far planets need finer cubes than their size on the screen suggests.

**Done when:** the camera moves from the ground to orbit to the moon without jitter, holes or visible switching, the terrain budget is met, and **you like how it looks**.

**Weather on Earth** (section 6.5): W1 through W5 are complete. Volumetric clouds remain optional. W6.1–7 add local weather, rain and snow, distant showers, wet surfaces, shelter and storms. Auto defaults to Simple with clouds and Off without. W7.1 adds coherent cloud elevations and locally flat fog. W7.2 shares the 8-pixel volumetric grid. W7.3 interleaves a 4-pixel grid across four frames. W7.4 validates motion and reduces hidden volume and shadow work. Lower-end GPU measurements remain a follow-up, not a condition for M1.

### M2. First flight

- Vessel as one body: engine, fuel, staging, drag, reaction wheels, stabilisation.
- Change between Jolt and the propagator; time warp; quick retry.
- Movable rocks, and saving of changed cells.
- Player's bubble with merge and split; separating stages; leaving and boarding the vessel.
- Air forces from the visible model; parts as scenes with modules, and *new part from a model*.
- Navball, map, manoeuvre nodes, three ready-made rockets.
- Main menu, pause menu, settings for controls, sound and graphics, quick save.

**Done when:** a person who has never seen the game reaches orbit with a supplied rocket, without help.

![The first flight](docs/images/first_flight.jpg)

*Finished:* one body per vessel with everything it needs, both ways to move, time warp, back to the pad, quick save in flight, air forces from the visible model, parts with modules, attitude ball, map with landing point, guide, main menu, pause menu, settings, save games, sound, movable rocks, getting in and out, lamps for the night. Scene: `world/first_flight.tscn`.

*Also finished (parts of M4):* burns on the map, ready-made plans, the Heron with landing legs, landing on the Moon and flying home, effects of the air.

![To the Moon](docs/images/moon_flight.jpg)

*Missing:* a third rocket, leaving the vessel in space, damage by heat, *new part from a model*; for flights to other planets the transfer planner with its chart.

### M3. Hangar

- Section 9.3, with a part catalogue and rocket files.
- Wind tunnel, centre of mass and centre of air force; vapour and plasma.

*Finished:* the hall, catalogue, symmetry, undo, copy, stages, files, advice, balance, side boosters. *Missing:* the wind tunnel in the editor, tanks of any length, groups of parts as files, exact numbers for the place of a part, paint.

**Done when:** a new player builds a working two-stage rocket in ten minutes.

### M4. Navigation

- Targets, closest approach, the three relative views, transfer planner, second planet.
- Rendezvous and docking.

*Finished:* targets, closest approach, rendezvous, docking, fuel transfer, landers (section 6.17). Crew quarters, the engine for space. The planner for other planets, and Mars (section 6.18). *Missing:* showing the motion relative to the target on the map.

**Flight follow-up (section 6.18):** F1–F6 and MP1–MP8 are implemented. The manual recovery test keeps Mars selected and actionable after Earth escape, reload and a missed correction.

**Done when:** a player docks two vessels, and plans and flies to the Moon and to another planet, using only what the game shows. Include the manual Mars recovery flight in MP8.

### M5. The game around it

- "First Orbit" goals, built on the events of section 6.14; tutorial; things for the astronaut to do.
- Residents: moving faces, professions, voices, a figure editor for the player. **Done:** crews, spectators at the launch pad.
- Complete menus: gamepad everywhere, encyclopaedia, colours, translations.

**Done when:** it is ready for a public demo on itch.io, after the rights check in 8.1.

### M6. Discovery

- Technology tree with hints and discoveries (section 9.6), tree editor, *Discovery* mode.

**Done when:** players fly somewhere because they want to find out what is there.

### M7. Career and growth, chosen from player feedback

Economy and *Career* mode come first, because bases and resources need them.

Bases, resources, digging, more planets, extra bubbles (boosters that land by themselves). Multiplayer only if everything above has proved stable.

---

## 11. Risks

| Risk | How we find out early | Alternative |
|---|---|---|
| Air is too slow on weak graphics cards | Measured in M1: 1.5 ms on an RTX 4070; weaker cards still to be tested | Fewer steps, or half resolution |
| Terrain is too slow | Measured in M1: smooth here; weaker computers still to be tested | Larger cells (`pixels_per_cell`), or Voxel Tools |
| Real-size system breaks something later | Every milestone is tested on it | Fix it at once, while the cause is fresh |
| Prediction and flight differ, because Jolt flies one and RK4 the other | Automatic comparison after each test burn | Let RK4 move the frame and use Jolt only for contacts |
| Terrain is not ready at high speed | Automatic descent test | Coarse collision first, fine later |
| Vessels jump or gain energy when switching between rails and physics | Test that measures orbit energy over 1,000 switches | Switch only when no force acts |
| An official Godot release breaks something | The extension targets a fixed API; tests run before each upgrade | Stay on the previous version |
| Scope grows, interest fades again | Each milestone is playable or visible | Stop after M2 with a small complete game |

---

## 12. How we work together

You said this is not feasible alone, so the project should be arranged so that an assistant can do most of the work and **you can check it without reading all the code**.

| You | Assistant |
|---|---|
| Direction, look, feel, fun | Code, tests, tools, documentation |
| Play each build and say what is wrong | Turn that into tasks and fix it |
| Decide at the gates | Prepare options with measurements |

Practices that make this reliable:

- **Tests that need no screen.** Physics and orbits are checked by numbers, on each change.
- **Screenshots from fixed viewpoints**, so changes in appearance are noticed.
- **Small steps**, one feature per commit, always in a working state.
- **This document is the memory.** Decisions are recorded here with their reasons, so work can continue after a break of a week or a year.

---

## 13. Decisions

| # | Question | Decision |
|---|---|---|
| 1 | New project here, old repository as archive | **Yes** |
| 2 | Hangar or building on site | **Hangar.** The astronaut explores |
| 3 | Size of the home planet | **200 km**, engine supports real sizes |
| 4 | Voxels or height map | **Voxels, asynchronous**, with SDF objects |
| 5 | Orbit model | **Kepler frame + RK4** with the pull of all bodies |
| 6 | Build tools | **SCons in a uv-managed `.venv`**; Visual Studio 2026 as compiler. Tested together: works |
| 7 | Vessel physics | **One rigid body**, no joints between parts |
| 8 | Parked vessels | **Ground: physics off. Orbit: Kepler + RK4** |
| 9 | Rocks and plants | **Cells near the player; only changes are saved** |
| 10 | Simulation bubbles | **Kept, with merge and split**, but only where things can touch |
| 11 | Docking, staging, leaving a vessel | **One pair of operations: join and separate** |
| 12 | Astronaut | **Kinematic on the ground, assisted physics in space** |
| 13 | Realism | **Fun before accuracy** |
| 14 | Air forces and vapour | **From the visible model**, no extra mesh |
| 15 | Parts | **One scene per part**, abilities as modules |
| 16 | Controls | **All can be reassigned**, separate sets for each situation |
| 17 | Technology and economy | **Later**, but prepared from the start |
| 18 | Residents | **Nerdy humans, generated by code.** Women have clearly female figures and long hair; in the helmet short hair or buns |
| 21 | Other missions while the player builds or flies | **One world, one clock** that also runs in the hangar, with warnings (6.16) |
| 22 | Who is the player? | **The agency**: he can take over any astronaut |
| 23 | Burns, landings and docking of unattended ships | **Only with AP on**, then completely |
| 24 | What are stations for? | **Ships assembled in orbit for other planets, with a detachable lander** (6.17) |
| 25 | Reasons to split a ship | **Crew quarters against radiation on long flights; an efficient engine for space only** |
| 26 | Names of the planets | **The real ones: Earth, Moon, Mars.** Inside the program the codes stay `home`, `moon` and `rust`, because save games refer to them |
| 27 | Craters | **From engines and crashes, forever.** Not at the launch pad |
| 28 | Exhaust and people | **Nobody is ever hurt.** They are blown away, get up and cheer |
| 29 | Which ship does the player steer? | **The one in which his person sits** |
| 30 | After a crash | **Home, hurt, and one flight at rest** (`Agency.SKIPS`) |
| 31 | Launch pad | **Empty**, until the player brings a rocket. Only the main menu shows one |
| 32 | Radiation | **A dose for everybody; at the limit home, glowing blue.** No storms for now; glow and ticks only at the base |
| 33 | Who sits where | **The player decides, always.** Nothing moves people by itself, not even the autopilot |
| 34 | Surface navigation | **Implemented, N1–N5 (section 6.10).** H selects or clears home. K opens the shared catalogue of bases, discoveries and personal waypoints. *Show on map* inspects a place without selecting it. Surface guidance stays independent of vessel targeting and autopilot. |
| 35 | Aircraft performance | **Parts and design determine performance.** No artificial speeds or per-aircraft exceptions. Diagnose drag before tuning handling (A8, section 6.9). |
| 36 | Olympus Mons | **Regular giant cone, 7 km high and 40 km across.** A strong skyline from the surface takes precedence over real proportions. One summit crater (section 6.6, R1). |
| 37 | Mars exploration | **Players discover the terrain themselves.** No built-in landmark markers, selectable destinations or automatic discovery entries for Martian features. Personal waypoints remain available. |
| 38 | Clouds and terrain | **Independent of terrain.** Set cloud heights above sea level. Hills and mountains may intersect the layer; scene depth determines what is visible (section 6.5, W). |
| 39 | Automatic versus deliberate planning | **Implemented (section 6.18).** N and *Plan next manoeuvre* use the nearest feasible departure unless a valid accepted itinerary exists. The mission planner offers time and Δv alternatives. Missing a burn must not clear the celestial destination. |

Still open, none of them blocks M0:

| # | Question | Assumption until decided |
|---|---|---|
| 19 | Target platform | Windows first, Forward+ renderer |
| 20 | Open source, and which licence? | Undecided; affects models and third-party code |
