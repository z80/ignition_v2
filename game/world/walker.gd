class_name Walker
extends CharacterBody3D
## A resident on foot, moved by the player.
##
## He is not pushed around by physics: he goes exactly where he is told, stands upright and stops at
## once. Only jumping, falling and swimming follow gravity.

@export var world: IgnWorldView
@export var figure: PackedScene ## With the animations idle, walk, run and fall.
@export var suited_figure: PackedScene ## Where nobody can breathe.

@export_group("Movement")
@export var walk_speed := 2.4 ## m/s
@export var run_speed := 7.0
@export var swim_speed := 1.6
@export var jump_height := 1.1 ## At the gravity of the Earth. Lower gravity carries farther.
@export var jetpack_thrust := 7.0 ## m/s² more than the gravity. Hold the jump key in the air.
@export var jetpack_speed := 14.0
@export var push_strength := 850.0 ## N. Enough for stones up to about 100 kg on Home.

@export_group("Camera")
@export var camera_distance := 4.2
@export var eye_height := 1.32
@export var mouse_speed := 0.0025

## The scene moves back to the origin after this way, so positions stay exact.
const FAR_FROM_ORIGIN := 1000.0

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


func _ready() -> void:
	set_physics_process(false)
	set_process(false)
	set_process_unhandled_input(false)
	hide()
	_arm.add_excluded_object(get_rid())
	world.origin_moved.connect(_on_origin_moved)


## Takes over the controls and the view at a point on the ground.
func enter(point: Vector3, look: Vector3) -> void:
	global_position = world.get_ground(point) + world.get_vertical(point) * 0.1
	reset_physics_interpolation()
	velocity = Vector3.ZERO
	_forward = look
	_facing = look
	_put_on_the_right_figure()
	world.keep_solid_near(self, 24.0)
	Actions.activate(Actions.Set.ON_FOOT)
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	camera.make_current()
	show()
	set_physics_process(true)
	set_process(true)
	set_process_unhandled_input(true)
	_update_camera()


func leave() -> void:
	world.keep_solid_near(self, 0.0)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	hide()
	set_physics_process(false)
	set_process(false)
	set_process_unhandled_input(false)


func is_active() -> bool:
	return is_physics_processing()


func _put_on_the_right_figure() -> void:
	var def := world.get_body_def()
	var needs_suit := def == null or def.air == null or not def.air.breathable
	if _model:
		_model.queue_free()
	_model = (suited_figure if needs_suit and suited_figure else figure).instantiate()
	_model.top_level = true
	_model.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(_model)
	_player = _model.find_child("AnimationPlayer")
	for clip: StringName in [&"idle", &"walk", &"run", &"fall"]:
		_player.get_animation(clip).loop_mode = Animation.LOOP_LINEAR
	_player.playback_default_blend_time = 0.18
	if needs_suit:
		_add_helmet(_model.find_child("Skeleton3D"))


## A glass bubble, so the face stays visible.
func _add_helmet(skeleton: Skeleton3D) -> void:
	var glass := StandardMaterial3D.new()
	glass.albedo_color = Color(0.75, 0.88, 1.0, 0.05)
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glass.roughness = 0.03
	glass.metallic_specular = 0.8
	glass.rim_enabled = true
	glass.rim = 0.6
	var bubble := SphereMesh.new()
	bubble.radius = 0.33
	bubble.height = 0.66
	bubble.material = glass
	var ring := TorusMesh.new()
	ring.inner_radius = 0.135
	ring.outer_radius = 0.19
	ring.material = StandardMaterial3D.new()
	ring.material.albedo_color = Color(0.85, 0.87, 0.9)
	ring.material.metallic = 0.6
	ring.material.roughness = 0.35
	var head := BoneAttachment3D.new()
	head.bone_name = "head"
	skeleton.add_child(head)
	var parts := {bubble: Vector3(0.0, 0.27, 0.01), ring: Vector3(0.0, -0.005, 0.0)}
	for mesh: Mesh in parts:
		var part := MeshInstance3D.new()
		part.mesh = mesh
		part.position = parts[mesh]
		part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		head.add_child(part)


func _on_origin_moved(offset: Vector3) -> void:
	global_position -= offset
	reset_physics_interpolation()
	_update_camera()


func _gravity() -> float:
	var def := world.get_body_def()
	return def.surface_gravity if def else 9.81


func _physics_process(delta: float) -> void:
	var up := world.get_vertical(global_position)
	up_direction = up
	global_basis = Basis(Quaternion(global_basis.y, up)) * global_basis
	if not world.is_solid_near(self):
		return # The ground is still being built.

	var wish := Input.get_vector(&"walk_left", &"walk_right", &"walk_forward", &"walk_back")
	var ahead := (_forward - up * _forward.dot(up)).normalized()
	var way := ahead * -wish.y + ahead.cross(up) * wish.x
	var rising := velocity.dot(up)
	var level := velocity - up * rising
	var gravity := _gravity()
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
		var runs := Input.is_action_pressed(&"sprint") if Settings.get_value("access", "hold_to_run") else _keeps_running
		level = way * (run_speed if runs else walk_speed)
		rising = 0.0
		if Input.is_action_just_pressed(&"jump"):
			rising = sqrt(2.0 * 9.81 * jump_height)
			_jumped = true
	else:
		_in_the_air += delta
		rising -= gravity * delta
		if Input.is_action_just_pressed(&"jump") and _in_the_air < 0.12 and not _jumped:
			rising = sqrt(2.0 * 9.81 * jump_height) # Just past an edge.
			_jumped = true
		elif Input.is_action_pressed(&"jump") and _in_the_air > 0.35:
			_flies = true
			rising = minf(rising + (gravity + jetpack_thrust) * delta, maxf(jetpack_speed, rising))
		var steering := 9.0 if _flies else 4.0
		var fastest := jetpack_speed if _flies else maxf(run_speed, level.length())
		level = (level + way * steering * delta).limit_length(fastest)

	velocity = level + up * rising
	var wanted := velocity
	floor_snap_length = 0.35 if rising <= 0.0 and not _swims else 0.0
	move_and_slide()
	_push_things(wanted, up, delta)
	_keep_above_ground(up)
	if way != Vector3.ZERO:
		_facing = way.normalized()
	_animate(level.length())
	if global_position.length() > FAR_FROM_ORIGIN:
		world.move_origin(global_position)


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
	if _player.current_animation != clip:
		_player.play(clip)
	_player.speed_scale = tempo


func _process(delta: float) -> void:
	var up := world.get_vertical(global_position)
	# Turns quickly, but not at once.
	var facing := (_facing - up * _facing.dot(up)).normalized()
	var place := get_global_transform_interpolated().origin if is_physics_interpolated_and_enabled() else global_position
	var wanted := Basis.looking_at(-facing, up) # The figures look along +Z.
	_model.global_basis = _model.global_basis.orthonormalized().slerp(wanted, 1.0 - exp(-14.0 * delta))
	_model.global_position = place
	_model.visible = not through_the_eyes
	_update_camera()
	var dark := Night.darkness(world)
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
