# Building the game

For everybody who wants to compile, change or export it. What it is about: [Ignition](../README.md). How to play: [playing.md](playing.md). How everything works inside, and what is planned: [design.md](../design.md).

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

Open the folder `game` in Godot. F5 starts the game with its main menu, F6 the open scene:

| Scene | Content |
|---|---|
| `ignition.tscn` | The game, beginning with the main menu |
| `world/first_flight.tscn` | The same without the menu: at once on foot beside the rocket |
| `vessels/sparrow.tscn`, `heron`, `swift`, `albatross`, `wren`, `stork`, `robin` | The ready-made rockets, to look at and to change. Their parts are in `parts` |
| `hangar/hangar.tscn` | The hall in which rockets are built |
| `world/first_planet.tscn` | The home planet in real scale, from the beach to far away |
| `world/residents/parade.tscn` | The 90 regular outfits plus Olga’s twin ponytails, Ada’s twin and side braids, and Lin’s shoulder, half-up and twin-bun styles, walking on one plaza without loading a mission |
| `world/system_map.tscn` | Map of the small Solar System |

| Command | Effect |
|---|---|
| `uv run tools/check.py` | Builds everything, runs all tests, and starts an exported game |
| `uv run tools/check.py --core` | Only the simulation core, a few seconds |
| `uv run scons` | Builds the extension; an open editor takes it over |
| `uv run scons target=template_release` | Extension for exported games |

## Cloud visibility check

After building and importing, run the optional Forward+ check from the repository root in PowerShell. It needs a graphics device, not headless mode.

```powershell
$godot = Get-Content .\godot.local -First 1
& $godot --path game --windowed --resolution 960x540 --script ../tools/check_clouds.gd
if ($LASTEXITCODE -ne 0) { throw 'Cloud visibility check failed' }
```

Append `-- 1080p` to exercise the six-ray curtain grid as well as the normal nine-ray test at the smaller resolution (run once with and once without the option). The check compares daylight views of the Sun, Moon and Mars with and without a translucent foreground, looking for black pixels on Medium and High. The jet check looks down through clouds at a coastline, with and without afterburner. The plume should stay continuous across the shoreline, disappear behind a solid and leave no glow after removal. The shadow check toggles shadows over the coast in Simple, Medium and High. Surface pixels should darken and recover without changing the sky. It looks up between and above the layers, advances the clock and checks that resetting time restores the same sky. High should change the nearby cloud silhouette at 2 km but match Medium at 60 km. On both Earths, five dark markers test visibility inside a bank and in a gap with Simple and High. Markers are positioned relative to the displaced local layer centres, not the nominal altitudes. The nearest marker should stay clear, the distant ones fade in dense cloud, and rewinding the clock should reproduce the bank. The check also crosses the middle bank on both Earths and cirrus on small Earth, verifying clear markers above and below on Medium and High. The distant shower check looks at rain and snow from dry camera positions. Switching curtains on should change the distant view without affecting a marker 100 m away. From orbit it should not change the sampled image. The test positions and world times depend on the cloud seeds and drift speeds; revisit them if the patterns change.

For the W7.2–3 checks, append `-- grid` or `-- 1080p grid` to the cloud visibility command. The extra checks pan at matched focal lengths at 1280 × 720 and 1280 × 736, and compare the partial right and bottom tiles of a 1271 × 723 view with the same rays in a padded viewport. The test also reports the 1080p frozen-clock pan score (lower is better, not a pass threshold). It uses a crop starting at (912, 452), 256 × 96 pixels, at 1,580 m and 2,700.2 s on small Earth. Render the same view for comparisons: 62° vertical field of view, heading rotation 0.7 radians, pitch −5°, High clouds, no cloud shadows or precipitation. It compares bilinearly aligned brightness over 32 yaw steps. The procedure is diagnostic, not a frame-rate benchmark. W7.3 advances the pan every rendered frame so old phases must actually move with the view.

The same command verifies the full 4-pixel refresh, two fixed four-frame cycles with camera motion and cloud drift, a floating-origin shift, time warp and recovery, time jumps, camera changes, explicit placement, one-deck rendering, orbit, switching out of High, and resizing. `IgnAirEffect.get_cloud_grid_stats()` reports CPU-side dispatch counts and allocated bytes, not measured GPU traffic. A phase of −1 means a rebuild if there are active decks, otherwise no dispatch.

## Cloud motion replay

Use the same Forward+ build and import as the visibility check. Turn off other GPU workloads for timing runs.

```powershell
$godot = Get-Content .\godot.local -First 1
& $godot --path game --windowed --resolution 960x540 --audio-driver Dummy --disable-vsync --script ../tools/check_cloud_motion.gd
if ($LASTEXITCODE -ne 0) { throw 'Cloud motion check failed' }
```

The default run covers both Earths. Append `-- flight fast` to select paths. Choices are `pan720`, `pan736`, `pan1080`, `walk`, `flight` (250 m/s), `fast` (900 m/s), `ascent`, `gap`, `low`, `middle`, `cirrus` and `orbit`. Walking, flight, fast flight and ascent also run at a second time with High precipitation and cloud shadows enabled. Lightning flashes are suppressed. Except for the frozen pans, the clock advances by 1/60 s per pose (1/20 s on ascent). These are camera paths, not vehicle simulations.

For each path, replay 33 poses on High, then repeat with a full grid rebuild every frame. The script checks the phase sequence and reports the mean and worst frame-average absolute luminance difference (0–255) against the matching pose, sampling every third pixel in a 384 × 192 crop. This isolates history differences better than comparing successive frames, but terrain streaming and rain streaks can still change between runs. The `aligned` pan score instead compares the same directions with the first frame using a 216 × 96 crop, narrower than the visibility test to leave room for camera motion. Lower is better. Scores are diagnostics, not pass thresholds.

For GPU timing **instead** of image comparison, append `-- timings flight`. Each row contains four block medians in milliseconds per setting, alternating the order of settings. Each block runs 15 lead-in poses then 33 measured frames with no image readback. The wet row keeps the same world time for Off, Medium, High, High with precipitation, then both precipitation and shadows. These are whole-viewport GPU times, not shader timings. Compare repeated runs on the same hardware after terrain streaming settles.

## Cloud GPU timings

Run after the same build and import, with other GPU work idle. This optional Forward+ benchmark renders at 1920 × 1080 inside a smaller window. It disables VSync, frame limiting and cloud shadows for the run, without writing player settings. Use the same graphics settings and hardware when comparing revisions.

```powershell
$godot = Get-Content .\godot.local -First 1
& $godot --path game --windowed --resolution 960x540 --audio-driver Dummy --disable-vsync --script ../tools/profile_clouds.gd
if ($LASTEXITCODE -ne 0) { throw 'Cloud profiling failed' }
```

To select views, append e.g. `-- overhead bank gap`. Views are `coast`, `bank`, `gap`, `edge`, `overhead`, `transition` and `orbit`. Each row reports viewport GPU milliseconds in Off, Simple, Medium, High order, then the median paired differences from Off. The four sweeps alternate forward and reverse; each setting settles for 12 frames before 36 measured frames. These are whole-viewport estimates, not isolated shader timings. Repeat noisy measurements, especially when a more expensive setting looks faster.

## Complete weather profile

Use Forward+ after building and importing. This benchmark runs the normal air, precipitation, surface and storm code in the explorer scene. It overrides quality only in memory and does not write preferences. Run it once for each GPU you want to compare, with other GPU work idle and the same game settings. It prints the adapter, antialiasing mode and lightning preference. If **Picture → Lightning flashes** is on, the storm scene includes a visible lightning strike in each sweep. Turn it off to keep the storm without the flash.

```powershell
$godot = Get-Content .\godot.local -First 1
& $godot --path game --windowed --resolution 960x540 --audio-driver Dummy --disable-vsync --script ../tools/profile_weather.gd
if ($LASTEXITCODE -ne 0) { throw 'Weather profile failed' }
```

The default render size is 1920 × 1080 regardless of window size. Append `-- 720p` for 1280 × 720, or `-- rain flight storm` to select views. Available views: `dry`, `rain`, `snow`, `flight`, `storm`, `orbit`, `earth`. Flight is a scripted low pass at 240 m/s, not a flight-physics benchmark. The world clock advances by one sixtieth of a second per picture, rewinding between repetitions. Effects audio runs through the dummy audio driver.

The five columns are clear, Medium clouds alone, Medium clouds with Simple precipitation, Medium clouds with High precipitation, and High clouds with cloud shadows and High precipitation. For each column, the values are:

1. Whole viewport GPU time in ms.
2. Paired GPU difference from Medium clouds alone, in ms. The first column normally has a negative difference.
3. Median weather update CPU time in µs, excluding the cost of advancing the world.
4. Median of the peak update times per block in µs.
5. Median of the mean shelter CPU times per physics tick in µs.

Four sweeps alternate forward and reverse. Each block settles for 12 frames and measures 30. The final spread is the range of paired GPU differences for each column. When the range dominates a difference or enabling weather seems to make the frame much faster, repeat rather than interpreting it as a saving. A run at lower resolution is not a substitute for a different GPU.

## Jet intake regression checks

From the repository root, build the debug extension and run the simulation tests before opening the headless game. In PowerShell:

```powershell
uv run scons
if ($LASTEXITCODE -ne 0) { throw 'Extension build failed' }
uv run scons tests
if ($LASTEXITCODE -ne 0) { throw 'Test build failed' }
& .\build\core_tests.exe
if ($LASTEXITCODE -ne 0) { throw 'Core tests failed' }
$godot = Get-Content .\godot.local -First 1
& $godot --headless --path game res://tests/run_tests.tscn -- intake heavy_scoop nacelle chin_ jet_ peregrine raven brake_chute airbrake every_part_is_ready_for_the_hangar wing_hangar_to_flight a73_aircraft_exposure
```

The runner selects a test if **any** supplied substring matches its name. Check the exit code, pass count and output for script errors. For a shorter pass, replace the words after `--` with `intake heavy_scoop nacelle_thermal_geometry chin_field_landing`. Use the full list above for the stock takeoffs, handling, approaches, braking and reboarding trials.

| Check | What to verify |
|---|---|
| Core staging | Separate a branch carrying each SI type. Only attached ducts supply the running jet. Check remaining capacity, thrust and boosted fuel flow; the detached unpowered duct is closed. |
| Hangar and flight | Check mirrored and centreline fits, blueprint reload, preview versus actual thrust, dry and boosted output, thermal exposure and cutoff. Use `intake_variant_landings` for one full unit on each of five layouts. |
| Damage and saves | `intake_flight_reload` and `heavy_scoop_loss_and_reload` cover thermal failure and scene round trips. Mixed SI-2/SI-3 losses must debit the actual capacity, not the fraction of part count. Check surviving ducts, HUD, fuel and the separate launch blueprint. |
| Landing | Deploy at touchdown after a powered reload. Check parking on three wheels and automatic repacking. `chin_field_landing` also verifies the nose tyre crossed the 14 cm stone. The runway persists between trials: remove each test stone before sampling ground height for the next one. |

Keep the integral `jet_fuselage` ID for saved designs. New stock layouts use `jet_fuselage_clean` in `game/hangar/ready_made.gd`. Keep `game/tests/a10_jets.json` as the pre-conversion control group; do not regenerate it from new stock. Compare both groups on the same engine and wind model.

See [the final comparison](../design.md#a1114--final-regressions-and-guides-complete) and the [player guide](playing.md#jet-intakes).

## Progressive flight control regression checks

From the repository root, run the build and core tests in [Jet intake regression checks](#jet-intake-regression-checks), then run these two headless batches in PowerShell:

```powershell
$godot = Get-Content .\godot.local -First 1
& $godot --headless --path game res://tests/run_tests.tscn -- aircraft_control_baseline surface_powered_cruise matched_controls surface_step_timing surface_keyboard_modulation surface_hold_release surface_att_handoff surface_animation_and_reload surface_split_panel_order jet_manual_pitch jet_manual_lateral wing_ stock_airbrake_trim airbrake_visuals
if ($LASTEXITCODE -ne 0) { throw 'Control regression failed' }
& $godot --headless --path game res://tests/run_tests.tscn -- skylark_runway_circuit jet_peregrine raven_takeoff raven_mk_ii_takeoff progressive_runway_finals brake_chute_go_around jet_landing surface_flight_reload rain_weather_field rain_climate_and_bodies wet_surfaces_follow_rain_history rain_shelter_columns
if ($LASTEXITCODE -ne 0) { throw 'Runway regression failed' }
```

Check the logs for script errors and the final test counts. A12.7 ran 21 control/wing tests and 13 runway, save and weather tests. The controls batch includes 900 response rows and 44 ATT handoffs at 60 and 120 Hz. The runway batch includes the 20-case landing and go-around matrix.

- Keep the [original instantaneous controls](../game/tests/a12_control_baseline.csv) separate from the [progressive comparison](a12-control-comparison.csv). Both original speed cases were flown at idle. The powered cruise entries are separate.
- Match rows by ATT, fuel percentage, aircraft, condition, speed, axis and input. `A12.0,` means ATT off and full fuel. `A12.5,` adds the ATT flag and fuel percentage before the aircraft name. Compare the eight response columns at their recorded precision. See [metric definitions](../design.md#a120--keyboard-response-baseline-complete) for reversal and settling markers.
- Verify that samples do not advance hinges, that the visible pose matches the physical angle before the first frame after loading, and that ATT releases only the commanded axes. A passing measurement test alone does not establish unchanged handling.

## Exporting

*Project, Export, Windows Desktop, Export Project*, without *Export With Debug*. The extension for exported games is
built first by itself. The three files in `.export` belong together: the program, the `.pck` with all pictures and
sounds, and the `.dll`.

## Pictures

These programs draw the icon and the loading picture, and record the film in the README. Words and colours can be changed in them.

| Command | Makes |
|---|---|
| `uv run --with pillow tools/icon/make_icon.py game` | `game/icon.png` and `game/icon.ico` |
| `uv run --with pillow tools/splash/make_splash.py game/splash.png` | The loading picture with the warning label |
| `uv run --with pillow --with numpy tools/film/make_film.py` | `docs/images/ignition.gif`. It plays every scene in the game, which takes some minutes; `--only launch` records one scene again |

## Inspecting residents

Open `world/residents/parade.tscn` or `world/residents/fox_preview.tscn` with F6. Both have the same filters: population, sex, season, hairstyle and clothing. Choose **Ordinary villagers** or **Fox villagers** in either scene. The last two menus show choices available in the current group. **Reset filters** clears the filters within that population. Sample names use village seed 42.

Select a villager and press **O** to compare that person's seasonal outfits without moving the camera or changing the other walkers. Leaving that person restores the filtered outfit. Press **Space** before comparing for a stationary view. The original casts still let you cycle among the matching visible variants. The root node's **Area Multiplier** defaults to 8; set it to 1 for the original plaza dimensions.

To rebuild the additional summer women and refresh the catalogue and eye fits, run the first command from the project root. The second builds the additional men and all new winter partners:

```
uv run --with numpy --with fast-simplification python tools/residents/generate_residents.py game/world/residents --summer-women
uv run --with numpy --with fast-simplification python tools/residents/generate_residents.py game/world/residents --ordinary-pairs
```

Click a walker or choose a name in the list. Left and right arrows cycle through the filtered cast. Right-drag to orbit, use the wheel to zoom, and Q/E to lower or raise the view. WASD leaves follow mode and moves around the plaza. Home or Escape restores the overview. H hides or shows the controls.

In `world/residents/fox_preview.tscn`, **Original cast** restores the first 14 foxes and the **Foxes only** switch for showing the other preview species. In the ordinary scene, **Regular parade** restores the original residents and hairstyle previews.

To rebuild just the additional V5 fox models, their shared eye fits and the roster catalogue:

```
uv run --with numpy --with fast-simplification python tools/residents/generate_residents.py game/world/residents --fox-roster
```

## What the residents say

Open `world/first_flight.tscn` in the editor and select **LaunchSite/People**:

| Property | Meaning |
|---|---|
| Shared Phrases | What everybody can say: a resource with lists for waving, a launch, a crash, somebody who glows, and after being blown away |
| Own Phrases | Name of a character and a resource of his own. Lists that are empty there use his lines for waving |
| Speech Chance Player | Of each wave at the player: 0 never, 1 always |
| Speech Chance Rocket | Of each wave or cheer for a rocket |
| Balloon Seconds, Balloon Reach | How long a balloon stays, and from how far away it is shown |
| Wave Pause | At least and at most so many seconds until the same person waves at you again |

While the game runs from the editor, the same values can be changed in the *Remote* scene tree and take effect at once.

## Villages

**Fox villages** on **Villages/People** is enabled in the playable scene. The current seed is 42, with 9 summer and 12 winter villages. Turn off *Enabled* to restore ordinary residents everywhere. The counts are villages, not residents. Use zero to skip either climate. A count larger than the available villages selects them all in that climate. The same seed and terrain repeat the selection. *Winter Everywhere* only changes clothes.

`world/first_flight.tscn`, node **Villages/People**: **Count** sets the smallest village’s daytime population (default 32; zero disables villagers). **Scale by Size** is on by default. Population grows in proportion to residential diameter, excluding industry. Turn it off to use the same requested count everywhere. A village never repeats a resident to exceed its pool of 125 ordinary or 94 fox identities. **Population Seed** at zero uses the village seed; changing it reshuffles the residents without changing which villages are fox villages. The Talk hint shows each person's local first name.

The same node controls how many sleep at night (*Sleepers*), what they say (*Shared Phrases*,
a resource with one more list, *Landed*, for a ship in their village), and the same speech settings as above.

Where villages stand is a rule of the terrain, see *Editing a planet*. Place one by hand with *Place: Village*, and a path to it with *Place: Track* (*Size* is half its
length, *Height* its width). *Seed* changes the plan. The editor shows the paths and fields; the houses appear in the game. The village closest to the launch pad is called Little Apogee; the names of the others are in `world/villages/village.gd`.

*Works* is a factory or a power plant (property *Works* chooses which); keep its *Size* at 120, 190, 210 or 450 m for factory, solar tower, nuclear plant and turbines. How many villages have some is
*Industry* of the rule `home_villages` in `game/bodies/home_system.tres`. The default 0.6 gives every procedural category a 60% chance to try placing works. Each selected site can fit several facilities or none.

On that rule, under **Villages**, *Village Density Multiplier* scales placement attempts (home: 3, new rules: 1). *Village Attempt Limit* caps attempts per size class (default 4,500). Terrain and spacing checks can reject sites. Set either value to zero to keep only hand-placed villages. These settings do not change population per village or the attempt limits for other landmarks. Start a new game after changing settlement placement.

Under **Settlement Weights**, set the relative frequencies of hamlets, small villages, standard villages, large villages and small towns (defaults 8, 7, 6, 5, 4). Set a weight to zero to exclude that category. Keep all weights finite and nonnegative and at least one positive, or the rule is skipped. `get_settlement_probabilities()` returns the normalized mix or an empty dictionary for invalid weights. At S1c these settings change the requested layout, not the buildings shown in game.

For a hand-placed village, choose **Settlement Category** on its terrain stamp. This fixes the requested category even when its procedural weight is zero. Latitude and longitude fix the centre, and the stamp's own seed determines the requested homes, clusters and span. As of S1d these are layout requests, not changes to the visible buildings.

Beyond 47° north and south the villagers wear winter clothes (`COLD` in `world/villages/village.gd`) and use *Cold Phrases* too. To see these clothes anywhere, switch on *Winter Everywhere* of
**Villages/People**, also while the game runs from the editor (*Remote* scene tree).

`tools/village/make_village.gd` builds the houses and the industry, and `tools/residents/generate_residents.py` the people (lists `VILLAGERS` and `WINTER`).

### Inspecting residential clusters (S5)

After rebuilding the extension, run from the repository root with a graphics window:

```powershell
& (Get-Content godot.local) --path game --windowed --resolution 960x540 --disable-vsync --audio-driver Dummy --script ../tools/village/inspect_clusters.gd
```

This regenerates `docs/images/settlement_s5.jpg` with five views of the same hamlet at three grades. The original S2d sheet is retained for comparison. It uses in-memory terrain rules, not a player save. `S5` console lines give the measured grades, pad and wall counts, maximum approach grades and post-blend checks. Review the views for abrupt banks, square slope and blocked entrances. The coloured preview is not the final world mesh.

### Settlement distribution and low flight (S1f)

From the repository root, run one fresh process per case to avoid sharing the native village plan cache. Rebuild the extension first. Keep the window visible and avoid other heavy workloads. Each `S1f` JSON line contains all class/climate bins and timings. `S1f_memory` gives the process ID immediately before the diagnostic trace, for the optional Windows private-memory sample used in the baseline.

```powershell
$godot = Get-Content godot.local
foreach ($pair in @('21 1','21 2','21 3','42 2','42 3','42 1','83 3','83 1','83 2')) {
    $seed, $density = $pair.Split(' ')
    & $godot --path game --windowed --resolution 800x450 --disable-vsync --audio-driver Dummy --script ../tools/profile_settlements.gd -- $seed $density | ForEach-Object {
        if ($_ -match '^S1f_memory (\d+)') {
            $memory = (Get-Process -Id $Matches[1]).PrivateMemorySize64 / 1MB
        } elseif ($_ -match '^S1f (.+)') {
            $row = $Matches[1] | ConvertFrom-Json
            $row | Add-Member -NotePropertyName private_mib -NotePropertyValue $memory
            $row | ConvertTo-Json -Depth 8 -Compress
        }
    }
    if ($LASTEXITCODE -ne 0) { throw "Failed case: $pair" }
}
```

The profiler changes the in-memory scatter only. It times the first village catalogue call and the subsequent works call, then checks the live map. After warm-up it measures eight batches of 512 ground queries and 360 rendered frames at four metres per frame along a tangent over Little Apogee, 180 m above the centre. The separate trace runs afterwards, so it cannot warm the generation cache or inflate frame timings. Keep the original baseline for comparison.

### Cluster validation (S6)

Use the S1f loop above with `s6` appended after `$density` and change both output patterns from `S1f` to `S6`. Keep the window visible. Save the nine JSON rows separately from the original baseline. This is an explicit in-memory inspection run, not a change to the normal game. The `inspection` option holds the planned terrain and village list on that resource for the benchmark process. Use a fresh process for every case. The `summary` option omits detailed profiles from the diagnostic rows. `attempts_total` counts procedural scatter attempts before screening; `candidates` includes manual sites after initial screening. The `attempts` dictionary counts retries, not distinct settlements.

For the four matching aerial views, run these cases in order to rebuild `docs/images/settlement_s6.png`:

```powershell
$godot = Get-Content godot.local
foreach ($tile in 0..3) {
    & $godot --path game --windowed --resolution 800x450 --disable-vsync --audio-driver Dummy --script ../tools/profile_settlements.gd -- 21 3 aerial $tile
    if ($LASTEXITCODE -ne 0) { throw "Failed tile: $tile" }
}
```

The aerial inspection uses the first twelve candidate sites and forces industry off/on. The benchmark instead uses all candidates and the playable 60% industry setting.

### Pre-generation and settlement cache (S6a)

After changing the default world, rebuild the extension and regenerate the bundled asset from the repository root. Bump `revision` in `extension/src/settlement_cache.cpp` first when the generation algorithms, geometry assumptions or binary format change. Changing authored terrain values or search options invalidates the key automatically.

```powershell
uv run scons -j 6
$godot = Get-Content godot.local
& $godot --headless --path game --script ../tools/village/bake_settlements.gd
& $godot --headless --path game --script ../tools/village/bake_settlements.gd -- verify
& $godot --path game --windowed --resolution 800x450 --disable-vsync --audio-driver Dummy --script ../tools/profile_settlements.gd -- 21 3 s6 cached
```

Keep `game/bodies/home_settlements.ignsettlements` with the matching source and include it in exports. The bake requires the editor binary and writes a temporary file, verifies it, then renames it. `verify` requires the bundled asset, never a local fallback. The `cached` benchmark requires a hit; omit `cached` for a genuine uncached S6 run.

`plan_settlements` uses `cache: "auto"` for complete batches. Local entries are keyed by effective generator inputs and stored under `res://.godot/settlements/` in the editor or `user://settlements/` in an exported game. A missing or invalid entry is regenerated. A failed write still permits use of freshly generated plans. Use `off` for uncached generation, `require` to return an empty result on a miss, or `refresh` to rebuild a local entry. `bake` is reserved for the default-world maintenance script. `settlement_cache_info()` reports the last status, key and path where applicable. Old local files are disposable. The cache is separate from game saves. The inspection flag still controls whether the new terrain is installed on the in-memory resource.

### Cluster population (S7)

In the clustered inspection world, **Villages/People** uses **Count** for five homes, **Residents Per Extra Home** (0.64) for growth, **Local Walk Chance** (0.8) for outings from home, and **Detail Budget** (64) for full-detail walkers. The detail budget does not limit roster size. **Scale by Size** off and **Count** zero retain their V7 behaviour. Normal games continue using the original layouts and diameter scaling while clustered playtesting is opt-in.

Run the cached seven-neighbourhood test and the 1080p comparison from the project root after rebuilding the extension. The profiler uses the pre-generated asset and runs the same 85-person town with 64 and then all 85 walkers at full detail.

```powershell
$godot = Get-Content godot.local
& $godot --headless --path game res://tests/run_tests.tscn -- test_cluster_population
& $godot --path game --windowed --resolution 800x450 --disable-vsync --audio-driver Dummy --script ../tools/profile_villages.gd -- s7
```

### Clustered settlement playtest (S8)

Run from the project root with the rebuilt extension and the matching pre-generated catalogue. Normal launches, including Play Project in the editor, use clustered settlements for inspection. Choose New Game on first use. The other commands run the focused save/discovery and landing regressions and the largest-town graphics benchmark, respectively.

```powershell
$godot = Get-Content godot.local
& $godot --path game
& $godot --headless --path game res://tests/run_tests.tscn -- test_rollout test_cluster_population
& $godot --path game --windowed --resolution 800x450 --disable-vsync --audio-driver Dummy --script ../tools/profile_villages.gd -- s8
```

A clustered launch prints `Clustered settlements active:` and uses a separate subfolder under the active save folder, keyed by the settlement layout. Add `-- --legacy-settlements` to the launch command to return to the original game and its saves. If the cache is unavailable, verify the bake before trying again. The S8 profile checks the largest temperate and winter towns with ordinary and fox rosters. Do not run other graphics-heavy work at the same time.

### Village performance (V9)

Run from the repository root with the normal graphics driver, not headless. Keep the window visible and avoid other heavy work. The profiler uses a 1080p viewport, independent of the window size. It uses the test save folder. It does not change the playable population defaults.

```powershell
$godot = Get-Content godot.local
& $godot --path game --windowed --resolution 800x450 --disable-vsync --audio-driver Dummy --script ../tools/profile_villages.gd
```

Append `-- quick` for a smoke test or `-- detail` for close-up fur and hair comparisons. The full sweep emits one `V9 ` JSON row per case. `Detail ` rows describe the extra close-up passes. Times are milliseconds and memory deltas are MiB. The manifest of expected full cases is 30 daytime rows (two climates, with eight ordinary and seven fox counts per climate) and four scaled night rows. Compare street and gathering p95 separately from arrival peaks. See section 6.6 in the design document for the reference results and limitations.

## Animals

`world/first_flight.tscn`, node **Wildlife**: how many *Gulls*, *Birds*, *Butterflies* and *Dolphins* there are at most, how close somebody may come
(*Shy Distance*), and how loud they are (*Voices*). Their shapes are in `world/nature/animals/animal_shapes.gd`; `tools/surface_assets/animal_sounds.py` makes their voices.

## On the first planet

![From the beach to far away](images/nature.jpg)


| Keys | Effect |
|---|---|
| 1 to 9 | Beach, sunset, above the coast, mountains, orbit, far away, above the Moon, canyon on Mars, forest |
| 0 | Hillside cave on Earth. Press Enter to walk in. |
| F5, F9 | Save, load |
| W A S D, Shift, Ctrl | Move, up, down. The speed grows with the height |
| Alt | Five times faster |
| Right mouse button | Look around |
| Comma and period | Slower and faster time |

In the editor, select `World` and change latitude, longitude, altitude or time to look at any other place.

Press Enter near the ground to walk, and Enter again to fly.

The person on foot has a jetpack if *Has Jetpack* is on: open `world/player.tscn` and select **Player**. Then hold Space in the air. It is off for now.

## Editing a planet

Select `World` in `world/first_planet.tscn`. In the toolbar above the 3D view:

- Choose *Place: Crater* (or another object) and click on the ground. Change size and height in the inspector.
- Drag the round handle to move an object. Delete removes it, Ctrl+Z undoes.
- *Go here* moves you to the middle of the view; *Ground*, *1 km* and *Orbit* change the height.

Ctrl+S saves the planet too. Rocks and plants are the `things` of the terrain; their rules are in
`game/world/nature/rules`. Continents, mountains and dunes are the `layers` of its terrain, in
`game/bodies/home_system.tres`. Its `scatters` spread craters, volcanoes, caves and canyons over the planet: *Smallest*, *Largest*, the *Share* of the ground they cover,
*Height* in parts of their size, and for volcanoes, caves and canyons the *Lowest* and *Highest Ground* where they may stand.

**Place: Cave** marks the entrance. Choose a hillside and point *Turn* uphill (0° east, 90° north). *Size* sets the footprint (40 to 2,000 m), *Height* requests a descent limited to a walking grade, and *Raise* moves the entrance vertically. *Seed* changes the layout, *Roughness* the rock. Manual placement permits openings through the roof; the automatic rule samples roof cover before accepting a site.

Under **Cave Generation → Cave Settings**, create an `IgnCaveSettings` or load a preset from `res://bodies/caves/` on either a stamp or a scatter rule. A missing resource uses the walking defaults. Shared resources update every owner; use **Make Unique** before changing just one. Scatter uses *Smallest*, *Largest* and the rule's *Seed* instead of individual sizes and seeds.

- *Complexity* changes how many branch and loop opportunities the plan has. Zero gives a single route. *Branch Probability* and *Loop Probability* decide how often each opportunity is used. *Winding* controls the bends, independently of the branch count.
- *Passage Width* and *Passage Height* are nominal metres before surface noise. *Chamber Count* and *Chamber Size* (diameter) set rooms explicitly; large rooms in a short cave can merge. *Maximum Slope* caps the descent. *Minimum Roof Thickness* is a placement filter for scattered caves, not a guarantee for manual ones.
- Presets: Small Grotto, Walking Cave, Limestone Labyrinth, Volcanic Lava Tube, Deep Cavern System and Water Eroded Tunnel. The last is a shape preset only: it does not simulate water or create a second opening.

## The map of the Solar System

In `world/system_map.tscn`, right mouse button and wheel: turn and zoom. Tab: next body. Comma and period: slower and faster time.

## Folders

| Folder | Content |
|---|---|
| `core` | Simulation in plain C++: frames, orbits, flight, rigid bodies. Knows nothing about Godot |
| `extension` | Connects the core with Godot |
| `game` | The Godot project |
| `tools` | Checks and generators |
| `docs` | Manual, this page, and pictures |
