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


static func get_titles() -> Array:
	return SCENES.keys() + [&"Skylark", &"Peregrine", &"Peregrine Mk II", &"Raven", &"Raven Mk II"]


## Name-only saves predate both brakes. A9 reference flights use chutes alone.
## Both historical layouts require the original integral-scoop tank and part names.
static func get_design(title: StringName, with_brake_chutes := true, with_airbrakes := true) -> VesselDesign:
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
