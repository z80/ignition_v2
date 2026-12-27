class_name BuildDesk
extends Node3D
## The rocket in the hall and the hand of the player: takes parts, shows where they fit, puts them on.
##
## All changes happen on the design; after each of them the visible rocket is made anew.

signal changed ## The design is different now.
signal hand_changed
signal said(text: String)
signal did(what: StringName) ## put, take or no; for sounds.

const LAYER := 1 << 15 ## Only for finding parts with the mouse.
const REACH := 85.0 ## So close to a point the part snaps, in pixels of a screen with 900 lines.
const LONGEST_HISTORY := 100

var design := VesselDesign.new()
var held: VesselDesign ## What hangs on the mouse; null: nothing.
var camera: Camera3D
var symmetry := 1
var hovered := -1 ## Part under the mouse.
var is_active := false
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
var _before_pick := {} ## The rocket before a part was taken off.
var _press := Vector2.INF ## Where the mouse button went down, while it is held.
var _good := _tint(Color(0.35, 1.0, 0.45, 0.30))
var _bad := _tint(Color(1.0, 0.25, 0.15, 0.45))
var _loose := _tint(Color(0.6, 0.8, 1.0, 0.22))
var _bright := _tint(Color(1.0, 0.85, 0.4, 0.22))
var _offset := 7.0
var _wrong := {} ## Numbers of parts that are inside of others, or loose: red.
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
	_undo.clear()
	_redo.clear()
	_offset = _get_offset()
	_show()


func _show() -> void:
	hovered = -1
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
	return Vector2((reach.x + reach.y) * 0.5 + _get_offset(), reach.y - reach.x)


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
	if twins.size() > 1:
		symmetry = twins.size()
	design.remove(twins)
	design.update_stages()
	_show()
	_hold(branch)


## The same once more, without taking it off.
func copy(index: int) -> void:
	drop()
	_before_pick = design.to_dictionary()
	_hold(design.copy_branch(index))


func _hold(branch: VesselDesign) -> void:
	for part in branch.parts:
		part.stage = -1 if not design.own_stages else part.stage
	_hangs = _offset
	held = branch
	did.emit(&"take")
	_turn = 0.0
	hand_changed.emit()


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


## The mouse button goes up: a part that was dragged is put down.
func release(at: Vector2) -> void:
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
			for k in design.parts.size():
				var other := design.parts[k]
				if k != target["parent"] and VesselDesign.overlap(part.get_info(), at, 1.0, other.get_info(), other.at, other.stretch):
					return "No room: the %s is in the way." % other.get_info().title.to_lower()
	for a in _targets.size():
		for b in a:
			for part in held.parts:
				for other in held.parts:
					if VesselDesign.overlap(part.get_info(), _targets[a]["at"] * part.at, 1.0, other.get_info(), _targets[b]["at"] * other.at, 1.0):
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
	_offset = lerpf(_offset, _get_offset(), 1.0 - exp(-delta * 7.0))
	_shown.position.y = _offset
	if not is_active or camera == null:
		return
	var mouse: Vector2 = get_mouse.call()
	var over_panel := get_viewport().gui_get_hovered_control() != null
	if held:
		if not over_panel:
			find_targets(mouse)
		else:
			_targets.clear()
		_show_ghosts(mouse)
	else:
		var hit := {} if over_panel else ray(mouse)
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


func _show_ghosts(mouse: Vector2) -> void:
	var count := maxi(_targets.size(), 1)
	while _ghosts.size() > count:
		_ghosts.pop_back().queue_free()
	while _ghosts.size() < count:
		var ghost := Node3D.new()
		_shown.get_parent().add_child(ghost)
		held.duplicate().build_parts(ghost)
		_ghosts.append(ghost)
	var look := _loose if _targets.is_empty() else (_good if _problem == "" else _bad)
	for k in count:
		if _targets.is_empty():
			# Hangs on the mouse, in the plane of the rocket.
			var plane := Plane(-camera.global_basis.z, _shown.global_position)
			var there: Variant = plane.intersects_ray(camera.project_ray_origin(mouse), camera.project_ray_normal(mouse))
			if there == null:
				there = _shown.global_position
			_ghosts[k].global_transform = Transform3D(Basis(), there - Vector3.UP * held.parts[0].get_info().height * 0.5)
		else:
			_ghosts[k].global_transform = _shown.global_transform * (_targets[k]["at"] as Transform3D)
		var first := true
		for part: RocketPart in _ghosts[k].find_children("*", "RocketPart", true, false):
			if first:
				part.stretch = _targets[k]["stretch"] if not _targets.is_empty() else 1.0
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
	if event.is_action_pressed(&"place_part"):
		var at: Vector2 = get_mouse.call()
		if held:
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
		if held:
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
