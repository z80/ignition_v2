extends Node3D
## The first rocket flight: walk to the rocket, get in, fly to orbit, come back.

const ROCKET := preload("res://vessels/sparrow.tscn")
const PAD := Vector2(7.215, -177.36) ## Latitude and longitude.
const ROCKET_ON_PAD := 0.60 ## m above the foot of the pad.
const NAME := "quick"

@export var world: IgnWorldView
@export var player: Walker

var vessel: Vessel
var pilot := Pilot.new()

var _camera := FlightCamera.new()
var _hud := FlightHud.new()
var _map := FlightMap.new()
var _sound := VesselSound.new()
var _menu := PauseMenu.new()
var _hint: Label
var _smoke: GPUParticles3D
var _trail := SmokeTrail.new()


func _ready() -> void:
	# The vessel moves first, then the world, then everything that stands in it.
	world.process_priority = 40
	world.time_warp = 1.0
	add_child(pilot)
	add_child(_camera)
	add_child(_sound)
	add_child(_trail)
	var screen := CanvasLayer.new()
	add_child(screen)
	_map.world = world
	_hud.pilot = pilot
	screen.add_child(_map)
	screen.add_child(_hud)
	_hint = Label.new()
	_hint.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	_hint.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_hint.offset_top = -90.0
	_hint.add_theme_font_size_override("font_size", 22)
	_hint.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.8))
	screen.add_child(_hint)
	screen.add_child(_menu)
	_menu.back_to_pad.connect(start_again)
	_menu.closed.connect(func() -> void:
		if player.is_active():
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED)
	Saves.register(&"flight", 1, _write, _read)
	_make_smoke()
	start_again(false)


func _exit_tree() -> void:
	Saves.unregister(&"flight")
	get_tree().paused = false


## A new rocket on the pad.
func start_again(in_vessel := true) -> void:
	_remove_vessels()
	if player.is_active():
		player.leave()
	world.time_warp = 1.0
	world.place(&"home", PAD.x, PAD.y, 0.0)
	if world.get_sun_elevation() < 15.0 or world.get_sun_elevation() > 60.0:
		_wait_for_morning()
	vessel = _spawn()
	vessel.put(world.get_place_transform(PAD.x, PAD.y, ROCKET_ON_PAD, 0.0))
	_hud.message = ""
	if in_vessel:
		board()
	else:
		pilot.active = false
		var foot := Vector3(17.0, 0.0, 30.0)
		player.enter(foot, (Vector3(0.0, 0.0, 0.0) - foot).normalized())


func _wait_for_morning() -> void:
	for step in 400:
		if world.get_sun_elevation() > 28.0 and world.get_direction(world.system.bodies[0].id).x > 0.0:
			return
		world.time_days += 0.0006


func _spawn() -> Vessel:
	var made: Vessel = ROCKET.instantiate()
	made.world = world
	add_child(made)
	made.crashed.connect(_on_crashed)
	_trail.clear()
	_trail.vessel = made
	made.stage_activated.connect(func(_stage: int) -> void: _hud.message = "")
	return made


func _remove_vessels() -> void:
	pilot.release()
	for debris in get_tree().get_nodes_in_group(&"debris"):
		debris.queue_free()
	if vessel:
		vessel.queue_free()
		vessel = null


func board() -> void:
	if player.is_active():
		player.leave()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	pilot.take(vessel)
	_camera.vessel = vessel
	_map.vessel = vessel
	_sound.vessel = vessel
	_camera.make_current()
	_hint.text = ""


func get_out() -> void:
	if vessel.state != Vessel.State.RESTING:
		_hud.message = "Only when standing still on the ground."
		get_tree().create_timer(3.0).timeout.connect(func() -> void: _hud.message = "")
		return
	pilot.release()
	vessel.is_followed = false
	_map.hide()
	var up := world.get_vertical(vessel.global_position)
	var side := vessel.global_basis.z
	side = (side - up * side.dot(up)).normalized() if absf(side.dot(up)) < 0.95 else vessel.global_basis.x
	var far := 3.2 if vessel.has_part(&"MainEngine") else 2.0
	player.enter(vessel.to_global(vessel.center_of_mass) + side * far, -side)


func _on_crashed(speed: float) -> void:
	_hud.message = "Crashed with %s. Escape, then \"Back to the launch pad\"." % FlightHud.speed(speed)


func _process(_delta: float) -> void:
	if player.is_active():
		var near := vessel != null and vessel.state != Vessel.State.DESTROYED and player.global_position.distance_to(_door()) < 12.0
		_hint.text = "%s: get in" % Actions.label(&"use") if near else ""
	_update_smoke()


## Reachable from the ground below.
func _door() -> Vector3:
	var middle := vessel.to_global(vessel.center_of_mass)
	var up := world.get_vertical(middle)
	return middle + up * (player.global_position - middle).dot(up)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"use") and player.is_active() and _hint.text != "":
		board()
	elif event.is_action_pressed(&"leave_vessel") and pilot.active:
		get_out()
	elif event.is_action_pressed(&"map") and pilot.active:
		_map.toggle()
	elif event.is_action_pressed(&"quick_save"):
		var error := Saves.save(NAME)
		_say("Saved" if error == OK else "Could not be saved")
	elif event.is_action_pressed(&"quick_load"):
		var error := Saves.load_save(NAME)
		_say("Loaded" if error == OK else "Nothing saved yet")


func _say(text: String) -> void:
	if pilot.active:
		_hud.message = text
		get_tree().create_timer(1.5).timeout.connect(func() -> void: _hud.message = "")
	else:
		_hint.text = text


# --- Dust and smoke near the ground

func _make_smoke() -> void:
	_smoke = GPUParticles3D.new()
	_smoke.amount = 1500
	_smoke.lifetime = 6.0
	_smoke.emitting = false
	_smoke.visibility_aabb = AABB(Vector3(-150, -30, -150), Vector3(300, 160, 300))
	var how := ParticleProcessMaterial.new()
	how.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
	how.emission_ring_axis = Vector3.UP
	how.emission_ring_radius = 2.5
	how.emission_ring_inner_radius = 0.5
	how.emission_ring_height = 0.4
	# Rolls away over the ground in all directions, and only slowly up.
	how.direction = Vector3.RIGHT
	how.spread = 180.0
	how.flatness = 0.94
	how.initial_velocity_min = 7.0
	how.initial_velocity_max = 24.0
	how.damping_min = 5.0
	how.damping_max = 8.0
	how.gravity = Vector3(0.0, 0.9, 0.0)
	how.scale_min = 7.0
	how.scale_max = 17.0
	how.angular_velocity_min = -12.0
	how.angular_velocity_max = 12.0
	Puff.mix(how)
	var grow := CurveTexture.new()
	grow.curve = Curve.new()
	grow.curve.add_point(Vector2(0.0, 0.3))
	grow.curve.add_point(Vector2(1.0, 1.8))
	how.scale_curve = grow
	var fade := GradientTexture1D.new()
	fade.gradient = Gradient.new()
	fade.gradient.offsets = PackedFloat32Array([0.0, 0.08, 1.0])
	fade.gradient.colors = PackedColorArray([Color(0.9, 0.86, 0.8, 0.0), Color(0.88, 0.85, 0.8, 0.32), Color(0.8, 0.8, 0.8, 0.0)])
	how.color_ramp = fade
	_smoke.process_material = how
	_smoke.draw_pass_1 = Puff.mesh(false)
	add_child(_smoke)
	world.origin_moved.connect(func(offset: Vector3) -> void: _smoke.global_position -= offset)


func _update_smoke() -> void:
	var blows := false
	if vessel and vessel.state == Vessel.State.TOUCHING and not vessel.instruments.is_empty():
		var height: float = vessel.instruments["ground_height"]
		blows = vessel.instruments["thrust"] > 0.0 and height < 45.0
		if blows:
			var ground := world.get_ground(vessel.global_position)
			var up := world.get_vertical(ground)
			_smoke.global_transform = Transform3D(Basis(Quaternion(Vector3.UP, up)), ground + up * 0.6)
			_smoke.amount_ratio = clampf(1.2 - height / 45.0, 0.1, 1.0)
	_smoke.emitting = blows


# --- Saving

func _write() -> Dictionary:
	var out := {"in_vessel": pilot.active, "changes": world.get_changes()}
	if vessel and vessel.state != Vessel.State.DESTROYED:
		out["vessel"] = vessel.write()
	if player.is_active():
		var place := world.get_place(player.global_position)
		out["player"] = {"body": String(world.get_reference()), "latitude": place.x, "longitude": place.y, "heading": player.get_heading()}
	out["time_days"] = world.time_days
	return out


func _read(data: Dictionary) -> void:
	if data.is_empty():
		return
	_remove_vessels()
	if player.is_active():
		player.leave()
	world.time_days = data["time_days"]
	world.set_changes(data.get("changes", {}))
	if data.has("player"):
		world.place(StringName(data["player"]["body"]), data["player"]["latitude"], data["player"]["longitude"], 0.0)
	if data.has("vessel"):
		vessel = _spawn()
		vessel.is_followed = not data.has("player")
		vessel.read(data["vessel"])
	if data["in_vessel"] and vessel:
		board()
	elif data.has("player"):
		player.enter(Vector3.ZERO, Vector3.FORWARD)
		player.set_heading(data["player"]["heading"])
