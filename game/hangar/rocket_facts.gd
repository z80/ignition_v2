class_name RocketFacts
extends RefCounted
## What a design can do: calculated by the same core that flies it. And what a friend would advise.

var core := IgnVessel.new()
var design: VesselDesign
var stages: Array = [] ## See IgnVessel.get_stages(), without empty ones at the beginning.
var jet_stages := {} ## Include unpowered stages for diagnosis, not launch readiness.
var speed_change := 0.0 ## Of all stages, m/s.
var mass := 0.0
var lift := 0.0 ## Thrust at the start over weight.
var price := 0.0
## Ships that are docked from the start: "name", "stages", "speed_change", "legs", "mass" for each. All other
## values belong to the one that carries them.
var landers: Array[Dictionary] = []

const FLAT_SHIELDS: Array[StringName] = [&"heat_shield", &"heat_shield_wide"]
const LANDER := 900.0 ## m/s down to the Moon and up again, with some reserve.
const LANDER_MARS := 1900.0 ## The same for Mars.


func read(new_design: VesselDesign, nodes: Array[RocketPart], with_wind := true) -> void:
	design = new_design
	core = IgnVessel.new()
	var list := []
	for k in nodes.size():
		var part := design.parts[k]
		var about := nodes[k].describe(part.at)
		about["parent"] = part.parent
		about["stage"] = part.stage
		list.append(about)
	core.set_parts(list)
	var names := design.get_ship_names()
	landers.clear()
	for one: Dictionary in core.name_ships(1, 2) if not list.is_empty() else []:
		_read_lander(one, names)
	if with_wind:
		_read_wind(nodes)
	mass = core.get_mass() if not list.is_empty() else 0.0
	price = design.get_price()
	jet_stages.clear()
	stages = []
	for stage: Dictionary in core.get_stages() if not list.is_empty() else []:
		if stage.jet_count > 0:
			jet_stages[stage.stage] = stage
		if stage.duration > 0.0:
			stages.append(stage)
	if design.parts.any(func(part: VesselDesign.Part) -> bool: return part.id == &"afterburner"):
		var boosted := core.copy()
		boosted.afterburner = true
		for estimate: Dictionary in boosted.get_stages():
			var dry := get_stage(estimate.stage)
			if not dry.is_empty() and estimate.thrust_ground > dry.thrust_ground:
				estimate["boost"] = true
				dry["boosted"] = estimate
	speed_change = 0.0
	lift = 0.0
	for stage: Dictionary in stages:
		speed_change += stage["speed_change"]
	if not stages.is_empty():
		lift = stages[0]["thrust_ground"] / (stages[0]["mass"] * 9.81)


func _read_wind(nodes: Array[RocketPart]) -> void:
	var faces := PackedVector3Array()
	var part_ends := {}
	var openings := core.get_open_nacelles()
	var heat := {}
	for k in nodes.size():
		var part := design.parts[k]
		var open := openings.has(nodes[k].name)
		var extra := nodes[k].thermal_faces(open)
		if not extra.is_empty():
			heat[nodes[k].name] = part.at * extra
		if nodes[k] is WingPart:
			faces.append_array(part.at * (nodes[k] as WingPart).wind_faces)
		else:
			for model: MeshInstance3D in nodes[k].get_own("MeshInstance3D"):
				var skin := nodes[k].wind_faces_of(model, open)
				faces.append_array(part.at * nodes[k]._relative(model) * skin)
		part_ends[nodes[k].name] = faces.size()
	if not faces.is_empty():
		core.set_shape(faces, nodes.any(func(node: RocketPart) -> bool: return node is WingPart), part_ends, heat)


## What a docked ship can do when it is alone.
func _read_lander(one: Dictionary, names: PackedStringArray) -> void:
	var alone := core.copy()
	alone.control(one["id"])
	for port in alone.get_docked_ports():
		if alone.get_part_names().has(String(one["seat"])):
			alone.undock(StringName(port))
	var its: Array = alone.get_stages().filter(func(stage: Dictionary) -> bool: return stage["duration"] > 0.0)
	var parts := alone.get_part_names()
	landers.append({
		"name": names[mini(landers.size() + 1, names.size() - 1)], "stages": its, "mass": alone.get_mass(),
		"speed_change": its.reduce(func(sum: float, stage: Dictionary) -> float: return sum + stage["speed_change"], 0.0),
		"legs": design.parts.any(func(part: VesselDesign.Part) -> bool: return part.name in parts and part.get_info().legs),
	})


## `ship`: 0 is the one that carries the others.
func get_stage(number: int, ship := 0) -> Dictionary:
	for stage: Dictionary in stages if ship == 0 else landers[ship - 1]["stages"]:
		if stage["stage"] == number:
			return stage
	return {}


func get_center_of_mass() -> Vector3:
	return core.get_center_of_mass()


## NaN while the wind is still being calculated.
func get_air_center() -> float:
	return core.get_air_center() if core.is_shape_ready() else NAN


func get_needed_speed() -> float:
	if design.destination == &"moon":
		return VesselDesign.MOON if get_lander().is_empty() else VesselDesign.MOON_WITH_LANDER
	if design.destination == &"rust":
		return VesselDesign.MARS
	return VesselDesign.ORBIT


## The docked ship that can land; empty: none.
func get_lander() -> Dictionary:
	for one in landers:
		if one["legs"]:
			return one
	return {}


## Of the ship that carries the others.
func _has(property: StringName) -> bool:
	var ships := design.get_ships()
	for k in design.parts.size():
		if ships[k] == 0 and design.parts[k].get_info().get(property):
			return true
	return false


## [text, is it all right] for each point that a flight needs.
func get_goals() -> Array:
	var out := []
	var people := design.get_people()
	out.append(["On board: %s" % " and ".join(people) if not people.is_empty() else "A place for the crew", design.has(&"is_command")])
	if design.has_cockpit():
		var roles := 0
		var main := 0
		var nose := false
		var engine := false
		for part in design.parts:
			roles |= [0, 1, 2, 4, 3][int(part.get_info().wing.get("role", 0))]
			main += int(part.id == &"main_gear")
			nose = nose or part.id == &"nose_gear"
			engine = engine or part.id in [&"propeller", &"turbojet"]
		out.append(["Air engine and fuel supply", engine and not stages.is_empty()])
		out.append(["Roll, pitch and yaw controls", roles == 7])
		out.append(["Nose wheel and two main wheels", nose and main >= 2])
		return out
	out.append(["Takes off: pushes %.1f times its weight" % lift, lift >= 1.15])
	var target: String = {&"moon": "the Moon and back", &"rust": "Mars and back"}.get(design.destination, "orbit")
	out.append(["For %s: %d of %d m/s" % [target, roundi(speed_change), roundi(get_needed_speed())], speed_change >= get_needed_speed()])
	var lander := get_lander()
	var enough := LANDER_MARS if design.destination == &"rust" else LANDER
	if design.destination != &"" and not lander.is_empty():
		out.append(["%s, down and up: %d of %d m/s" % [lander["name"], roundi(lander["speed_change"]), roundi(enough)], lander["speed_change"] >= enough])
	elif design.destination == &"rust":
		out.append(["A docking port for the lander", _has(&"is_port")])
	elif design.destination == &"moon":
		out.append(["Landing legs", design.has(&"legs")])
	if design.destination != &"":
		out.append_array(_get_radiation(people))
	var can_land := _count_places_home()
	if can_land > 0 and people.size() > can_land:
		out.append(["%d on board, but only %d can land" % [people.size(), can_land], false])
	if design.is_lander():
		out.append(["Meets the ship that takes the crew home: docking port, cold gas", design.has(&"has_jets") and design.has(&"gas")])
	else:
		out.append(["Comes home: parachute, heat shield, decoupler", _comes_home()])
	return out


## For everybody where he sits. Without anybody: in the best place.
func _get_radiation(people: Array[String]) -> Array:
	var days := Agency.MARS_DAYS if design.destination == &"rust" else Agency.MOON_DAYS
	var doses := PackedStringArray()
	var victims := PackedStringArray()
	for who in people:
		var dose := Agency.expect(design.parts[design.find_person(who)].get_info().is_sheltered, days)
		doses.append("%s %d %%" % [who, roundi(dose * 100.0)])
		if dose >= 1.0:
			victims.append(who)
	if people.is_empty():
		var dose := Agency.expect(design.has(&"is_sheltered"), days)
		doses.append("%d %% of the limit" % roundi(dose * 100.0))
		if dose >= 1.0:
			victims.append("everybody")
	if victims.is_empty():
		return [["Radiation: %s" % ", ".join(doses), true]]
	return [["Radiation: after %d of %d days too much for %s outside of crew quarters" % [roundi(Agency.LIMIT_DAYS), roundi(days), " and ".join(victims)], false]]


## Places in what is left after all stages, without docked ships: only these come down with a parachute.
func _count_places_home() -> int:
	if design.is_lander() or not _comes_home():
		return 0
	var last := core.copy()
	while last.get_stage() >= 0:
		var stage := last.get_stage()
		last.activate_stage()
		if last.get_stage() == stage:
			break
	var names := last.get_part_names()
	var ships := design.get_ships()
	var out := 0
	for k in design.parts.size():
		if ships[k] == 0 and design.parts[k].name in names:
			out += design.parts[k].get_info().seats
	return out


func is_ready() -> bool:
	return get_goals().all(func(goal: Array) -> bool: return goal[1])


## The capsule gets rid of everything below its heat shield.
func _comes_home() -> bool:
	if not _has(&"chute"):
		return false
	for part in design.parts:
		if part.id in FLAT_SHIELDS:
			return design.parts.any(func(other: VesselDesign.Part) -> bool:
				return other.get_info().is_decoupler and not other.get_info().goes_on_walls and other.parent >= 0 and design.parts[other.parent] == part)
	return false


## The next thing to do, in one sentence.
## What is wrong with the way it is put together. Empty: nothing.
func get_mistake() -> String:
	var conflicts := design.find_conflicts()
	if not conflicts.is_empty():
		var one := design.parts[conflicts[0].x].get_info().title.to_lower()
		var other := design.parts[conflicts[0].y].get_info().title.to_lower()
		return "The red parts are inside each other: %s and %s. Move one of them." % [one, other]
	for part in design.parts:
		if part.id == &"afterburner" and (part.parent < 0 or design.parts[part.parent].id != &"turbojet" or part.parent_point != &"Bottom"):
			return "An afterburner fits directly behind a turbojet."
	var loose := design.find_loose()
	if not loose.is_empty():
		return "The red part hangs in the air: %s. Take it off and put it on again." % design.parts[loose[0]].get_info().title.to_lower()
	return ""


func get_advice() -> String:
	if design.is_empty():
		return "Start with the capsule: click it on the left, then click into the hall."
	var mistake := get_mistake()
	if mistake != "":
		return mistake
	if not design.has(&"is_command"):
		return "Somebody has to fly it: add a capsule."
	if design.has_cockpit():
		var checks := get_goals()
		for stage: Dictionary in jet_stages.values():
			if stage.air_supply < 1.0:
				return "Intake supply %d%%. Per jet: two SI-1s or SI-2s, four SI-3s, one SI-4 or one circular intake." % roundi(stage.air_supply * 100)
		if not checks[1][1]:
			return "Fit a fuel fuselage and a turbojet at the rear, or a propeller on a short cockpit."
		if not checks[2][1]:
			return "Use wing Controls for roll, pitch and yaw. Check the responses in horizontal view."
		if not checks[3][1]:
			return "Fit nose gear underneath and mirror the main wheels just behind the yellow mass marker."
		return "Check full and empty fuel balance, then try the runway."
	var is_lander := design.is_lander()
	if not _has(&"chute") and not is_lander:
		return "Put a parachute on top of the capsule."
	if not is_lander and not design.parts.any(func(part: VesselDesign.Part) -> bool: return part.id in FLAT_SHIELDS):
		return "Below the capsule comes the heat shield."
	if not is_lander and not _comes_home():
		return "Below the heat shield comes a decoupler: only the capsule returns."
	if not design.has(&"fuel"):
		return "Now fuel: put a tank below the decoupler."
	var end := design.parts[_get_lower_end()].get_info()
	if end.fuel > 0.0 and end.thrust <= 0.0:
		return "Below the tank comes an engine."
	if end.category == RocketPart.Category.CONNECT and not stages.is_empty():
		return "Below the %s comes the tank of the next stage, bigger than the one above." % end.title.to_lower().get_slice(" ", 0)
	if stages.is_empty():
		return "Below the tank comes an engine."
	if speed_change < get_needed_speed():
		var missing := roundi(get_needed_speed() - speed_change)
		var last := design.parts[_lowest_engine()]
		if design.destination == &"moon" and not design.has(&"legs"):
			return "Put three or four landing legs around the lowest tank of the lander. %s changes how many at once." % Actions.label(&"symmetry")
		if last.get_info().get_point(&"Skirt").is_empty():
			return "Still %d m/s missing: a longer tank, or boosters on side decouplers." % missing
		return "Still %d m/s missing: another stage below. First an interstage around the engine, then a bigger tank and engine." % missing
	if design.destination == &"moon" and not design.has(&"legs"):
		return "It needs landing legs around the lowest tank of the lander."
	if design.destination == &"rust" and not design.has(&"is_sheltered"):
		return "Too much radiation on the way to Mars: it needs crew quarters with thick walls, above the tank of the last stage."
	if design.destination == &"rust" and not _has(&"is_port"):
		return "It needs a docking port, so that a lander can come along."
	if lift < 1.15:
		return "Too heavy for its engine: it pushes only %.1f times its weight. Take a stronger one, or add boosters." % lift
	if not design.has(&"fins"):
		return "Fins at the lower end keep the nose in front. Press %s until it shows 4x." % Actions.label(&"symmetry")
	return "Ready for the launch pad!"


## Last part of the stack in the middle, without what hangs at its sides.
func _get_lower_end() -> int:
	var out := 0
	var ships := design.get_ships()
	for k in design.parts.size():
		if ships[k] > 0:
			continue
		var part := design.parts[k]
		var beside := false
		var above := k
		while above >= 0:
			beside = beside or design.parts[above].get_info().goes_on_walls
			above = design.parts[above].parent
		if not beside and part.at.origin.y < design.parts[out].at.origin.y:
			out = k
	return out


func _lowest_engine() -> int:
	var out := 0
	var ships := design.get_ships()
	for k in design.parts.size():
		if ships[k] == 0 and design.parts[k].get_info().thrust > 0.0 and (design.parts[out].get_info().thrust <= 0.0 or design.parts[k].at.origin.y < design.parts[out].at.origin.y):
			out = k
	return out
