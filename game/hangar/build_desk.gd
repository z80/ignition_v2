class_name BuildDesk
extends Node3D
## The rocket in the hall and the hand of the player: takes parts, shows where they fit, puts them on.
##
## All changes happen on the design; after each of them the visible rocket is made anew.

signal changed ## The design is different now.
signal hand_changed
signal design_opened
signal lifted(change: float)
signal panned(change: float)
signal said(text: String)
signal did(what: StringName) ## put, take or no; for sounds.
signal crew_changed ## Somebody has another place, or is in the hand.

const LAYER := 1 << 15 ## Only for finding parts with the mouse.
const REACH := 85.0 ## So close to a point the part snaps, in pixels of a screen with 900 lines.
const LONGEST_HISTORY := 100
const FACE := 34.0 ## Size of the faces beside the rocket, in pixels of a screen with 900 lines.

var design := VesselDesign.new()
var held: VesselDesign ## What hangs on the mouse; null: nothing.
var camera: Camera3D
var symmetry := 1
var hovered := -1 ## Part under the mouse.
var is_active := false
var person := "" ## Who hangs on the mouse. Empty: nobody.
var player := "" ## Who the player is: he has a place in the rocket from the beginning.
var can_fly := func(_who: String) -> bool: return true ## Asks the agency.
var nodes: Array[RocketPart] = []

## Where the mouse is on the screen. A test can put its own hand here.
var get_mouse := func() -> Vector2: return get_viewport().get_mouse_position()

var _shown := Node3D.new()
var _ghosts: Array[Node3D] = []
var _targets: Array[Dictionary] = [] ## Where the held part would go: "parent", "at", "point", "parent_point", "stretch".
var _problem := "" ## Why it cannot go there.
var _turn := 0.0
var _undo: Array[Dictionary] = []
var _redo: Array[Dictionary] = []
var picked_wing := -1 ## Index before picking it up; allows applying edits without repositioning.
var _wing_mounts: Array[Dictionary] = []
var _before_pick := {} ## The rocket before a part was taken off.
var _middle_part := -1
var _middle_motion := Vector2.ZERO
var _panning := false
var _press := Vector2.INF ## Where the mouse button went down, while it is held.
var _good := _tint(Color(0.35, 1.0, 0.45, 0.30))
var _bad := _tint(Color(1.0, 0.25, 0.15, 0.45))
var _loose := _tint(Color(0.6, 0.8, 1.0, 0.22))
var _bright := _tint(Color(1.0, 0.85, 0.4, 0.22))
var _offset := 7.0
var _wrong := {} ## Numbers of parts that are inside of others, or loose: red.
var _player_is_out := false ## Taken off by hand: then he is not put back by himself.
var _hangs := 7.0 ## Where the rocket hung when the hand took something.


func _init() -> void:
	add_child(_shown)


static func _tint(color: Color) -> StandardMaterial3D:
	var out := StandardMaterial3D.new()
	out.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	out.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	out.albedo_color = color
	return out


# --- The rocket

func set_design(new_design: VesselDesign) -> void:
	drop()
	design = new_design
	person = ""
	_player_is_out = false
	_undo.clear()
	_redo.clear()
	_offset = _get_offset()
	_shown.position.y = _offset
	_show()
	design_opened.emit()


func _show() -> void:
	hovered = -1
	_middle_part = -1
	for child in _shown.get_children():
		_shown.remove_child(child)
		child.queue_free()
	nodes = design.build_parts(_shown)
	for k in nodes.size():
		var body := StaticBody3D.new()
		body.collision_layer = LAYER
		body.collision_mask = 0
		body.set_meta(&"part", k)
		for shape: CollisionShape3D in nodes[k].get_own("CollisionShape3D"):
			var copy := CollisionShape3D.new()
			copy.shape = shape.shape
			copy.transform = nodes[k]._relative(shape)
			body.add_child(copy)
		nodes[k].add_child(body)
	_wrong.clear()
	for pair in design.find_conflicts():
		_wrong[pair.x] = true
		_wrong[pair.y] = true
	for k in design.find_loose():
		_wrong[k] = true
	_paint_over({})
	_check_people()
	changed.emit()


## Hangs high enough for everything below it.
func _get_offset() -> float:
	if design.is_empty():
		return 7.0
	var out := maxf(7.0 - design.parts[0].at.origin.y, 1.1 - _get_lowest())
	return maxf(out, _hangs) if held else out # Never sinks while something is in the hand.


## The lower end of the rocket, with the room that the held part needs below it.
func _get_lowest() -> float:
	var out := design.get_reach().x
	if held == null or held.parts[0].get_info().goes_on_walls:
		return out
	var reach := held.get_reach()
	for place_: Dictionary in _get_fitting_points():
		if (place_["at"] as Transform3D).basis.y.y < -0.9:
			out = minf(out, (place_["at"] as Transform3D).origin.y - (reach.y - reach.x))
	return out


## All free points at which the held part can go: "parent", "name", and "at" in the axes of the rocket.
func _get_fitting_points() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if held == null or design.is_empty() or held.parts[0].get_info().goes_on_walls:
		return out
	var info := held.parts[0].get_info()
	var free := held.get_free_points(0)
	for parent in design.parts.size():
		var part := design.parts[parent]
		for theirs in design.get_free_points(parent):
			if free.any(func(mine: Dictionary) -> bool: return _fits(part.get_info(), theirs, info, mine)):
				out.append({"parent": parent, "name": theirs["name"], "at": part.at * part.get_info().get_point_at(theirs["name"], part.stretch)})
	return out


## Middle and height of what is there, for the camera.
func get_extent() -> Vector2:
	if design.is_empty():
		return Vector2(7.5, 2.0)
	var reach := design.get_reach()
	reach.x = minf(reach.x, _get_lowest())
	var extent := reach.y - reach.x
	for part in design.parts:
		for point in part.get_info().wing_points:
			var at := part.at * point
			extent = maxf(extent, 2.0 * Vector2(at.x, at.z).length())
	return Vector2((reach.x + reach.y) * 0.5 + _get_offset(), extent)


func get_top() -> float:
	return design.get_reach().y + _offset if not design.is_empty() else 11.0


# --- History

func _remember(state: Dictionary) -> void:
	_undo.append(state)
	if _undo.size() > LONGEST_HISTORY:
		_undo.pop_front()
	_redo.clear()


## Before a change that comes from outside, for example of the stages.
func remember() -> void:
	_remember(design.to_dictionary())


func undo() -> void:
	if held:
		put_back()
	elif not _undo.is_empty():
		_redo.append(design.to_dictionary())
		design = VesselDesign.from_dictionary(_undo.pop_back())
		_show()


func redo() -> void:
	if not held and not _redo.is_empty():
		_undo.append(design.to_dictionary())
		design = VesselDesign.from_dictionary(_redo.pop_back())
		_show()


## An empty hall. Undo brings the old rocket back.
func remember_all_and_clear() -> void:
	drop()
	if not design.is_empty():
		remember()
	design = VesselDesign.new()
	_show()
	design_opened.emit()


func can_undo() -> bool:
	return held != null or not _undo.is_empty()


func can_redo() -> bool:
	return not _redo.is_empty()


# --- The hand

## A new part from the catalogue.
func take_new(id: StringName) -> void:
	drop()
	var fresh := VesselDesign.new()
	fresh.add(id, -1, Transform3D.IDENTITY)
	_before_pick = design.to_dictionary()
	_hold(fresh)


## A whole ship that will be docked. False: it has no free port.
func take_payload(payload: VesselDesign) -> bool:
	drop()
	var ship := payload.as_payload()
	if ship == null:
		return false
	_before_pick = design.to_dictionary()
	_hold(ship)
	return true


## Takes a part off the rocket, with everything that hangs on it and with its twins.
func pick(index: int) -> void:
	if index == 0 and design.parts.size() > 1:
		said.emit("Everything hangs on this part. Take the others off first.")
		return
	_before_pick = design.to_dictionary()
	var twins := design.get_twins(index)
	var branch := design.copy_branch(index)
	_wing_mounts.clear()
	if not branch.parts[0].get_info().wing.is_empty():
		for twin in twins:
			_wing_mounts.append({"at": design.parts[twin].at, "stretch": 1.0})
	if twins.size() > 1:
		symmetry = twins.size()
	design.remove(twins)
	design.update_stages()
	_show()
	_hold(branch, index if not branch.parts[0].get_info().wing.is_empty() else -1)


## The same once more, without taking it off.
func copy(index: int) -> void:
	drop()
	_before_pick = design.to_dictionary()
	var twin := design.copy_branch(index)
	twin.clear_people()
	_hold(twin)


func _hold(branch: VesselDesign, wing_index := -1) -> void:
	picked_wing = wing_index
	if wing_index < 0:
		_wing_mounts.clear()
	for part in branch.parts:
		part.stage = -1 if not design.own_stages else part.stage
	_hangs = _offset
	held = branch
	did.emit(&"take")
	_turn = 0.0
	hand_changed.emit()


## Shape changes stay in the hand. Place commits one history entry, put_back cancels.
func resize_wing(dimensions: Dictionary) -> void:
	if held == null or held.parts[0].get_info().wing.is_empty():
		return
	var part := held.parts[0]
	part.variant = part.get_info().resized(dimensions)
	_problem = _find_problem()


func apply_wing() -> void:
	if held == null or picked_wing < 0:
		return
	var before := VesselDesign.from_dictionary(_before_pick)
	var info := held.parts[0].get_info()
	var edited := before.get_twins(picked_wing)
	for index in edited:
		var part := before.parts[index]
		part.variant = info.on_mount(part.at)
	for pair in before.find_conflicts():
		if pair.x in edited or pair.y in edited:
			said.emit("No room for that wing. Try a smaller size or move it.")
			return
	_remember(_before_pick)
	design = before
	held = null
	_clear_ghosts()
	_show()
	hand_changed.emit()
	did.emit(&"put")


## Throws away what is in the hand.
func drop() -> void:
	if held == null:
		return
	var is_new := JSON.stringify(_before_pick) == JSON.stringify(design.to_dictionary())
	held = null
	_clear_ghosts()
	if not is_new:
		_remember(_before_pick)
	hand_changed.emit()


## As if it had never been taken.
func put_back() -> void:
	if person != "":
		put_person(Vector2(-1000.0, -1000.0))
	if held == null:
		return
	held = null
	_clear_ghosts()
	design = VesselDesign.from_dictionary(_before_pick)
	_show()
	hand_changed.emit()


## Puts the held part where its ghost is. `keep`: and takes another one of the same kind.
func place(keep := false) -> bool:
	if held == null or _targets.is_empty():
		return false
	if _problem != "":
		said.emit(_problem)
		did.emit(&"no")
		return false
	_remember(_before_pick)
	var twins := design.new_twins() if _targets.size() > 1 else 0
	for target in _targets:
		design.put_in(held, target["parent"], target["at"], target["point"], target["parent_point"], twins, target["stretch"])
		held.clear_people() # Nobody sits in two places.
	design.update_stages()
	did.emit(&"put")
	var again := held
	held = null
	_clear_ghosts()
	_show()
	if keep:
		_before_pick = design.to_dictionary()
		_hold(again)
	hand_changed.emit()
	return true


# --- People

## Everybody has one place, can fly, and the player is on board.
func _check_people() -> void:
	var seen := {}
	for part in design.parts:
		part.people.assign(part.people.filter(func(who: String) -> bool: return not seen.has(who) and can_fly.call(who)))
		part.people.resize(mini(part.people.size(), part.get_info().seats))
		for who in part.people:
			seen[who] = true
	if player != "" and held == null and person == "" and not _player_is_out and not seen.has(player) and can_fly.call(player):
		var free := design.find_free_seat()
		if free >= 0:
			design.seat(player, free)


## From the list, or from his place in the rocket.
func take_person(who: String) -> void:
	drop()
	if design.find_person(who) >= 0:
		remember()
		design.unseat(who)
	_player_is_out = _player_is_out or who == player
	person = who
	did.emit(&"take")
	crew_changed.emit()


## Onto the place under the mouse; whoever sat there goes back into the list. Elsewhere: back into the list himself.
func put_person(at: Vector2) -> void:
	var who := person
	person = ""
	var seat := find_seat(at)
	if not seat.is_empty():
		remember()
		if seat["who"] != "":
			design.unseat(seat["who"])
			_player_is_out = _player_is_out or seat["who"] == player
		design.seat(who, seat["part"])
		_player_is_out = _player_is_out and who != player
		did.emit(&"put")
	crew_changed.emit()


## All places beside the rocket: "at" (on the screen), "part", "who" (empty: free).
func get_seats() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if camera == null:
		return out
	var s := get_viewport().get_visible_rect().size.y / 900.0
	for k in design.parts.size():
		var part := design.parts[k]
		var info := part.get_info()
		if info.seats < 1:
			continue
		var middle: Vector3 = _shown.global_transform * (part.at * Vector3(0.0, info.height * 0.5, 0.0))
		var wall := middle + camera.global_basis.x * (info.radius + 0.25)
		if camera.is_position_behind(wall):
			continue
		var at := camera.unproject_position(wall) + Vector2(FACE * 0.7 * s, 0.0)
		for number in info.seats:
			out.append({"at": at + Vector2((FACE + 6.0) * s * number, 0.0), "part": k, "who": part.people[number] if number < part.people.size() else ""})
	return out


## The nearest place at this point of the screen, or nothing.
func find_seat(at: Vector2, reach := 1.0) -> Dictionary:
	var out := {}
	var nearest := FACE * reach * get_viewport().get_visible_rect().size.y / 900.0
	for seat in get_seats():
		var away := at.distance_to(seat["at"])
		if away < nearest:
			nearest = away
			out = seat
	return out


## The mouse button goes up: a part that was dragged is put down.
func release(at: Vector2) -> void:
	if person != "" and _press != Vector2.INF and at.distance_to(_press) > 14.0:
		put_person(at)
	if held and _press != Vector2.INF and at.distance_to(_press) > 14.0:
		find_targets(at)
		place()
	_press = Vector2.INF


func press_at(at: Vector2) -> void:
	_press = at


func remove_part(index: int) -> void:
	if index == 0 and design.parts.size() > 1:
		said.emit("Everything hangs on this part. Take the others off first.")
		return
	remember()
	design.remove(design.get_twins(index))
	design.update_stages()
	_show()


func change_symmetry() -> void:
	const COUNTS := [1, 2, 3, 4, 6]
	symmetry = COUNTS[(COUNTS.find(symmetry) + 1) % COUNTS.size()]
	hand_changed.emit()


# --- Where it fits

## Fills the list of places for the held part under this point of the screen.
func find_targets(mouse: Vector2) -> void:
	_targets.clear()
	_problem = ""
	if held == null:
		return
	var first := held.parts[0]
	if design.is_empty():
		_targets.append({"parent": -1, "at": Transform3D.IDENTITY, "point": &"", "parent_point": &"", "stretch": 1.0})
		return
	if first.get_info().goes_on_walls:
		_find_wall(mouse)
	else:
		_find_point(mouse)
	if not _targets.is_empty():
		_problem = _find_problem()


func _find_wall(mouse: Vector2) -> void:
	var hit := ray(mouse)
	if hit.is_empty():
		return
	var index: int = hit["collider"].get_meta(&"part")
	var info := design.parts[index].get_info()
	if not info.has_walls:
		return
	var there: Vector3 = (_shown.global_transform * design.parts[index].at).affine_inverse() * hit["position"]
	put_on_wall(index, atan2(there.z, there.x), there.y, Vector2(there.x, there.z).length(), Input.is_key_pressed(KEY_SHIFT))


## Also for tests: the ghosts go onto the wall of this part.
func put_on_wall(index: int, angle: float, y: float, radius: float, free := false) -> void:
	_targets.clear()
	var info := held.parts[0].get_info()
	if not free:
		angle = snappedf(angle, PI / 12.0)
		y = snappedf(y, 0.05)
	y = clampf(y, 0.0, design.parts[index].get_info().height * design.parts[index].stretch)
	for parent in design.get_twins(index):
		for k in symmetry:
			_targets.append({
				"parent": parent, "at": VesselDesign.on_wall(design.parts[parent].at, angle + TAU * k / symmetry, y, radius + info.wall_distance),
				"point": &"", "parent_point": &"", "stretch": 1.0,
			})
	_problem = _find_problem()


func _find_point(mouse: Vector2) -> void:
	var info := held.parts[0].get_info()
	var free := held.get_free_points(0)
	var reach := REACH * get_viewport().get_visible_rect().size.y / 900.0
	for parent in design.parts.size():
		var above := design.parts[parent]
		for theirs in design.get_free_points(parent):
			for mine in free:
				if not _fits(above.get_info(), theirs, info, mine):
					continue
				var target := _make_target(parent, theirs, info, mine)
				var place_ := _shown.global_transform * (target["at"] as Transform3D)
				var middle := place_ * Vector3(0.0, info.height * 0.5, 0.0)
				var point := _shown.global_transform * above.at * above.get_info().get_point_at(theirs["name"], above.stretch).origin
				var distance := minf(_on_screen(middle).distance_to(mouse), _on_screen(point).distance_to(mouse))
				if distance < reach:
					reach = distance
					_targets = [target]
	if _targets.is_empty():
		return
	var best := _targets[0]
	for twin in design.get_twins(best["parent"]):
		# The others too, if nothing is there yet.
		var is_free := design.get_free_points(twin).any(func(point: Dictionary) -> bool: return point["name"] == best["parent_point"])
		if twin != best["parent"] and is_free:
			_targets.append(_make_target(twin, design.parts[twin].get_info().get_point(best["parent_point"]), info, info.get_point(best["point"])))


func _fits(their_info: PartInfo, theirs: Dictionary, info: PartInfo, mine: Dictionary) -> bool:
	if theirs["kind"] != mine["kind"]:
		return false
	if theirs["kind"] == AttachPoint.Kind.SIDE:
		return their_info.goes_on_walls != info.goes_on_walls # Something has to hold it.
	if theirs["kind"] == AttachPoint.Kind.PORT:
		return true # Whole ships, upside down or sideways.
	if info.is_port or their_info.is_port:
		return true # A port may also look down.
	# One looks up, the other one down: nothing is put on upside down.
	return (theirs["at"] as Transform3D).basis.y.dot((mine["at"] as Transform3D).basis.y) < -0.9


func _make_target(parent: int, theirs: Dictionary, info: PartInfo, mine: Dictionary) -> Dictionary:
	var above := design.parts[parent]
	var stretch := VesselDesign.stretch_for(info, above.get_info()) if theirs["kind"] == AttachPoint.Kind.SKIRT else 1.0
	return {
		"parent": parent, "point": mine["name"], "parent_point": theirs["name"], "stretch": stretch,
		"at": VesselDesign.fit(above.at, above.get_info().get_point_at(theirs["name"], above.stretch), info.get_point_at(mine["name"], stretch),
			_turn if theirs["kind"] != AttachPoint.Kind.SIDE else 0.0),
	}


## Would it run into something?
func _find_problem() -> String:
	for target in _targets:
		for part in held.parts:
			var at: Transform3D = target["at"] * part.at
			var info := part.get_info().on_mount(at) if part == held.parts[0] else part.get_info()
			for k in design.parts.size():
				var other := design.parts[k]
				if k != target["parent"] and VesselDesign.overlap(info, at, 1.0, other.get_info(), other.at, other.stretch):
					return "No room: the %s is in the way." % other.get_info().title.to_lower()
	for a in _targets.size():
		for b in a:
			for part in held.parts:
				for other in held.parts:
					var left: Transform3D = _targets[a]["at"] * part.at
					var right: Transform3D = _targets[b]["at"] * other.at
					var one := part.get_info().on_mount(left) if part == held.parts[0] else part.get_info()
					var two := other.get_info().on_mount(right) if other == held.parts[0] else other.get_info()
					if VesselDesign.overlap(one, left, 1.0, two, right, 1.0):
						return "No room for %d of them. Press %s for fewer." % [_targets.size(), Actions.label(&"symmetry")]
	return ""


func get_targets() -> Array[Dictionary]:
	return _targets


func get_problem() -> String:
	return _problem


func ray(mouse: Vector2) -> Dictionary:
	var from := camera.project_ray_origin(mouse)
	var query := PhysicsRayQueryParameters3D.create(from, from + camera.project_ray_normal(mouse) * 100.0, LAYER)
	return get_world_3d().direct_space_state.intersect_ray(query)


func _on_screen(place_: Vector3) -> Vector2:
	return Vector2.INF if camera.is_position_behind(place_) else camera.unproject_position(place_)


# --- Pictures of the hand

func _process(delta: float) -> void:
	var before := _offset
	_offset = lerpf(_offset, _get_offset(), 1.0 - exp(-delta * 7.0))
	_shown.position.y = _offset
	if is_active and _offset != before:
		lifted.emit(_offset - before)
	if not is_active or camera == null:
		return
	var mouse: Vector2 = get_mouse.call()
	var over_panel := get_viewport().gui_get_hovered_control() != null
	if held:
		if not over_panel:
			find_targets(mouse)
		else:
			_targets.clear()
			_problem = ""
		_show_ghosts(mouse, over_panel and not held.parts[0].get_info().wing.is_empty())
	else:
		var over_face: bool = person != "" or find_seat(mouse, 0.55).get("who", "") != ""
		var hit := {} if over_panel or over_face else ray(mouse)
		_hover(hit["collider"].get_meta(&"part") if not hit.is_empty() else -1)


func _hover(index: int) -> void:
	if index == hovered:
		return
	hovered = index
	var branch := {}
	if index >= 0:
		for twin in design.get_twins(index):
			for k in design.get_branch(twin):
				branch[k] = true
	_paint_over(branch)


## `bright`: numbers of the parts that the mouse would take.
func _paint_over(bright: Dictionary) -> void:
	for k in nodes.size():
		for model: MeshInstance3D in nodes[k].get_own("MeshInstance3D"):
			model.material_overlay = _bright if bright.has(k) else (_bad if _wrong.has(k) else null)


func _clear_ghosts() -> void:
	_targets.clear()
	_problem = ""
	for ghost in _ghosts:
		ghost.queue_free()
	_ghosts.clear()


func _show_ghosts(mouse: Vector2, editing := false) -> void:
	# The original mounts are for preview only, never a new click target.
	var places := _wing_mounts if editing else _targets
	var count := places.size() if editing else maxi(places.size(), 1)
	while _ghosts.size() > count:
		_ghosts.pop_back().queue_free()
	while _ghosts.size() < count:
		var ghost := Node3D.new()
		_shown.get_parent().add_child(ghost)
		held.duplicate().build_parts(ghost)
		_ghosts.append(ghost)
	var look := _loose if editing or places.is_empty() else (_good if _problem == "" else _bad)
	for k in count:
		if places.is_empty():
			# Hangs on the mouse, in the plane of the rocket.
			var plane := Plane(-camera.global_basis.z, _shown.global_position)
			var there: Variant = plane.intersects_ray(camera.project_ray_origin(mouse), camera.project_ray_normal(mouse))
			if there == null:
				there = _shown.global_position
			var first_info := held.parts[0].get_info()
			var offset := Vector3.UP * first_info.height * 0.5 if first_info.wing.is_empty() else Vector3.ZERO
			_ghosts[k].global_transform = Transform3D(Basis(), there - offset)
		else:
			_ghosts[k].global_transform = _shown.global_transform * (places[k]["at"] as Transform3D)
		var first := true
		for part: RocketPart in _ghosts[k].find_children("*", "RocketPart", true, false):
			if first:
				if part is WingPart:
					var info := held.parts[0].get_info()
					if not places.is_empty():
						info = info.on_mount(places[k]["at"])
					if part.settings != info.wing:
						part.configure(info.wing)
				part.stretch = places[k]["stretch"] if not places.is_empty() else 1.0
				first = false
			for model: MeshInstance3D in part.get_own("MeshInstance3D"):
				model.material_overlay = look
				model.transparency = 0.25


## All points where the held part can go, on the screen. Drawn by build_marks.gd as green balls.
func get_marks() -> PackedVector2Array:
	var out := PackedVector2Array()
	for point in _get_fitting_points():
		var place_: Vector3 = _shown.global_transform * (point["at"] as Transform3D).origin
		if not camera.is_position_behind(place_):
			out.append(camera.unproject_position(place_))
	return out


# --- Mouse and keys

func _unhandled_input(event: InputEvent) -> void:
	if not is_active:
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_MIDDLE and event.pressed:
		_middle_motion = Vector2.ZERO
		_panning = false
	# A middle click copies only on release. Never pick up a branch during a pan.
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_MIDDLE and event.is_action(&"copy_part"):
		if event.pressed:
			_middle_part = hovered
		else:
			if not _panning and _middle_part >= 0 and _middle_part == hovered and held == null and person == "":
				copy(_middle_part)
			_middle_part = -1
			_panning = false
	elif event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_MIDDLE:
		_middle_motion += event.relative
		if _panning or _middle_motion.length() >= 6.0:
			_panning = true
			if _middle_motion.y != 0.0:
				panned.emit(_middle_motion.y * 0.02)
			_middle_motion = Vector2.ZERO
	elif event.is_action_pressed(&"place_part"):
		var at: Vector2 = get_mouse.call()
		var seat := find_seat(at, 0.55)
		if person != "":
			put_person(at)
		elif held == null and not seat.is_empty() and seat["who"] != "":
			press_at(at)
			take_person(seat["who"])
		elif held:
			find_targets(at)
			if not place(Input.is_key_pressed(KEY_CTRL)) and _targets.is_empty():
				said.emit("Move it to a green ball: a free docking port." if held.parts.size() > 1 and held.parts[0].get_info().is_port else "Move it to a green ball." if not held.parts[0].get_info().goes_on_walls else "Move it onto the wall of a tank.")
		elif hovered >= 0:
			press_at(at)
			pick(hovered)
	elif event.is_action_released(&"place_part"):
		release(get_mouse.call())
	elif event.is_action_pressed(&"copy_part") and hovered >= 0:
		copy(hovered)
	elif event.is_action_pressed(&"delete_part"):
		if person != "":
			put_person(Vector2(-1000.0, -1000.0))
		elif held:
			drop()
		elif hovered >= 0:
			remove_part(hovered)
	elif event.is_action_pressed(&"rotate_part_left"):
		_turn += PI / 12.0
	elif event.is_action_pressed(&"rotate_part_right"):
		_turn -= PI / 12.0
	elif event.is_action_pressed(&"symmetry"):
		change_symmetry()
	elif event.is_action_pressed(&"ui_undo", true):
		undo()
	elif event.is_action_pressed(&"ui_redo", true):
		redo()
