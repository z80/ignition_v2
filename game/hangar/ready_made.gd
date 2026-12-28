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
	return SCENES.keys() + [&"Skylark", &"Peregrine"]


static func get_design(title: StringName) -> VesselDesign:
	if title == &"Peregrine":
		return _peregrine()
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
	var at := VesselDesign.on_wall(root.at, angle, y, root.get_info().radius)
	var right := plane.add(id, parent, at)
	var left := plane.add(id, parent, VesselDesign.mirror_at(at))
	plane.link_mirror(right, left, 1)
	if settings.is_empty():
		plane.parts[left].reflected = true
	else:
		var info := PartCatalogue.get_info(id).resized(settings)
		for index in [right, left]:
			plane.parts[index].variant = info.on_mount(plane.parts[index].at)


static func _peregrine() -> VesselDesign:
	var plane := VesselDesign.new()
	plane.title = "Peregrine"
	plane.horizontal = true
	plane.add(&"jet_cockpit", -1, Transform3D.IDENTITY)
	var body := plane.attach(&"jet_fuselage", &"Top", 0, &"Bottom")
	var engine := plane.attach(&"turbojet", &"Top", body, &"Bottom")
	plane.attach(&"afterburner", &"Top", engine, &"Bottom")
	_pair(plane, body, &"wing_swept", 0, 3.57, {
		"span": 4.25, "chord": 3.15, "tip": 1.05, "sweep": 38, "incidence": 1, "dihedral": 3,
		"role": 1, "start": 43, "end": 96, "depth": 30, "travel": 12})
	_pair(plane, body, &"wing_swept", 0, 0.55, {
		"span": 2.10, "chord": 1.55, "tip": 0.65, "sweep": 39, "incidence": 0,
		"role": 2, "start": 6, "end": 97, "depth": 44, "travel": 22, "trim": 0})
	var tail := plane.put_around(&"wing_swept", body, 1, PI / 2, 0.95)[0]
	var fin := plane.parts[tail]
	fin.variant = fin.get_info().resized({"span": 2.2, "chord": 2.4, "tip": 0.85, "sweep": 45,
		"role": 3, "start": 9, "depth": 36, "travel": 18}).on_mount(fin.at)
	_pair(plane, body, &"main_gear", -PI / 4, 2.05, {})
	plane.put_around(&"nose_gear", 0, 1, -PI / 2, 1.05)
	plane.order_stages()
	return plane
