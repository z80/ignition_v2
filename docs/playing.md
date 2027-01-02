# How to play

Everything about flying, building and living with the consequences. What the game is about: [Ignition](../README.md).

- [On foot](#on-foot)
- [Building a rocket](#building-a-rocket)
- [Flying](#flying): [jet landings and brake chutes](#landing-a-jet-with-brake-chutes), launch, landing, the Moon, Mars, docking, burns
- [Several missions](#several-missions)
- [The people](#the-people), [the animals](#the-animals), [places to visit](#places-to-visit)
- [Menus, settings and saved games](#menus)

## On foot

| Keys | Effect |
|---|---|
| W A S D, mouse | Walk, look around |
| Shift | Run |
| Space | Jump. On the Moon it carries much higher. On Phobos and Deimos, tap for a short hop; use Run + Space for a long leap. |
| [ and ] | At the base: continue as somebody else. Or stand in front of him and press F |
| T / Pad Y | Talk to the person in the centre of the view, within 5 m. Press again for another line. |
| Tab, held | The mouse pointer, for a click on a face |
| V | Through the eyes, or from behind |
| H | Select or clear the home base as a surface destination |
| K | Open Destinations and manage named locations |
| Mouse wheel | Camera closer or farther away |
| Escape | Frees the mouse; click to take it back |

## Building a rocket

![The hangar](images/hangar.jpg)

Walk into the hall at the end of the road and press F. From a flight: Escape, *To the base*, and you stand at its door. The orange
sentence says what is still missing. Rockets are saved as files in the folder `rockets` of the user data.

| Mouse and keys | Effect |
|---|---|
| Click a part on the left, then a green ball | Puts it on. Dragging works too. Ctrl keeps another one in the hand |
| Click a part of the rocket | Takes it off, with everything below it |
| Middle click | Takes a copy |
| Right click, Delete | Puts it back; throws it away |
| H | Switch between upright and horizontal building. The pad stays upright |
| B | Mirror across the centre plane, or return to single placement |
| X | Radial placement: 1, 2, 3, 4 or 6 around a tank |
| Q, E | Turn the part. Shift: put wings, fins, legs and side decouplers at any angle |
| Ctrl+Z, Ctrl+Y | Undo, redo |
| Right drag, wheel | Orbit, zoom |
| W / S, Shift + wheel, middle drag | Move the pivot up/down, or towards the nose/tail in horizontal view |
| F | Focus on the part under the pointer |
| Home | Fit the whole rocket and resume automatic framing |

Panning, zooming or focusing keeps your view on that section while you build. Orbiting alone does not turn off automatic framing.

**Wings.** Choose *Air*, pick a wing and open **Shape**. Drag a slider or type a number on the left.
Half-span is the length of one side from the tank wall. Chord is the front-to-back width. Positive dihedral raises the tips;
positive incidence raises the leading edge. A delta with a tip of 0% ends in a point. The area, mass and price shown are for one wing.

- **Swept wing:** set a negative leading-edge sweep for forward sweep.
- **Double delta:** adjust both leading-edge sweeps and **Break at**. The rear edge stays straight. The editor limits inner sweep to keep a positive chord at the break.
- **Cranked arrow:** adjust the leading-edge sweeps, tip chord and **Break / root** (chord at the break as a percentage of root chord).
- **Compound taper:** place the break and set its chord to taper the inboard and outboard portions differently along a common mid-chord sweep.
- **Elliptical wing:** blend a straight taper into a rounded ellipse with **Ellipticity**. A zero tip chord gives a closed point.
- **Ogival delta:** change **Curvature** to bow the leading edge. Zero curvature gives a straight edge.

On any wing, open **Profile**. **Straight** uses one dihedral angle. **Gull** rises to a bend and then slopes down; **Inverted gull** drops first and then rises. Both angle fields are positive magnitudes. Set the outer angle to zero for level tips. **Bend at** is independent of the sweep break. Half-span is measured along the unfolded wing. One **Controls** assignment operates the whole selected trailing edge, including across a bend.

Press **H** for horizontal building. **Mirror** turns on automatically. Click the side of a tank to fit a pair. Click a mounted wing to edit it again.
**Apply in place** keeps both mounts; clicking another wall moves them. Right click or **Cancel** restores the old pair.
Wings start fixed. Open **Controls** to give the trailing edge a steering role.

![Editing both wings in the hangar](images/wing_editor.jpg)

**Horizontal construction.** The nose points towards the door. Mirror puts a copy on the opposite side **at the same height**;
radial 2x puts it half a turn round the tank instead. A centreline mount, for example a vertical tail, stays single in Mirror.
Branches are reflected with their children. Attach a tank to one of two mirrored side decouplers to fit both tanks at once.
The view is remembered in the saved design. A cockpit with wheeled gear starts on the runway. Other vehicles still launch vertically from the pad.

Hover over a mounted wing in horizontal view. Drag the centre tip handle to change span, or hold **Shift** before dragging it
to change dihedral. On a gull profile, hold **Shift** for separate inner and outer angles. The other handles adjust root chord, tip size, break position and sweep where the pattern allows. Right click to cancel a
drag. Releasing the handle commits one edit for the whole pair; **Ctrl+Z** undoes it. For numeric dimensions, click the skin
away from the handles. Use **F** to move closer and **Home** to frame the whole vehicle.

![Horizontal construction with the span handle highlighted](images/horizontal_hangar.jpg)

**Control surfaces.** Pick a wing under *Air* or click an installed one. In **Controls**, choose one role per half-wing:

- **Aileron:** put a mirrored pair towards the tips. One goes up while the other goes down to roll.
- **Elevator:** use a horizontal tail pair. Both edges move together to pitch the nose.
- **Rudder:** use a vertical tail on the centreline to turn the nose left or right.
- **Elevon:** combine pitch and roll on one mirrored pair, for example on a delta.

**Span start** and **Span end** run from root to tip. **Chord depth** measures forward from the trailing edge as a percentage of the local chord. **Travel** limits movement in either direction. **Trim** offsets the resting angle; positive trim lowers the trailing edge of a normally mounted horizontal wing. Trim and mixed commands share the same travel limit. Apply the edit to see both sides in teal.

![Assigning an aileron to the tapered wing pair](images/aircraft_controls.jpg)

**Wind tunnel.** In horizontal view, put down the part in your hand. Hold **Pitch**, **Roll** or **Yaw** on the right to test nose up, right wing down or nose left. Hold **Shift** as you press to reverse. Release to return to trim. A positive response means the surfaces turn the vehicle the way you asked. A value near zero means very little steering effect. In flight use the usual pitch, roll and yaw keys. The surfaces need airflow to steer.

With **Balance** on, yellow marks the centre of mass and blue the pitch neutral point. Yellow ahead of blue means a small nose-up disturbance tends to bring the nose down. Check the pitch moment separately: **can balance** means the elevators or elevons have enough range to cancel it, not that the vehicle is already trimmed. Check yaw and roll for a restoring response to sideslip. Drag **Fuel** towards empty to see how balance changes without changing your design.

![Roll response with full tanks](images/aircraft_tunnel.jpg)

This is one test at 40 m/s in sea-level air and 5° angle of attack, without engine thrust or steering assistance. It does not guarantee takeoff, level flight or recovery from a stall. The aircraft checklist checks installed parts; it cannot certify that the plane will fly.

**Try a plane.** In the hangar choose **Open → Skylark**. You can pick up any part and change it. Choose **To the runway** to start facing north on the marked strip next to the hangar. The cockpit has no reaction wheels. Attitude hold starts off, and the rocket autopilot does not fly the plane.

![Skylark and the landing gear catalogue](images/skylark_hangar.jpg)

- **Take off:** press **Space** once. Use small taps of **A/D** to steer. With the supplied trim, let the speed build to about 36 m/s; the nose should lift by itself. Avoid holding full elevator.
- **Fly:** **W/S** pitch down/up, **Q/E** roll left/right, **A/D** control the rudder. Use **Shift/Ctrl** to raise/lower power, **Z** for full power and **X** to cut it. The camera follows your heading. The upper right shows heading, bank, angle of attack and height above the terrain.
- **Return:** the ground rises to the northeast. For a left circuit, climb clear, turn west, fly south past the hangar, then turn left again to line up from the south on heading 000°. Aim for about 35–36 m/s on final. Ease the nose up to slow the descent, level the wings, cut power and hold **B** to brake after touchdown. Use **F** once stopped to get out.

![Skylark climbing clear of the runway](images/skylark_climb.jpg)

**Build your own.** Start with the cockpit in *Cabins*. The tractor propeller in *Engines* attaches to the front. The fuel fuselage in *Tanks* goes behind it and the tail cone in *Air* closes the rear. Fit the wings and controls, then choose *Landing*. Mount the steerable nose gear underneath the cockpit. Mirror the main legs 45° below the fuselage sides, just aft of the yellow mass marker. Check that all three wheels reach the same ground plane and the propeller has clearance. Try both full and low fuel in the wind tunnel.

**Try a jet.** Choose **Open → Peregrine → To the runway**. This is a quicker aircraft than Skylark. The right-hand panel shows Mach number, afterburner state, wheel position and brake chute status when fitted.

![Peregrine above the hills with the afterburner active](images/peregrine_supersonic.jpg)

- **Take off:** press **Space**, then **J** to arm the afterburner. Keep straight with small taps of **A/D**. At about 55–60 m/s start easing the nose up with **S**. Release as the nose rises. Once clear of the ground, press **L** to retract the wheels.
- **Accelerate:** climb clear of the hills before levelling off. Use small taps of **W/S** to control pitch and **Q/E** to keep the wings level. Mach 1 is the speed of sound. Leave the gear up and the afterburner active for the high-speed run.
- **Save fuel:** press **J** again to disarm. Below 85% throttle an armed afterburner goes idle; increasing power lights it again. **X** cuts power and disarms it.
- **Land:** lower the wheels, press **C** to deploy the brake chute and hold **B** on the ground. See [Landing a jet with brake chutes](#landing-a-jet-with-brake-chutes) for timing and stopping distances.

**Compare power in the hangar.** Under **Stages**, compare **Dry** (afterburner off) with **Boost** (on). Both start at full throttle at rest in sea-level air. **Thrust / weight** compares engine push with the aircraft's weight; **Fuel flow** is kilograms used each second. Drag **Fuel** in the wind tunnel to preview how lighter tanks raise thrust / weight but shorten endurance. Empty tanks give no thrust. This doesn't change launch fuel or predict range in flight.

### Progressive flight controls

**Tap for a correction, hold for a turn.** The control surfaces start moving immediately. A short press moves them only partway. For example, a 50 ms **S** tap from trim moves Peregrine’s elevator about 5° at approach speed. That is the elevator angle, not how far the nose will rise. At high speed the jet limits travel automatically.

**Release before reaching the bank you want.** The wings keep rolling briefly while the ailerons or elevons return to trim. To arrest a turn, tap the opposite key. It cancels the old deflection faster than simply letting go. On the Ravens, pitch and roll share the elevons. If the aircraft will not roll as quickly during a pull, ease off the elevator a little.

**Press T for attitude hold (ATT).** You can still steer. For example, when you roll, ATT continues to steady pitch and yaw. Release the key and ATT tries to keep the new attitude instead of returning to the old one. It does not hold height, airspeed or course. Watch the descent rate and adjust power on approach. Press **T** again for unassisted flight.

In full-fuel approach tests, Raven rolled another 22° after a half-second input with ATT off, versus about 5° with ATT on. ATT also reduced the peak roll rate. [Compare all five aircraft](../design.md#a125--comparative-flights-complete).

Saving partway through a movement preserves the hinge positions, not the held keys. On reload, the surfaces move from those positions towards trim or the next control command.

### Jet intakes

**Choose an intake.** Under **Engines**, mount the SI-1, SI-2, SI-3 or SI-4 on a tank wall. The circular intakes fit either a wall or the free front socket of a turbojet. For a nacelle, put the turbojet on the wall first, then snap the intake to its nose. On the new Peregrine, remove the mirrored SI-1 pair before trying a single adjustable intake on top of the fuselage just behind the cockpit. No ductwork is needed.

**Size for one running jet.** Each row shows a complete installation supplying one unit. Mass and price are totals for the listed parts. Power is at sea level and rest, before afterburner. Full air supply does not always mean full static power.

| Installation | Mass | Price | Static power | Mach cutoff | Choose it for |
|---|---:|---:|---:|---:|---|
| Two SI-1 side intakes | 30 kg | 80 | 100% | 2.2 | General use; one survivor still gives half supply |
| Two SI-2 supersonic ramps | 44 kg | 170 | 94% | 3.0 | Better thrust than SI-1 by Mach 1.3 |
| Four SI-3 recessed ducts | 32 kg | 100 | 100% | 1.6 | Low drag; three survivors still give 75% supply |
| One SI-4 heavy scoop | 30 kg | 80 | 100% | 2.2 | Clear fuselage sides; no backup if it fails |
| One standard intake | 45 kg | 100 | 100% | 2.2 | Simple circular inlet |
| One fixed shock cone | 75 kg | 220 | 95% | 2.8 | Higher cutoff than the standard inlet |
| One adjustable cone | 160 kg | 650 | 90% | 3.6 | Highest cutoff and automatic bypass |

![Stock jet intake installations: Peregrine, Raven and Raven Mk II](images/intake-stock.jpg)

**Stock jets.** Peregrine uses two mirrored SI-1s just behind the cockpit. Raven and Raven Mk II each use one adjustable cone per engine and no fuselage scoops. Open a new ready-made jet to try these layouts; existing saved aircraft keep their original parts. The photo shows the intake layout before the Peregrine fin and chute pods moved aft.

**Open → Peregrine Mk II** to fly the single-intake version. It keeps the original’s weight, afterburner, airbrakes and twin chute pods. The low scoop sits behind the steerable nose wheel. It flies at nearly the same speed as the original, but losing its only scoop means losing all thrust. The original still has half thrust if it loses one scoop. Both jets crossed a 14 cm stone on level soil in testing. The Mk II has only 24 cm under the scoop with the gear fully compressed on level ground, so avoid rocks and sharp rises. [Flight and landing comparison](../design.md#a1111--peregrine-comparison-and-balance-complete).

![Peregrine Mk II and its chin intake](images/peregrine-mk-ii.jpg)

**SI-2 supersonic ramp:** choose a pair for sustained high-speed flight. Two ramps supply one jet fully but deliver 94% of normal thrust at rest. They beat paired SI-1s for thrust by Mach 1.3. The plates move automatically from Mach 1 to Mach 2.2. Try the **Jet preview** slider to see them move.

To try them on Peregrine, remove the SI-1 pair. Turn on **Mirror** and place the SI-2s just behind the cockpit, 30° above the sides and 4.40 m forward of the tank’s aft socket. This keeps the longer housings clear of the wing roots. [See the installation and flight comparison](../design.md#a1112--si-2-supersonic-ramp-complete).

**SI-3 recessed duct:** choose four for a low-profile installation. On Peregrine, remove the SI-1s, enable **Mirror** and place two pairs at the 4.60 m station, one 30° above the sides and one 30° below. Four supply full static power; losing one leaves 75%. They add less drag than the SI-1s, but deliver less thrust as speed builds. Recovery falls above Mach 1 and reaches zero at Mach 1.6. [See the fit and drag comparison](../design.md#a1113--si-3-recessed-duct-complete).

**SI-4 heavy scoop:** one SI-4 replaces two SI-1s at the same mass, cost and rated power. Mount it on the centreline behind the nose wheel to keep the sides free. Check ground clearance before landing off the runway. Losing the only SI-4 stops thrust; a pair of SI-1s offers redundancy.

**Sharing and mixing.** A nose intake belongs to its own jet. Other running jets on the same craft share the wall supply; air never crosses docking ports. Each SI-1 or SI-2 supplies half a unit, each SI-3 a quarter and each SI-4 a full unit. Extra capacity adds mass and drag without multiplying power. Different types blend their recovery according to capacity, so the whole installation does not inherit the fastest part’s performance.

**Try a mixed fit.** Remove Peregrine’s side scoops. With Mirror on, place two SI-3s at the 4.60 m station, 30° below the sides. Turn Mirror off and put one SI-2 on top at 4.40 m. Expect 100% supply and 38.8 kN dry static thrust. Above Mach 1.6 only the ramp contributes thrust. Losing one duct leaves 75% supply; losing the ramp instead leaves 50%. [Compare the five tested layouts](../design.md#a1114--final-regressions-and-guides-complete).

The original **Jet fuselage** still has built-in scoops. Installing any separate intake replaces that supply. If an older custom jet has neither this fuselage nor any intake hardware, fit an intake before flying. A Mach cutoff is not a guaranteed top speed.

In **Stages → Jet preview**, drag **Mach** and altitude to compare power and endurance without changing the wind tunnel or launch conditions. Check **Capacity** against **Demand**: each running jet needs one unit. **Recovery** shows how much power the intakes deliver at that Mach before altitude and boost are applied. It can rise above 1.00× as speed builds. **Intake cutoff** means the inlets have reached their speed limit, not that parts are missing.

Under power, the flight panel shows **Intake air · LOW** with the remaining supply percentage or **NO SUPPLY** if none remains. The warning clears when you cut throttle or have full supply again. Cutting power hides the warning; it does not repair a lost intake. Saving and reloading the flight preserves the damage, not just the original blueprint.

**If a scoop fails:** with one SI-1 left, Peregrine can still turn and fly level in the tested conditions, but it cannot sustain Mach 1 on dry thrust. Leave more room to accelerate and line up early. With no air supply the jet cannot produce thrust. Keep the airbrakes and chute stowed until the landing area is within gliding reach.

Watch the adjustable spike slide aft between Mach 1.2 and 3.2. Bypass works automatically; **J** still controls only the afterburner.

**Build your own jet.** Start with the *Jet cockpit* in *Cabins*, add the *Clean jet fuselage* from *Tanks* and mount the *Turbojet* from *Engines* at the rear. Enable **Mirror** and fit an SI-1 on the side just behind the cockpit, ahead of the wing roots. Confirm **100%** supply in Stages. The *Afterburner* snaps onto the nozzle and is optional. It gives 55% more thrust but uses 2.4 times as much fuel. Use the same landing gear and control roles as on Skylark. The *Swept wing* in *Air* has a thin, sharp section: drag its front tip for leading-edge sweep and its rear tip for tip chord. Recheck balance when adding or removing the afterburner.

**Fit brake chutes.** With a centreline engine, keep the exhaust clear. Use *Landing → Brake chute pod* and mirror a pair on the upper sides of the fuselage, clear of the fin. A lone side pod pulls the aircraft off course. With twin engines and a free centreline tail, replace the plain cone with *Air → Brake chute tail cone*. Leave a clear path behind each hatch.

![Peregrine’s mirrored pods and the two Ravens’ centreline tail cones](images/brake-chute-stock.jpg)

**Dock a ship** takes a whole ship from the list into the hand and puts it onto a free docking port, on top or at a side.
Only ships that have a free port themselves are in the list, your own too. Each docked ship keeps its own name, crew,
tanks and stages.

![Green balls and red parts](images/hangar_check.jpg)

**Green balls** show every place where the part in the hand fits; the nearest one pulses. They stay visible in front
of the rocket. The rest of the rocket keeps its place until you let go.

**Red parts** are built wrong: two parts are inside each other, or one hangs in the air. The orange sentence says which.
It is a warning only, you can launch anyway.

**People** shows who can fly: drag a face onto a green ball beside the rocket, or away from there again. You are on board already, behind
thick walls if there are any; all other places stay empty until you fill them. Whoever is hurt or on a mission is not in the list, and volunteers move up.

![Places, bars, somebody else, and two halves](images/people.jpg)

**Mission planner** compares departure dates, flight times, Δv and radiation exposure for the people on board. **Accept plan** sends the dates and destination along with the rocket. The hangar assumes a parking orbit. Check the route again after launch, especially after docking a lander.

Stages are arranged automatically; the small arrows change the order. *Balance* shows the centre of mass
(yellow) and where the air pushes (blue): the blue ball belongs below the yellow one.

## Flying

**Finding home.** Press **H** on foot or in flight to select the centre of the base, between the pad and the hangar. Press it again to clear the destination. The cyan square on a stem marks home; an arrow points to it when it is off screen. The lower-right readout gives surface distance and bearing clockwise from north. The flag and arrow dim when the planet blocks your view. They still point directly at the destination. To fly there, follow the cyan symbol on the attitude ball along the surface rather than diving towards the dim flag. At the destination the bearing is undefined and shown as a dash.

Each vehicle and the on-foot view remember separate selections, including across saves. Guidance appears only when you are at the selected planet or moon. **H** does not steer, change your pink vessel target or affect docking. Rebind it under *Settings → Controls → Navigation*. In the hangar, **H** still switches the editor view.

**Destinations (K).** On foot or in flight, choose a planet and a place, then press **Select** or double-click the name. **Clear destination** stops guidance without deleting the place. **Mark current location** records the point on the surface beneath you at the moment you click. Give it a name and press **Save**. Select it whenever you want to return. Only your own locations can be renamed or deleted. Deleting one clears it from everyone’s guidance. A new game starts with just Home base.

**Places on the map.** Press **K**, choose a planet and a known location, then use **Show on map** to inspect it without changing your destination. Click a flag for **Set destination** or **Clear destination**. Double-click to centre on it. Zoom with the wheel; drag to stop following the point as the planet rotates. The far side hides its flags. K also opens the list from the map.

A selected destination on another planet is marked on that body when it is visible on the orbital map. Plan your own transfer as usual. Surface distance and bearing resume when you reach that planet. Your vessel target, docking ports and autopilot stay independent.

**Discovering villages.** Walk within 170 m of the centre or fly within 1 km of it while less than 1 km above local ground. A first visit adds the village to **K → Discovered** for everyone in this save. Select its name to navigate back. Discovering a village does not replace your current destination. Looking at the map, parking on the runway or flying in orbit does not reveal villages.

The window pauses the simulation by default. Escape cancels an edit or closes the window. With pausing disabled, the world continues moving while you type, but typing does not control the vehicle. Rebind **K** under *Settings → Controls → Navigation*.


A new game begins on foot beside an empty launch pad. Walk into the hall and press F, build or load a rocket, and click *Launch*.
The orange sentence at the top always says what comes next.
**G lets the guide fly**, to orbit and also back; press it again at any time to take over.

| Keys | Effect |
|---|---|
| Space | Next stage. The first press starts the engine |
| B | Hold to extend fitted airbrakes and apply wheel brakes on contact. Release to retract the panels and free the wheels |
| C | [Deploy all fitted brake chutes](#landing-a-jet-with-brake-chutes). Press again to retract for a go-around |
| W S, A D, Q E | Nose down and up, left and right, roll |
| Shift, Ctrl | More and less thrust |
| Z, X | Full thrust, engines off |
| T | **ATT**: holds the attitude, or lets the vessel turn freely. [How ATT works on aircraft](#progressive-flight-controls) |
| 1, 2, 3 | **AIM**: turns the nose along the flight, against it (for braking), or to the orange ring of the guide |
| G | **AP**: rocket autopilot steers, throttles and drops stages |
| N | **Plan next manoeuvre**: honour the accepted dates or find the nearest feasible departure. Does not fly the ship. |
| J | Arm or disarm fitted afterburners; active at 85% throttle and above |
| L | Landing legs or jet cockpit wheels |
| M | Map: path, launch pad and where you will land. Drag to turn, wheel to zoom, double click to bring something to the middle |
| Comma and period | Slower and faster time, up to 1,000,000× on a clear coast |
| Right mouse button, wheel | Turn the camera, closer or farther away |
| Tab, held in flight | Hover over a part of your vehicle to inspect it. On the map, Tab still changes focus. |
| F | Get out, once the capsule stands still |
| V | Cycle through the surface camera, free camera and launch crowd (near the pad only) |
| [ and ] | Previous and next person on board |
| \ | Next ship with a crew, at any moment, also during a launch. Or *Mission control*, or a click on the map |
| Enter | Finish the mission, after a landing on Earth |
| F5, F9 | Save, load, also in flight |
| Escape | Pause menu: save, load, mission control, back to before the launch, another rocket, the hangar, settings |

![The switches](images/switches.jpg)

The four lamps beside the attitude ball show these switches and can be clicked. Green: on. Amber: on,
because the autopilot uses it. Grey: off. Steering by hand ends AP and AIM; the vessel then holds the
attitude in which you leave it. The AP lamp blinks when the autopilot switches itself off.

By hand: straight up until 700 m, then keep the nose on the ring. Engines off (X) when the guide
says so, wait for the highest point, and burn again until the orbit is round.

### Landing a jet with brake chutes

**Airbrakes.** Both Peregrine variants carry twin panels. Both Ravens carry four. Skylark and older saved designs do not gain airbrakes automatically. Tap **B** to adjust your speed before deploying the chute. Hold for one second to open fully. Release to close over 1.5 seconds, or press again to reverse partway. The orange percentage shows panel travel. Wheel brakes release immediately. Rebind both together under *Settings → Controls → In flight → Hold airbrakes / wheel brakes*.

**Press C once to deploy. Hold B after touchdown to finish the stop.** The chute slows you most at high speed. It does not replace the wheel brakes, and it does not open automatically.

1. **Line up.** Use **L** to lower the wheels and check for **DOWN**. Level the wings. Try about 60 m/s for either Peregrine. For the Ravens, try 72 m/s with full tanks or about 65 m/s at quarter fuel. Leave room for the flare and rollout. Cut power with **X** and ease the nose up with **S** to slow the descent. A light Peregrine needs less back pressure or it may float down the runway.
2. **Deploy.** For your first landing, press **C** at touchdown. On a short field you can deploy just before touchdown if the strip is within reach. Opening takes one second. Deploying too early can leave you short of the runway.
3. **Brake and wait.** Hold **B** until **Parked**. The chute gathers and the hatch closes automatically. Wait one second for **READY**. You can use the same pack again without getting out or visiting the hangar.

![The brake chute row below Wheels shows opening progress, an open canopy and automatic repacking](images/brake-chute-hud.png)

**Taking off again?** Check fuel and how much runway is left. Taxi back to the start if you need the full strip. Once the chute reads **READY**, release **B** and press **Space** to take off from parked. Use **J** for afterburner if needed. Fly a circuit and press **C** again on the next landing.

**Going around?** Decide early. Release **B**, keep the wings level and ease the nose up as power builds. If the chute is **OPENING** or **OPEN**, press **C** again to retract it and use **Z** for full power. **J** arms the afterburner if needed. You may lose height before climbing. A retracted chute is **SPENT** until you stop and it repacks, so plan the next landing for wheel brakes alone. Loading a save does not refill a spent pack.

**No chute row?** Check the design. Both Peregrine variants have two shoulder pods operated by one key. Both Ravens have a single tail pack. Skylark and older saved jets do not gain chutes automatically. To rebind **C**, go to *Settings → Controls → In flight → Deploy / retract brake chute*.

**Chute won't open?** Check the HUD. **TOO FAST** means slow down first; the limit depends on air density and is about 90 m/s at sea level. **TOO SLOW** means airspeed is below 5 m/s. **THIN AIR** means the air is not dense enough. A blocked attempt doesn't use the pack.

**How much room?** These are game measurements from first wheel contact to parking, with the chute deployed at touchdown and **B** held. They do not include the distance flown during the flare. Leave extra room for a late touchdown or bounce.

| Aircraft | Full fuel | Quarter fuel |
|---|---:|---:|
| Peregrine | 164 m | 138 m |
| Peregrine Mk II | 164 m | 137 m |
| Raven | 172 m | 145 m |
| Raven Mk II | 179 m | 153 m |

The test pilot used the approach speeds above, starting aligned with the strip and with ATT off. [Runway and go-around results](../design.md#a126--runway-and-recovery-complete). Off the runway, look for a flat, clear stretch. A chute cannot protect the gear from large rocks or a hard touchdown.

**Older jets without airbrakes.** For comparison, these A9 measurements started at 50 m/s with all three wheels already on the level runway, including chute opening time:

| Stock jet | Wheels only | Chute only | Both together |
|---|---:|---:|---:|
| Peregrine | 243 m | 418 m | 145 m |
| Raven | 233 m | 455 m | 145 m |
| Raven Mk II | 231 m | 453 m | 145 m |

These older ground rolls do not predict how much runway the new jets need. [A9 test conditions and full results](../design.md#a96--flight-tests-and-braking-balance-complete).

### Launch, landing, and home again

![A launch, seen from the crowd](images/launch_view.jpg)

A launch begins with the view over the shoulders of the crowd. Three seconds after lift-off the game looks at the rocket.
*Settings, Game* can begin with the rocket instead.

Press **V** to switch from the surface camera to the free camera. **Right-drag** to orbit the ship in any direction,
even over its poles. The view stays put as the ship rolls or you leave the planet. **Middle-drag** to move the ship
aside so you can see a planet behind it. The wheel still zooms. Press **V** again for the crowd within 5 km of the pad,
or to return to the surface camera farther away.

For long waits in orbit or between planets, **period** now goes two steps beyond 100,000×: **500,000×** and **1,000,000×**.
The clock slows as you approach a burn or encounter, and other crews can still limit how fast it runs.

- **Landed on Earth:** Enter finishes the mission. Everybody who has come down goes home, and you stand at the base again.
  Whoever was left somewhere on Earth: *Mission control, Bring home*.
- **On the Moon or Mars** nobody comes to fetch you. Fly home, or send another ship.
- **After a crash**, wherever it was, the crew comes home hurt. They limp around with crutch and collar and have to skip one flight: it
  counts as soon as something has taken off and its mission has ended. Others fly meanwhile; if nobody is left, volunteers come from the crowd.
  **]** at the base continues as somebody else. *Back to before the launch* undoes it all.

![After a crash](images/hurt.jpg)

### Heat and breakup

For reentry, put a heat shield below the capsule and fly with the shield facing the oncoming air. If you turn sideways, the capsule can heat up even with the shield attached. In a fast aircraft, slow down or climb into thinner air if a part gets too hot.

Hold **Tab** in the vehicle view and point at a part for a quarter of a second. The card shows the part name, current mass including fuel, and its temperature and failure limit in °C. The arrow shows whether it is heating, steady or cooling. The colour and bar show how close **that part** is to its own limit. Let go of Tab to dismiss it. The flight keeps running.

The glow is exaggerated for the small solar system. Wind-facing surfaces can brighten quickly, but a hot part can also keep glowing after the plasma disappears. Heat shields shed sparks during intense heating and keep their charred appearance after cooling. This does not consume mass or reduce their protection.

**HEAT** shows the part closest to failure and its current and maximum temperatures in degrees Celsius. Yellow starts at 70% of the way to the limit, orange at 85%. At 95% the warning flashes and time returns to normal. At 100% the part is lost immediately.

Pieces that are no longer attached fly separately. A tank with fuel can blast them apart. If your seat is destroyed, you continue as another surviving crew member if one is available, even in a separated piece. Otherwise you return to base.

### Landing by hand

![Countdown and crater](images/landing.jpg)

When you fall towards a surface, a countdown appears above the speed: **the last moment at which full thrust still stops you**,
about two metres above the ground.

1. Press **2**: the nose turns against the flight. Legs out with **L**.
2. Wait. Beeps count the last seconds. At zero press **Z**.
3. When you are almost still, X, and let the last metres go down gently with Shift and Ctrl.

It includes the fuel that gets lighter, and the air. *Too late* tells the speed at which you will hit the ground. It also warns if
the fuel is not enough or the engine is too weak.

**Craters.** Engines dig into the ground at landings and launches; each one makes the same crater larger. Crashes leave bigger ones, by
speed and by the fuel that was left. They stay forever and are saved. The launch pad, the road and the hall stay whole.

### Into the sea

![A dive, an engine under water, a splashdown](images/sea.jpg)

- **Water is hard for whoever is fast.** More than 15 m/s straight down, or 50 m/s along the surface, and nothing is left of the ship. A parachute
  brings a capsule down with about 7 m/s: it floats, nose up, and Enter ends the mission. Long stages lie down on their side.
- **An engine goes on under water**, since a rocket brings its own oxygen. But the water presses against it: the deeper, the less thrust. So nobody
  gets much deeper than about 50 m, and without thrust the ship comes up again.

### To the Moon

![To the Moon and back](images/moon_flight.jpg)

Escape, *Another rocket*, *Heron*. G flies all the way and hands over after the landing: F to get out and
walk, F to get in again, G to fly home. By hand, press N in every orbit for the next step.

### To the Moon with a lander

![To the Moon with a lander](images/apollo.jpg)

Escape, *Another rocket*, *Albatross*. The big ship has three seats, and a lander, *Wren*, on its nose. It
stays in orbit around the Moon, and only *Wren* goes down. **G flies all of it.** It stops once: after the landing, so that
you can walk. F to get in again, then G.

By hand, press N at every step: to the Moon, over into the lander, down; from the ground back to *Albatross*; dock; home.
The lander stays behind at the Moon.

### Long flights

![Stork](images/stork.jpg)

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

![Too much radiation](images/radiation.jpg)

### To Mars

![To Mars](images/mars.jpg)

It takes two launches: *Stork* carries the crew and stays in orbit, *Robin* is the lander.

1. Escape, *Another rocket*, *Stork*. **G** flies it into orbit, where it asks for a lander.
2. Escape, *Another rocket*, *Robin*. Choose *Stork* as the target with **Y**, then **G**: it launches at the right moment, drops its
   launcher and docks.
3. Press **U** and steer *Stork*. **G** does the rest: waits for the date, flies to Mars, fills the tank of *Robin*, and lands with it.
   Get out and walk. Back on board, **G** flies up to *Stork* and home.

**Flying by hand?** In Earth orbit, open **M**, choose Mars and click **Set as target**. **Focus** only moves the map. Selecting a ship for docking or a waypoint on the ground does not erase Mars. **N** and **Plan next manoeuvre** do the same thing: keep an accepted route or look for the first departure that leaves enough for arrival and reserve. Neither turns on autopilot, changes your aim or starts the clock. Use **G** only if you want the autopilot to fly.

**Compare dates** in **M → Mission planner**. On foot you can look without assigning a ship. In flight, check the reference body, target, approach, remaining Δv and crew exposure before committing.

![Earth to Mars with Balanced selected](images/planner.jpg)

Across is the departure date; upwards is time in transit. Blue costs less. The white circle marks the lowest estimated Δv; the orange cross is your selection. Choose **Earliest departure** to leave soon, **Earliest arrival** to arrive soon, or **Shortest flight** to spend less time in transit even if you wait longer. **Lowest Δv** saves fuel. **Balanced** trades time for fuel. Click a point for **Custom** and move the slider to preview the trip. **Cancel** leaves the plan alone. **Accept plan** replaces it. The dates are not silently moved if you miss the window: choose a replacement.

**Stopping early:** press **X** to cut thrust. You can still resume the burn. To accept the shorter burn instead, choose **End burn** on its map row. Check the new path before the next push.

**After escape**, the reference changes to the Sun, but Mars remains your destination. Check the encounter and the next course review. A small correction can still make a large difference after weeks of flight. If you miss one, press **N** again. If the encounter itself is lost, try a new intercept from the current solar orbit or compare different dates in the planner. At Mars, check the capture burn and make sure the lowest point of the resulting orbit clears the atmosphere.

### From Mars orbit to Phobos or Deimos

Start in a bound orbit above the atmosphere with a fuelled lander, its legs and an engine ready. The tested starting point was Robin alone in a 52 km circular equatorial Mars orbit. This is a local excursion, not an automatic detour during the Stork mission.

1. Press **M**. Under **Local orbit**, select **To Phobos** or **To Deimos**. Check the incoming path, then close the map. Press **G** if the autopilot is off. It slows time before the encounter.
2. **Phobos** uses direct powered descent. Be ready to brake as soon as the reference changes. **Deimos** uses a parking orbit first. If the guide is waiting there, **N** starts descent. **Back to Mars** plans an orbital departure instead.
3. The arrival height on the map is measured above a reference sphere. On descent follow the terrain clearance, not that altitude. The guide searches locally for a landing spot; selecting a surface flag is not a precision landing command.
4. Once at rest, **F** gets out. **K** marks or selects a place without replacing the ship you are targeting. A normal hop takes about 4–6 seconds. **Shift + Space** gives the old long jump (use Run mode with toggle controls). If equipped with a jetpack, hold Space for thrust and release to brake into a slow descent. Ordinary crews still have no jetpack.
5. Return to the lander, press **F** to board and **G** to launch. The guide climbs out of the moon’s gravity well and leaves you in Mars orbit. Check the low point before planning another transfer. It does not return to the same orbit or automatically dock with a mothership.

![A planned Phobos encounter from Mars orbit](images/mars-moon-transfer-p6.jpg)

### Who steers which ship

![Crew, ships and ports](images/crew_panel.jpg)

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

![Docking](images/docking.jpg)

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
ship and shows what can be done with it. **A double click, or *Focus*, brings it to the middle.** Tab goes between your ship and the planet around
which it flies. Around a ship, up is away from the ground, so that you see your path from the side; at the launch the map begins like that.

The grey line is the path if you coast; the coloured line assumes the remaining burns go as planned. Before the first burn there is only one shared line. Choose a numbered burn in the list to centre it and open its arrows, even when the markers overlap. Each row shows time to ignition, Δv and duration. Removing or missing a burn removes steps that depend on it, not your destination.

![Second burn selected, with its six handles and the unpowered orbit](images/mission_burns.jpg)

**Warp** beside an event coasts to preparation time, with AP off and thrust cut. Estimates are not burns. On a long wait, the departure window is an estimate until the guide calculates the individual pushes. Check the list again when it changes. **Cancel warp** or **Comma** stops event warp immediately. Other crews’ warnings still take priority. Event warp never lights the engines.

![The map during a launch](images/map_launch.jpg)

## Several missions

![Mission control](images/missions.jpg)

There is one world with one clock. Whatever you leave goes on without you: ships in orbit, crews, people on the Moon,
and old stages until they burn up or hit the ground.

- **\\** goes to the next ship with a crew. **Escape, Mission control** lists everything; *Go there* takes over. On the map, click another ship and choose *Go there*.
- **Escape, To the base:** you are on foot at the door of the hangar, as the next astronaut who is at home. If all are away, a volunteer comes.
- **You can leave a ship at any moment**, also with its engines on. It carries on exactly as you left it: the same thrust, ATT and AIM.
- **With AP on, a crew flies on alone**, even to the Moon and onto its ground. With AP off nobody drops stages, and planned burns are missed.
- The clock stops and asks a minute before that, and before a ship comes down. The thin air above about 25 km only brakes a little on every lap;
  *Mission control* says so, and asks when three laps are left.
- **Back to before the launch** undoes a flight completely.
- Comma and period change the time on foot and in the hangar too. *Wait for morning* is in the Escape menu at night.

## The people

![Watching a launch](images/spectators.jpg)

About forty people walk around while the launch pad is empty. They wave when you come close, gather in front of a rocket as soon as one stands
there, wave when somebody gets in, and cheer when it starts. Whoever stands too close is blown away, rolls over the sand, gets up black with soot, and cheers again. **Nobody is ever
hurt.** It can happen to you too.

![Words above their heads](images/balloons.jpg)

When they wave, they often have something to say. *Settings, Game, Speech balloons* turns the words off, not the wave.

On foot, look at an upright resident or astronaut and press **T** when the Talk hint appears. They stop, face you, wave and respond, then carry on. You can move freely or press again for another line. A wall blocks the greeting, and somebody blown away needs to get back up first. **F** still switches to a nearby crew member. Remap **Talk** under *Settings → Controls → On foot*.

## The animals

![Birds, a butterfly, a visitor on the capsule, a seagull](images/animals.jpg)

Birds fly over the meadows, butterflies live where flowers grow, seagulls at every coast. A seagull may sit down on the launch tower, on the roof
of the hall, or on your capsule. After a splashdown in deep water, dolphins often come for a visit. All of them keep away from engines and from people who come too close.

## Places to visit

![A volcano near the launch site, its crater, a canyon on Earth, a canyon on Mars](images/volcanoes.jpg)

| Place | Where |
|---|---|
| Little Apogee, a village | 480 m south-east of the launch pad. Follow the signpost and the track behind the crowd |
| Factory | 800 m south-east, behind Little Apogee |
| Wind turbines | 1 km east, on the hills |
| Solar tower | 1.4 km south-east. Its top shines by day |
| Nuclear plant and a second village | 4 km south-east, at the bay |
| Volcano, 690 m | 9.5 km east of the launch pad, visible from there. Its crater has a flat floor to land on |
| Canyon | 6.5 km north-east of the launch pad |
| Volcano island | 13 km out in the sea, west of the launch pad |
| The giant, 2.9 km | Mars, 18° north, 34° east |
| Red canyon | Mars, 10° north, 20° east |

There are many more on both planets. All volcanoes are asleep.

![The village seen from the launch pad, at the well, at night, from above](images/villages.jpg)

Earth has about 240 villages. At night their windows and lamps are lit, and from orbit each is a point of light. You may land in one: nothing breaks the houses, the
neighbours come and look, and they have an opinion. Like everybody, they are blown away by an engine, and get up again.

![Factory, solar tower, nuclear plant, wind turbines](images/modern.jpg)

Many villages have a factory or a power plant nearby. The mirrors of a solar tower follow the Sun. At night, red lights on turbines and towers show the way.

![A village in the snow and its people](images/winter.jpg)

In the far north and south there is snow, and everybody wears fur or a thick parka. The nearest cold villages are about 170 km from the launch pad: a flight to space and back.

## Menus

![Menus](images/menus.jpg)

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
