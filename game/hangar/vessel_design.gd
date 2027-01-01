class_name VesselDesign
extends RefCounted
## A rocket on paper: which parts, where, and in which stage. Can be changed, saved, checked and built.
##
## All places are in the axes of the vessel, +Y is the nose. The part of the crew should be the
## first one; everything hangs on it, because a decoupler drops what is farther away.

class Part:
	var id := &""
	var name := ""
	var parent := -1
	var at := Transform3D.IDENTITY
	var stage := -1
	var twins := 0 ## Parts with the same number were put on together, for symmetry. 0: alone.
	var mirror_pair := false ## Linked by reflection instead of rotation.
	var reflected := false ## Local Z-reflection of an ordinary part, independent of its group.
	var point := &"" ## Own point with which it is attached; empty: on a wall.
	var parent_point := &""
	var stretch := 1.0
	var variant: PartInfo ## A configured wing. Shared only until the next edit.
	var ship := "" ## Only for the seat of a ship that is docked here from the start: its name.
	var people: Array[String] = [] ## Who sits here at the launch. Never in the file of a rocket.

	func get_info() -> PartInfo:
		return variant if variant else PartCatalogue.get_info(id)

	func copy() -> Part:
		var out := Part.new()
		for key: String in ["id", "name", "parent", "at", "stage", "twins", "point", "parent_point", "stretch", "ship", "variant", "mirror_pair", "reflected"]:
			out.set(key, get(key))
		out.people = people.duplicate()
		return out

const FORMAT := 1
const FOLDER := "user://rockets"
const ASSEMBLIES := "user://assemblies"
const ORBIT := 2350.0 ## m/s that a rocket needs to reach an orbit around Earth, with some reserve.
const MOON := 4350.0 ## To land on the Moon and come back.
const MOON_WITH_LANDER := 3300.0 ## The same for a ship that stays in orbit there, with its lander on board.
const MARS := 4300.0 ## The same for Mars. The lander is launched separately and docked in orbit.
const DESTINATIONS: Dictionary[StringName, String] = {&"": "To orbit and back", &"moon": "To the Moon and back", &"rust": "To Mars and back"}

## Turns a point around, so that it looks at the point to which it belongs.
const FACE_TO_FACE := Transform3D(Basis(Vector3(-1, 0, 0), Vector3(0, -1, 0), Vector3(0, 0, 1)), Vector3.ZERO)

var title := "My rocket"
var description := "" ## Plain multiline notes, independent of the calculated figures.
var horizontal := false ## Editor view only. Flight axes never change.
var destination := &""
var parts: Array[Part] = []
var own_stages := false ## The player has changed the order of the stages.
var wish := PackedFloat64Array() ## Date of the flight to another planet: departure, arrival (s). Empty: the best one.


# --- Building

func duplicate() -> VesselDesign:
	var out := VesselDesign.new()
	out.title = title
	out.description = description
	out.horizontal = horizontal
	out.destination = destination
	out.own_stages = own_stages
	out.wish = wish.duplicate()
	for part in parts:
		out.parts.append(part.copy())
	return out


func is_empty() -> bool:
	return parts.is_empty()


## Where a part comes to lie if its point meets a point of another part. `turn`: around the axis.
static func fit(parent_at: Transform3D, parent_point: Transform3D, own_point: Transform3D, turn := 0.0) -> Transform3D:
	return parent_at * parent_point * Transform3D(Basis(Vector3.UP, turn), Vector3.ZERO) * FACE_TO_FACE * own_point.affine_inverse()


## How much longer a part that surrounds an engine has to be.
static func stretch_for(info: PartInfo, engine: PartInfo) -> float:
	return (engine.height + 0.2) / info.height if info.can_stretch else 1.0


func add(id: StringName, parent: int, at: Transform3D, point := &"", parent_point := &"", twins := 0, stretch := 1.0) -> int:
	var part := Part.new()
	part.id = id
	part.name = _free_name(PartCatalogue.get_info(id).scene.get_state().get_node_name(0))
	part.parent = parent
	part.at = at
	if not part.get_info().wing.is_empty():
		part.variant = part.get_info().on_mount(at)
	part.point = point
	part.parent_point = parent_point
	part.twins = twins
	part.stretch = stretch
	parts.append(part)
	return parts.size() - 1


## Attaches a new part by two points. Returns its number.
func attach(id: StringName, point: StringName, parent: int, parent_point: StringName, twins := 0, turn := 0.0) -> int:
	var info := PartCatalogue.get_info(id)
	var above := parts[parent]
	var above_info := above.get_info()
	var stretch := stretch_for(info, above_info) if above_info.get_point(parent_point)["kind"] == AttachPoint.Kind.SKIRT else 1.0
	var at := fit(above.at, above_info.get_point_at(parent_point, above.stretch), info.get_point_at(point, stretch), turn)
	return add(id, parent, at, point, parent_point, twins, stretch)


## Place of a part on the wall of another one. `angle`: around the axis of the parent.
static func on_wall(parent_at: Transform3D, angle: float, y: float, radius: float) -> Transform3D:
	return parent_at * Transform3D(Basis(Vector3.UP, -angle), Vector3(cos(angle) * radius, y, sin(angle) * radius))


## Puts `count` parts around another one, evenly.
func put_around(id: StringName, parent: int, count: int, angle: float, y: float, radius := -1.0) -> Array[int]:
	var info := PartCatalogue.get_info(id)
	var out: Array[int] = []
	var twins := new_twins() if count > 1 else 0
	var wall := (radius if radius > 0.0 else parts[parent].get_info().radius) + info.wall_distance
	for k in count:
		out.append(add(id, parent, on_wall(parts[parent].at, angle + TAU * k / count, y, wall), &"", &"", twins))
	return out


## Mirror across the vessel centre plane. Part-local Z changes handedness,
## leaving X pointing away from the wall and Y pointing towards the nose.
static func mirror_at(at: Transform3D) -> Transform3D:
	return Transform3D(Basis.FLIP_X * at.basis * RocketPart.FLIP, Basis.FLIP_X * at.origin)


## Reflected copy in the frame of the part held by the player. Wings supply their
## own handed mesh and contact hull; ordinary parts reflect their own children.
func reflected_branch() -> VesselDesign:
	var out := duplicate()
	var flip := RocketPart.FLIP
	for part in out.parts:
		part.at = Transform3D(flip * part.at.basis * flip, flip * part.at.origin)
		var info := part.get_info()
		if info.wing.is_empty():
			part.reflected = not part.reflected
		else:
			var settings := info.wing.duplicate()
			settings.port = not settings.port
			part.variant = info.resized(settings)
	return out


## Descendants also need a partner: attaching another part to either side,
## re-editing a wing, removing a branch and moving stages all use get_twins().
func link_mirror(first: int, other: int, count: int) -> void:
	var group := new_twins()
	for k in count:
		# A nested set (for example three fins) belongs to one copy, not across the mirror.
		if k > 0 and parts[first + k].twins > 0 and get_twins(first + k).size() > 1:
			continue
		for index in [first + k, other + k]:
			parts[index].twins = group + k
			parts[index].mirror_pair = true


func new_twins() -> int:
	var highest := 0
	for part in parts:
		highest = maxi(highest, part.twins)
	return highest + 1


func _free_name(wanted: String) -> String:
	var used := {}
	for part in parts:
		used[part.name] = true
	if not used.has(wanted):
		return wanted
	var number := 2
	while used.has(wanted + str(number)):
		number += 1
	return wanted + str(number)


## The part and everything that hangs on it.
func get_branch(index: int) -> Array[int]:
	var out: Array[int] = [index]
	var next := 0
	while next < out.size():
		for k in parts.size():
			if parts[k].parent == out[next]:
				out.append(k)
		next += 1
	return out


## All parts that were put on together with this one, and itself.
func get_twins(index: int) -> Array[int]:
	var out: Array[int] = [index]
	if parts[index].twins > 0:
		for k in parts.size():
			if k != index and parts[k].twins == parts[index].twins:
				out.append(k)
	return out


## Points that nothing uses, of one part.
func get_free_points(index: int) -> Array[Dictionary]:
	var used := {parts[index].point: true}
	for part in parts:
		if part.parent == index and part.parent_point != &"":
			used[part.parent_point] = true
	# Two points at the same place cannot both be used.
	var info := parts[index].get_info()
	var out: Array[Dictionary] = []
	for point in info.points:
		var blocked := used.has(point["name"])
		for other in info.points:
			if used.has(other["name"]) and (other["at"] as Transform3D).is_equal_approx(point["at"]):
				blocked = true
		if not blocked:
			out.append(point)
	return out


## Takes a branch out. Returns it as a design of its own, with its first part at the origin.
func take(index: int) -> VesselDesign:
	var out := copy_branch(index)
	remove([index])
	return out


func copy_branch(index: int) -> VesselDesign:
	var out := VesselDesign.new()
	var numbers := {}
	var back := parts[index].at.affine_inverse()
	for k in get_branch(index):
		var part := parts[k].copy()
		numbers[k] = out.parts.size()
		part.parent = numbers.get(part.parent, -1) if k != index else -1
		if k == index:
			# Nothing holds it any more: the point at which it hung is free again.
			part.point = &""
			part.parent_point = &""
		part.at = back * part.at
		out.parts.append(part)
	return out


## Removes these parts and everything that hangs on them.
func remove(indices: Array[int]) -> void:
	var gone := {}
	for index in indices:
		for k in get_branch(index):
			gone[k] = true
	_keep(func(k: int) -> bool: return not gone.has(k))


func _keep(stays: Callable) -> void:
	var kept: Array[Part] = []
	var numbers := {-1: -1}
	for k in parts.size():
		if stays.call(k):
			numbers[k] = kept.size()
			kept.append(parts[k])
	for part in kept:
		part.parent = numbers.get(part.parent, -1)
	parts = kept


# --- Of a vessel that flies

## Only the parts with these names, wherever they hang now.
func only(names: PackedStringArray) -> VesselDesign:
	var out := duplicate()
	var kept: Array[Part] = []
	var numbers := {}
	for k in out.parts.size():
		if out.parts[k].name in names:
			numbers[k] = kept.size()
			kept.append(out.parts[k])
	for k in kept.size():
		kept[k].parent = -1 if k == 0 else numbers.get(kept[k].parent, 0)
	out.parts = kept
	return out


## The same in other axes. `change`: the old ones in the new ones.
func move(change: Transform3D) -> void:
	for part in parts:
		part.at = change * part.at


## Adds another one that hangs on the part with this name. `lies`: its axes in those of this one.
func join(other: VesselDesign, lies: Transform3D, port: String) -> void:
	var first := parts.size()
	var on := maxi(parts.find_custom(func(part: Part) -> bool: return part.name == port), 0)
	for part in other.parts:
		var copy := part.copy()
		copy.at = lies * part.at
		copy.parent = on if part.parent < 0 else part.parent + first
		copy.twins = 0
		copy.mirror_pair = false
		parts.append(copy)


## Adds a branch that take() or copy_branch() has made. `at`: place of its first part.
func put_in(branch: VesselDesign, parent: int, at: Transform3D, point: StringName, parent_point: StringName, twins: int, stretch := 1.0) -> int:
	var first := parts.size()
	var groups := {}
	var highest := maxi(new_twins(), twins + 1)
	for k in branch.parts.size():
		var part := branch.parts[k].copy()
		part.name = _free_name(part.get_info().scene.get_state().get_node_name(0))
		part.at = at * part.at
		if k == 0:
			part.parent = parent
			part.point = point
			part.parent_point = parent_point
			part.twins = twins
			part.mirror_pair = false
			part.stretch = stretch
			if not part.get_info().wing.is_empty():
				part.variant = part.get_info().on_mount(part.at)
		else:
			part.parent += first
			if part.twins > 0:
				if not groups.has(part.twins):
					groups[part.twins] = highest + groups.size()
				part.twins = groups[part.twins]
		parts.append(part)
	return first


## With the crew as the first part. Somebody may have begun with an engine and built upwards.
func rooted() -> VesselDesign:
	for k in parts.size():
		if parts[k].get_info().is_command:
			return rooted_at(k)
	return duplicate()


## With another part as the first one, on which all others hang.
func rooted_at(root: int) -> VesselDesign:
	var out := duplicate()
	if root <= 0:
		return out
	# Turns around the connections between the old and the new root.
	var chain := [root]
	while out.parts[chain[-1]].parent >= 0:
		chain.append(out.parts[chain[-1]].parent)
	var points := []
	for k: int in chain:
		points.append([out.parts[k].point, out.parts[k].parent_point])
	for step in range(1, chain.size()):
		var part := out.parts[chain[step]]
		part.parent = chain[step - 1]
		part.point = points[step - 1][1]
		part.parent_point = points[step - 1][0]
	out.parts[root].parent = -1
	out.parts[root].point = &""
	out.parts[root].parent_point = &""
	# Parents first.
	var order := out.get_branch(root)
	var numbers := {-1: -1}
	var sorted: Array[Part] = []
	for k in order:
		numbers[k] = sorted.size()
		sorted.append(out.parts[k])
	for part in sorted:
		part.parent = numbers[part.parent]
	out.parts = sorted
	return out


## A reusable, uncrewed branch. Its chosen mount lies in the hand's local frame.
## The root's former siblings are outside the branch; keep only complete internal links.
func as_assembly(root := 0) -> VesselDesign:
	var out := rooted_at(root)
	out.clear_people()
	out.wish.clear()
	out.destination = &""
	out.horizontal = false
	out.move(out.parts[0].at.affine_inverse())
	out.parts[0].twins = 0
	out.parts[0].mirror_pair = false
	var counts := {}
	for part in out.parts:
		counts[part.twins] = counts.get(part.twins, 0) + 1
	for part in out.parts:
		if part.twins > 0 and counts[part.twins] == 1:
			part.twins = 0
			part.mirror_pair = false
	return out


## A vessel that can fly. It still needs a world.
func build() -> Vessel:
	var out := Vessel.new()
	out.name = title.validate_node_name() if title.strip_edges() != "" else "Rocket"
	out.vessel_name = title
	out.destination = destination
	build_parts(out)
	return out


## The scenes of all parts below `root`, attached to each other. In the order of `parts`.
func build_parts(root: Node3D, crew_first := true) -> Array[RocketPart]:
	if crew_first:
		parts = rooted().parts
	var out: Array[RocketPart] = []
	for part in parts:
		var node := PartCatalogue.make(part.id)
		if node is WingPart:
			node.configure(part.get_info().wing)
		elif part.reflected:
			node.reflect_part()
		if node.has_method(&"align_axle"):
			node.align_axle(part.at)
		node.name = part.name
		node.stage = part.stage
		node.stretch = part.stretch
		node.ship_name = part.ship
		var above: Node3D = out[part.parent] if part.parent >= 0 else root
		node.transform = parts[part.parent].at.affine_inverse() * part.at if part.parent >= 0 else part.at
		above.add_child(node)
		out.append(node)
	return out


## Reads a rocket that was made as a scene in the editor.
static func from_vessel(vessel: Vessel) -> VesselDesign:
	var out := VesselDesign.new()
	out.title = vessel.vessel_name
	out.destination = vessel.destination
	var numbers := {}
	for node: RocketPart in vessel.find_children("*", "RocketPart", true, false):
		var part := Part.new()
		part.id = StringName(node.scene_file_path.get_file().get_basename())
		if PartCatalogue.get_info(part.id) == null:
			continue
		part.reflected = node.reflected
		part.name = node.name
		part.stage = node.stage
		part.parent = numbers.get(node.get_parent(), -1)
		part.at = node.transform
		part.stretch = node.stretch
		if node is WingPart:
			part.variant = part.get_info().resized(node.settings)
		part.ship = node.ship_name
		if part.parent >= 0:
			part.at = out.parts[part.parent].at * node.transform
			out._recognise(part)
		numbers[node] = out.parts.size()
		out.parts.append(part)
	out._recognise_twins()
	out.own_stages = true
	return out


## Finds the points at which two parts of a scene touch each other.
func _recognise(part: Part) -> void:
	var above := parts[part.parent]
	for mine in part.get_info().points:
		for other in above.get_info().points:
			if mine["kind"] == other["kind"]:
				var a: Vector3 = (part.at * part.get_info().get_point_at(mine["name"], part.stretch)).origin
				var b: Vector3 = (above.at * above.get_info().get_point_at(other["name"], above.stretch)).origin
				if a.distance_to(b) < 0.02:
					part.point = mine["name"]
					part.parent_point = other["name"]
					return


func _recognise_twins() -> void:
	var groups := {}
	for part in parts:
		if part.point == &"" and part.parent >= 0:
			var local := parts[part.parent].at.affine_inverse() * part.at
			var key := "%s %d %.2f" % [part.id, part.parent, local.origin.y]
			if not groups.has(key):
				groups[key] = []
			groups[key].append(part)
	for group: Array in groups.values():
		if group.size() > 1:
			var number := new_twins()
			for part: Part in group:
				part.twins = number


# --- Stages

## Does it hang on a docking port with its own port?
func is_docked(k: int) -> bool:
	var above := parts[k].parent
	return above >= 0 and parts[k].get_info().is_port and parts[above].get_info().is_port


## For each part the number of its ship: 0 for the one of the first part, more for ships with a seat that are
## docked to it from the start.
func get_ships() -> PackedInt32Array:
	var out := PackedInt32Array()
	out.resize(parts.size())
	var count := 0
	for k in parts.size():
		out[k] = out[parts[k].parent] if parts[k].parent >= 0 else 0
		if is_docked(k) and _has_seat(k):
			count += 1
			out[k] = count
	return out


## Between this port and the next docked one.
func _has_seat(from: int) -> bool:
	var open := [from]
	while not open.is_empty():
		var here: int = open.pop_back()
		if parts[here].get_info().is_command:
			return true
		for k in parts.size():
			if parts[k].parent == here and not is_docked(k):
				open.append(k)
	return false


## Names of the ships, in the order of get_ships().
func get_ship_names() -> PackedStringArray:
	var out := PackedStringArray([title])
	var ships := get_ships()
	for number in range(1, _count(ships)):
		var name := ""
		for k in parts.size():
			if ships[k] == number and parts[k].get_info().is_command:
				name = parts[k].ship
		out.append(name if name != "" else "Lander of " + title)
	return out


static func _count(ships: PackedInt32Array) -> int:
	var highest := 0
	for number in ships:
		highest = maxi(highest, number)
	return highest + 1


## The same rocket as something to be docked: in the hand it hangs on its free port. Null: it has none.
func as_payload() -> VesselDesign:
	for k in parts.size():
		if parts[k].get_info().is_port:
			var free := get_free_points(k).any(func(point: Dictionary) -> bool: return point["kind"] == AttachPoint.Kind.PORT)
			if free:
				var out := rooted_at(k)
				var back := out.parts[0].at.affine_inverse()
				for part in out.parts:
					part.at = back * part.at
					if part.get_info().is_command and part.ship == "":
						part.ship = title
				return out
	return null


## Everything between two decouplers is one section: its parts, the number of the section above, the decoupler,
## is it at the side, and to which ship it belongs.
func _get_sections() -> Array:
	var sections := []
	var of_part := {}
	var ships := get_ships()
	for k in parts.size():
		var part := parts[k]
		var is_new_ship := part.parent >= 0 and ships[k] != ships[part.parent]
		if part.parent < 0 or part.get_info().is_decoupler or is_new_ship:
			of_part[k] = sections.size()
			sections.append({"parts": [k], "above": of_part.get(part.parent, -1), "decoupler": k if part.get_info().is_decoupler and part.parent >= 0 else -1,
				"beside": part.get_info().goes_on_walls and not is_new_ship, "ship": ships[k]})
		else:
			of_part[k] = of_part[part.parent]
			sections[of_part[k]]["parts"].append(k)
	return sections


## The usual order: the lowest engines first; what is empty falls off when the next engines start; side
## boosters burn together with the stage that carries them; at last the capsule alone, then the parachute.
func order_stages() -> void:
	own_stages = false
	parts = rooted().parts
	for part in parts:
		part.stage = -1
	if parts.is_empty():
		return
	# Every ship has its own order. Those that are docked sleep until they are alone.
	var sections := _get_sections()
	var ships := get_ships()
	for ship in _count(ships):
		var steps := [] # The first one comes first. Each is a list of parts.
		var first := sections.find_custom(func(section: Dictionary) -> bool: return section["ship"] == ship)
		_order_section(first, sections, steps)
		var chutes := []
		for k in parts.size():
			if ships[k] == ship and parts[k].get_info().chute:
				chutes.append(k)
		if not chutes.is_empty():
			steps.append(chutes)
		steps = steps.filter(func(step: Array) -> bool: return not step.is_empty())
		for number in steps.size():
			for k: int in steps[number]:
				parts[k].stage = steps.size() - 1 - number


func _order_section(index: int, sections: Array, steps: Array) -> void:
	var own: Array = sections[index]["parts"].filter(func(k: int) -> bool: return parts[k].get_info().thrust > 0.0)
	var lift := own.duplicate()
	var sides := []
	var below := []
	for k in sections.size():
		if sections[k]["above"] == index and sections[k]["ship"] == sections[index]["ship"]:
			(sides if sections[k]["beside"] else below).append(k)
	for k: int in sides:
		lift.append_array(sections[k]["parts"].filter(func(n: int) -> bool: return parts[n].get_info().thrust > 0.0))
	for k: int in below:
		_order_section(k, sections, steps)
	# What was below falls off, and these engines start.
	steps.append(below.map(func(k: int) -> int: return sections[k]["decoupler"]) + lift)
	if not sides.is_empty():
		steps.append(sides.map(func(k: int) -> int: return sections[k]["decoupler"]))


## Moves a part, with its twins, to an earlier (+1) or later (-1) stage. A new one comes into being
## at both ends.
func move_stage(index: int, step: int) -> void:
	own_stages = true
	for k in get_twins(index):
		parts[k].stage += step
	close_gaps()


func close_gaps() -> void:
	var ships := get_ships()
	for ship in _count(ships):
		var used := {}
		for k in parts.size():
			if ships[k] == ship and parts[k].stage >= -1 and _acts(parts[k]):
				used[parts[k].stage] = true
		var order := used.keys()
		order.sort()
		for k in parts.size():
			if ships[k] == ship:
				parts[k].stage = order.find(parts[k].stage) if _acts(parts[k]) else -1


func _acts(part: Part) -> bool:
	var info := part.get_info()
	return info.thrust > 0.0 or info.is_decoupler or info.chute


## After a change of parts. The order of the player is kept as far as possible.
func update_stages() -> void:
	if not own_stages:
		order_stages()
		return
	var is_new := false
	for part in parts:
		is_new = is_new or (_acts(part) and part.stage < 0)
	if is_new:
		order_stages() # Simpler than guessing where a new engine belongs.
	else:
		close_gaps()


# --- What it can do

func has(property: StringName) -> bool:
	return parts.any(func(part: Part) -> bool: return part.get_info().get(property))


## Built to land elsewhere and to come back to another ship: it has no way home through the air.
# --- People

## Everybody on board, in the order of the parts.
func get_people() -> Array[String]:
	var out: Array[String] = []
	for part in parts:
		out.append_array(part.people)
	return out


## Name of the part: the people in it. For [method Vessel.place_crew].
func get_crew() -> Dictionary:
	var out := {}
	for part in parts:
		if not part.people.is_empty():
			out[StringName(part.name)] = part.people.duplicate()
	return out


## Number of the part in which somebody sits, or -1.
func find_person(who: String) -> int:
	return parts.find_custom(func(part: Part) -> bool: return who in part.people)


func count_free_seats(index: int) -> int:
	return parts[index].get_info().seats - parts[index].people.size()


## A free place, behind thick walls if possible, and not in a docked ship if possible. -1: none.
func find_free_seat() -> int:
	var ships := get_ships()
	var out := -1
	var best := -1
	for k in parts.size():
		if count_free_seats(k) > 0:
			var worth := (2 if ships[k] == 0 else 0) + int(parts[k].get_info().is_sheltered)
			if worth > best:
				best = worth
				out = k
	return out


func seat(who: String, index: int) -> bool:
	if count_free_seats(index) < 1:
		return false
	unseat(who)
	parts[index].people.append(who)
	return true


func unseat(who: String) -> void:
	for part in parts:
		part.people.erase(who)


func clear_people() -> void:
	for part in parts:
		part.people.clear()


func is_lander() -> bool:
	return has(&"legs") and has(&"is_port") and not has(&"chute")


func has_cockpit() -> bool:
	return parts.any(func(p: Part) -> bool: return p.id in [&"cockpit", &"jet_cockpit"])


func uses_runway() -> bool:
	return has_cockpit() and parts.any(func(p: Part) -> bool: return p.id in [&"main_gear", &"nose_gear"])


## "to the Moon and back", for lists.
func describe_goal() -> String:
	if uses_runway():
		return "Runway"
	if is_lander():
		return "a lander, to be docked"
	var goal := DESTINATIONS.get(destination, DESTINATIONS[&""]) as String
	return goal.left(1).to_lower() + goal.substr(1)


## Pairs of parts that are inside each other, although neither holds the other one.
func find_conflicts() -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for a in parts.size():
		for b in a:
			var one := parts[a]
			var other := parts[b]
			if one.parent != b and other.parent != a and overlap(one.get_info(), one.at, one.stretch, other.get_info(), other.at, other.stretch):
				out.append(Vector2i(b, a))
	return out


## Parts that hang in the air: neither at a point of another part nor on a wall.
func find_loose() -> Array[int]:
	var out: Array[int] = []
	for k in range(1, parts.size()):
		var part := parts[k]
		var info := part.get_info()
		var above := parts[part.parent]
		if part.point == &"":
			if not info.goes_on_walls and not (info.dual_mount() and above.get_info().has_walls):
				out.append(k)
		elif part.at.origin.distance_to(fit(above.at, above.get_info().get_point_at(part.parent_point, above.stretch), info.get_point_at(part.point, part.stretch)).origin) > 0.05:
			out.append(k)
	return out


func get_price() -> float:
	return parts.reduce(func(sum: float, part: Part) -> float: return sum + part.get_info().price, 0.0)


## Lowest and highest point, m.
func get_reach() -> Vector2:
	var out := Vector2(INF, -INF)
	for part in parts:
		var info := part.get_info()
		if not info.wing.is_empty():
			for p in info.wing_points:
				var y := (part.at * p).y
				out.x = minf(out.x, y)
				out.y = maxf(out.y, y)
			continue
		var end := part.at.origin.y + part.at.basis.y.y * info.height * part.stretch
		var wide := info.radius * sqrt(maxf(1.0 - part.at.basis.y.y * part.at.basis.y.y, 0.0)) # Lies on its side.
		out.x = minf(out.x, minf(part.at.origin.y, end) - wide)
		out.y = maxf(out.y, maxf(part.at.origin.y, end) + wide)
	return out if not parts.is_empty() else Vector2.ZERO


## Project wing vertices and the hangar's usual cylinders onto the wing and
## mounting axes. A long thin wing must not act like a tank as wide as its span.
static func _interval(info: PartInfo, at: Transform3D, stretch: float, axis: Vector3, piece := 0) -> Vector2:
	if not info.wing.is_empty():
		var local := at.basis.transposed() * axis
		var lo := INF
		var hi := -INF
		for point in info.wing_hulls[piece]:
			var d := point.dot(local)
			lo = minf(lo, d)
			hi = maxf(hi, d)
		return Vector2(lo, hi) + Vector2.ONE * at.origin.dot(axis)
	var line := _line(info, at, stretch)
	var start := line[0].dot(axis)
	var end := line[1].dot(axis)
	var wide := info.radius * axis.cross(at.basis.y).length()
	return Vector2(minf(start, end) - wide, maxf(start, end) + wide)


static func _axes(info: PartInfo, at: Transform3D) -> PackedVector3Array:
	if info.wing.is_empty():
		return PackedVector3Array([at.basis.x, at.basis.y, at.basis.z])
	return Transform3D(at.basis, Vector3.ZERO) * info.wing_axes


## Do two parts of this place and size run into each other? Exact for upright and flipped ones, about right for others.
static func overlap(a: PartInfo, a_at: Transform3D, a_stretch: float, b: PartInfo, b_at: Transform3D, b_stretch: float) -> bool:
	const TOUCH := 0.07 # m that do not count.
	if not a.wing.is_empty() or not b.wing.is_empty():
		# A single hull bridges the empty space under a gull bend or behind a sweep break.
		var a_axes := _axes(a, a_at)
		var b_axes := _axes(b, b_at)
		for ia in maxi(1, a.wing_hulls.size()):
			var left := a_axes.slice(ia * 6, ia * 6 + 6) if not a.wing.is_empty() else a_axes
			for ib in maxi(1, b.wing_hulls.size()):
				var right := b_axes.slice(ib * 6, ib * 6 + 6) if not b.wing.is_empty() else b_axes
				var intersects := true
				for axis in left + right:
					var first := _interval(a, a_at, a_stretch, axis, ia)
					var second := _interval(b, b_at, b_stretch, axis, ib)
					var allowance := minf(TOUCH, 0.25 * minf(first.y - first.x, second.y - second.x))
					if first.y <= second.x + allowance or second.y <= first.x + allowance:
						intersects = false
						break
				if intersects:
					return true
		return false
	var a_line := _line(a, a_at, a_stretch)
	var b_line := _line(b, b_at, b_stretch)
	var way := a_at.basis.y.normalized()
	if absf(way.dot(b_at.basis.y.normalized())) > 0.95:
		# Beside each other or one behind the other: two upright cylinders in the axes of `a`.
		var from := (b_line[0] - a_line[0]).dot(way)
		var to := (b_line[1] - a_line[0]).dot(way)
		if minf(a.height * a_stretch, maxf(from, to)) - maxf(0.0, minf(from, to)) < TOUCH:
			return false
		var beside: Vector3 = b_line[0] - a_line[0]
		return (beside - way * beside.dot(way)).length() < a.radius + b.radius - TOUCH
	# Crooked: distance between both axes, without the round ends.
	var near := Geometry3D.get_closest_points_between_segments(_shorter(a_line, a.radius)[0], _shorter(a_line, a.radius)[1], _shorter(b_line, b.radius)[0], _shorter(b_line, b.radius)[1])
	return near[0].distance_to(near[1]) < (a.radius + b.radius) * 0.9 - TOUCH


## The axis of a part, from its lower to its upper end.
static func _line(info: PartInfo, at: Transform3D, stretch: float) -> Array[Vector3]:
	var low := at.origin + at.basis.x * info.radius if info.goes_on_walls else at.origin
	return [low, low + at.basis.y.normalized() * info.height * stretch]


static func _shorter(line: Array[Vector3], by: float) -> Array[Vector3]:
	var way := line[1] - line[0]
	var cut := minf(by, way.length() * 0.45)
	return [line[0] + way.normalized() * cut, line[1] - way.normalized() * cut]


# --- Files

func to_dictionary() -> Dictionary:
	var list := []
	for part in parts:
		var basis := part.at.basis
		var origin := part.at.origin
		var numbers := [basis.x.x, basis.x.y, basis.x.z, basis.y.x, basis.y.y, basis.y.z, basis.z.x, basis.z.y, basis.z.z, origin.x, origin.y, origin.z]
		list.append({
			"id": String(part.id), "name": part.name, "parent": part.parent, "stage": part.stage, "twins": part.twins,
			"point": String(part.point), "parent_point": String(part.parent_point), "stretch": part.stretch, "ship": part.ship, "people": part.people.duplicate(),
			"at": numbers.map(func(x: float) -> float: return snappedf(x, 1.0e-6)),
		})
		if part.mirror_pair:
			list[-1]["mirror_pair"] = true
		if part.reflected:
			list[-1]["reflected"] = true
		if not part.get_info().wing.is_empty():
			list[-1]["wing"] = part.get_info().wing.duplicate()
	var data := {"format": FORMAT, "title": title, "destination": String(destination), "own_stages": own_stages, "wish": Array(wish), "parts": list}
	if not description.is_empty():
		data["description"] = description
	if horizontal:
		data["horizontal"] = true
	return data


## Null if a part does not exist here, or if the text is not a rocket.
static func from_dictionary(data: Dictionary) -> VesselDesign:
	if int(data.get("format", 0)) != FORMAT or not data.get("parts") is Array:
		return null
	var out := VesselDesign.new()
	out.title = data.get("title", "Rocket")
	if data.get("description") is String:
		out.description = data.description
	out.horizontal = data.get("horizontal", false)
	out.destination = StringName(data.get("destination", ""))
	out.own_stages = data.get("own_stages", false)
	out.wish = PackedFloat64Array(data.get("wish", []))
	for about in data["parts"]:
		if not about is Dictionary or not about.has_all(["id", "parent", "name", "stage", "twins", "at"]):
			return null
		if not about.at is Array or about.at.size() != 12:
			return null
		if (out.parts.is_empty() and int(about.parent) != -1) or (not out.parts.is_empty() and int(about.parent) < 0):
			return null
		var part := Part.new()
		part.id = StringName(about["id"])
		if PartCatalogue.get_info(part.id) == null or int(about["parent"]) >= out.parts.size():
			return null
		if not part.get_info().wing.is_empty():
			if not about.get("wing", {}) is Dictionary:
				return null
			part.variant = part.get_info().resized(about.get("wing", {}))
		part.name = about["name"]
		part.parent = int(about["parent"])
		part.stage = int(about["stage"])
		part.twins = int(about["twins"])
		part.mirror_pair = about.get("mirror_pair", false)
		part.reflected = about.get("reflected", false)
		part.point = StringName(about["point"])
		part.parent_point = StringName(about["parent_point"])
		part.stretch = about["stretch"]
		part.ship = about.get("ship", "")
		part.people.assign(about.get("people", []))
		var n: Array = about["at"]
		part.at = Transform3D(Basis(Vector3(n[0], n[1], n[2]), Vector3(n[3], n[4], n[5]), Vector3(n[6], n[7], n[8])).orthonormalized(), Vector3(n[9], n[10], n[11]))
		out.parts.append(part)
	return out


static func path_of(rocket_title: String, folder := FOLDER) -> String:
	return folder.path_join(rocket_title.strip_edges().validate_filename() + ".json")


func save_assembly(label: String, folder := ASSEMBLIES) -> Error:
	if is_empty() or label.strip_edges().is_empty():
		return ERR_INVALID_PARAMETER
	var assembly := as_assembly()
	assembly.title = label.strip_edges()
	return assembly.save(folder)


## Only data that belongs in the library counts towards unsaved changes.
## A seat assignment or launch window is for this flight, not the design.
func library_data() -> Dictionary:
	var data := to_dictionary()
	data.wish = []
	for part: Dictionary in data.parts:
		part.people = []
	return data


func save(folder := FOLDER) -> Error:
	var error := DirAccess.make_dir_recursive_absolute(folder)
	if error != OK:
		return error
	var path := path_of(title, folder)
	var pending := path + ".new"
	var file := FileAccess.open(pending, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(JSON.stringify(library_data(), "\t", false, true))
	file.flush()
	error = file.get_error()
	file.close()
	if error == OK:
		error = DirAccess.rename_absolute(pending, path)
	if error != OK:
		DirAccess.remove_absolute(pending)
	return error


static func load_file(path: String) -> VesselDesign:
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return from_dictionary(data) if data is Dictionary else null


static func get_saved_titles(folder := FOLDER) -> PackedStringArray:
	var out := PackedStringArray()
	if not DirAccess.dir_exists_absolute(folder):
		return out
	for file in DirAccess.get_files_at(folder):
		if file.ends_with(".json"):
			out.append(file.get_basename())
	return out
