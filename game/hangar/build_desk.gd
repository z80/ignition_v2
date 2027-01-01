class_name BuildDesk
extends Node3D
## The rocket in the hall and the hand of the player: takes parts, shows where they fit, puts them on.
##
## Only the active design flies. The workbench and hand belong to the editor.

signal changed ## The design is different now.
signal hand_changed
signal bench_changed
signal review_stages(proposal: VesselDesign)
signal design_opened
signal layout_changed
signal lifted(change: float)
signal panned(change: float)
signal said(text: String)
signal did(what: StringName) ## put, take or no; for sounds.
signal crew_changed ## Somebody has another place, or is in the hand.

const LAYER := 1 << 15 ## Only for finding parts with the mouse.
const BENCH_LAYER := 1 << 16 ## Pickable, never an attachment target.
const REACH := 85.0 ## So close to a point the part snaps, in pixels of a screen with 900 lines.
const LONGEST_HISTORY := 100
const FACE := 34.0 ## Size of the faces beside the rocket, in pixels of a screen with 900 lines.

var design := VesselDesign.new()
## Shared by undo steps for one document. New starts another document; undo can return to this one.
var library_state := {}
var held: VesselDesign ## What hangs on the mouse; null: nothing.
var camera: Camera3D
var symmetry := 1
var mirror := false
const LEVEL := Basis(Vector3.RIGHT, Vector3.FORWARD, Vector3.UP) ## Nose towards the door, dorsal side up.
var _level_height := 4.5
var _handle_part := -1
var _drag := {}
var hovered := -1 ## Part under the mouse.
var is_active := false
var person := "" ## Who hangs on the mouse. Empty: nobody.
var player := "" ## Who the player is: he has a place in the rocket from the beginning.
var can_fly := func(_who: String) -> bool: return true ## Asks the agency.
var nodes: Array[RocketPart] = []

var over_bench := func(_at: Vector2) -> bool: return false ## The drop target in BuildScreen.
## Where the mouse is on the screen. A test can put its own hand here.
var get_mouse := func() -> Vector2: return get_viewport().get_mouse_position()

var _shown := Node3D.new()
var _reflected: VesselDesign
var _ghosts: Array[Node3D] = []
var _targets: Array[Dictionary] = [] ## Where the held part would go: "parent", "at", "point", "parent_point", "stretch".
var _problem := "" ## Why it cannot go there.
var _turn := 0.0
var _undo: Array[Dictionary] = []
var _redo: Array[Dictionary] = []
var picked_wing := -1 ## Index before picking it up; allows applying edits without repositioning.
var _wing_mounts: Array[Dictionary] = []
var _before_pick := {} ## Last committed workspace, even during a drag.
var bench: Array[Dictionary] = [] ## Immutable snapshots; the root pose is in desk coordinates.
var _parked := Node3D.new()
var _loose_basis := Basis.IDENTITY
var _initial_turn := 0.0
var _mounts: Array[Dictionary] = [] ## Each free incoming socket is identified by part name and point.
var _mount := 0
var _proposal: VesselDesign
var _moving := false ## Moving an existing item rather than placing a new copy.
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
	add_child(_parked)


static func _tint(color: Color) -> StandardMaterial3D:
	var out := StandardMaterial3D.new()
	out.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	out.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	out.albedo_color = color
	return out


# --- The rocket

func _signature() -> String:
	return JSON.stringify(design.library_data(), "", true, true).sha256_text()


func mark_saved(assembly := false, source := "") -> void:
	library_state["baseline"] = _signature()
	library_state["assembly"] = assembly
	library_state["source"] = source


func is_modified() -> bool:
	return not library_state.is_empty() and library_state.get("baseline", "") != _signature()


func set_design(new_design: VesselDesign, state := {}) -> void:
	put_back()
	design = new_design
	library_state = state.duplicate()
	mirror = design.horizontal
	person = ""
	_player_is_out = false
	_undo.clear()
	_redo.clear()
	_offset = _get_offset()
	_shown.position.y = _offset
	_show()
	if library_state.is_empty():
		mark_saved()
	design_opened.emit()


func toggle_layout() -> void:
	finish_drag(false)
	var horizontal := not design.horizontal
	design.horizontal = horizontal
	mirror = horizontal
	if held:
		_before_pick.design["horizontal"] = horizontal
	_targets.clear()
	_problem = ""
	_layout()
	layout_changed.emit()
	hand_changed.emit()


func toggle_mirror() -> void:
	mirror = not mirror
	if not mirror:
		symmetry = 1
	_targets.clear()
	_problem = ""
	hand_changed.emit()


func _layout() -> void:
	if design.horizontal:
		var reach := design.get_reach()
		var low := 0.0
		for part in design.parts:
			var info := part.get_info()
			if info.wing.is_empty():
				var end := part.at * (Vector3.UP * info.height * part.stretch)
				low = minf(low, minf(part.at.origin.z, end.z) - info.radius)
			else:
				for point in info.wing_points:
					low = minf(low, (part.at * point).z)
		_level_height = maxf(4.5, 1.0 - low)
		_offset = _level_height
		_shown.transform = Transform3D(LEVEL, Vector3(0, _offset, (reach.x + reach.y) * 0.5))
	elif _shown.basis != Basis.IDENTITY:
		_offset = _get_offset()
		_shown.transform = Transform3D(Basis.IDENTITY, Vector3.UP * _offset)


func _add_pick_shapes(parts: Array[RocketPart], slot := -1) -> void:
	for k in parts.size():
		var body := StaticBody3D.new()
		body.collision_layer = LAYER if slot < 0 else BENCH_LAYER
		body.collision_mask = 0
		body.set_meta(&"part", k if slot < 0 else slot)
		for shape: CollisionShape3D in parts[k].get_own("CollisionShape3D"):
			var copy := CollisionShape3D.new()
			copy.shape = shape.shape
			# In flight the hub is only a bump stop. In the editor pick the entire tyre.
			if parts[k].has_method(&"align_axle") and shape.name == &"Hub":
				var tyre := SphereShape3D.new()
				tyre.radius = parts[k].TYRE
				copy.shape = tyre
			copy.transform = parts[k]._relative(shape)
			body.add_child(copy)
		parts[k].add_child(body)


func _show() -> void:
	_handle_part = -1
	_drag = {}
	_layout()
	hovered = -1
	_middle_part = -1
	for child in _shown.get_children():
		_shown.remove_child(child)
		child.queue_free()
	nodes = design.build_parts(_shown)
	_add_pick_shapes(nodes)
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
	if design.horizontal:
		return _level_height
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
	var free := _incoming_points()
	for parent in design.parts.size():
		var part := design.parts[parent]
		for theirs in design.get_free_points(parent):
			if free.any(func(mine: Dictionary) -> bool: return _fits(part.get_info(), theirs, info, mine)):
				out.append({"parent": parent, "name": theirs["name"], "at": part.at * part.get_info().get_point_at(theirs["name"], part.stretch)})
	return out


## Middle and height of what is there, for the camera.
func get_extent() -> Vector2:
	if design.is_empty():
		return Vector2(_level_height if design.horizontal else 7.5, 2.0)
	var reach := design.get_reach()
	reach.x = minf(reach.x, _get_lowest())
	var extent := reach.y - reach.x
	for part in design.parts:
		for point in part.get_info().wing_points:
			var at := part.at * point
			extent = maxf(extent, 2.0 * Vector2(at.x, at.z).length())
	if design.horizontal:
		return Vector2(_level_height, extent)
	return Vector2((reach.x + reach.y) * 0.5 + _get_offset(), extent)


func get_top() -> float:
	return design.get_reach().y + _offset if not design.is_empty() else 11.0


# --- History

## Entries are never edited in place. Share their data between successive undo steps.
func _snapshot() -> Dictionary:
	return {"design": design.to_dictionary(), "bench": bench.duplicate(), "player_out": _player_is_out, "library": library_state}


## A save in the middle of a pickup should load as if the player had right-clicked.
func workspace() -> Dictionary:
	return _before_pick if held else _snapshot()


func _restore(state: Dictionary) -> void:
	var view := design.horizontal
	design = VesselDesign.from_dictionary(state.design)
	design.horizontal = view
	library_state = state.library
	_player_is_out = state.player_out
	if bench != state.bench:
		bench.assign(state.bench)
		_show_bench()
	_show()

func _remember(state: Dictionary) -> void:
	_undo.append(state)
	if _undo.size() > LONGEST_HISTORY:
		_undo.pop_front()
	_redo.clear()


## Before a change that comes from outside, for example of the stages.
func remember() -> void:
	_remember(_snapshot())


func undo() -> void:
	if held:
		put_back()
	elif not _undo.is_empty():
		_redo.append(_snapshot())
		_restore(_undo.pop_back())


func redo() -> void:
	if not held and not _redo.is_empty():
		_undo.append(_snapshot())
		_restore(_redo.pop_back())


## An empty hall. Undo brings the old rocket back.
func remember_all_and_clear() -> void:
	put_back()
	if not design.is_empty():
		remember()
	var view := design.horizontal
	design = VesselDesign.new()
	design.horizontal = view
	library_state = {}
	mark_saved()
	_show()
	design_opened.emit()


func can_undo() -> bool:
	return held != null or not _undo.is_empty()


func can_redo() -> bool:
	return not _redo.is_empty()


# --- The hand

## A new part from the catalogue.
func take_new(id: StringName) -> void:
	put_back()
	var fresh := VesselDesign.new()
	fresh.add(id, -1, Transform3D.IDENTITY)
	_before_pick = _snapshot()
	_hold(fresh)


## A whole ship that will be docked. False: it has no free port.
func take_payload(payload: VesselDesign) -> bool:
	put_back()
	var ship := payload.as_payload()
	if ship == null:
		return false
	_before_pick = _snapshot()
	_hold(ship)
	return true


## Merge uses the normal hand. It never changes the source, the host's mission or its crew.
func take_merge(source: VesselDesign) -> bool:
	if not source or source.is_empty() or held or person != "":
		return false
	for part in source.parts:
		if not Progress.can_use(part.get_info()):
			said.emit("This assembly needs a part that is not available: %s." % part.get_info().title)
			return false
	_before_pick = _snapshot()
	_hold(source.as_assembly(), -1, false, true)
	return true


func merging() -> bool:
	return held != null and not _mounts.is_empty()


## Only reverse ordinary socket joints. A fin's wall, a linked sibling or the far
## side of a dock is not a new root for the ship. Ports facing ports belong to Dock.
func _choose_mounts(preferred: StringName) -> void:
	var sockets: Array[Dictionary] = []
	var walls := false
	for k in design.parts.size():
		var host := design.parts[k].get_info()
		walls = walls or host.has_walls
		for point in design.get_free_points(k):
			if point.kind != AttachPoint.Kind.PORT:
				sockets.append({"info": host, "point": point})
	var reachable := {-1: true}
	for k in held.parts.size():
		var part := held.parts[k]
		if not reachable.has(part.parent):
			continue
		if k > 0 and (part.point == &"" or part.twins > 0 or held.is_docked(k)):
			continue
		reachable[k] = true
		var info := part.get_info()
		if k == 0 and walls and (info.goes_on_walls or info.dual_mount()):
			_mounts.append({"part": part.name, "point": &"", "wall": true})
		if info.goes_on_walls:
			continue
		for mine in held.get_free_points(k):
			for socket in sockets:
				if _fits(socket.info, socket.point, info, mine):
					_mounts.append({"part": part.name, "point": mine.name, "wall": false})
					if k == 0 and preferred == mine.name:
						_mount = _mounts.size() - 1
					break
	if _mounts.is_empty():
		# It can still go onto the workbench for a different vehicle.
		_mounts.append({"part": held.parts[0].name, "point": &"", "wall": false})
	_select_mount()


func _select_mount() -> void:
	var name_ := String(_mounts[_mount].part)
	var index := held.parts.find_custom(func(part: VesselDesign.Part) -> bool: return part.name == name_)
	if index > 0:
		held = held.as_assembly(index)
	_clear_ghosts()
	_turn = 0.0
	_initial_turn = 0.0
	_loose_basis = Basis.IDENTITY


func mount_count() -> int:
	return _mounts.size() if merging() else 0


func cycle_mount() -> void:
	if not merging() or _mounts.size() < 2:
		return
	_mount = (_mount + 1) % _mounts.size()
	_select_mount()
	hand_changed.emit()


func mount_label() -> String:
	if not merging():
		return ""
	var here := _mounts[_mount]
	if design.is_empty():
		return "Place as first assembly"
	if not here.wall and here.point == &"":
		return "No matching mount · Park or cancel"
	var label := "Wall" if here.wall else String(here.point)
	return "%d/%d  %s · %s" % [_mount + 1, _mounts.size(), here.part, label]


func _incoming_points() -> Array[Dictionary]:
	var free := held.get_free_points(0)
	if not merging():
		return free
	var selected: StringName = _mounts[_mount].point
	return free.filter(func(p: Dictionary) -> bool: return p.name == selected)


## Screen-space ring on the selected point of the incoming ghost.
func mount_pixel() -> Vector2:
	if not merging() or _ghosts.is_empty() or design.is_empty():
		return Vector2.INF
	var mount := _mounts[_mount]
	var offset := Vector3.ZERO
	if not mount.wall:
		if mount.point == &"":
			return Vector2.INF
		var stretch: float = _targets[0].stretch if not _targets.is_empty() else held.parts[0].stretch
		offset = held.parts[0].get_info().get_point_at(mount.point, stretch).origin
	return _on_screen(_ghosts[0].global_transform * offset)


## Takes a part off the rocket, with everything that hangs on it and with its twins.
func pick(index: int) -> void:
	if index == 0 and design.parts.size() > 1:
		said.emit("Everything hangs on this part. Take the others off first.")
		return
	_before_pick = _snapshot()
	var twins := design.get_twins(index)
	var branch := design.copy_branch(index)
	branch.own_stages = design.own_stages
	var mount := design.parts[index]
	var turn := 0.0
	if mount.parent >= 0 and mount.point != &"" and mount.parent_point != &"":
		var parent := design.parts[mount.parent]
		var socket := parent.get_info().get_point_at(mount.parent_point, parent.stretch)
		var neutral := VesselDesign.fit(parent.at, socket, mount.get_info().get_point_at(mount.point, mount.stretch))
		turn = neutral.basis.x.signed_angle_to(mount.at.basis.x, (parent.at * socket).basis.y)
	_wing_mounts.clear()
	if not branch.parts[0].get_info().wing.is_empty():
		for twin in twins:
			_wing_mounts.append({"at": design.parts[twin].at, "stretch": 1.0})
	if twins.size() > 1:
		mirror = branch.parts[0].mirror_pair
		symmetry = twins.size()
	design.remove(twins)
	design.update_stages()
	_show()
	_hold(branch, index if not branch.parts[0].get_info().wing.is_empty() else -1, true)
	_loose_basis = mount.at.basis
	_turn = turn
	_initial_turn = turn


## The same once more, without taking it off.
func copy(index: int) -> void:
	put_back()
	_before_pick = _snapshot()
	var twin := design.copy_branch(index)
	twin.clear_people()
	_hold(twin)


func _hold(branch: VesselDesign, wing_index := -1, moving := false, merge := false, preferred := &"") -> void:
	_mounts.clear()
	_mount = 0
	_moving = moving
	_loose_basis = Basis.IDENTITY
	_initial_turn = 0.0
	picked_wing = wing_index
	if wing_index < 0:
		_wing_mounts.clear()
	_hangs = _offset
	held = branch
	if merge:
		_choose_mounts(preferred)
	_reflected = null
	did.emit(&"take")
	_turn = 0.0
	hand_changed.emit()


## Shape changes stay in the hand. Place commits one history entry, put_back cancels.
func resize_wing(dimensions: Dictionary) -> void:
	if held == null or held.parts[0].get_info().wing.is_empty():
		return
	var part := held.parts[0]
	part.variant = part.get_info().resized(dimensions)
	_reflected = null
	_problem = _find_problem()


func apply_wing() -> void:
	if held == null or picked_wing < 0:
		return
	var before := VesselDesign.from_dictionary(_before_pick.design)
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
	held = null
	_clear_ghosts()
	if _moving:
		_remember(_before_pick)
	hand_changed.emit()


## As if it had never been taken.
func put_back() -> void:
	_press = Vector2.INF
	if person != "":
		put_person(Vector2(-1000.0, -1000.0))
	if held == null:
		return
	_proposal = null
	var import_only := merging()
	held = null
	_clear_ghosts()
	if not import_only:
		_restore(_before_pick)
	elif _moving:
		# A merge never removes host parts. Only restore its bench slot.
		bench.assign(_before_pick.bench)
		_show_bench()
	hand_changed.emit()


## Puts the held part where its ghost is. `keep`: and takes another one of the same kind.
func place(keep := false) -> bool:
	if held == null or _targets.is_empty() or _proposal != null:
		return false
	if _problem != "":
		said.emit(_problem)
		did.emit(&"no")
		return false
	# Build the complete proposal off the desk so a cancelled review changes nothing.
	var review := merging() and design.own_stages
	var result := design.duplicate() if review else design
	var twins := result.new_twins() if _targets.size() > 1 else 0
	var first := result.parts.size()
	for target in _targets:
		var branch := _branch_for(target)
		if target != _targets[0]:
			branch.clear_people() # Nobody sits in two places.
		var index := result.put_in(branch, target["parent"], target["at"], target["point"], target["parent_point"], twins, target["stretch"])
		if target.get("reflected", false):
			result.link_mirror(first, index, held.parts.size())
	if review:
		result.order_stages()
		_proposal = result
		review_stages.emit(result)
		return false
	result.update_stages()
	_commit_placement(keep)
	return true


func finish_review(accept: bool) -> void:
	if _proposal == null:
		return
	var proposal := _proposal
	_proposal = null
	if not accept:
		put_back()
		return
	design = proposal
	_commit_placement(false)


func _commit_placement(keep: bool) -> void:
	_remember(_before_pick)
	held.clear_people()
	did.emit(&"put")
	var again := held
	var merge := merging()
	var mount: StringName = _mounts[_mount].point if merge else &""
	held = null
	_clear_ghosts()
	_show()
	if keep:
		_before_pick = _snapshot()
		_hold(again, -1, false, merge, mount)
	else:
		hand_changed.emit()


# --- Workbench

## Stored designs use the desk frame, not the moving origin of the active rocket.
func read_bench(saved: Array) -> void:
	bench.clear()
	for entry in saved:
		if not entry is Dictionary or not entry.has_all(["assembly", "in_hall", "turn", "symmetry", "mirror"]) or not entry.assembly is Dictionary:
			continue
		var assembly := VesselDesign.from_dictionary(entry.assembly)
		if assembly != null and not assembly.is_empty() and int(entry.symmetry) in [1, 2, 3, 4, 6]:
			bench.append(entry)
	_show_bench()


func _show_bench() -> void:
	for old in _parked.get_children():
		_parked.remove_child(old)
		old.queue_free()
	for slot in bench.size():
		if not bench[slot].in_hall:
			continue
		var assembly := VesselDesign.from_dictionary(bench[slot].assembly)
		var holder := Node3D.new()
		_parked.add_child(holder)
		var parts := assembly.build_parts(holder)
		_add_pick_shapes(parts, slot)
		for part in parts:
			for mesh: MeshInstance3D in part.get_own("MeshInstance3D"):
				mesh.material_overlay = _loose
				mesh.transparency = 0.25
	bench_changed.emit()


## Use exactly the pose of the unsnapped ghost, including rotation around the joint.
func _loose_pose(mouse: Vector2) -> Transform3D:
	var orient := _shown.basis * _loose_basis * Basis(Vector3.UP, _turn - _initial_turn)
	if mouse == Vector2.INF:
		return Transform3D(orient, Vector3.ZERO)
	var plane := Plane(-camera.global_basis.z, _shown.global_position)
	var there: Variant = plane.intersects_ray(camera.project_ray_origin(mouse), camera.project_ray_normal(mouse))
	var middle := to_local(there) if there != null else _shown.position
	var info := held.parts[0].get_info()
	if info.wing.is_empty():
		middle -= orient.y * info.height * held.parts[0].stretch * 0.5
	return Transform3D(orient, middle)


## The panel can also store a section without putting it in the camera's way.
func park(mouse := Vector2.INF) -> bool:
	if not held:
		return false
	var assembly := held.duplicate()
	assembly.clear_people() # Parked seats are not a crew reservation.
	assembly.move(_loose_pose(mouse))
	_remember(_before_pick)
	bench.append({
		"assembly": assembly.to_dictionary(), "in_hall": mouse != Vector2.INF,
		"turn": _turn, "symmetry": symmetry, "mirror": mirror,
		"merge": merging(), "mount": String(_mounts[_mount].point) if merging() else "",
	})
	held = null
	_press = Vector2.INF
	_clear_ghosts()
	_show_bench()
	hand_changed.emit()
	did.emit(&"put")
	return true


func take_parked(slot: int, as_copy := false) -> void:
	if held or person != "" or slot < 0 or slot >= bench.size():
		return
	_before_pick = _snapshot()
	var entry := bench[slot]
	var assembly := VesselDesign.from_dictionary(entry.assembly)
	var pose := assembly.parts[0].at
	assembly.move(pose.affine_inverse())
	if not as_copy:
		bench.remove_at(slot)
		_show_bench()
	symmetry = int(entry.symmetry)
	mirror = entry.mirror
	_hold(assembly, -1, not as_copy, entry.get("merge", false), StringName(entry.get("mount", "")))
	_loose_basis = _shown.basis.inverse() * pose.basis
	_turn = entry.turn
	_initial_turn = _turn


func delete_parked(slot: int) -> void:
	if held or person != "" or slot < 0 or slot >= bench.size():
		return
	remember()
	bench.remove_at(slot)
	_show_bench()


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
	put_back()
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
		if over_bench.call(at):
			park()
		elif get_viewport().gui_get_hovered_control() == null:
			_place_or_park(at)
	_press = Vector2.INF


func _place_or_park(at: Vector2, keep := false) -> void:
	find_targets(at)
	if not _targets.is_empty():
		place(keep)
	elif not _problem.is_empty():
		said.emit(_problem)
		did.emit(&"no")
	elif ray(at, LAYER | BENCH_LAYER).is_empty():
		park(at)
	else:
		said.emit("No matching attachment here. Click clear space to park, or right-click to cancel.")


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
	symmetry = 1 if mirror else COUNTS[(COUNTS.find(symmetry) + 1) % COUNTS.size()]
	mirror = false
	_targets.clear()
	_problem = ""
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
	if merging():
		if _mounts[_mount].wall:
			_find_wall(mouse)
		else:
			_find_point(mouse)
	elif first.get_info().goes_on_walls:
		_find_wall(mouse)
	else:
		_find_point(mouse)
		if _targets.is_empty() and first.get_info().dual_mount():
			_find_wall(mouse)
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
	_problem = ""
	var parents := design.get_twins(index)
	if mirror or design.parts[index].mirror_pair:
		var at := VesselDesign.on_wall(design.parts[index].at, angle, y, radius + info.wall_distance)
		var other := VesselDesign.mirror_at(at)
		var opposite := index
		var root := design.parts[index].at
		if absf(root.origin.x) > 0.001 or absf(root.basis.y.x) > 0.001:
			opposite = -1
			for candidate in parents:
				var peer := design.parts[candidate].at
				if peer.origin.distance_to(Basis.FLIP_X * root.origin) < 0.001 and peer.basis.y.is_equal_approx(Basis.FLIP_X * root.basis.y):
					opposite = candidate
					break
			if opposite < 0:
				_problem = "No matching wall across the centre. Turn Mirror off to place a single part."
				return
		_targets.append({"parent": index, "at": at, "point": &"", "parent_point": &"", "stretch": 1.0})
		# A dorsal or ventral centreline mount is a single part, not two overlapping copies.
		if absf(at.origin.x) > 0.0001:
			_targets.append({"parent": opposite, "at": other, "point": &"", "parent_point": &"", "stretch": 1.0, "reflected": true})
		_problem = _find_problem()
		return
	for parent in parents:
		for k in symmetry:
			_targets.append({
				"parent": parent, "at": VesselDesign.on_wall(design.parts[parent].at, angle + TAU * k / symmetry, y, radius + info.wall_distance),
				"point": &"", "parent_point": &"", "stretch": 1.0,
			})
	_problem = _find_problem()


func _find_point(mouse: Vector2) -> void:
	var info := held.parts[0].get_info()
	var free := _incoming_points()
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
	_complete_point(best)


func _complete_point(best: Dictionary) -> void:
	var info := held.parts[0].get_info()
	var paired := design.parts[best.parent].mirror_pair
	for twin in design.get_twins(best["parent"]):
		# The others too, if nothing is there yet.
		var is_free := design.get_free_points(twin).any(func(point: Dictionary) -> bool: return point["name"] == best["parent_point"])
		if twin == best.parent:
			continue
		if merging() and not is_free:
			_targets.clear()
			_problem = "A linked attachment is occupied. Free the whole group first."
			return
		if paired:
			if not is_free:
				_targets.clear()
				_problem = "The opposite attachment is occupied."
				return
			var opposite := best.duplicate()
			opposite.parent = twin
			opposite.at = VesselDesign.mirror_at(best.at)
			opposite.reflected = true
			_targets.append(opposite)
		elif is_free:
			_targets.append(_make_target(twin, design.parts[twin].get_info().get_point(best["parent_point"]), info, info.get_point(best["point"])))


func _fits(their_info: PartInfo, theirs: Dictionary, info: PartInfo, mine: Dictionary) -> bool:
	# The nozzle is not a general stack node. Reheat belongs to its parent jet.
	if their_info.id == &"turbojet" and theirs.name == &"Bottom":
		return info.id == &"afterburner" and mine.name == &"Top"
	if info.id == &"afterburner" or their_info.id == &"afterburner" or (info.id == &"turbojet" and mine.name == &"Bottom"):
		return false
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


func _branch_for(target: Dictionary) -> VesselDesign:
	if not target.get("reflected", false):
		return held
	if not _reflected:
		_reflected = held.reflected_branch()
	return _reflected


## Would it run into something?
func _find_problem() -> String:
	for target in _targets:
		var branch := _branch_for(target)
		for part in branch.parts:
			var at: Transform3D = target["at"] * part.at
			var info := part.get_info().on_mount(at) if part == branch.parts[0] else part.get_info()
			for k in design.parts.size():
				var other := design.parts[k]
				if k == target.parent and (not merging() or part == branch.parts[0]):
					continue
				var stretch: float = target.stretch if part == branch.parts[0] else part.stretch
				if VesselDesign.overlap(info, at, stretch, other.get_info(), other.at, other.stretch):
					return "No room: the %s is in the way." % other.get_info().title.to_lower()
	for a in _targets.size():
		for b in a:
			var first := _branch_for(_targets[a])
			var second := _branch_for(_targets[b])
			for part in first.parts:
				for other in second.parts:
					var left: Transform3D = _targets[a]["at"] * part.at
					var right: Transform3D = _targets[b]["at"] * other.at
					var one := part.get_info().on_mount(left) if part == first.parts[0] else part.get_info()
					var two := other.get_info().on_mount(right) if other == second.parts[0] else other.get_info()
					var left_scale: float = _targets[a].stretch if part == first.parts[0] else part.stretch
					var right_scale: float = _targets[b].stretch if other == second.parts[0] else other.stretch
					if VesselDesign.overlap(one, left, left_scale, two, right, right_scale):
						return "No room for %d of them. Press %s for fewer." % [_targets.size(), Actions.label(&"symmetry")]
	return ""


func get_targets() -> Array[Dictionary]:
	return _targets


func get_problem() -> String:
	return _problem


func ray(mouse: Vector2, layer := LAYER) -> Dictionary:
	var from := camera.project_ray_origin(mouse)
	var query := PhysicsRayQueryParameters3D.create(from, from + camera.project_ray_normal(mouse) * 100.0, layer)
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
	if not is_active or camera == null or _proposal != null:
		return
	var mouse: Vector2 = get_mouse.call()
	var over_panel := get_viewport().gui_get_hovered_control() != null
	if not _drag.is_empty():
		if not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
			finish_drag(false) # Released outside the viewport.
		return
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
		var index: int = hit["collider"].get_meta(&"part") if not hit.is_empty() else -1
		if design.horizontal and not over_panel and not over_face:
			if index >= 0 and nodes[index] is WingPart:
				_handle_part = index
			elif not _handle_at(mouse).is_empty():
				index = _handle_part
			elif index >= 0:
				_handle_part = -1
		_hover(index)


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
	_reflected = null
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
	for k in count:
		var target: Dictionary = {} if places.is_empty() else places[k]
		var reflected: bool = target.get("reflected", false)
		if k < _ghosts.size() and _ghosts[k].get_meta(&"reflected") == reflected:
			continue
		var ghost := Node3D.new()
		ghost.set_meta(&"reflected", reflected)
		_shown.get_parent().add_child(ghost)
		_branch_for(target).duplicate().build_parts(ghost, false)
		if k < _ghosts.size():
			_ghosts[k].queue_free()
			_ghosts[k] = ghost
		else:
			_ghosts.append(ghost)
	var look := _loose if editing or places.is_empty() else (_good if _problem == "" else _bad)
	for k in count:
		if places.is_empty():
			_ghosts[k].global_transform = global_transform * _loose_pose(mouse)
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
				part.stretch = places[k]["stretch"] if not places.is_empty() else held.parts[0].stretch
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


# --- Direct wing editing. During a drag only the two display meshes change.
# Accept once on release; then rebuild collisions, mass and the shared wind table.

func wing_handles() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not design.horizontal or held or person != "" or camera == null or _handle_part < 0 or _handle_part >= nodes.size():
		return out
	var wing := nodes[_handle_part] as WingPart
	if not wing:
		return out
	var settings := wing.settings
	var span: float = settings.span
	var sign_z := -1.0 if settings.port else 1.0
	var axis := wing.span_point(1.0) / span
	var along := Vector3.UP.rotated(Vector3.RIGHT if settings.has("profile") else axis, deg_to_rad(settings.incidence) * sign_z)
	var end := wing.section(1.0)
	var tip := wing.span_point(1.0) + Vector3.UP * end.x
	var sweep := deg_to_rad(settings.get("sweep", 0.0))
	var sideways := axis - Vector3.UP * tan(sweep)
	var tilt: bool = Input.is_key_pressed(KEY_SHIFT) if _drag.is_empty() else _drag.key in ["dihedral", "inner_angle", "outer_angle"]
	if settings.has("outer"):
		var share: float = settings.kink * 0.01
		sideways = axis - Vector3.UP * lerpf(tan(deg_to_rad(settings.outer)), tan(sweep), share)
	if tilt and settings.has("profile"):
		var bend: float = settings.bend * 0.01
		var sense := sign_z if settings.profile == WingPart.Profile.GULL else -sign_z
		var elbow := wing.span_point(bend)
		var lift := Vector3(-elbow.z, 0, elbow.x) * (sense * deg_to_rad(1.0))
		_handle(out, wing, "inner_angle", "Inner", elbow + Vector3.UP * wing.section(bend).x, lift)
		var outer := wing.span_point(1.0) - elbow
		_handle(out, wing, "outer_angle", "Outer", tip, Vector3(outer.z, 0, -outer.x) * (sense * deg_to_rad(1.0)))
	elif tilt:
		var lift := Vector3(-axis.z, 0, axis.x) * sign_z
		_handle(out, wing, "dihedral", "Dihedral", tip, lift * span * deg_to_rad(1.0))
	else:
		_handle(out, wing, "span", "Span", tip, sideways)
	_handle(out, wing, "chord", "Chord", along * settings.chord * 0.5, along * 0.5)
	if settings.has("kink"):
		var fraction: float = settings.kink * 0.01
		var section := wing.section(fraction)
		var elbow := wing.span_point(fraction) + Vector3.UP * section.x
		_handle(out, wing, "kink", "Break", elbow, sideways * span * 0.01)
		if settings.has("outer"):
			_handle(out, wing, "sweep", "Inner sweep", elbow + along * section.y * 0.5,
				Vector3.DOWN * span * fraction * deg_to_rad(1.0) / pow(cos(sweep), 2))
	if wing.pattern != WingPart.Pattern.RECTANGULAR:
		var forward := tip + along * end.y * 0.5
		var rear := tip - along * end.y * 0.5
		if wing.pattern in [WingPart.Pattern.SWEPT, WingPart.Pattern.CRANKED]:
			_handle(out, wing, "tip", "Tip", rear, -(Vector3.UP + along) * 0.5)
			rear = forward
		elif settings.has("tip"):
			_handle(out, wing, "tip", "Tip", forward, along * 0.5)
		elif wing.pattern == WingPart.Pattern.DOUBLE_DELTA:
			_handle(out, wing, "clip", "Clip", rear, -(Vector3.UP + along) * settings.chord * 0.005)
			rear = forward
		else:
			_handle(out, wing, "clip", "Clip", forward, (Vector3.UP + along) * settings.chord * 0.005)
		if settings.has("outer"):
			var length: float = span * (1.0 - settings.kink * 0.01)
			_handle(out, wing, "outer", "Outer sweep", rear, Vector3.DOWN * length * deg_to_rad(1.0) / pow(cos(deg_to_rad(settings.outer)), 2))
		else:
			_handle(out, wing, "sweep", "Sweep", rear, Vector3.DOWN * span * deg_to_rad(1.0) / pow(cos(sweep), 2))
	return out


func _handle(out: Array[Dictionary], wing: WingPart, key: String, label: String, point: Vector3, per_unit: Vector3) -> void:
	var world := wing.global_transform * point
	var pixel := _on_screen(world)
	var delta := _on_screen(world + wing.global_basis * per_unit * 0.1)
	if not pixel.is_finite() or not delta.is_finite() or pixel.distance_to(delta) < 0.002:
		return
	var vector := (delta - pixel) * 10.0
	var pos := pixel
	# At a pointed tip all three handles would sit on the same pixel.
	for previous in out:
		if pos.distance_to(previous.pos) < 25.0:
			pos = previous.pos + vector.normalized() * 30.0
	out.append({"key": key, "label": label, "pos": pos, "pixel": pixel, "vector": vector, "value": wing.settings[key]})


func _handle_at(mouse: Vector2) -> Dictionary:
	for item in wing_handles():
		if mouse.distance_to(item.pos) <= 12.0:
			return item
	return {}


func _start_drag(handle: Dictionary, mouse: Vector2) -> void:
	_drag = handle.duplicate()
	_drag.start = mouse
	_drag.info = design.parts[_handle_part].get_info()
	_drag.twins = design.get_twins(_handle_part)
	_drag.current = _drag.value


func _drag_to(mouse: Vector2) -> void:
	var dimensions: Dictionary = _drag.info.wing.duplicate()
	var step: Vector2 = _drag.vector
	dimensions[_drag.key] = _drag.value + (mouse - _drag.start).dot(step) / step.length_squared()
	for k: int in _drag.twins:
		var wing := nodes[k] as WingPart
		dimensions.port = design.parts[k].get_info().wing.port
		wing.configure(dimensions)
	_drag.current = (nodes[_handle_part] as WingPart).settings[_drag.key]


func finish_drag(accept: bool) -> void:
	if _drag.is_empty():
		return
	var drag := _drag
	_drag = {}
	if accept and not is_equal_approx(drag.current, drag.value):
		var next := design.duplicate()
		for k: int in drag.twins:
			next.parts[k].variant = drag.info.resized((nodes[k] as WingPart).settings)
		for pair in next.find_conflicts():
			if pair.x in drag.twins or pair.y in drag.twins:
				accept = false
				said.emit("No room for that wing. The old dimensions are restored.")
				break
		if accept:
			remember()
			design = next
			_show()
			return
	for k: int in drag.twins:
		(nodes[k] as WingPart).configure(design.parts[k].get_info().wing)


## Keep the release even when the pointer moves over the catalogue during the drag.
func _input(event: InputEvent) -> void:
	# GUI controls can swallow the release of a drag begun in the hall.
	if is_active and held and _press != Vector2.INF and event.is_action_released(&"place_part"):
		var mouse: Vector2 = get_mouse.call()
		if over_bench.call(mouse) and mouse.distance_to(_press) > 14.0:
			park()
	if not is_active or _drag.is_empty():
		return
	if event is InputEventMouseMotion:
		_drag_to(event.position)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
		_drag_to(event.position)
		finish_drag(true)
	elif event.is_action_pressed(&"ui_cancel") or (event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT):
		finish_drag(false)
	get_viewport().set_input_as_handled()


# --- Mouse and keys

func _unhandled_input(event: InputEvent) -> void:
	if not is_active or _proposal != null:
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
		var handle := _handle_at(at) if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT else {}
		if not handle.is_empty():
			_start_drag(handle, at)
		elif person != "":
			put_person(at)
		elif held == null and not seat.is_empty() and seat["who"] != "":
			take_person(seat["who"])
			press_at(at)
		elif held:
			_place_or_park(at, Input.is_key_pressed(KEY_CTRL))
		elif hovered >= 0:
			press_at(at)
			pick(hovered)
		elif not bench.is_empty():
			var hit := ray(at, BENCH_LAYER)
			if not hit.is_empty():
				press_at(at)
				take_parked(hit.collider.get_meta(&"part"))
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
	elif event.is_action_pressed(&"build_horizontal"):
		toggle_layout()
	elif event.is_action_pressed(&"build_mirror"):
		toggle_mirror()
	elif event.is_action_pressed(&"cycle_mount"):
		cycle_mount()
	elif event.is_action_pressed(&"symmetry"):
		change_symmetry()
	elif event.is_action_pressed(&"ui_undo", true):
		undo()
	elif event.is_action_pressed(&"ui_redo", true):
		redo()
