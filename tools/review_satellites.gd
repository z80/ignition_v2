extends SceneTree
## Run headless, --script ../tools/review_satellites.gd -- survey|jumps|phobos|deimos
## Append warp for manual 4x crossings, or coast after deimos for four capture periods.
## With graphics, append map and a fresh screenshot name instead to inspect the panel.
var test
var scene
var world: IgnWorldView
var ship
var pilot
var space: IgnStarSystem


func _initialize() -> void:
	_run.call_deferred()


func _orbit(id: StringName, height: float, sign_: float = 1.0) -> void:
	var index := space.get_body_ids().find(id)
	var body := world.system.bodies[index]
	var r := body.radius_km * 1000.0 + height
	var speed := sqrt(body.surface_gravity / r) * body.radius_km * 1000.0
	var data: Dictionary = ship.write()
	var axes := space.get_orientation(id, ship.core.get_time())
	var point := axes * Vector3.RIGHT * r
	var velocity := axes * Vector3.FORWARD * speed * sign_
	data["state"] = "flying"
	data["reference"] = index
	data["place"] = [point.x, point.y, point.z]
	data["velocity"] = [velocity.x, velocity.y, velocity.z]
	data["momentum"] = [0.0, 0.0, 0.0]
	ship.read(data)
	ship._process(0.0)


func _survey() -> void:
	for id: StringName in [&"phobos", &"deimos"]:
		world.place(id, 0, 0, 0)
		var body := world.get_body_def()
		var high := -INF
		var low := INF
		for lat in range(-90, 91, 2):
			for lon in range(-180, 180, 2):
				var h := world.get_height_of(world.get_point(lat, lon))
				high = maxf(h, high)
				low = minf(h, low)
		print(id, " SOI ", space.get_sphere_of_influence(id), " relief ", low, " .. ", high)
		for h in [2200, 2500, 3000]:
			for sign_ in [1.0, -1.0]:
				_orbit(id, h, sign_)
				var period: float = TAU * (body.radius_km * 1000 + h) / ship.instruments.circular_speed
				var clearance := INF
				var farthest := 0.0
				var lowest := INF
				var steps := 0
				for step in 400:
					if not ship.core.coast(world, period / 100.0):
						break
					var info: Dictionary = ship.core.get_instruments(world)
					if info.body != id:
						break
					clearance = minf(clearance, info.ground_height)
					farthest = maxf(farthest, info.height)
					lowest = minf(lowest, info.height)
					steps += 1
				print(id, " ", h, " sense ", sign_, " steps ", steps, " height ", lowest, " .. ", farthest, " gap ", clearance)


func _jumps() -> bool:
	var walking = load("res://tests/test_walking.gd").new()
	walking.tree = self
	walking.before()
	var player = walking.player
	var passed := true
	for site in [[&"phobos", 25, -52], [&"deimos", 30, 106]]:
		for mode in ["hop", "leap", "pack"]:
			await walking._stand(site[0], site[1], site[2])
			var start: Vector3 = player.global_position
			var peak := 0.0
			var seconds := 0.0
			player.has_jetpack = mode == "pack"
			if mode == "leap":
				Input.action_press(&"sprint")
				Input.action_press(&"walk_forward")
			Input.action_press(&"jump")
			for tick in 14000:
				await physics_frame
				if tick == (120 if mode == "pack" else 2):
					Input.action_release(&"jump")
					Input.action_release(&"sprint")
					Input.action_release(&"walk_forward")
				if not walking.world.is_solid_near(player):
					continue
				seconds += 1.0 / Engine.physics_ticks_per_second
				peak = maxf(peak, walking._above_ground())
				if tick > 3 and player.is_on_floor():
					break
			var distance := start.distance_to(player.global_position)
			print("%s %s: %.2f s, %.2f m peak clearance, %.2f m displacement" % [site[0], mode, seconds, peak, distance])
			passed = passed and player.is_on_floor() and peak > 0.4
			if mode == "leap":
				passed = passed and distance > 200.0
			else:
				passed = passed and seconds < 10.0
			player.leave()
	walking.after()
	return passed and walking.failures.is_empty()


func _run() -> void:
	root.get_node("Saves").folder = "user://test/saves"
	root.get_node("Settings").path = "user://test/settings.cfg"
	var options := OS.get_cmdline_user_args()
	if options.has("jumps"):
		var ok := await _jumps()
		quit(0 if ok else 1)
		return
	test = load("res://tests/test_landing.gd").new()
	test.tree = self
	test.before()
	scene = test.scene
	world = test.world
	pilot = scene.pilot
	space = IgnStarSystem.create(world.system)
	await test._above_site(&"Robin", &"rust", 0, 0, 52000, 0, 0, true)
	test._separate_robin()
	ship = test.vessel
	ship.set_process(false)
	pilot.set_process(false)
	var passed := true
	if options.is_empty() or options[0] == "survey":
		_survey()
	else:
		passed = await _trip(options[0], options.has("warp"))
	test.after()
	root.get_node("Sound").silence()
	await create_timer(0.3).timeout
	quit(0 if passed else 1)


func _status(label: String) -> void:
	var i: Dictionary = ship.instruments
	print("%s t %.1f %s h %.0f agl %.1f v %.1f sink %.1f low %.1f high %.1f fuel %.1f warp %.1f goal %d state %d %s" % [
		label, i.time, i.body, i.height, i.ground_height, i.surface_speed, -i.vertical_speed, i.periapsis, i.apoapsis,
		ship.get_fuel(), ship.warp, pilot.guide.goal, ship.state, pilot.guide.text])


func _trip(id: StringName, warp: bool) -> bool:
	_orbit(&"rust", 52000)
	# The flight fixture ends here. Use the panel and pilot for the entire trip.
	scene._toggle_map()
	await process_frame
	var panel = scene._map._panel
	panel._process(0.0)
	var button: Button
	for option in panel._satellites.get_children():
		if option.text == "To " + String(id).capitalize():
			button = option
	if not button:
		print("No button for ", id)
		return false
	button.pressed.emit()
	_status("Start")
	print("burn ", ship.plan, " legs ", ship.path.slice(0, 2))
	if ship.plan.is_empty():
		return false
	var args := OS.get_cmdline_user_args()
	if args.size() == 3 and args[1] == "map" and args[2].is_valid_filename() and DisplayServer.get_name() != "headless":
		var path := ProjectSettings.globalize_path("res://../docs/images/%s.jpg" % args[2]).simplify_path()
		if FileAccess.file_exists(path):
			return false
		for frame in 90:
			await RenderingServer.frame_post_draw
		return root.get_texture().get_image().save_jpg(path, 0.95) == OK
	scene._toggle_map()
	pilot.toggle_autopilot()
	var phase := "outbound"
	var last := ""
	var start: float = ship.core.get_time()
	var manual_coast := false
	var inbound := false
	for tick in 28000:
		pilot._process(0.05)
		if warp and phase == "outbound" and ship.plan.is_empty() and _near_encounter():
			if not manual_coast:
				pilot.toggle_autopilot()
				manual_coast = true
			elif ship.warp_index == 0:
				ship.change_warp(2)
		ship._process(0.05)
		var i: Dictionary = ship.instruments
		var stamp := str([i.body, pilot.guide.goal, ship.state, ship.plan.size(), ship.core.is_burning()])
		if stamp != last or tick % 1200 == 0:
			_status(phase)
			last = stamp
		if tick % 80 == 0:
			await process_frame
		if ship.state == ship.State.DESTROYED or ship.get_fuel() < 1.0 or i.time - start > 30000:
			return false
		if phase == "outbound" and i.body == id:
			inbound = ship.warp > 1.0 if warp else ship.warp == 1.0
			if manual_coast:
				ship.stop_warp()
				pilot.toggle_autopilot()
			phase = "arrival"
		if phase == "arrival" and i.body != id:
			return false
		if phase == "arrival" and pilot.guide.goal == pilot.guide.Goal.STAY:
			_status("Captured")
			if OS.get_cmdline_user_args().has("coast"):
				var period: float = i.period
				var gap := INF
				var far := 0.0
				for sample in 400:
					if not ship.core.coast(world, period / 100.0):
						return false
					var coast: Dictionary = ship.core.get_instruments(world)
					if coast.body != id:
						return false
					gap = minf(gap, coast.ground_height)
					far = maxf(far, coast.height)
				print("Coast 4 periods, minimum gap ", gap, ", maximum altitude ", far)
				ship._process(0.0)
				panel._process(0.0)
				panel._parent.pressed.emit()
				print("Back plan ", ship.plan, " ", ship.path.slice(0, 2))
				return pilot.guide.target == &"rust" and not ship.plan.is_empty()
			pilot._go_on()
			if pilot.message != "":
				print(pilot.message)
				return false
		if phase == "arrival" and ship.state == ship.State.TOUCHING:
			break
		if phase == "outbound" and i.time - start > 9500:
			return false
	if ship.state != ship.State.TOUCHING:
		return false
	ship.set_process(true)
	pilot.set_process(true)
	Engine.time_scale = 3.0
	for frame in 5000:
		await physics_frame
		if frame % 600 == 0:
			_status("Touch")
		if ship.state == ship.State.RESTING or ship.state == ship.State.DESTROYED:
			break
	Engine.time_scale = 1.0
	_status("Touchdown")
	if ship.state != ship.State.RESTING:
		return false
	print("Place ", ship.core.get_place(world))
	for i in 12:
		await physics_frame
	scene.get_out()
	for i in 3000:
		await physics_frame
		if scene.player.is_on_floor():
			break
	if not scene.player.is_on_floor():
		print("No footing")
		return false
	Input.action_press(&"walk_right")
	for i in 120:
		await physics_frame
	Input.action_release(&"walk_right")
	if scene._find_boardable() != ship:
		print("No ship in reach")
		return false
	scene.board(ship)
	for frame in 5:
		await physics_frame
	pilot.toggle_autopilot()
	Engine.time_scale = 2.0
	for frame in 1500:
		await physics_frame
		if ship.state == ship.State.FLYING or ship.state == ship.State.DESTROYED:
			break
	Engine.time_scale = 1.0
	_status("Launch")
	if ship.state != ship.State.FLYING:
		return false
	ship.set_process(false)
	pilot.set_process(false)
	for tick in 12000:
		pilot._process(0.05)
		if warp and ship.instruments.vertical_speed > 30 and ship.core.throttle == 0:
			if ship.warp_index == 0:
				ship.change_warp(2)
		ship._process(0.05)
		if tick % 80 == 0:
			await process_frame
		if ship.instruments.body == "rust":
			_status("Return")
			pilot._process(0.05)
			return inbound and (ship.warp > 1.0 if warp else ship.warp == 1.0) and ship.instruments.periapsis > 28500 and is_finite(ship.instruments.apoapsis) and pilot.guide.goal == pilot.guide.Goal.STAY
	_status("Return failed")
	return false


func _near_encounter() -> bool:
	return ship.instruments.height > 150000 and pilot.guide.waits <= 0.0
