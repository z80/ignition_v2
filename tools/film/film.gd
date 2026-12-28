extends Node
## Plays the scenes of the film in the README and keeps their pictures. Started by make_film.py, with the name of the
## scene and a folder. The clock of the game goes 1/60 s for each picture, however long that takes, so nothing jerks.

const FPS := 60
const EVERY := 5 ## 12 pictures per second.

var scene: Node
var world: IgnWorldView
var people: Spectators
var site: Node3D
var camera := Camera3D.new()
var folder := ""
var count := 0


func _ready() -> void:
	var words := OS.get_cmdline_user_args()
	folder = words[1]
	Settings.path = "user://film/settings.cfg" # The player's own files stay as they are.
	Saves.folder = "user://film/saves"
	DirAccess.make_dir_recursive_absolute(Saves.folder)
	Settings.load_file()
	Settings.set_value("access", "text_size", 2.0) # The film is small.
	Graphics.apply()
	Sound.apply()
	AudioServer.set_bus_mute(0, true)
	seed(7)
	scene = preload("res://world/first_flight.tscn").instantiate()
	add_child(scene)
	world = scene.world
	people = scene.people
	site = scene.get_node("LaunchSite")
	camera.near = 0.1
	camera.far = 200000.0
	await wait(5)
	scene.new_game()
	await ready_ground()
	await call("play_" + words[0])
	get_tree().quit()


# --- Tools

func wait(frames: int) -> void:
	for i in frames:
		await get_tree().process_frame


func seconds(time: float) -> void:
	await wait(roundi(time * FPS))


func ready_ground() -> void:
	for i in 6000:
		await get_tree().process_frame
		if world.is_terrain_ready() and i > 20:
			return


## Keeps what is seen from now on. `speed`: how much faster than in the game. `each`: called before every frame.
func film(time: float, speed := 1.0, each := Callable()) -> void:
	var step := roundi(EVERY * speed)
	for i in roundi(time * FPS / EVERY) * step:
		if each.is_valid():
			each.call(float(i) / (FPS * speed))
		if i % step == 0:
			await RenderingServer.frame_post_draw
			get_viewport().get_texture().get_image().save_png("%s/%03d.png" % [folder, count])
			count += 1
		await get_tree().process_frame


func press(action: StringName) -> void:
	for down: bool in [true, false]:
		var event := InputEventAction.new()
		event.action = action
		event.pressed = down
		Input.parse_input_event(event)
		await wait(2)


## Nothing in front of the picture, but the balloons if they are wanted.
func clear_screen(with_balloons := false) -> void:
	for layer: CanvasLayer in scene.find_children("*", "CanvasLayer", true, false):
		for child in layer.get_children():
			if child is CanvasItem and not (with_balloons and child.get_script() == preload("res://world/residents/balloons.gd")):
				child.modulate.a = 0.0
				child.set_process(false)
				child.hide()


func look(from: Vector3, at: Vector3, fov := 40.0, parent: Node3D = null) -> void:
	if camera.get_parent() == null:
		(parent if parent else site).add_child(camera)
	camera.fov = fov
	camera.transform = Transform3D(Basis.looking_at(at - from, Vector3.UP), from)
	camera.make_current()


func on_ground(place: Vector3, above := 0.0) -> Vector3:
	return Vector3(place.x, people.get_ground(place) + above, place.z)


func evening(low: float, high: float) -> void:
	for step in 8000:
		var height := world.get_sun_elevation()
		if height > low and height < high and world.get_direction(world.system.bodies[0].id).x < 0.0:
			return
		world.time_days += 0.0003


func say(who: String, line: String) -> void:
	var own := Phrases.new()
	own.waving.assign([line])
	people.own_phrases[who] = own


## Somebody stands here and looks at the camera, for as long as the scene lasts.
func stand(who: String, place: Vector3, mood := &"idle") -> Spectator:
	var someone := people.find(who)
	someone.tumble = null
	someone.position = on_ground(place)
	someone._is_going = false
	someone._wait = 1000.0
	someone._greeted = 1000.0
	someone._mood = mood
	var way := camera.position - someone.position
	someone._facing = Vector3(way.x, 0.0, way.z).normalized()
	someone.basis = Basis.looking_at(-someone._facing, Vector3.UP)
	Figure.still_hair(someone._figure)
	return someone


func wave(someone: Spectator) -> void:
	someone._mood = &"wave"
	someone.greets = true
	someone._wave_is_new = true


## A ship in space or in the air, with its first `stages` already fired. `up`: from the middle of the body.
func put(kind: StringName, reference: int, up: Vector3, height: float, velocity: Vector3, nose: Vector3, stages: int) -> Vessel:
	scene.design = ReadyMade.get_design(kind)
	scene.start_again()
	var out: Vessel = scene.vessel
	var body: IgnBodyDef = world.system.bodies[reference]
	var place := up.normalized() * (body.radius_km * 1000.0 + height)
	var turn := Quaternion(Vector3.UP, nose.normalized())
	var data := out.write()
	data["state"] = "flying"
	data["reference"] = reference
	data["place"] = [place.x, place.y, place.z]
	data["velocity"] = [velocity.x, velocity.y, velocity.z]
	data["momentum"] = [0.0, 0.0, 0.0]
	data["turn"] = [turn.w, turn.x, turn.y, turn.z]
	out.read(data)
	out._process(0.0)
	for k in stages:
		out.activate_stage()
	out.core.throttle = 0.0
	for stage: Vessel in scene.fleet.get_stages():
		scene.fleet.remove(stage)
	return out


# --- Scenes

func play_build() -> void:
	scene.design = ReadyMade.get_design(&"Sparrow")
	scene.enter_hangar()
	await seconds(1.0)
	scene.hangar.screen.modulate.a = 0.0
	var desk: BuildDesk = scene.hangar.desk
	var mouse := [Vector2(-500.0, -500.0)]
	desk.get_mouse = func() -> Vector2: return mouse[0]
	await seconds(2.0)
	var tank := desk.design.parts.find_custom(func(part: VesselDesign.Part) -> bool: return part.get_info().title.contains("tank") and part.at.origin.y < 3.0)
	desk.pick(tank)
	await seconds(1.5)
	desk.find_targets(Vector2(640.0, 500.0))
	var goal := Vector2(640.0, 430.0)
	for y in range(100, 720, 20):
		desk.find_targets(Vector2(640.0, y))
		if not desk.get_targets().is_empty():
			goal = Vector2(640.0, y + 30.0)
			break
	var start := Vector2(1010.0, 610.0)
	mouse[0] = start
	await seconds(0.5)
	await film(1.15, 1.0, func(time: float) -> void: mouse[0] = start.lerp(goal, smoothstep(0.1, 0.95, time)))
	desk.place()
	mouse[0] = Vector2(-500.0, -500.0)
	await film(0.85)


func play_friends() -> void:
	clear_screen(true)
	var middle := Vector3(30.0, 0.0, 44.0)
	look(on_ground(middle + Vector3(1.9, 0.0, 5.0), 1.4), on_ground(middle + Vector3(0.0, 0.0, 0.2), 1.35), 31.0)
	scene.player.set_process(false)
	people.has_player = false
	for someone in people.people:
		someone.position = Vector3(-60.0, 0.0, -40.0)
		someone._is_going = false
		someone._wait = 1000.0
	say("Edwin", "Fly safe!")
	say("Ada", "Add more boosters!")
	say("Maya", "Measure twice, launch once.")
	var all: Array[Spectator] = []
	var at := 0
	for who: String in ["Edwin", "Ada", "Maya"]:
		all.append(stand(who, middle + Vector3(-1.1 + at * 1.1, 0.0, 0.4 - at * 0.4)))
		at += 1
	await seconds(1.2)
	wave(all[0])
	people.speech_chance_player = 1.0
	await film(0.7)
	wave(all[1])
	wave(all[2])
	await film(1.6)


func play_launch() -> void:
	evening(1.5, 3.5)
	await ready_ground()
	scene.hangar.launched.emit(ReadyMade.get_design(&"Sparrow"))
	await seconds(1.5)
	people.gather()
	people.speech_chance_rocket = 0.0
	clear_screen()
	var way := Vector3(sin(Spectators.FRONT + 0.02), 0.0, cos(Spectators.FRONT + 0.02))
	look(on_ground(way * 58.0, 2.1), Vector3(0.0, 7.0, 0.0), 36.0)
	var brave := ["Ada", "Maya", "Edwin", "Ravi", "Otto", "Leo", "Tom", "Karl"]
	for k in brave.size():
		var place := way.rotated(Vector3.UP, [-0.27, -0.21, -0.14, -0.08, 0.09, 0.15, 0.21, 0.27][k]) * (38.0 + fmod(k * 1.7, 4.0))
		var someone := people.find(brave[k])
		someone.group = place
		someone.stand = place
		someone.go_to_stand()
	await seconds(3.5)
	press(&"stage")
	await film(3.4)


func play_stages() -> void:
	clear_screen()
	var up := await find_sunny(24000.0, 35.0)
	var ship := put(&"Sparrow", 1, up, 24000.0, Vector3.ZERO, up, 0)
	var data := ship.write()
	var speed := up * 520.0 + Vector3.UP.cross(up).normalized() * 380.0
	data["velocity"] = [speed.x, speed.y, speed.z]
	var turn := Quaternion(Vector3.UP, speed.normalized())
	data["turn"] = [turn.w, turn.x, turn.y, turn.z]
	ship.read(data)
	ship._process(0.0)
	ship.activate_stage()
	ship.core.throttle = 1.0
	scene._camera.distance = 19.0
	scene._camera.pitch = -0.42
	scene._camera.make_current()
	await seconds(1.0)
	await film(0.5)
	ship.activate_stage()
	await film(1.7)


## Above which place the sun stands about so high, degrees.
func find_sunny(height: float, elevation: float) -> Vector3:
	var best := Vector3.RIGHT
	var least := INF
	for k in 24:
		var up := Vector3(cos(TAU * k / 24.0), 0.12, sin(TAU * k / 24.0)).normalized()
		var probe := put(&"Swift", 1, up, height, Vector3.ZERO, up, 0)
		await wait(3)
		var off := absf(world.get_sun_elevation() - elevation)
		if off < least:
			least = off
			best = up
		scene.fleet.remove(probe) # Otherwise the clock stops, since it needs a pilot.
	return best


func play_docking() -> void:
	clear_screen()
	var far := 200000.0 + 60000.0
	var speed := sqrt(9.81 * 200000.0 * 200000.0 / far)
	var up := await find_sunny(60000.0, 50.0)
	var along := Vector3.UP.cross(up).normalized()
	var a := put(&"Stork", 1, up, 60000.0, along * speed, -along, 3)
	var b := put(&"Swift", 1, up, 60000.0, along * speed, along, 2)
	var data := a.write()
	var mine := b.write()
	data["time"] = mine["time"]
	data["velocity"] = mine["velocity"]
	for k in 3:
		data["place"][k] = mine["place"][k] + along[k] * 19.0
	a.read(data)
	scene.pilot.set_target(a)
	scene.pilot.autopilot = true
	scene._camera.distance = 13.0
	scene._camera.yaw = 2.4
	scene._camera.pitch = -0.4
	scene._camera.make_current()
	var gap := func() -> float: return a.global_position.distance_to(b.global_position) if is_instance_valid(a) and b.ships.size() < 2 else 0.0
	for i in 60 * 200:
		if gap.call() < 39.6:
			break
		await get_tree().process_frame
	for i in 27:
		await film(1.0 / 12.0, 6.0 if b.ships.size() < 2 else 1.0)


func play_moon() -> void:
	clear_screen()
	var up := Vector3(1.0, 0.2, 0.3).normalized()
	var ship := put(&"Robin", 2, up, 1500.0, -up * 20.0, up, 3)
	var guide: FlightGuide = scene.pilot.guide
	guide.set_goal(FlightGuide.Goal.LAND)
	guide._landing = FlightGuide.Landing.FALL
	ship.legs_out = true
	scene.pilot.autopilot = true
	scene._camera.make_current()
	for i in 60 * 120:
		await get_tree().process_frame
		if ship.instruments["ground_height"] < 34.0:
			break
	await _film_until_down(ship)


## The camera stands on the ground and does not go along.
func _film_until_down(ship: Vessel) -> void:
	scene._camera.distance = 13.0
	scene._camera.yaw = 2.0
	scene._camera.pitch = -0.02
	for i in 60 * 60:
		if ship.instruments["ground_height"] < 6.6:
			break
		await get_tree().process_frame
	for i in 29:
		await film(1.0 / 12.0, 2.4)


func play_glow() -> void:
	evening(3.0, 6.0)
	await ready_ground()
	clear_screen(true)
	scene.agency.hurt("Otto", true)
	var middle := Vector3(30.0, 0.0, 44.0)
	look(on_ground(middle + Vector3(0.6, 0.0, 6.0), 1.5), on_ground(middle + Vector3(-0.1, 0.0, 0.0), 1.2), 50.0)
	scene.player.set_process(false)
	people.has_player = false
	for someone in people.people:
		someone.position = Vector3(-60.0, 0.0, -40.0)
		someone._is_going = false
		someone._wait = 1000.0
	var hot := stand("Otto", middle + Vector3(0.0, 0.0, -4.0))
	await seconds(1.0)
	stand("Otto", middle)
	say("Ada", "You look radiant today!")
	var friends: Array[Spectator] = []
	for one: Array in [["Ada", -1.05, 0.2], ["Leo", 1.0, -0.2], ["Maya", 0.35, -1.0], ["Tom", -0.7, -0.9]]:
		var friend := stand(one[0], middle + Vector3(one[1], 0.0, one[2]))
		friend._facing = (hot.position - friend.position).normalized()
		friends.append(friend)
	await film(1.0)
	friends[0].greets = true
	people.speech_chance_player = 1.0
	people.somebody_waves(friends[0])
	await film(1.7, 1.0, func(_time: float) -> void:
		for friend in friends: # A careful look, from there.
			if not friend._is_shy:
				friend._facing = (hot.position - friend.position).normalized())
