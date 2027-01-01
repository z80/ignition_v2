extends SceneTree
## Headless long checks: --fixed-fps 15 --script ../tools/traverse_moons.gd -- phobos|deimos route|discovery
## Eight normal 120 Hz physics steps per frame. No position skips during a traverse.

const ROUTES := {
	"phobos": [Vector2(25, -52), Vector2(9, -52), Vector2(-6, -52)],
	"deimos": [Vector2(30, 106), Vector2(41, 127), Vector2(41, 138), Vector2(27, 137)],
}
const SIGHTS := {"phobos": Vector2(29.2, -68.6), "deimos": Vector2(24.1, 116.85)}
var world: IgnWorldView
var walker


func _initialize() -> void:
	_run.call_deferred()


func _walk_to(goal: Vector2, lookout: bool) -> bool:
	var step := 0
	var detour := 0
	var best := INF
	var last_progress := 0
	var last_detour := 0
	var found := false
	Input.action_press(&"sprint")
	Input.action_press(&"walk_forward")
	for frame in 90000:
		await physics_frame
		if not world.is_solid_near(walker):
			continue
		step += 1
		if step % 30 != 1:
			continue
		var here: Vector3 = walker.global_position
		var up := world.get_vertical(here)
		var target := world.get_point(goal.x, goal.y)
		var along := (target - here).slide(up)
		var distance := along.length()
		if step % 2400 == 1:
			print("At ", world.get_place(here), " remaining ", roundi(distance), " m")
		if distance < best - 0.5:
			best = distance
			last_progress = step
		if lookout and walker.is_on_floor() and step % 120 == 1:
			var eye: Vector3 = here + up * walker.eye_height
			var ray := target - eye
			var contact := world.look_for_ground(eye, ray.normalized())
			if distance < 250 and absf(contact - ray.length()) < 1.0:
				print("Sightline at ", world.get_place(here), " range ", ray.length(), " hit ", world.get_place(eye + ray.normalized() * contact))
				found = true
				break
		if distance < 3.0 or step - last_progress > 1800:
			break
		if step - last_progress > 150 and step - last_detour > 300:
			detour = 8
			last_detour = step
		var direction := along.normalized()
		if detour > 0:
			direction = direction.rotated(up, 1.24)
			detour -= 1
		walker._forward = direction
	Input.action_release(&"sprint")
	Input.action_release(&"walk_forward")
	print("Stop ", world.get_place(walker.global_position), " best ", best, " m, steps ", step)
	return found if lookout else best < 3


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2 or not ROUTES.has(args[0]) or args[1] not in ["route", "discovery"]:
		quit(1)
		return
	var moon := args[0]
	var stops: Array = ROUTES[moon]
	var passed := true
	if args[1] == "route":
		var scene: Node = load("res://world/first_planet.tscn").instantiate()
		root.add_child(scene)
		world = scene.get_node("World")
		world.pixels_per_cell = 30.0
		walker = scene.get_node("Player")
		world.place(moon, stops[0].x, stops[0].y, 1.7)
		walker.enter(Vector3.ZERO, Vector3.FORWARD)
		for stop in stops.slice(1):
			if not await _walk_to(stop, false):
				passed = false
				break
		walker.leave()
		scene.free()
	else:
		passed = await _discover(moon, stops[0])
	root.get_node("Sound").silence()
	# --fixed-fps can run hundreds of simulated frames in one audio callback.
	# Drain the destination panel's click sounds in real time before shutdown.
	var until := Time.get_ticks_msec() + 300
	while Time.get_ticks_msec() < until:
		OS.delay_msec(10)
		await process_frame
	print(moon, " ", args[1], " passed: ", passed)
	quit(0 if passed else 1)


func _discover(moon: String, start: Vector2) -> bool:
	# Use the flight test fixture, never the player's settings, saves or waypoints.
	root.get_node("Saves").folder = "user://test/saves"
	root.get_node("Settings").path = "user://test/settings.cfg"
	var test = load("res://tests/test_landing.gd").new()
	test.tree = self
	test.before()
	await test._small_moon_touchdown(StringName(moon), start.x, start.y, moon)
	Engine.time_scale = 1.0
	var passed: bool = test.failures.is_empty()
	if passed:
		var scene = test.scene
		world = test.world
		walker = test.player
		world.time_days = (2750.0 if moon == "phobos" else 4880.0) / 86400.0
		scene.get_out()
		passed = await _walk_to(SIGHTS[moon], true)
		if passed:
			var panel = scene._destinations
			panel.open(null, true)
			panel._mark.pressed.emit()
			panel._name_field.text = "Monolith lookout" if moon == "phobos" else "Dark Islands lookout"
			panel._confirm.pressed.emit()
			var item = panel._picked
			panel._select.pressed.emit()
			passed = item != null and item.kind == &"personal" and item.body == StringName(moon) \
				and scene._foot_destination == item and item.place.distance_to(world.get_place(walker.global_position)) < 0.0001
			if passed:
				var saved: Dictionary = scene._navigation.write()
				scene._navigation.read(saved)
				var restored = scene._navigation.places.get(item.id)
				passed = restored != null and restored.body == item.body and restored.place == item.place
				print("Personal mark: ", item.title, " ", item.place)
	else:
		print(test.failures)
	test.after()
	return passed
