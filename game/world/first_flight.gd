extends Node3D
## The first rocket flight: walk to the rocket, get in, fly to orbit, come back.

const PAD := Vector2(7.215, -177.36) ## Latitude and longitude.
const HOLDERS := 1.85 ## Height above the foot of the pad at which the rocket stands, m.
const LOWEST := 0.60 ## No nozzle comes closer to the pad, m.
const MORNING := Vector2(28.0, 60.0) ## Height of the sun, degrees.
const EARLY := Vector2(7.0, 11.0) ## Long shadows behind the main menu.

@export var world: IgnWorldView
@export var player: Walker
@export var tower: LaunchTower
@export var hangar: Hangar
## Begins with the main menu. Otherwise at once on foot beside the rocket, for trying things out.
@export var shows_menu := false

var design := ReadyMade.get_design(&"Sparrow") ## The rocket on the pad, or in flight.
var drawing: VesselDesign ## What lies on the desk in the hangar; null: the same.
var vessel: Vessel
var pilot := Pilot.new()
var is_playing := false ## Not in the main menu.
var played := 0.0 ## s

var _camera := FlightCamera.new()
var _hud := FlightHud.new()
var _map := FlightMap.new()
var _screen := CanvasLayer.new() ## Everything of the flight that lies on the picture.
var _sound := VesselSound.new()
var _menu := GameMenu.new()
var _menu_view := MenuView.new()
var _saves := FlightSaves.new()
var _picture: Image ## What the screen showed before the menu covered it.
var _begin_days := 0.0
var _hint: Label
var _said := ""
var _said_left := 0.0
var _crash := "" ## Stays until the next flight.
var _smoke: GPUParticles3D
var _smoke_in_air := true
var _smoke_place := Placed.new() ## The dust stays there, while the world goes along with the vessel.
var _trail := SmokeTrail.new()


func _ready() -> void:
	# The vessel moves first, then the world, then everything that stands in it.
	world.process_priority = 40
	world.time_warp = 1.0
	add_child(pilot)
	add_child(_camera)
	add_child(_sound)
	add_child(_trail)
	var screen := _screen
	add_child(screen)
	_map.world = world
	_map.pilot = pilot
	_hud.pilot = pilot
	screen.add_child(_map)
	screen.add_child(_hud)
	_hint = Label.new()
	_hint.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	_hint.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_hint.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_hint.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.8))
	screen.add_child(_hint)
	var front := CanvasLayer.new()
	front.layer = 10 # In front of the hangar too.
	add_child(front)
	front.add_child(_menu)
	add_child(_menu_view)
	_saves.can_save = _why_not_save
	_saves.describe = _describe
	add_child(_saves)
	_connect_menu()
	hangar.launched.connect(func(new_design: VesselDesign) -> void:
		design = new_design
		drawing = null
		start_again()
		_saves.save_soon())
	hangar.left.connect(_leave_hangar)
	Saves.register(&"flight", 1, _write, _read)
	Settings.changed.connect(_on_setting)
	Graphics.picture_taken.connect(func(path: String) -> void: _say("Picture saved: " + path, 3.0))
	if Settings.get_value("graphics", "landscape") != 2 or Settings.get_value("graphics", "plants") != 2:
		Graphics.apply_to_world(world)
	_begin_days = world.time_days
	_make_smoke()
	if shows_menu:
		show_main_menu()
	else:
		start_again(false)


func _exit_tree() -> void:
	Saves.unregister(&"flight")
	Sound.play_music(&"")
	get_tree().paused = false


func _on_setting(section: String, _key: String) -> void:
	if section == "graphics":
		Graphics.apply_to_world(world)


# --- Menus

func _connect_menu() -> void:
	_menu.can_save = _why_not_save
	_menu.get_suggestion = _suggest_name
	_menu.in_hangar = hangar.is_open
	_menu.wants_new_game.connect(new_game)
	_menu.wants_load.connect(load_game)
	_menu.wants_save.connect(func(save_name: String) -> void:
		_menu.say("Saved." if _saves.save(save_name, _picture) == OK else "The game could not be saved."))
	_menu.wants_rocket.connect(func(wanted: VesselDesign) -> void:
		_keep_drawing()
		if wanted:
			design = wanted
			drawing = null
		start_again()
		_saves.save_soon())
	_menu.wants_hangar.connect(enter_hangar)
	_menu.wants_main_menu.connect(func() -> void:
		_save_before_leaving()
		show_main_menu())
	_menu.wants_quit.connect(func() -> void:
		Sound.silence()
		await get_tree().create_timer(0.1).timeout
		get_tree().quit())
	_menu.opened.connect(func() -> void:
		_screen.hide()
		hangar.screen.hide())
	_menu.closed.connect(func() -> void:
		_screen.show()
		hangar.screen.show()
		if player.is_active():
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED)


## The launch pad early in the morning, and in front of it the menu.
func show_main_menu(words := "") -> void:
	is_playing = false
	if hangar.is_open():
		hangar.close()
	world.set_changes({})
	_go_to_pad(EARLY)
	pilot.active = false
	_map.hide()
	vessel = _spawn(design)
	vessel.put(world.get_place_transform(PAD.x, PAD.y, _get_height_on_pad(vessel), 0.0))
	_menu_view.start(tower.get_parent(), vessel.to_global(vessel.center_of_mass).distance_to(world.get_ground(Vector3.ZERO)) * 2.0)
	_crash = ""
	_hint.text = ""
	Sound.play_music(&"title")
	_menu.open_main()
	_menu.say(words)


## Everything from the beginning, on foot beside the first rocket.
func new_game() -> void:
	design = ReadyMade.get_design(&"Sparrow")
	drawing = null
	played = 0.0
	Progress.start_new(Progress.SANDBOX)
	world.set_changes({})
	world.time_days = _begin_days
	start_again(false)


func load_game(save_name: String) -> void:
	var was_playing := is_playing
	var problem := _saves.load_save(save_name)
	if problem == "":
		_say("Loaded")
	elif was_playing:
		_say(problem, 4.0)
	else:
		show_main_menu(problem)


func pause() -> void:
	_picture = FlightSaves.take_picture(get_viewport())
	_menu.open_pause()


func _save_before_leaving() -> void:
	if is_playing and _why_not_save() == "":
		_saves.save_automatically(_picture)


## Empty: it is possible.
func _why_not_save() -> String:
	if not is_playing:
		return "No game is running."
	if hangar.is_open() or player.is_active():
		return ""
	if vessel == null or vessel.state == Vessel.State.DESTROYED:
		return "The rocket is destroyed."
	if vessel.state == Vessel.State.TOUCHING and not vessel.is_in_air() and vessel.ground_velocity.length() > 0.5:
		return "Not while the rocket slides over the ground."
	return ""


## For the list of save games.
func _describe() -> Dictionary:
	return {"title": design.title, "place": _get_place_text(), "played": played}


func _get_place_text() -> String:
	if hangar.is_open():
		return "In the hangar"
	var body := world.get_body_def().display_name if world.get_body_def() else "space"
	if player.is_active():
		return "On foot, %s" % body
	if vessel == null:
		return body
	var i := vessel.instruments
	if vessel.state != Vessel.State.FLYING:
		var at_pad := world.get_reference() == &"home" and world.get_place(vessel.global_position).distance_to(PAD) < 0.02
		return "On the launch pad" if at_pad else "Landed, %s" % body
	var height := FlightHud.length(i["height"])
	return "%s %s, %s high" % ["In orbit around" if i["periapsis"] > maxf(vessel._top_of_air(), 0.0) else "Above", body, height]


func _suggest_name() -> String:
	var names := Saves.get_names()
	var number := 1
	while "%s %d" % [design.title, number] in names:
		number += 1
	return "%s %d" % [design.title, number]


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST and is_node_ready():
		if not _menu.visible:
			_picture = FlightSaves.take_picture(get_viewport())
		_save_before_leaving()


# --- The launch pad

## A new rocket on the pad.
func start_again(in_vessel := true) -> void:
	is_playing = true
	if hangar.is_open():
		hangar.close()
	_go_to_pad()
	vessel = _spawn(design)
	vessel.put(world.get_place_transform(PAD.x, PAD.y, _get_height_on_pad(vessel), 0.0))
	_crash = ""
	if in_vessel:
		board()
	else:
		pilot.active = false
		var foot := Vector3(17.0, 0.0, 30.0)
		player.enter(foot, (Vector3(0.0, 0.0, 0.0) - foot).normalized())


## The world around the launch pad, in the morning, without any vessel.
func _go_to_pad(sun := Vector2(15.0, 60.0)) -> void:
	_remove_vessels()
	if player.is_active():
		player.leave()
	world.time_warp = 1.0
	world.place(&"home", PAD.x, PAD.y, 0.0)
	if world.get_sun_elevation() < sun.x or world.get_sun_elevation() > sun.y:
		_wait_for_sun(EARLY if sun == EARLY else MORNING)


## The lowest ring lies on the holders; the engine hangs between them.
func _get_height_on_pad(new_vessel: Vessel) -> float:
	var ring := INF
	var lowest := INF
	var crew := 0.0
	for part in design.parts:
		var info := part.get_info()
		lowest = minf(lowest, part.at.origin.y - (0.35 if info.fins else 0.0))
		if not info.goes_on_walls and info.thrust <= 0.0:
			ring = minf(ring, part.at.origin.y)
		if info.is_command:
			crew = part.at.origin.y
	var out := maxf(HOLDERS - ring if is_finite(ring) else 0.0, LOWEST - minf(lowest, new_vessel.lowest.y))
	# Nothing at the side of the rocket may touch the tower.
	var wide := 0.0
	for part in design.parts:
		wide = maxf(wide, part.at.origin.z + (part.get_info().radius if not part.get_info().goes_on_walls else 0.0))
	tower.position.z = maxf(4.05, wide + 1.5)
	tower.set_height(out + crew + 0.42 - tower.position.y)
	return out


# --- Hangar

func enter_hangar() -> void:
	is_playing = true
	if not player.is_active():
		_map.hide()
		_go_to_pad() # From wherever the flight has ended.
	else:
		player.leave()
		if vessel:
			vessel.hide() # There is only one: it is in the hall now.
	world.time_warp = 0.0 # It stays morning.
	_hint.text = ""
	hangar.open(drawing if drawing else design)


## On foot again. What was built stays on the desk, and the rocket on the pad is still the old one.
func _leave_hangar() -> void:
	drawing = hangar.desk.design.duplicate()
	world.time_warp = 1.0
	if vessel:
		vessel.show()
	else:
		vessel = _spawn(design)
		vessel.put(world.get_place_transform(PAD.x, PAD.y, _get_height_on_pad(vessel), 0.0))
	var door := hangar.global_transform * Vector3(4.0, 0.0, -17.0)
	player.enter(door, -hangar.global_basis.z)


## Not much time goes by: the next morning at the latest.
func _wait_for_sun(sun: Vector2) -> void:
	for step in 4000:
		var now := world.get_sun_elevation()
		if now > sun.x and now < sun.y and world.get_direction(world.system.bodies[0].id).x > 0.0:
			return
		world.time_days += 0.0003


func _keep_drawing() -> void:
	if hangar.is_open():
		drawing = hangar.desk.design.duplicate()


func _spawn(what: VesselDesign) -> Vessel:
	var made := what.build()
	made.world = world
	add_child(made)
	made.crashed.connect(_on_crashed)
	made.state_changed.connect(tower.release)
	made.state_changed.connect(_on_state_changed.bind(made))
	made.separated.connect(_sound.separate)
	_trail.clear()
	_trail.vessel = made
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
		_say("Only when standing still on the ground.", 3.0)
		return
	pilot.release()
	vessel.is_followed = false
	_map.hide()
	var up := world.get_vertical(vessel.global_position)
	var side := vessel.global_basis.z
	side = (side - up * side.dot(up)).normalized() if absf(side.dot(up)) < 0.95 else vessel.global_basis.x
	var far := 3.2 if vessel.core.has_engines() else 2.0
	player.enter(vessel.to_global(vessel.center_of_mass) + side * far, -side)


func _on_crashed(speed: float) -> void:
	_crash = "Crashed with %s. %s: again, or back to the hangar. %s: last quick save." % [
		FlightHud.speed(speed), Actions.label(&"menu"), Actions.label(&"quick_load")]


## Every landing is worth a save game.
func _on_state_changed(changed: Vessel) -> void:
	if is_playing and changed == vessel and changed.state == Vessel.State.RESTING:
		_saves.save_soon(0.5)


func _process(delta: float) -> void:
	if is_playing:
		played += delta
	_said_left -= delta
	_update_words()
	_update_music()
	_update_smoke()


func _update_words() -> void:
	var s := MenuLook.get_scale(get_viewport())
	_hint.add_theme_font_size_override("font_size", int(22.0 * s))
	_hint.offset_top = -90.0 * s
	_hint.offset_bottom = -58.0 * s
	_hud.message = _said if _said_left > 0.0 else _crash
	if _said_left > 0.0 and not pilot.active:
		_hint.text = _said
	elif player.is_active():
		if hangar.is_near(player.global_position):
			_hint.text = "%s: build a rocket" % Actions.label(&"use")
		else:
			_hint.text = "%s: get in" % Actions.label(&"use") if _is_near_vessel() else ""
	else:
		_hint.text = ""


## Quietly in space. In the air the engines and the wind are enough.
func _update_music() -> void:
	if is_playing:
		var in_space: bool = pilot.active and vessel != null and vessel.state == Vessel.State.FLYING \
				and vessel.instruments["height"] > vessel._top_of_air() and vessel.instruments["ground_height"] > 5000.0
		Sound.play_music(&"space" if in_space else &"")


## Reachable from the ground below.
func _door() -> Vector3:
	var middle := vessel.to_global(vessel.center_of_mass)
	var up := world.get_vertical(middle)
	return middle + up * (player.global_position - middle).dot(up)


func _unhandled_input(event: InputEvent) -> void:
	if not is_playing:
		return
	if event.is_action_pressed(&"menu"):
		get_viewport().set_input_as_handled()
		pause()
	elif event.is_action_pressed(&"quick_save"):
		var problem := _why_not_save()
		if problem == "" and _saves.save(FlightSaves.QUICK, FlightSaves.take_picture(get_viewport())) != OK:
			problem = "The game could not be saved."
		_say("Saved" if problem == "" else problem)
	elif event.is_action_pressed(&"quick_load"):
		load_game(FlightSaves.QUICK)
	elif hangar.is_open():
		return
	elif event.is_action_pressed(&"use") and player.is_active():
		if hangar.is_near(player.global_position):
			enter_hangar()
		elif _is_near_vessel():
			board()
			_saves.save_soon()
	elif event.is_action_pressed(&"leave_vessel") and pilot.active:
		get_out()
	elif event.is_action_pressed(&"map") and pilot.active:
		_map.toggle()


func _is_near_vessel() -> bool:
	return vessel != null and vessel.state != Vessel.State.DESTROYED and player.global_position.distance_to(_door()) < 12.0


## An answer to a key, for a moment.
func _say(text: String, seconds := 2.0) -> void:
	_said = text
	_said_left = seconds


# --- Dust and smoke near the ground

func _make_smoke() -> void:
	_smoke = GPUParticles3D.new()
	_smoke.amount = 1500
	_smoke.lifetime = 6.0
	_smoke.emitting = false
	_smoke.local_coords = true # They belong to the place, not to the moving world.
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
	_smoke_place.world = world
	_smoke_place.height = 0.6
	add_child(_smoke_place)
	_smoke_place.add_child(_smoke)


func _update_smoke() -> void:
	var blows := false
	if vessel and vessel.state == Vessel.State.TOUCHING and not vessel.instruments.is_empty():
		var height: float = vessel.instruments["ground_height"]
		blows = vessel.instruments["thrust"] > 0.0 and height < 45.0
		if blows:
			var ground := world.get_ground(vessel.global_position)
			if not _smoke.emitting or ground.distance_to(_smoke_place.global_position) > 8.0:
				var place := world.get_place(ground)
				_smoke_place.body = world.get_reference()
				_smoke_place.latitude = place.x
				_smoke_place.longitude = place.y
			_smoke.amount_ratio = clampf(1.2 - height / 45.0, 0.1, 1.0)
	_smoke.emitting = blows
	var has_air := world.get_body_def() != null and world.get_body_def().air != null
	if has_air != _smoke_in_air:
		_smoke_in_air = has_air
		_set_smoke(has_air)
	# Without air the sky is black, but the sunlit ground lights everything from below.
	var environment: Environment = world.environment
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY if has_air else Environment.AMBIENT_SOURCE_COLOR
	if not has_air:
		environment.ambient_light_color = Color(0.9, 0.88, 0.85)
		environment.ambient_light_energy = 0.10 * maxf(sin(deg_to_rad(world.get_sun_elevation())), 0.0) + 0.004 if world.get_height_above_ground() < 20000.0 else 0.004
	else:
		environment.ambient_light_energy = 1.0


## Clouds in the air. Without air, dust flies away in flat arcs and falls down again.
func _set_smoke(has_air: bool) -> void:
	var how: ParticleProcessMaterial = _smoke.process_material
	how.flatness = 0.94 if has_air else 0.90
	how.initial_velocity_min = 7.0 if has_air else 14.0
	how.initial_velocity_max = 24.0 if has_air else 46.0
	how.damping_min = 5.0 if has_air else 0.0
	how.damping_max = 8.0 if has_air else 0.0
	how.gravity = Vector3(0.0, 0.9, 0.0) if has_air else Vector3(0.0, -1.6, 0.0)
	how.scale_min = 7.0 if has_air else 1.6
	how.scale_max = 17.0 if has_air else 5.0
	how.color = Color.WHITE if has_air else Color(0.62, 0.61, 0.59, 0.5)
	_smoke.lifetime = 6.0 if has_air else 2.6


# --- Saving

func _write() -> Dictionary:
	var out := {
		"in_vessel": pilot.active,
		"in_hangar": hangar.is_open(),
		"changes": world.get_changes(),
		"guide": pilot.guide.write(),
		"design": design.to_dictionary(),
		"time_days": world.time_days,
		"played": played,
	}
	var on_desk := hangar.desk.design if hangar.is_open() else drawing
	if on_desk:
		out["drawing"] = on_desk.to_dictionary()
	if vessel and vessel.state != Vessel.State.DESTROYED:
		out["vessel"] = vessel.write()
	if player.is_active():
		var place := world.get_place(player.global_position)
		out["player"] = {"body": String(world.get_reference()), "latitude": place.x, "longitude": place.y, "heading": player.get_heading()}
	return out


func _read(data: Dictionary) -> void:
	if data.is_empty():
		return
	is_playing = true
	if hangar.is_open():
		hangar.close()
	_remove_vessels()
	if player.is_active():
		player.leave()
	_map.hide()
	_crash = ""
	played = data.get("played", 0.0)
	world.time_warp = 1.0
	world.time_days = data["time_days"]
	world.set_changes(data.get("changes", {}))
	drawing = VesselDesign.from_dictionary(data["drawing"]) if data.has("drawing") else null
	if data.has("design"):
		var saved := VesselDesign.from_dictionary(data["design"])
		if saved:
			design = saved
	elif data.has("vessel"):
		design = ReadyMade.get_design(StringName(data["vessel"]["name"]))
	if data.get("in_hangar", false):
		enter_hangar()
		return
	if data.has("player"):
		world.place(StringName(data["player"]["body"]), data["player"]["latitude"], data["player"]["longitude"], 0.0)
	if data.has("vessel"):
		vessel = _spawn(design)
		_get_height_on_pad(vessel)
		vessel.is_followed = not data.has("player")
		vessel.read(data["vessel"])
	if data["in_vessel"] and vessel:
		board()
		pilot.guide.read(data.get("guide", {}))
	elif data.has("player"):
		pilot.vessel = vessel
		pilot.guide.read(data.get("guide", {}))
		player.enter(Vector3.ZERO, Vector3.FORWARD)
		player.set_heading(data["player"]["heading"])
