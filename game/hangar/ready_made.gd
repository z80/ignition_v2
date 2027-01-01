class_name ReadyMade
## Ready-made vehicles. The rockets are scenes; the planes use configurable hangar parts.

const SCENES := {
	&"Sparrow": "res://vessels/sparrow.tscn",
	&"Heron": "res://vessels/heron.tscn",
	&"Swift": "res://vessels/swift.tscn",
	&"Albatross": "res://vessels/albatross.tscn",
	&"Wren": "res://vessels/wren.tscn",
	&"Stork": "res://vessels/stork.tscn",
	&"Robin": "res://vessels/robin.tscn",
}


## Plain text, also editable in a personal copy. Key names refer to the default flight controls.
const FLIGHT_NOTES := {
	&"Sparrow": """First orbit and capsule recovery. Use the upper engine to finish the orbit and keep it for the burn home.

Launch · Default keys
Use G for autopilot or Space to fly by hand. When the lower tank empties, press Space to drop it and start the upper engine. Near the high point, burn forwards until the low point is above the atmosphere. Check the map (M).

Return
Press N, turn against your motion (2) and brake until the low point is below 8 km. When prompted, stage down to the capsule. Keep the shield facing the airflow. Press Space to arm the chute; it opens when safe. Press Enter after landing.

Workshop
Keep the shield on the capsule side of the separation ring. Extra payload spends the same fuel you need for the return burn.""",

	&"Heron": """Land on the Moon and fly home without a carrier. The same engine must get you down and back up.

Outward flight · Default keys
G flies the expedition. By hand, use N in Earth orbit to plan the transfer. Brake into lunar orbit before descent. Drop the first two stages as they empty; keep the landing engine, tank and four legs together.

On the Moon
Extend the legs (L), turn against your motion (2) and cancel sideways drift before the final descent. Avoid a long hover: the landing tank also pays for ascent and the burn home. Once settled, use F to leave and reboard. Press G to fly back, or N in lunar orbit to plan the return.

Workshop
Keep the shield and chute for Earth entry. Check the 4,350 m/s round-trip target and engine clearance with legs down after adding cargo.""",

	&"Swift": """Practise docking with two Swifts. Leave the first in orbit. On the second launch, target the first ship before lifting off.

Rendezvous · Default keys
Choose the target with Y. G waits for the launch window, flies the intercept and docks. By hand, follow the launch cue and press N in orbit to plan the meeting. Match velocities before closing the last gap.

Final approach
Select the target port with P and your own with O. Press 4 to align the ports, then R for cold gas. Use the arrows to centre the pink marks; Page Up and Page Down move away from and towards the camera. Close at less than 1 m/s. Magnets take over in the last metre. U opens the docked-ship controls.

Workshop
Keep the nose port clear and both side chutes on the capsule. Save gas for docking; use the main engine for large velocity changes.""",

	&"Albatross": """Wren, the lunar lander, rides upside down on the nose. Leave Albatross in lunar orbit and take only Wren to the surface.

Departure · Default keys
G flies until landing. By hand, ignite the core and four boosters together. Drop the spent boosters, then stage when the core empties. Use N in Earth orbit for the transfer. Brake into lunar orbit before separating.

Crew transfer
Move the landing crew into Wren and check its fuel. Undock, back clear with cold gas and descend. After the walk, reboard (F) and use G to return to the carrier. Once docked, move everyone back into Albatross. You can pump spare lander fuel into the carrier before leaving Wren in lunar orbit.

Workshop
Only three seats return to Earth. Leave Wren a clear path to undock. Check both fuel budgets after changing the payload.""",

	&"Wren": """Two-seat lunar lander. Start in lunar orbit aboard Albatross, or fit Wren to another carrier with a free port using Dock a ship.

Descent · Default keys
Check fuel and move into Wren. Undock via U, then use cold gas (R) to back clear before ignition. Brake against your motion, extend the legs (L) and settle without drifting. There is no shield or parachute.

Return to the carrier
Target the waiting ship and launch into its orbital plane. Match velocity, then use cold gas for the final approach at less than 1 m/s. After docking, move the crew back before releasing Wren.

Reserve
Descent, ascent and rendezvous used about 830 m/s of the 1,070 m/s available in the reference flight. Hovering or adding mass cuts that margin. Keep the nose port and thrusters clear.""",

	&"Stork": """Mars expedition, first launch. Stork carries the crew between planets. Robin launches separately and lands on Mars.

Earth orbit · Default keys
Compare departure dates in the planner. G flies to orbit. Launch Robin, target Stork and dock. Use U to steer Stork. Move everyone into the shielded quarters for the crossing. Press G to continue.

At Mars
Allow time for the low-thrust Osprey to brake into orbit. The guide stops filling Robin if Stork’s budget drops below 700 m/s. That may not be enough to get home. Check both tanks before undocking.

Coming home
Recover Robin’s crew, leave Robin and wait for the return window. Seat all three in the capsule before dropping the quarters. When editing, retain shielding and check thrust alignment with Robin docked.""",

	&"Robin": """Mars expedition, second launch. Robin has its own Earth launcher but no parachute or return capsule. Put Stork in orbit first.

Meet Stork · Default keys
Target Stork with Y on the pad. G waits for launch, drops the two boosters and launcher, then docks. Use U to steer Stork and move the pilot into its shielded quarters for the crossing.

Descent and ascent
In Mars orbit, refuel from Stork and board Robin. Undock and move clear. Brake with the engine in the thin air and extend the legs (L). Use F to leave and reboard. G flies back to Stork and docks. Bring everyone home in Stork’s capsule.

Reserve
Allow for the climb before hovering. In the reference flight, descent took about 700 m/s and ascent and rendezvous 1,100 m/s. Keep the port, gas bottles and four legs when changing the launcher.""",

	&"Skylark": """Fly a circuit in a single-seat propeller plane with fixed landing gear. There are no reaction wheels or automatic circuit controls.

Takeoff · Default keys
Press Space once. Steer with short taps of A and D. With the supplied elevator trim the nose should lift near 36 m/s. Let the speed build instead of holding the stick back. Use W and S for pitch, Q and E for roll, Shift and Ctrl for power.

Fly left
Climb clear, turn west, then fly south past the hangar. A low right turn puts the hills to the northeast in your path. Turn left to line up from the south on heading 000°. Aim for 35–36 m/s on final. Level the wings, ease the nose up and cut power (X). Hold B after touchdown.

Workshop
If the nose will not lift, check elevator trim and the position of the main wheels. Compare full and nearly empty tanks in the wind tunnel before moving the wing.""",

	&"Peregrine": """First supersonic flight. Two SI-1 scoops feed one turbojet. Losing one scoop halves thrust, but you can still fly under power.

Departure · Default keys
Start with Space and arm reheat with J. Ease up with S at 55–60 m/s. Raise the wheels with L once clear. Reheat lights at 85% throttle and above. Disarm with J for cruise; throttling back leaves it armed.

Approach
Lower the gear and check DOWN. Tap B to use the twin airbrakes. Try 60 m/s on final. Cut power with X and flare gently, especially when light. Press C at touchdown for both shoulder chutes and hold B for wheel braking. The full-fuel reference landing used about 164 m after first contact, not counting the flare.

Workshop
Mirror the scoops and check for 100% supply. Keep both chutes clear of the fin and exhaust. A single chute pulls sideways.""",

	&"Peregrine Mk II": """One SI-4 chin intake replaces Peregrine’s two side scoops. This frees the fuselage sides without changing rated thrust or full-fuel mass.

Comparison flight · Default keys
Press Space and J. Ease up with S at 55–60 m/s, then retract the wheels (L). From Mach 0.70 at 1,500 m, both jets reached about 449 m/s after 60 seconds of level flight on boost. That is not a top speed.

Recovery
If the scoop fails, thrust falls to zero. Keep the brakes and chutes stowed until you can glide to the field. For a normal approach, lower the wheels and aim for 60 m/s. Press C at touchdown and hold B to stop.

Workshop
At full gear compression the chin cleared level ground by only 24 cm. Recheck clearance after moving the gear or adding belly equipment.""",

	&"Raven": """Each of the twin jets has an adjustable intake cone and afterburner. Canards help pitch the nose; elevons control pitch and roll.

Departure · Default keys
Start both jets (Space), arm reheat (J), ease up with S past 56 m/s and raise the gear (L). Roll in short taps. A 60-second level run from Mach 0.70 at 1,500 m used 332 of 650 kg. Disarm reheat for the circuit.

Approach
Lower the wheels. Try 72 m/s with full tanks or 65 m/s at quarter fuel. Tap B to open the four airbrakes. Cut power (X), flare, press C for the centreline chute at touchdown and hold B. The full-fuel test used about 172 m of runway after contact.

Workshop
Align the nacelles and keep the canards clear. Check the lower brake panels at full extension: clearance is tight in the flare.""",

	&"Raven Mk II": """Same twin jets as Raven, new wing. Sweep changes from 54° inboard to 28° outboard, with 8° dihedral at the tips. Engine power is unchanged.

Compare the two · Default keys
Press Space and J, ease up with S past 56 m/s and raise the wheels (L). Use short roll inputs. From Mach 0.70 at 1,500 m, a 60-second boosted run reached 561 m/s against Raven’s 544 m/s. Both used over half a tank.

Watch the sink rate
With full tanks, 60 m/s was too slow to flare gently. Try 72 m/s, or 65 m/s at quarter fuel. Check wheels DOWN, flare level, press C at contact for the tail chute and hold B. The full-fuel test took 179 m to stop after contact, 7 m more than Raven.

Workshop
Keep the wing breaks mirrored. Recheck elevon travel and pitch trim at both fuel loads after changing the sweep.""",

}


static func get_titles() -> Array:
	return SCENES.keys() + [&"Skylark", &"Peregrine", &"Peregrine Mk II", &"Raven", &"Raven Mk II"]


## Name-only saves predate both brakes. A9 reference flights use chutes alone.
## Both historical layouts require the original integral-scoop tank and part names.
static func get_design(title: StringName, with_brake_chutes := true, with_airbrakes := true) -> VesselDesign:
	var design := _build(title, with_brake_chutes, with_airbrakes)
	# Name-only saves and historical flight fixtures must not advertise newer equipment.
	if with_brake_chutes and with_airbrakes:
		design.description = FLIGHT_NOTES[title]
	return design


static func _build(title: StringName, with_brake_chutes: bool, with_airbrakes: bool) -> VesselDesign:
	var panels := with_airbrakes and with_brake_chutes
	var tank := &"jet_fuselage_clean" if panels else &"jet_fuselage"
	if title == &"Raven Mk II":
		return _raven(true, with_brake_chutes, panels, tank)
	if title == &"Raven":
		return _raven(false, with_brake_chutes, panels, tank)
	if title == &"Peregrine Mk II":
		# No integral-scoop predecessor: the Mk II always uses the clean tank.
		return _peregrine(with_brake_chutes, panels, &"jet_fuselage_clean", true)
	if title == &"Peregrine":
		return _peregrine(with_brake_chutes, panels, tank)
	if title == &"Skylark":
		return _skylark()
	var vessel: Vessel = load(SCENES[title]).instantiate()
	var out := VesselDesign.from_vessel(vessel)
	vessel.free()
	return out


## Built using the same editable variants, wall transforms and links as the hangar.
static func _skylark() -> VesselDesign:
	var plane := VesselDesign.new()
	plane.title = "Skylark"
	plane.horizontal = true
	plane.add(&"cockpit", -1, Transform3D.IDENTITY)
	plane.attach(&"propeller", &"Bottom", 0, &"Top")
	var body := plane.attach(&"fuselage", &"Top", 0, &"Bottom")
	plane.attach(&"tail_cone", &"Top", body, &"Bottom")
	_pair(plane, body, &"wing_tapered", 0, 4.10, {
		"span": 6.0, "chord": 2.25, "tip": 1.55, "sweep": 4, "incidence": 8, "dihedral": 5,
		"role": 1, "start": 40, "end": 96, "depth": 38, "travel": 14})
	_pair(plane, body, &"wing_rectangular", 0, 0.60, {
		"span": 2.45, "chord": 1.15, "incidence": -2, "role": 2, "start": 4, "end": 97, "depth": 42, "travel": 20, "trim": -6})
	var tail := plane.put_around(&"wing_delta", body, 1, PI / 2, 1.0)[0]
	var fin := plane.parts[tail]
	fin.variant = fin.get_info().resized({"span": 2.15, "chord": 1.9, "clip": 40, "role": 3, "start": 5, "depth": 38, "travel": 18}).on_mount(fin.at)
	_pair(plane, body, &"main_gear", -PI / 4, 3.40, {})
	plane.put_around(&"nose_gear", 0, 1, -PI / 2, 1.25)
	plane.order_stages()
	return plane


static func _pair(plane: VesselDesign, parent: int, id: StringName, angle: float, y: float, settings: Dictionary) -> void:
	var root := plane.parts[parent]
	# Wing roots have their own inset. Rigid parts use their catalogue standoff.
	var wall := root.get_info().radius
	if settings.is_empty():
		wall += PartCatalogue.get_info(id).wall_distance
	var at := VesselDesign.on_wall(root.at, angle, y, wall)
	var right := plane.add(id, parent, at)
	var left := plane.add(id, parent, VesselDesign.mirror_at(at))
	plane.link_mirror(right, left, 1)
	if settings.is_empty():
		plane.parts[left].reflected = true
	else:
		var info := PartCatalogue.get_info(id).resized(settings)
		for index in [right, left]:
			plane.parts[index].variant = info.on_mount(plane.parts[index].at)


static func _peregrine(with_brake_chutes: bool, panels: bool, tank: StringName, chin := false) -> VesselDesign:
	var plane := VesselDesign.new()
	plane.title = "Peregrine Mk II" if chin else "Peregrine"
	plane.horizontal = true
	plane.add(&"jet_cockpit", -1, Transform3D.IDENTITY)
	var body := plane.attach(tank, &"Top", 0, &"Bottom")
	var rear := plane.attach(&"airbrake_2", &"Top", body, &"Bottom") if panels else body
	var engine := plane.attach(&"turbojet", &"Top", rear, &"Bottom")
	plane.attach(&"afterburner", &"Top", engine, &"Bottom")
	# The clean jet needs more elevator authority for dive recovery and
	# less dihedral to damp the residual roll after stick release.
	var modular := tank == &"jet_fuselage_clean"
	_pair(plane, body, &"wing_swept", 0, 3.25 if panels else 3.57, {
		"span": 4.25, "chord": 3.15, "tip": 1.05, "sweep": 38, "incidence": 1, "dihedral": 1 if modular else 3,
		"role": 1, "start": 43, "end": 96, "depth": 30, "travel": 12})
	# Keep the elevator roots behind the moving panels. The longer tail
	# also moves the engine aft, so shift the wing and main axle with the CG.
	_pair(plane, engine if panels else body, &"wing_swept", 0, 1.00 if panels else 0.55, {
		"span": 2.10, "chord": 1.55, "tip": 0.65, "sweep": 39, "incidence": 0,
		"role": 2, "start": 6, "end": 97, "depth": 44, "travel": 26 if modular else 22, "trim": 0})
	# The dorsal fin and twin housings share the fixed jet jacket behind the AB-2.
	var tail_mount := engine if modular else body
	var tail := plane.put_around(&"wing_swept", tail_mount, 1, PI / 2, 1.35 if modular else 0.95)[0]
	var fin := plane.parts[tail]
	fin.variant = fin.get_info().resized({"span": 2.2, "chord": 2.4, "tip": 0.85, "sweep": 45,
		"role": 3, "start": 9, "depth": 36, "travel": 24 if modular else 18}).on_mount(fin.at)
	_pair(plane, body, &"main_gear", -PI / 4, 1.65 if panels else 2.05, {})
	plane.put_around(&"nose_gear", 0, 1, -PI / 2, 1.05)
	if with_brake_chutes:
		# Leave the centreline clear for the fin and afterburner. Balance the pull.
		_pair(plane, tail_mount, &"brake_chute_pod", deg_to_rad(60), 0.65 if modular else 0.25, {})
	if chin:
		# One full-capacity scoop on the keel, aft of the steerable nose wheel.
		plane.put_around(&"intake_heavy", body, 1, -PI / 2, 3.95)
	elif modular:
		# Mirror rather than rotating: both canted lips must rake the same way.
		_pair(plane, body, &"intake_side", 0.0, 4.70, {})
	plane.order_stages()
	return plane


## Twin nacelles with shock cones, outboard elevons and canted fins.
static func _raven(cranked: bool, with_brake_chutes: bool, panels: bool, tank: StringName) -> VesselDesign:
	var plane := VesselDesign.new()
	plane.title = "Raven Mk II" if cranked else "Raven"
	var wing_id := &"wing_cranked" if cranked else &"wing_swept"
	var dimensions := {"span": 4.15, "chord": 4.2, "tip": 0.85, "sweep": 44,
		"incidence": 2, "dihedral": 3, "role": 4, "start": 14, "end": 96, "depth": 40, "travel": 24}
	if cranked:
		dimensions.merge({"sweep": 54, "outer": 28, "kink": 40, "knee": 68, "dihedral": 8}, true)
	var main_wing := PartCatalogue.get_info(wing_id).resized(dimensions)
	plane.horizontal = true
	plane.add(&"jet_cockpit", -1, Transform3D.IDENTITY)
	var body := plane.attach(tank, &"Top", 0, &"Bottom")
	var cone := &"brake_chute_tail" if with_brake_chutes else &"tail_cone"
	# Open between the nacelles, then restore the cone's upright orientation.
	var clocking := PI / 4 if panels else 0.0
	var rear := plane.attach(&"airbrake_4", &"Top", body, &"Bottom", 0, clocking) if panels else body
	plane.attach(cone, &"Top", rear, &"Bottom", 0, -clocking)
	var right := plane.parts.size()
	for side in [0.0, PI]:
		var jet := plane.put_around(&"turbojet", body, 1, side, 0.45)[0]
		plane.attach(&"intake_adjustable", &"Bottom", jet, &"Top")
		plane.attach(&"afterburner", &"Top", jet, &"Bottom")
		var wing := plane.put_around(wing_id, jet, 1, 0, 1.55)[0]
		var fin := plane.put_around(&"wing_swept", jet, 1, deg_to_rad(68.0), 0.15)[0]
		# A steeper leg keeps the lower diagonal panels off the runway in the flare.
		plane.put_around(&"main_gear", jet, 1, deg_to_rad(-51.0) if panels else -PI / 4, 1.35)
		if jet != right:
			plane.link_mirror(right, jet, jet - right)
			for i in range(jet, plane.parts.size()):
				var peer := plane.parts[right + i - jet]
				plane.parts[i].at = VesselDesign.mirror_at(peer.at)
				plane.parts[i].reflected = i != wing and i != fin
		var main := plane.parts[wing]
		main.variant = main_wing.on_mount(main.at)
		var tail := plane.parts[fin]
		tail.variant = tail.get_info().resized({"span": 1.65, "chord": 2.1, "tip": 0.62, "sweep": 47,
			"role": 3, "start": 8, "depth": 38, "travel": 20}).on_mount(tail.at)
	_pair(plane, body, &"wing_swept", 0, 5.10, {
		"span": 1.45, "chord": 1.55, "tip": 0.60, "sweep": 32, "incidence": 3,
		"role": 2, "start": 5, "end": 95, "depth": 40, "travel": 23})
	plane.put_around(&"nose_gear", 0, 1, -PI / 2, 1.05)
	plane.order_stages()
	return plane
