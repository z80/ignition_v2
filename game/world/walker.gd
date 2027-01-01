class_name Walker
extends CharacterBody3D
## A resident on foot, moved by the player.
##
## He is not pushed around by physics: he goes exactly where he is told, stands upright and stops at
## once. Only jumping, falling and swimming follow gravity.

@export var world: IgnWorldView
@export var who := "Lin" ## One of the residents, see [Figure]. Has an effect when he enters.

@export_group("Movement")
@export var walk_speed := 2.4 ## m/s
@export var run_speed := 7.0
@export var swim_speed := 1.6
@export var jump_height := 1.1 ## At the gravity of the Earth. Lower gravity carries farther.
@export var hop_height := 0.6 ## m on the Martian moons. Run + jump keeps the full impulse.
@export var has_jetpack := false ## Off: he only jumps, on every planet.
@export var jetpack_thrust := 7.0 ## m/s² more than the gravity. Hold the jump key in the air.
@export var jetpack_speed := 14.0
@export var push_strength := 850.0 ## N. Enough for stones up to about 100 kg on Earth.

@export_group("Camera")
@export var camera_distance := 4.2
@export var eye_height := 1.32
@export var mouse_speed := 0.0025

## The scene moves back to the origin after this way, so positions stay exact.
const FAR_FROM_ORIGIN := 1000.0
## Layer of things that can be walked through, but where nobody shall appear.
const NO_PLACE := 1 << 12

## Wind at a point, m/s, see [method Blast.wind_for_people].
var storm := func(_point: Vector3) -> Vector3: return Vector3.ZERO

var camera: Camera3D
var through_the_eyes := false

var _arm: SpringArm3D
var _model: Node3D
var _player: AnimationPlayer
var _forward := Vector3.FORWARD ## Where the camera looks, level.
var _pitch := -0.2
var _facing := Vector3.BACK ## Where the body looks.
var _in_the_air := 0.0 ## s
var _jumped := false
var _swims := false
var _lamp: SpotLight3D ## Shines by itself in the dark.
var _flies := false
var _pack_engaged := false
var _brace := Vector3.ZERO # Lean against the wind without moving the camera.
var _tumble: Tumble ## Not null while he is blown away.
var is_hurt := false ## Limps, see [Injuries]. Has an effect when he enters.
var glows := false ## Blue, after too much radiation. The same.
var _needs_room := false ## Has just arrived, and may stand inside something.
var _keeps_running := false ## For players who do not want to hold a key.


func _init() -> void:
	# He moves in steps of the physics, and the picture shows what lies between them. The camera and
	# the figure follow that by themselves.
	_arm = SpringArm3D.new()
	_arm.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_arm.top_level = true
	_arm.margin = 0.15
	var ball := SphereShape3D.new()
	ball.radius = 0.15
	_arm.shape = ball
	add_child(_arm)
	camera = Camera3D.new()
	camera.near = 0.05
	camera.far = 100000.0
	camera.fov = 65.0
	_arm.add_child(camera)
	_lamp = SpotLight3D.new()
	_lamp.top_level = true
	_lamp.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_lamp.light_color = Color(1.0, 0.95, 0.85)
	_lamp.spot_range = 45.0
	_lamp.spot_angle = 42.0
	_lamp.spot_attenuation = 0.7
	_lamp.hide()
	add_child(_lamp)
	floor_max_angle = deg_to_rad(52.0)
	floor_snap_length = 0.35
	floor_constant_speed = true
	# A stone that is kicked away while he stands on it does not take him along.
	platform_floor_layers = 0
	platform_wall_layers = 0
	platform_on_leave = CharacterBody3D.PLATFORM_ON_LEAVE_DO_NOTHING


func _ready() -> void:
	_set_on_foot(false)
	_arm.add_excluded_object(get_rid())
	world.origin_moved.connect(_on_origin_moved)


## Takes over the controls and the view at a point on the ground.
func enter(point: Vector3, look: Vector3) -> void:
	global_position = world.get_ground(point) + world.get_vertical(point) * 0.1
	reset_physics_interpolation()
	velocity = Vector3.ZERO
	_tumble = null
	_needs_room = true
	_pack_engaged = false
	_jumped = false
	_in_the_air = 0.0
	_brace = Vector3.ZERO
	_forward = look
	_facing = look
	_put_on_the_right_figure()
	world.keep_solid_near(self, 24.0)
	Actions.activate(Actions.Set.ON_FOOT)
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	camera.make_current()
	_set_on_foot(true)
	_update_camera()


func leave() -> void:
	world.keep_solid_near(self, 0.0)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_set_on_foot(false)


func _set_on_foot(active: bool) -> void:
	# Hiding alone leaves a solid capsule in the aircraft's path after boarding.
	$Body.disabled = not active
	visible = active
	set_physics_process(active)
	set_process(active)
	set_process_unhandled_input(active)


func is_active() -> bool:
	return is_physics_processing()


func _put_on_the_right_figure() -> void:
	if _model:
		_model.queue_free()
	_model = Figure.make(who, Figure.needs_suit(world.get_body_def()), is_hurt)
	_model.top_level = true
	_model.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(_model)
	_player = Figure.get_player(_model)
	if glows:
		preload("res://world/residents/glow.gd").put_on(_model, true)


func _on_origin_moved(offset: Vector3) -> void:
	global_position -= offset
	if _tumble:
		_tumble.move(-offset)
	reset_physics_interpolation()
	Figure.still_hair(_model)
	_update_camera()


func _gravity() -> float:
	var def := world.get_body_def()
	return def.surface_gravity if def else 9.81


func _running() -> bool:
	return Input.is_action_pressed(&"sprint") if Settings.get_value("access", "hold_to_run") else _keeps_running


func _jump_speed(gravity: float, small_moon: bool) -> float:
	if small_moon and not _running():
		return sqrt(2.0 * gravity * hop_height)
	return sqrt(2.0 * 9.81 * jump_height)


func _physics_process(delta: float) -> void:
	var up := world.get_vertical(global_position)
	up_direction = up
	global_basis = Basis(Quaternion(global_basis.y, up)) * global_basis
	if not world.is_solid_near(self):
		return # The ground is still being built.
	if _needs_room:
		_needs_room = false
		_find_room(up)
	var wind: Vector3 = storm.call(global_position + up * 0.8) * Tumble.COMIC
	_brace = wind.slide(up)
	if _tumble or wind.length() > Tumble.LIFTS_OFF:
		if _tumble == null:
			blow_away(wind * 0.25 + up * 2.0)
		_roll(delta, up, wind)
		return

	var wish := Input.get_vector(&"walk_left", &"walk_right", &"walk_forward", &"walk_back")
	var ahead := (_forward - up * _forward.dot(up)).normalized()
	var way := ahead * -wish.y + ahead.cross(up) * wish.x
	var rising := velocity.dot(up)
	var level := velocity - up * rising
	var gravity := _gravity()
	var small_moon := world.get_reference() in [&"phobos", &"deimos"]
	var height := world.get_height_of(global_position)
	_swims = world.has_sea() and height < -0.95
	_flies = false

	if _swims:
		# Floats with the head above the water.
		rising = move_toward(rising, clampf((-1.05 - height) * 2.5, -2.0, 2.0), 12.0 * delta)
		if Input.is_action_pressed(&"jump"):
			rising = 2.2
		level = level.lerp(way * swim_speed, 1.0 - exp(-4.0 * delta))
	elif is_on_floor():
		_in_the_air = 0.0
		_jumped = false
		_pack_engaged = false
		var runs := _running()
		level = way * (walk_speed * 0.55 if is_hurt else (run_speed if runs else walk_speed))
		rising = 0.0
		if Input.is_action_just_pressed(&"jump") and not is_hurt:
			rising = _jump_speed(gravity, small_moon)
			_jumped = true
	else:
		_in_the_air += delta
		rising -= gravity * delta
		if Input.is_action_just_pressed(&"jump") and _in_the_air < 0.12 and not _jumped:
			rising = _jump_speed(gravity, small_moon) # Just past an edge.
			_jumped = true
		elif has_jetpack and Input.is_action_pressed(&"jump") and _in_the_air > 0.35 and not is_hurt:
			_flies = true
			_pack_engaged = true
			rising = minf(rising + (gravity + jetpack_thrust) * delta, maxf(jetpack_speed, rising))
		# Releasing a fired pack brakes the ascent instead of coasting for a minute.
		# A tap without ignition remains ballistic, including a deliberate long leap.
		if small_moon and has_jetpack and _pack_engaged and not _flies and not is_hurt:
			rising = move_toward(rising, -1.5, jetpack_thrust * delta)
			if way == Vector3.ZERO:
				level = level.move_toward(Vector3.ZERO, jetpack_thrust * delta)
		var steering := 9.0 if _flies else 4.0
		var fastest := jetpack_speed if _flies else maxf(run_speed, level.length())
		level = (level + way * steering * delta).limit_length(fastest)

	velocity = level + up * rising
	if wind.length() > 8.0:
		velocity += wind.normalized() * (wind.length() - 7.0) * 0.4
	var wanted := velocity
	floor_snap_length = 0.35 if rising <= 0.0 and not _swims else 0.0
	move_and_slide()
	if small_moon and not _jumped and not _pack_engaged and not is_on_floor() and _in_the_air < 0.12:
		# Use a boot-length step down over a crest, never a snap across a real gap.
		floor_snap_length = 0.35
		apply_floor_snap()
	# Nothing that he runs into can throw him up.
	velocity -= up * maxf(velocity.dot(up) - maxf(rising, 0.0), 0.0)
	_push_things(wanted, up, delta)
	_keep_above_ground(up)
	if way != Vector3.ZERO:
		_facing = way.normalized()
	_animate(level.length())
	if global_position.length() > FAR_FROM_ORIGIN:
		world.move_origin(global_position)


## The nearest place around where he can stand and walk away: not inside of a tower or a ship.
func _find_room(up: Vector3) -> void:
	var question := PhysicsShapeQueryParameters3D.new()
	var body := CapsuleShape3D.new()
	body.radius = 0.27
	body.height = 1.4
	question.shape = body
	question.exclude = [get_rid()]
	var space := get_world_3d().direct_space_state
	var side := up.cross(Vector3.RIGHT if absf(up.x) < 0.9 else Vector3.FORWARD).normalized()
	for far: float in [0.0, 1.0, 2.0, 3.0, 4.5, 6.0, 8.0, 10.0]:
		for k in (1 if far == 0.0 else 12):
			var spot := global_position + side.rotated(up, TAU * k / 12.0) * far
			var ray := PhysicsRayQueryParameters3D.create(spot + up * 1.6, spot - up * 3.0, 0xFFFFFFFF, [get_rid()])
			var floor_ := space.intersect_ray(ray)
			if floor_.is_empty() or (floor_["normal"] as Vector3).dot(up) < 0.75:
				continue
			spot = floor_["position"]
			question.motion = Vector3.ZERO
			question.transform = Transform3D(global_basis, spot + up * 1.02)
			if not space.intersect_shape(question, 1).is_empty():
				continue
			var ways := 0
			for m in 8:
				question.motion = side.rotated(up, TAU * m / 8.0) * 3.0
				ways += int(space.cast_motion(question)[0] >= 1.0)
			if ways >= 3:
				if spot.distance_to(global_position) > 0.3:
					global_position = spot + up * 0.05
					reset_physics_interpolation()
				return


## Nobody is hurt, see [Tumble].
func blow_away(kick: Vector3) -> void:
	if _tumble and _tumble.phase == Tumble.Phase.FLIES:
		_tumble.velocity += kick
	else:
		_tumble = Tumble.new(global_position, _model.global_basis, velocity + kick)


func feel_explosion(place: Vector3, energy: float) -> void:
	if is_active():
		var kick := Tumble.get_kick(place, energy, global_position, up_direction)
		if kick.length() > 3.4:
			blow_away(kick)


func is_tumbling() -> bool:
	return _tumble != null


func _roll(delta: float, up: Vector3, wind: Vector3) -> void:
	var before := _tumble.place
	var ground := world.get_ground(before)
	for i in 2:
		_tumble.step(delta * 0.5, ground, up, _gravity(), wind)
	# Walls and rockets stop him, the ground is known already.
	var feet := _tumble.place - up * Tumble.MIDDLE
	global_position = before - up * (Tumble.MIDDLE - 0.25)
	var hit := move_and_collide(feet - (before - up * Tumble.MIDDLE), true)
	if hit and absf(hit.get_normal().dot(up)) < 0.6:
		var wall := hit.get_normal()
		_tumble.velocity -= wall * minf(_tumble.velocity.dot(wall), 0.0) * 1.4
		_tumble.move(before - _tumble.place)
		feet = _tumble.place - up * Tumble.MIDDLE
	global_position = feet
	velocity = _tumble.velocity if _tumble.phase == Tumble.Phase.FLIES else Vector3.ZERO
	_player.play(_tumble.get_clip())
	_player.speed_scale = 1.0
	if _tumble.phase == Tumble.Phase.DONE:
		_facing = _tumble.body.z
		_model.global_basis = _tumble.body
		global_position = ground + up * 0.03
		_tumble = null
		reset_physics_interpolation()


## A body that is moved by command pushes nothing by itself.
func _push_things(wanted: Vector3, up: Vector3, delta: float) -> void:
	for i in get_slide_collision_count():
		var hit := get_slide_collision(i)
		if hit.get_collider() == world:
			# Small stones touch only the feet, but are kicked away all the same.
			var into := -hit.get_normal()
			into = (into - up * into.dot(up)).normalized()
			var speed := maxf(wanted.dot(into), 0.0)
			world.push(hit.get_collider_rid(), hit.get_position(), into * speed * 0.9 + wanted * 0.4 + up * speed * 0.15, push_strength * delta)


## Where he looks: degrees from north to east. For save games.
func get_heading() -> float:
	var north := _north()
	return rad_to_deg(north.signed_angle_to(_forward, -world.get_vertical(global_position)))


func get_forward() -> Vector3:
	return _forward


func set_heading(degrees: float) -> void:
	_forward = _north().rotated(world.get_vertical(global_position), -deg_to_rad(degrees))
	_facing = _forward
	_update_camera()


func _north() -> Vector3:
	var up := world.get_vertical(global_position)
	var place := world.get_place(global_position)
	var other := world.get_point(minf(place.x + 0.01, 90.0), place.y) - world.get_ground(global_position)
	return (other - up * other.dot(up)).normalized()


## Nobody falls through the ground, whatever happens. Caves are allowed.
func _keep_above_ground(up: Vector3) -> void:
	var ground := world.get_ground(global_position)
	var below := (ground - global_position).dot(up)
	if below > 0.6 and world.look_for_ground(global_position + up * 0.8, -up) < 0.0:
		global_position = ground + up * 0.05
		velocity = Vector3.ZERO


func _animate(speed: float) -> void:
	var clip := &"idle"
	var tempo := 1.0
	if _swims:
		clip = &"walk"
		tempo = 0.7 + speed * 0.4
	elif not is_on_floor() and _in_the_air > 0.15:
		clip = &"fall"
	elif speed > 4.0:
		clip = &"run"
		tempo = speed / 4.6
	elif speed > 0.2:
		clip = &"walk"
		tempo = speed / 1.25
	if is_hurt and clip in [&"idle", &"walk", &"run"]:
		clip = &"limp_idle" if clip == &"idle" else &"limp"
		tempo = 1.0
	if _player.current_animation != clip:
		_player.play(clip)
	_player.speed_scale = tempo


func _process(delta: float) -> void:
	var up := world.get_vertical(global_position)
	# Turns quickly, but not at once.
	var facing := (_facing - up * _facing.dot(up)).normalized()
	var place := get_global_transform_interpolated().origin if is_physics_interpolated_and_enabled() else global_position
	var wanted := Basis.looking_at(-facing, up) # The figures look along +Z.
	if _tumble:
		var lies := _tumble.get_transform()
		_model.global_basis = _model.global_basis.orthonormalized().slerp(lies.basis, 1.0 - exp(-40.0 * delta))
		_model.global_position = place + up * Tumble.MIDDLE - _model.global_basis.y * Tumble.MIDDLE
	else:
		if _brace.length() > 4.5:
			var lean := deg_to_rad(clampf((_brace.length() - 4.0) * 3.0, 0.0, 34.0))
			wanted = Basis.looking_at(_brace, up) * Basis(Vector3.RIGHT, lean)
		_model.global_basis = _model.global_basis.orthonormalized().slerp(wanted, 1.0 - exp(-14.0 * delta))
		_model.global_position = place
	_model.visible = not through_the_eyes
	_update_camera()
	var dark := maxf(Night.darkness(world), world.get_cave_darkness(place + up * eye_height))
	_lamp.visible = dark > 0.02
	if _lamp.visible:
		_lamp.light_energy = 0.4 * dark
		var ahead := _forward.rotated(_forward.cross(up).normalized(), _pitch)
		_lamp.global_transform = Transform3D(Basis.looking_at(ahead, up), place + up * (eye_height + 0.25))


func _update_camera() -> void:
	var up := world.get_vertical(global_position)
	_forward = (_forward - up * _forward.dot(up)).normalized()
	var place := get_global_transform_interpolated().origin if is_physics_interpolated_and_enabled() else global_position
	_arm.global_position = place + up * eye_height
	var look := _forward.rotated(_forward.cross(up).normalized(), _pitch)
	_arm.global_basis = Basis.looking_at(look, up)
	_arm.spring_length = 0.0 if through_the_eyes else camera_distance
	if world.has_sea():
		# The camera stays dry.
		var depth := 0.25 - world.get_height_of(camera.global_position)
		camera.position.y = 0.0
		if depth > 0.0 and not through_the_eyes:
			camera.global_position += up * minf(depth, 3.0)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var up := world.get_vertical(global_position)
		var way := Actions.get_view_change(event) * mouse_speed
		_forward = _forward.rotated(up, -way.x)
		_pitch = clampf(_pitch - way.y, -1.45, 1.3)
	elif event is InputEventMouseButton and event.pressed and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif event.is_action_pressed(&"pointer"):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event.is_action_released(&"pointer"):
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif event.is_action_pressed(&"sprint"):
		_keeps_running = not _keeps_running
	elif event.is_action_pressed(&"menu"):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event.is_action_pressed(&"change_view"):
		through_the_eyes = not through_the_eyes
	elif event.is_action_pressed(&"camera_closer"):
		camera_distance = maxf(camera_distance * 0.85, 1.2)
	elif event.is_action_pressed(&"camera_farther"):
		camera_distance = minf(camera_distance / 0.85, 25.0)
