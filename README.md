# Ignition

Build rockets, fly them, land somewhere else. The plan is in [design.md](design.md).

![The first flight](docs/images/first_flight.jpg)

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
| `world/system_map.tscn` | Map of the small Solar System |

| Command | Effect |
|---|---|
| `uv run tools/check.py` | Builds everything, runs all tests, and starts an exported game |
| `uv run tools/check.py --core` | Only the simulation core, a few seconds |
| `uv run scons` | Builds the extension; an open editor takes it over |
| `uv run scons target=template_release` | Extension for exported games |

**To export the game:** *Project, Export, Windows Desktop, Export Project*, without *Export With Debug*. The extension for exported games is
built first by itself. The three files in `.export` belong together: the program, the `.pck` with all pictures and
sounds, and the `.dll`.

**Icon and loading picture** are drawn by two small programs, so their words and colours can be changed there:
`uv run --with pillow tools/icon/make_icon.py game` and `uv run --with pillow tools/splash/make_splash.py game/splash.png`.

![Loading picture](game/splash.png)

## Menus

![Menus](docs/images/menus.jpg)

*Continue* in the main menu loads the newest save game. In the game, Escape opens the pause menu and goes back
one page inside it.

- **Settings, Controls:** click a key, then press the new one on keyboard, mouse or gamepad. Every action has two.
  Red: the same key is used twice in one situation. The tables below show the keys as they are at the beginning.
- **Settings, Picture:** *Low* is about twice as fast as *High*. *Sharpness* helps most.
- **Settings, Game:** sentences of the guide, automatic saving, mouse, size of all texts, shaking of the camera.
- **Save games:** as many as you like with a name; F5 and F9 for one quick save; and three that the game writes by
  itself: before a launch, after a landing, every five minutes, and when you leave. The whole world is saved, with all missions. They can be loaded anywhere:
  on foot, in flight, in orbit, or with a half-built rocket in the hangar.
- F12 saves a picture of the screen. *Settings, Game, Open the folder* shows where everything lies.

## Several missions

![Mission control](docs/images/missions.jpg)

There is one world with one clock. Whatever you leave goes on without you: ships in orbit, crews, people on the Moon,
and old stages until they burn up or hit the ground.

- **Escape, Mission control** lists everything; *Go there* takes over. On the map, click another ship and choose *Go there*.
- **With AP on, a crew flies on alone**, even to the Moon and onto its ground. With AP off it only coasts, and planned burns
  are missed. The clock stops and asks before that, and before a ship reaches the air or the ground.
- You can leave a ship when it has landed or coasts in space, and with AP on at any time above 90 m.
- **Back to before the launch** undoes a flight completely.
- Comma and period change the time on foot and in the hangar too. *Wait for morning* is in the Escape menu at night.

## Flying

A new game begins on foot beside an empty launch pad. Walk into the hall and press F, build or load a rocket, and click *Launch*.
The orange sentence at the top always says what comes next.
**G lets the guide fly**, to orbit and also back; press it again at any time to take over.

| Keys | Effect |
|---|---|
| Space | Next stage. The first press starts the engine |
| W S, A D, Q E | Nose down and up, left and right, roll |
| Shift, Ctrl | More and less thrust |
| Z, X | Full thrust, engines off |
| T | **ATT**: holds the attitude, or lets the vessel turn freely |
| 1, 2, 3 | **AIM**: turns the nose along the flight, against it (for braking), or to the orange ring of the guide |
| G | **AP**: the autopilot steers, throttles and drops stages |
| N | Plans the next step: to the Moon, landing, home |
| L | Landing legs |
| M | Map: path, launch pad and where you will land. Drag to turn, wheel to zoom, double click to bring something to the middle |
| Comma and period | Slower and faster time |
| Right mouse button, wheel | Turn the camera, closer or farther away |
| F | Get out, once the capsule stands still |
| V | View from the crowd at the launch pad, or of the rocket |
| [ and ] | Previous and next person on board. Other crews: *Mission control*, or a click on the map |
| Enter | Finish the mission, after a landing on Earth |
| F5, F9 | Save, load, also in flight |
| Escape | Pause menu: save, load, mission control, back to before the launch, another rocket, the hangar, settings |

![The switches](docs/images/switches.jpg)

The four lamps beside the attitude ball show these switches and can be clicked. Green: on. Amber: on,
because the autopilot uses it. Grey: off. Steering by hand ends AP and AIM; the vessel then holds the
attitude in which you leave it. The AP lamp blinks when the autopilot switches itself off.

By hand: straight up until 700 m, then keep the nose on the ring. Engines off (X) when the guide
says so, wait for the highest point, and burn again until the orbit is round.

### Launch, landing, and home again

![A launch, seen from the crowd](docs/images/launch_view.jpg)

A launch begins with the view over the shoulders of the crowd. Three seconds after the lift-off the game looks at the rocket; **V**
changes the view at any time. *Settings, Game* can begin with the rocket instead.

- **Landed on Earth:** Enter finishes the mission. Everybody who has come down goes home, and you stand at the base again.
  Whoever was left somewhere on Earth: *Mission control, Bring home*.
- **On the Moon or Mars** nobody comes to fetch you. Fly home, or send another ship.
- **After a crash**, wherever it was, the crew comes home hurt. They limp around with crutch and collar and have to skip one flight: it
  counts as soon as something has taken off and its mission has ended. Others fly meanwhile; if nobody is left, volunteers come from the crowd.
  **]** at the base continues as somebody else. *Back to before the launch* undoes it all.

![After a crash](docs/images/hurt.jpg)

### Landing by hand

![Countdown and crater](docs/images/landing.jpg)

When you fall towards a surface, a countdown appears above the speed: **the last moment at which full thrust still stops you**,
about two metres above the ground.

1. Press **2**: the nose turns against the flight. Legs out with **L**.
2. Wait. Beeps count the last seconds. At zero press **Z**.
3. When you are almost still, X, and let the last metres go down gently with Shift and Ctrl.

It includes the fuel that gets lighter, and the air. *Too late* tells the speed at which you will hit the ground. It also warns if
the fuel is not enough or the engine is too weak.

**Craters.** Engines dig into the ground at landings and launches; each one makes the same crater larger. Crashes leave bigger ones, by
speed and by the fuel that was left. They stay forever and are saved. The launch pad, the road and the hall stay whole.

### Building a rocket

![The hangar](docs/images/hangar.jpg)

Walk into the hall at the end of the road and press F, or press Escape and choose *To the hangar*. The orange
sentence says what is still missing. Rockets are saved as files in the folder `rockets` of the user data.

| Mouse and keys | Effect |
|---|---|
| Click a part on the left, then a green ball | Puts it on. Dragging works too. Ctrl keeps another one in the hand |
| Click a part of the rocket | Takes it off, with everything below it |
| Middle click | Takes a copy |
| Right click, Delete | Puts it back; throws it away |
| X | How many go around a tank at once: 1, 2, 3, 4 or 6 |
| Q, E | Turn the part. Shift: put fins, legs and side decouplers at any angle |
| Ctrl+Z, Ctrl+Y | Undo, redo |
| Right mouse button, wheel, W and S | Turn the view, closer, up and down |

**Dock a ship** takes a whole ship from the list into the hand and puts it onto a free docking port, on top or at a side.
Only ships that have a free port themselves are in the list, your own too. Each docked ship keeps its own name, crew,
tanks and stages.

![Green balls and red parts](docs/images/hangar_check.jpg)

**Green balls** show every place where the part in the hand fits; the nearest one pulses. They stay visible in front
of the rocket. The rest of the rocket keeps its place until you let go.

**Red parts** are built wrong: two parts are inside each other, or one hangs in the air. The orange sentence says which.
It is a warning only, you can launch anyway.

**People** shows who can fly: drag a face onto a green ball beside the rocket, or away from there again. You are on board already, behind
thick walls if there are any; all other places stay empty until you fill them. Whoever is hurt or on a mission is not in the list, and volunteers move up.

![Places, bars, somebody else, and two halves](docs/images/people.jpg)

**Plan the flight ...** opens the planner for Mars: when to leave, how much speed that takes, and how much radiation everybody gets. The date goes
along with the rocket.

Stages are arranged automatically; the small arrows change the order. *Balance* shows the centre of mass
(yellow) and where the air pushes (blue): the blue ball belongs below the yellow one.

### To the Moon

![To the Moon and back](docs/images/moon_flight.jpg)

Escape, *Another rocket*, *Heron*. G flies all the way and hands over after the landing: F to get out and
walk, F to get in again, G to fly home. By hand, press N in every orbit for the next step.

### To the Moon with a lander

![To the Moon with a lander](docs/images/apollo.jpg)

Escape, *Another rocket*, *Albatross*. The big ship has three seats, and a lander, *Wren*, on its nose. It
stays in orbit around the Moon, and only *Wren* goes down. **G flies all of it.** It stops once: after the landing, so that
you can walk. F to get in again, then G.

By hand, press N at every step: to the Moon, over into the lander, down; from the ground back to *Albatross*; dock; home.
The lander stays behind at the Moon.

### Long flights

![Stork](docs/images/stork.jpg)

*Stork* is a ship for long distances: a capsule and crew quarters with three places each, docking ports on the nose and at both sides, and the
Osprey engine.

- **Osprey** goes more than twice as far with the same fuel, but only pushes with 20 kN, and does almost nothing in air. Leaving
  an orbit takes several pushes, always at the same place; the autopilot plans and flies them. Period makes the time pass up to 4x during a push.
- **Radiation:** far from Earth everybody collects it, depending on where he sits. In a capsule the limit comes after 20 days, on Mars
  after 67. Behind the walls of crew quarters it is twenty times less. The Moon is no problem in a capsule.
- **Only the capsule lands.** The quarters are dropped before, with everybody who is still in them. Go over in time: click a free place in the
  capsule. The faces in the list of stages show who would stay behind. Perhaps that is what you want: a small space station.
- **Too much of it:** this person is back at the launch pad at once, limps, glows blue, ticks, and skips one flight. The ship flies on, even without
  anybody. Earth and low orbits up to 200 km are safe, and at home the dose goes back to zero.

![Too much radiation](docs/images/radiation.jpg)

### To Mars

![To Mars](docs/images/mars.jpg)

It takes two launches: *Stork* carries the crew and stays in orbit, *Robin* is the lander.

1. Escape, *Another rocket*, *Stork*. **G** flies it into orbit, where it asks for a lander.
2. Escape, *Another rocket*, *Robin*. Choose *Stork* as the target with **Y**, then **G**: it launches at the right moment, drops its
   launcher and docks.
3. Press **U** and steer *Stork*. **G** does the rest: waits for the date, flies to Mars, fills the tank of *Robin*, and lands with it.
   Get out and walk. Back on board, **G** flies up to *Stork* and home.

The whole trip takes about 250 days, and less than a quarter of an hour with fast time.

**The date** decides what it costs. On the map (M), *To Mars ...* opens the planner:

![The planner](docs/images/planner.jpg)

Left: across is the day of departure, upwards the length of the flight. Blue is cheap; the white ring is the best one. Click another
one to choose it. Right: the same flight seen from above; pull the slider to see where Earth, Mars and the ship are on each day.

### Who steers which ship

![Crew, ships and ports](docs/images/crew_panel.jpg)

You are always one person. **The ship in which you sit is the one that you steer**: its name is orange, and only its engines and stages
work. The panel on the left shows it as soon as there is a choice:

- Click a face to continue as this person, or press **[** and **]**. If he sits in another docked ship, you steer that one.
- Click a free place, **+**, and your person goes there. Any other face can be dragged there. That is also how you get into the lander.
- The bar shows the radiation: 100 % is what a person can stand.
- **F** lets the person out that you are at the moment.
- **When a ship comes apart**, everybody stays in his half, and you go along with yours. With a cabin on the lower stage somebody can land it
  again, while the upper one flies on with its autopilot. *Mission control* takes you to the other half.
- *Undock* parts the ships, *Fill* pumps fuel.

### Meeting another ship, and docking

![Docking](docs/images/docking.jpg)

*Swift* is made for it: a docking port, four thruster blocks and gas. Launch one, leave it in orbit, and launch another.

1. Choose the first one as the target: **Y**, or click it on the map, in the picture, or in *Mission control*.
2. **G** does everything: waits for the right moment, launches, finds the way, and docks. Once it is above 90 m, you may go to the hangar meanwhile.
3. By hand: launch when the orange sentence says so. In orbit, N plans the way. Close to the ship, switch the cold gas on with R.

| Keys | Effect |
|---|---|
| P, O | Next docking port of the target, and of your own ship. Or click a port, in the picture or in the panel |
| Y | Next target ship. Everything pink belongs to it: the marks in the picture and on the ball, and the numbers on the left |
| 4 | **AIM**: turns the nose to the target; close to it, port to port |
| R | **RCS**: cold gas thrusters. The blue bar shows the gas that is left |
| Arrow keys | Push left, right, up and down, as you see it on the screen |
| Page up, page down | Push away from you, towards you |
| U | Docked ships: undock, steer the other one, or send everybody into one of them |

Pink corners mark the two ports that will meet. If you choose none, the game takes the best ones. If you do, the autopilot goes to exactly
those, and only they pull together.

Approach slower than 1 m/s. From about one metre on, magnets do the rest. Two docked ships are one: only the engines and stages
of the one that you steer work, until you undock.

**Fuel** goes through the ports: the panel on the left shows the tanks of all docked ships. *Fill* pumps fuel into one of
them from all others.

### Planning burns

On the map (M), click the path to add a burn. Pull its arrows: green forward and backward, purple
sideways, blue outward and inward. The farther you pull, the faster it changes. Drag the burn itself
to another moment, or type numbers. Buttons plan the way to the Moon, home, or a round orbit. A click chooses a planet, a moon or a
ship and shows what can be done with it. **A double click, or *Centre here*, brings it to the middle.** Tab goes between your ship and the planet around
which it flies. Around a ship, up is away from the ground, so that you see your path from the side; at the launch the map begins like that.

![The map during a launch](docs/images/map_launch.jpg)

## The people

![The people of the agency](docs/images/residents.jpg)

![Watching a launch](docs/images/spectators.jpg)

About forty people walk around while the launch pad is empty. They wave when you come close, gather in front of a rocket as soon as one stands
there, wave when somebody gets in, and cheer when it starts. Whoever stands too close is blown away, rolls over the sand, gets up black with soot, and cheers again. **Nobody is ever
hurt.** It can happen to you too. The man in the dark suit is Wernher von Braun; he never flies, except with the exhaust.

![Words above their heads](docs/images/balloons.jpg)

When they wave, they often have something to say. *Settings, Game, Speech balloons* turns that off. To change it, open `world/first_flight.tscn` in the
editor and select **LaunchSite/People**:

| Property | Meaning |
|---|---|
| Shared Phrases | What everybody can say: a resource with lists for waving, a launch, a crash, somebody who glows, and after being blown away |
| Own Phrases | Name of a character and a resource of his own. Lists that are empty there use his lines for waving |
| Speech Chance | Of each wave: 0 never, 1 always |
| Balloon Seconds, Balloon Reach | How long a balloon stays, and from how far away it is shown |
| Wave Pause | At least and at most so many seconds until the same person waves at you again |

While the game runs from the editor, the same values can be changed in the *Remote* scene tree and take effect at once.

## On the first planet

![From the beach to far away](docs/images/nature.jpg)


| Keys | Effect |
|---|---|
| 1 to 9 | Beach, sunset, above the coast, mountains, orbit, far away, above the Moon, canyon on Mars, forest |
| F5, F9 | Save, load |
| W A S D, Shift, Ctrl | Move, up, down. The speed grows with the height |
| Alt | Five times faster |
| Right mouse button | Look around |
| Comma and period | Slower and faster time |

In the editor, select `World` and change latitude, longitude, altitude or time to look at any other place.

### On foot

Press Enter near the ground, and Enter again to fly.

| Keys | Effect |
|---|---|
| W A S D, mouse | Walk, look around |
| Shift | Run |
| Space | Jump; hold it in the air for the jetpack |
| [ and ] | At the base: continue as somebody else. Or stand in front of him and press F |
| Tab, held | The mouse pointer, for a click on a face |
| V | Through the eyes, or from behind |
| Mouse wheel | Camera closer or farther away |
| Escape | Frees the mouse; click to take it back |

## Editing a planet

Select `World` in `world/first_planet.tscn`. In the toolbar above the 3D view:

- Choose *Place: Crater* (or another object) and click on the ground. Change size and height in the inspector.
- Drag the round handle to move an object. Delete removes it, Ctrl+Z undoes.
- *Go here* moves you to the middle of the view; *Ground*, *1 km* and *Orbit* change the height.

Ctrl+S saves the planet too. Rocks and plants are the `things` of the terrain; their rules are in
`game/world/nature/rules`. Continents, mountains and dunes are the `layers` of its terrain, in
`game/bodies/home_system.tres`.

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
