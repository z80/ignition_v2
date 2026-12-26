class_name Vessel
extends RigidBody3D
## A rocket, or what is left of it. One rigid body, whatever number of parts.
##
## Its flight is calculated by an [IgnVessel]. Near the ground Godot's physics moves it and only asks
## for the forces; higher up, nothing can touch it, and the core does everything exactly.

signal state_changed
signal stage_activated(stage: int)
signal separated ## Something has fallen off.
signal crashed(speed: float)

enum State {
	RESTING, ## Stands or lies on the ground. No physics at all.
	TOUCHING, ## Near the ground, moved by Godot.
	FLYING, ## Moved by the core.
	DESTROYED,
}

@export var vessel_name := "Vessel"
@export var world: IgnWorldView
## The world goes along with it. Only for the vessel of the player.
@export var is_followed := false
@export var crash_speed := 11.0 ## m/s
@export var destination := &"" ## Another body, or nothing: only to orbit and back.

const LEAVE_GROUND := 90.0 ## m. Higher than this, only the core flies.
const NEAR_GROUND := 60.0
const WARPS: PackedFloat64Array = [1.0, 2.0, 4.0, 10.0, 50.0, 100.0, 1000.0, 10000.0]
const FASTEST_WITH_FORCES := 4.0

var core := IgnVessel.new()
var state := State.RESTING
var warp_index := 0
var warp := 1.0 ## What really happens; less than chosen when something is near.
var instruments := {}
var ground_velocity := Vector3.ZERO
var air_density := 0.0
var home := Vector2(7.215, -177.36) ## Latitude and longitude of the place it returns to.
var legs_out := false
var plan := PackedFloat64Array() ## Burns: time, then change of speed forward, sideways, outward for each.
var path := [] ## See IgnVessel.get_legs().
var next_event := INF ## Seconds until the pilot has something to do. Time warp ends before.
var is_resting: bool:
	get:
		return state == State.RESTING

var air_show := AirShow.new()
var lowest := Vector3.ZERO ## Lower end, in the axes of the vessel.

var _parts: Dictionary[StringName, RocketPart] = {}
var _shape_outdated := false
var _path_age := INF
var _path_body := &""
var _still := 0.0
var _waits := false ## Until the ground below is solid.
var _rested := 0 ## Physics steps since it stands here.
var _last_velocity := Vector3.ZERO
var _just_changed := 0
var _below: Node3D ## On the ground under the vessel, so that it is solid before we arrive.


func _init() -> void:
	gravity_scale = 0.0
	linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	continuous_cd = true
	can_sleep = false
	freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
	freeze = true
	air_show.vessel = self
	add_child(air_show)
	physics_material_override = PhysicsMaterial.new()
	physics_material_override.friction = 0.9
	physics_material_override.bounce = 0.0


func _ready() -> void:
	if _parts.is_empty():
		_find_parts()
		core.set_parts(_describe())
		_update_shape()
	_below = Node3D.new()
	_below.top_level = true
	add_child(_below)
	if world:
		world.origin_moved.connect(_on_origin_moved)


# --- Parts

func _find_parts() -> void:
	_parts.clear()
	for node in find_children("*", "RocketPart", true, false):
		_parts[StringName(node.name)] = node


func _place_of(part: RocketPart) -> Transform3D:
	var out := part.transform
	var above := part.get_parent()
	while above != self:
		out = (above as Node3D).transform * out
		above = above.get_parent()
	return out


func _describe() -> Array:
	var list := []
	var numbers := {}
	for part_name in _parts:
		var part := _parts[part_name]
		var about := part.describe(_place_of(part))
		var above := part.get_parent() as RocketPart
		about["parent"] = numbers[above] if above else -1
		numbers[part] = list.size()
		list.append(about)
	return list


## Collision shapes and the shape that the wind sees.
func _update_shape() -> void:
	for child in get_children():
		if child is CollisionShape3D:
			remove_child(child)
			child.queue_free()
	var faces := PackedVector3Array()
	for part_name in _parts:
		var part := _parts[part_name]
		var place := _place_of(part)
		for shape: CollisionShape3D in part.get_own("CollisionShape3D"):
			var copy := CollisionShape3D.new()
			copy.shape = shape.shape
			copy.transform = place * part._relative(shape)
			copy.disabled = state == State.FLYING or state == State.DESTROYED
			add_child(copy)
			shape.disabled = true
		for model: MeshInstance3D in part.get_own("MeshInstance3D"):
			faces.append_array(place * part._relative(model) * model.mesh.get_faces())
			model.material_overlay = null
	core.set_shape(faces)
	air_show.set_shape(faces)
	lowest = Vector3(0.0, INF, 0.0)
	for corner in faces:
		lowest.y = minf(lowest.y, corner.y)
	if faces.is_empty():
		lowest.y = 0.0
	_update_mass()


## After something has moved, for example landing legs.
func shape_changed() -> void:
	_shape_outdated = true


func _update_mass() -> void:
	mass = maxf(core.get_mass(), 0.1)
	center_of_mass = core.get_center_of_mass()
	inertia = core.get_inertia().max(Vector3.ONE)


func get_part(part_name: StringName) -> RocketPart:
	return _parts.get(part_name)


func has_part(part_name: StringName) -> bool:
	return _parts.has(part_name)


# --- States

## Stands at this place of the world.
func put(place: Transform3D) -> void:
	_change_state(State.RESTING)
	_rested = 0
	global_transform = place
	core.from_body(world, place, Vector3.ZERO, Vector3.ZERO)
	ground_velocity = Vector3.ZERO
	reset_physics_interpolation()
	_update_instruments()


func _change_state(new_state: State) -> void:
	if new_state == state:
		return
	state = new_state
	_still = 0.0
	_rested = 0
	_just_changed = 4
	freeze = state != State.TOUCHING
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_ON if state == State.TOUCHING else Node.PHYSICS_INTERPOLATION_MODE_OFF
	for child in get_children():
		if child is CollisionShape3D:
			child.disabled = state == State.FLYING or state == State.DESTROYED
	if world:
		world.keep_solid_near(self, 26.0 if state == State.TOUCHING else 0.0)
		if is_followed:
			world.time_warp = 0.0 if state == State.FLYING else 1.0
	if state == State.TOUCHING:
		warp_index = 0
		warp = 1.0
		linear_velocity = core.get_ground_velocity(world)
		angular_velocity = core.get_ground_spin(world)
		_last_velocity = linear_velocity
		_update_mass()
	reset_physics_interpolation()
	state_changed.emit()


func wake() -> void:
	# The physics engine first has to know where it stands. After that, running engines wake it.
	if state == State.RESTING and _rested > 2:
		_change_state(State.TOUCHING)


func _wants_to_move() -> bool:
	return (core.throttle > 0.0 and core.has_thrust()) or core.turn.length() > 0.1


func _physics_process(delta: float) -> void:
	if world == null:
		return
	if state == State.RESTING:
		_rested += 1
		if is_followed and _wants_to_move():
			wake()
		return
	if state != State.TOUCHING:
		return
	if not world.is_solid_near(self) and _height() < 25.0:
		# The ground is still being built.
		linear_velocity = Vector3.ZERO
		angular_velocity = Vector3.ZERO
		_waits = true
		return
	if _waits:
		_waits = false
		linear_velocity = core.get_ground_velocity(world)
		angular_velocity = core.get_ground_spin(world)
		_last_velocity = linear_velocity
	core.from_body(world, global_transform, linear_velocity, angular_velocity)
	var push := core.get_push(world, delta)
	_update_mass()
	apply_central_force(push[0])
	apply_torque(push[1])
	ground_velocity = linear_velocity

	# A hit changes the speed much more than all forces can within one step.
	var jolt := (linear_velocity - _last_velocity).length()
	_last_velocity = linear_velocity + push[0] / mass * delta
	if _just_changed > 0:
		_just_changed -= 1
	elif jolt > crash_speed:
		destroy(jolt)
		return

	var moves := linear_velocity.length() > 0.15 or angular_velocity.length() > 0.06
	_still = 0.0 if moves or _wants_to_move() else _still + delta
	if _still > 1.5:
		_change_state(State.RESTING)
	elif _height() > LEAVE_GROUND:
		_change_state(State.FLYING)
	elif is_followed and global_position.length() > 1000.0:
		world.move_origin(global_position)


## Near the ground, but not standing on anything.
func is_in_air() -> bool:
	return state == State.TOUCHING and not test_move(global_transform, -world.get_vertical(global_position) * 0.6)


func _on_origin_moved(offset: Vector3) -> void:
	if state != State.FLYING:
		global_position -= offset
		reset_physics_interpolation()


func _height() -> float:
	return core.get_instruments(world)["ground_height"]


## Flies as many seconds of the game as this picture lasts.
func _process(delta: float) -> void:
	if world == null or state == State.DESTROYED:
		return
	if state == State.FLYING:
		var time := delta
		var alive := true
		if is_followed:
			warp = _possible_warp(delta)
			time *= warp
		else:
			warp = 1.0
			time = world.get_time_seconds() - core.get_time() # Together with the player's vessel.
		if time > 0.0:
			alive = core.coast(world, time) if warp > FASTEST_WITH_FORCES and is_followed or time > 0.5 else core.fly(world, time)
		if is_followed:
			world.follow(core)
		global_transform = core.get_transform(world)
		ground_velocity = core.get_ground_velocity(world)
		if not alive:
			destroy(ground_velocity.length())
			return
	_update_instruments()
	if state == State.FLYING:
		_update_mass()
		_approach_ground()
	for part_name in _parts:
		var about: Dictionary = core.get_part_state(part_name)
		for module in _parts[part_name].get_modules():
			module.show_state(about, self)
	if _shape_outdated:
		_shape_outdated = false
		_update_shape()
	_update_path(delta)


# --- Plan

func get_burn_count() -> int:
	@warning_ignore("integer_division")
	return plan.size() / 4


func set_plan(burns: PackedFloat64Array) -> void:
	core.end_burn()
	plan = burns
	_path_age = INF
	_update_path(0.0)


## Puts a burn at its place in time. Returns its number.
func add_burn(time: float, change := Vector3.ZERO) -> int:
	var index := 0
	while index < get_burn_count() and plan[index * 4] < time:
		index += 1
	var burns := plan.duplicate()
	for k in 4:
		burns.insert(index * 4 + k, [time, change.x, change.y, change.z][k])
	set_plan(burns)
	return index


func set_burn(index: int, time: float, change: Vector3) -> void:
	var burns := plan.duplicate()
	for k in 4:
		burns[index * 4 + k] = [time, change.x, change.y, change.z][k]
	set_plan(burns)


func remove_burn(index: int) -> void:
	set_plan(plan.slice(0, index * 4) + plan.slice(index * 4 + 4))


func _update_path(delta: float) -> void:
	if not is_followed or instruments.is_empty():
		return
	if state != State.FLYING:
		if not path.is_empty():
			path = []
			core.predict(world, PackedFloat64Array())
		return
	_path_age += delta
	var body: StringName = instruments["body"]
	var pushes: bool = instruments["thrust"] > 0.0 or air_density > 0.0
	var over: bool = path.is_empty() or path[-1]["ends"] < core.get_time()
	if _path_age > (0.2 if pushes else 5.0) or body != _path_body or over:
		_path_age = 0.0
		_path_body = body
		# While a burn goes on, only the rest of it is ahead.
		var burns := plan
		if core.is_burning():
			burns = core.get_burn_left_as_plan() + plan.slice(4)
		core.predict(world, burns)
		path = core.get_legs(world)


func _update_instruments() -> void:
	instruments = core.get_instruments(world)
	air_density = instruments["air_density"]


func _approach_ground() -> void:
	var height: float = instruments["ground_height"]
	if height > 1500.0:
		world.keep_solid_near(_below, 0.0)
		return
	# Where it will be when it arrives.
	var up: Vector3 = instruments["up"]
	var sinks := maxf(-float(instruments["vertical_speed"]), 1.0)
	var level := ground_velocity - up * ground_velocity.dot(up)
	_below.global_position = world.get_ground(global_position + level * minf(height / sinks, 6.0) * 0.5)
	world.keep_solid_near(_below, 30.0)
	if height < NEAR_GROUND and instruments["vertical_speed"] < 0.0:
		_change_state(State.TOUCHING)
		world.keep_solid_near(_below, 0.0)


# --- Commands

func activate_stage() -> void:
	var stage := core.get_stage()
	if stage < 0 or state == State.DESTROYED:
		return
	wake()
	var fallen := core.activate_stage()
	for lower: IgnVessel in fallen:
		_drop(lower)
	if not fallen.is_empty():
		_find_parts()
		_update_shape()
		if state == State.TOUCHING:
			linear_velocity = core.get_ground_velocity(world)
			_last_velocity = linear_velocity
		separated.emit()
	stage_activated.emit(stage)


## What falls off flies on as a vessel without command.
func _drop(lower: IgnVessel) -> void:
	var names := lower.get_part_names()
	var rest := Vessel.new()
	rest.name = vessel_name + "Debris"
	rest.vessel_name = "Debris"
	rest.world = world
	rest.core = lower
	rest.crash_speed = 1.0e9
	for part_name in names:
		rest._parts[StringName(part_name)] = _parts[StringName(part_name)]
	var top: RocketPart = null
	for part_name in names:
		if not String(_parts[StringName(part_name)].get_parent().name) in names:
			top = _parts[StringName(part_name)]
	get_parent().add_child(rest)
	rest.global_transform = global_transform
	top.reparent(rest)
	rest._update_shape()
	rest.add_to_group(&"debris")
	rest._change_state(state)
	rest.add_collision_exception_with(self)
	for other: Vessel in get_tree().get_nodes_in_group(&"debris"):
		if other != rest:
			rest.add_collision_exception_with(other)


func change_warp(step: int) -> void:
	warp_index = clampi(warp_index + step, 0, WARPS.size() - 1)


func stop_warp() -> void:
	warp_index = 0


## Slower when forces act, and before something happens.
func _possible_warp(delta: float) -> float:
	var wanted := WARPS[warp_index]
	if wanted <= 1.0 or instruments.is_empty():
		return 1.0
	var allowed := wanted
	if (core.throttle > 0.0 and core.has_thrust()) or air_density > 0.0:
		allowed = minf(allowed, FASTEST_WITH_FORCES)
	else:
		# At least two seconds of the player before air or ground begins.
		if instruments["periapsis"] < _top_of_air() - 400.0:
			var above: float = instruments["height"] - _top_of_air()
			if instruments["vertical_speed"] < 0.0:
				allowed = minf(allowed, maxf(above / maxf(-float(instruments["vertical_speed"]), 1.0) / 2.0, FASTEST_WITH_FORCES))
		allowed = minf(allowed, maxf(next_event / 2.0, 1.0))
	if allowed < wanted and warp_index > 0 and allowed <= FASTEST_WITH_FORCES:
		while warp_index > 0 and WARPS[warp_index] > maxf(allowed, 1.0):
			warp_index -= 1
	return lerpf(warp, allowed, minf(delta * 6.0, 1.0)) if allowed > warp else allowed


func _top_of_air() -> float:
	var def := world.get_body_def()
	return def.air.thickness_km * 1000.0 + 500.0 if def and def.air else 3000.0


func get_up_vector() -> Vector3:
	return instruments.get("up", Vector3.UP)


func destroy(speed: float) -> void:
	if state == State.DESTROYED:
		return
	_change_state(State.DESTROYED)
	hide()
	var boom := Explosion.new()
	boom.size = clampf(mass / 900.0, 1.2, 5.0)
	get_parent().add_child(boom)
	boom.global_position = to_global(center_of_mass)
	crashed.emit(speed)
	if not is_followed:
		queue_free()


# --- Saving

func write() -> Dictionary:
	var out := core.write()
	out["name"] = vessel_name
	out["state"] = "flying" if state == State.FLYING or is_in_air() else "resting"
	out["legs_out"] = legs_out
	out["plan"] = core.get_burn_left_as_plan() + plan.slice(4) if core.is_burning() else plan
	return out


## For a fresh vessel of the same kind.
func read(data: Dictionary) -> void:
	core.read(data)
	var names := core.get_part_names()
	for part_name: StringName in _parts.keys():
		if not String(part_name) in names:
			var part := _parts[part_name]
			_parts.erase(part_name)
			# Parts below it that are still there stay where they are.
			for child in part.get_children():
				if child is RocketPart and String(child.name) in names:
					child.reparent(self)
			part.queue_free()
	legs_out = data.get("legs_out", false)
	for part in _parts.values():
		for module in part.get_modules():
			if module is LegModule:
				module.put(legs_out)
	_update_shape()
	if is_followed:
		world.follow(core)
	global_transform = core.get_transform(world)
	if data["state"] == "flying":
		_change_state(State.FLYING)
	else:
		put(global_transform)
	_update_instruments()
	set_plan(PackedFloat64Array(data.get("plan", [])))
