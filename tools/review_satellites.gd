extends SceneTree
## Run headless, --script ../tools/review_satellites.gd -- survey|jumps|mars|phobos|deimos
## Append warp for manual 4x crossings, or coast after deimos for four capture periods.
## Append reload for current-build checkpoints in flight, parked, on foot and on ascent.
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


## Identical starting state and burns in the current physics, with and without
## the Martian satellites. Neither system is loaded from a player save.
func _mars_control() -> bool:
	_orbit(&"rust", 52000)
	var bare := IgnWorldView.new()
	var system := world.system.duplicate(true) as IgnSystemDef
	system.bodies = system.bodies.filter(func(body): return body.parent_id != &"rust")
	bare.system = system
	root.add_child(bare)
	bare.place(&"rust", 0, 0, 52000)
	var passed := true
	var period: float = ship.instruments.period
	for view: IgnWorldView in [bare, world]:
		var probe: IgnVessel = ship.core.copy()
		var floor_m := INF
		var ceiling_m := -INF
		for step in 400:
			if not probe.coast(view, period / 100.0):
				passed = false
				break
			var info := probe.get_instruments(view)
			passed = passed and info.body == "rust" and info.height > 28500.0
			floor_m = minf(floor_m, info.height)
			ceiling_m = maxf(ceiling_m, info.height)
		print("Mars coast, ", view.system.bodies.size(), " bodies, altitude ", floor_m, " to ", ceiling_m)
	for moon: StringName in [&"phobos", &"deimos"]:
		var height: float = pilot.guide.get_height_at(ship, moon)
		var burns: PackedFloat64Array = ship.core.plan_to_moon(world, moon, height, 6.0)
		passed = passed and not burns.is_empty()
		for view: IgnWorldView in [bare, world]:
			var probe: IgnVessel = ship.core.copy()
			probe.predict(view, burns)
			var legs := probe.get_legs(view)
			var encounters := legs.filter(func(leg): return leg.body == moon)
			print(moon, " path, ", view.system.bodies.size(), " bodies: ", legs.map(func(leg): return leg.body))
			passed = passed and not legs.is_empty() and legs[0].body == "rust" and not legs[0].hits
			if view == bare:
				passed = passed and encounters.is_empty()
			else:
				passed = passed and not encounters.is_empty() and not encounters[0].hits and absf(encounters[0].lowest - height) < 180.0
	bare.free()
	return passed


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
	if options.has("reload"):
		root.get_node("Saves").folder = "user://test/moon_checks/" + options[0]
		scene._saves.set_process(false)
	if options.is_empty() or options[0] == "survey":
		_survey()
	elif options[0] == "mars":
		passed = _mars_control()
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


## Round-trip the current game through the flight save service, not a dictionary copy.
## Reacquire the vessel by permanent ID: loading destroys the previous scene objects.
func _checkpoint(moon: StringName, stage: String) -> bool:
	var slot := "p7_" + String(moon) + "_" + stage
	var store = root.get_node("Saves")
	var flying: bool = ship.state == ship.State.FLYING
	var walking: bool = scene.player.is_active()
	var previous: Dictionary = ship.write().duplicate(true)
	var prior_passes: Array = ship.path.filter(func(leg): return leg.body == moon)
	var before: Dictionary = ship.core.get_place(world)
	var fuel: float = ship.get_fuel()
	var captain: String = scene._person
	var mark = scene._navigation.places.get(ship.surface_destination.id)
	var foot: Vector2 = world.get_place(scene.player.global_position) if walking else Vector2.ZERO
	var guide: Dictionary = pilot.guide.write()
	var damage := world.get_craters(moon).duplicate(true)
	if scene._why_not_save() != "" or scene._saves.save(slot, null) != OK:
		push_error("Could not save " + slot)
		return false
	var problem: String = scene._saves.load_save(slot)
	store.delete(slot)
	if problem != "":
		push_error(problem)
		return false
	ship = scene.fleet.find(previous.id)
	if not is_instance_valid(ship):
		push_error("Lost the ship at " + stage)
		return false
	if flying:
		ship.set_process(false)
		pilot.set_process(false)
		ship._process(0.0)
	var after: Dictionary = ship.core.get_place(world)
	var current: Dictionary = ship.write()
	var passed := true
	for field in ["crew", "state", "reference", "legs_out", "surface_destination"]:
		if current.get(field) != previous.get(field):
			print(stage, " changed ", field, ": ", previous.get(field), " to ", current.get(field))
			passed = false
	for field in ["place", "velocity"]:
		for axis in 3:
			if absf(current[field][axis] - previous[field][axis]) > 0.01:
				print(stage, " changed ", field, ": ", previous[field], " to ", current[field])
				passed = false
	var restored = scene._navigation.places.get(mark.id)
	if stage == "planned":
		# JSON numbers round-trip to finite precision. Check each burn component
		# and the resulting encounter independently, not binary array equality.
		var passes: Array = ship.path.filter(func(leg): return leg.body == moon)
		var intact: bool = previous.plan.size() == ship.plan.size() and not ship.plan.is_empty()
		for k in mini(previous.plan.size(), ship.plan.size()):
			intact = intact and absf(previous.plan[k] - ship.plan[k]) < 1.0e-8
		if not intact or prior_passes.is_empty() or passes.is_empty() or passes[0].hits \
				or absf(prior_passes[0].lowest - passes[0].lowest) > 0.01:
			push_error("Burn or predicted encounter lost on reload")
			passed = false
	if not restored or restored.title != mark.title or restored.body != moon or restored.place != mark.place or ship.surface_destination != restored:
		push_error("Waypoint not restored: " + stage)
		passed = false
	if walking:
		var now := world.get_place(scene.player.global_position)
		passed = passed and scene.player.is_active() and scene._foot_destination == restored and foot.distance_to(now) < 0.001
	elif pilot.guide.goal != guide.goal or String(pilot.guide.target) != guide.target or scene.vessel != ship \
			or absf(pilot.guide.write().next_correction - guide.next_correction) > 1.0e-8:
		push_error("Lost guide state at " + stage)
		passed = false
	var craters := world.get_craters(moon)
	if damage.size() != craters.size() or (stage in ["landed", "foot", "ascent"] and damage.is_empty()):
		passed = false
	for k in mini(craters.size(), damage.size()):
		for i in 5:
			passed = passed and absf(damage[k][i] - craters[k][i]) < 0.00001
	var error := absf(before.height - after.height)
	passed = passed and before.body == after.body and error < 0.01 and absf(fuel - ship.get_fuel()) < 0.01 and scene._person == captain
	print(slot, " pass=", passed, " height error=", error, " crew=", ship.crew, " pilot=", captain, " craters=", craters)
	return passed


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
	var reload_run := args.has("reload")
	var checked_flight := false
	if reload_run:
		var poi := Vector2(29.2, -68.6) if id == &"phobos" else Vector2(24.1, 116.85)
		ship.surface_destination = scene._navigation.mark("Lookout", id, poi)
		if not _checkpoint(id, "planned"):
			return false
		ship.change_warp(ship.WARPS.size() - 1)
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
		if reload_run and not checked_flight and ship.plan.is_empty() and i.body == "rust" and i.height > 90000:
			if not _checkpoint(id, "transfer"):
				return false
			# Boarding after load intentionally starts at 1x. Request cruise warp again.
			ship.change_warp(ship.WARPS.size() - 1)
			checked_flight = true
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
	if reload_run:
		if not checked_flight or not _checkpoint(id, "landed"):
			return false
		for i in 10:
			await physics_frame
	scene.get_out()
	for i in 3000:
		await physics_frame
		if scene.player.is_on_floor():
			break
	if not scene.player.is_on_floor():
		print("No footing")
		return false
	if reload_run:
		scene._select_destination(ship.surface_destination)
		if not _checkpoint(id, "foot"):
			return false
		for i in 3000:
			await physics_frame
			if scene.player.is_on_floor():
				break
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
	if reload_run and not _checkpoint(id, "ascent"):
		return false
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
