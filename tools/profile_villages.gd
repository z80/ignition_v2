extends SceneTree
## V9. Run with the project's Godot binary and Forward+, not --headless.
## Prints JSON rows. No player save or graphics settings are written.

const SAMPLES := 120
const SETTLE := 45
const STEP := 1.0 / 60.0
const MIB := 1048576.0
var game: Node
var world: IgnWorldView
var villages: Node3D
var crowd: Node3D
var camera: Camera3D
var gpu: RID
var failed := false
var quick := false
var clustered := false


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		push_error(message)
		failed = true


func _percentile(values: Array, fraction: float) -> float:
	var sorted := values.duplicate()
	sorted.sort()
	var i := maxi(0, ceili(fraction * sorted.size()) - 1)
	return snappedf(sorted[i], 0.001)


func _memory() -> Vector2:
	return Vector2(OS.get_static_memory_usage(), RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED)) / MIB


func _site(cold: bool) -> int:
	# The largest actual residential footprint in each climate, not a clothing override.
	var number := -1
	for k in villages.entries.size():
		var entry: Dictionary = villages.entries[k]
		if (absf(entry.latitude) > Village.COLD) == cold:
			var metric := "homes" if clustered else "size"
			if number < 0 or entry[metric] > villages.entries[number][metric]:
				number = k
	return number


func _place(number: int) -> void:
	crowd._move_to(null)
	var entry: Dictionary = villages.entries[number]
	world.place(&"home", entry.latitude, entry.longitude, 3.0)
	camera.position = Vector3.ZERO
	camera.make_current()
	game._wait_for_sun(Vector2(12, 85))
	world.time_warp = 0.0
	for i in 900:
		await process_frame
		if villages.near.has(number) and villages.near[number]._steps.is_empty():
			break
	if not villages.near.has(number):
		_check(false, "Village was not streamed in")
		return
	var village: Node3D = villages.near[number]
	camera.global_position = village.to_global(Vector3(28, 8, 0))
	camera.look_at(village.to_global(Vector3(0, 1, 0)), village.global_basis.y)
	for i in 120:
		await process_frame
	_check(villages.dark < 0.5 and root.get_camera_3d() == camera, "Expected daylight and the benchmark camera")


func _routes() -> Dictionary:
	# Repeat the same requests for every population, outside the frame samples.
	var points: PackedVector2Array = crowd._strolls
	var times := []
	var paths := 0
	for i in 64:
		var a := points[(i * 7) % points.size()]
		var b := points[(i * 13 + points.size() / 2) % points.size()]
		var start := Time.get_ticks_usec()
		var route: Array = crowd.find_route(Vector3(a.x, 0, a.y), Vector3(b.x, 0, b.y))
		times.append((Time.get_ticks_usec() - start) * .001)
		if not route.is_empty():
			paths += 1
	_check(paths > 0, "No route found")
	return {"routes": paths, "route_p50": _percentile(times, .5), "route_p95": _percentile(times, .95)}


func _view(close: bool, night: bool) -> Dictionary:
	if close:
		# Stress view: use the actual gathering ring, with no ship obscuring walkers.
		crowd._gather_around(Vector3.ZERO)
		for person in crowd.people:
			person.go_to_stand()
		camera.global_position = crowd.to_global(Vector3(22, 3.3, 0))
		camera.look_at(crowd.to_global(Vector3(0, 1.3, 0)), crowd.global_basis.y)
	var elapsed := []
	var cpu := []
	var draw := []
	var previous := Time.get_ticks_usec()
	for tick in range(-SETTLE, 20 if quick else SAMPLES):
		var start := Time.get_ticks_usec()
		crowd._process(STEP)
		var spent := Time.get_ticks_usec() - start
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		if tick >= 0:
			elapsed.append((now - previous)*.001)
			cpu.append(spent*.001)
			draw.append(RenderingServer.viewport_get_measured_render_time_gpu(gpu))
		previous = now
	_check(_percentile(draw, .5) > 0, "No GPU timestamps")
	var visible := 0
	var nearby := 0
	var in_view := 0
	for person in crowd.people:
		if person.is_visible_in_tree():
			visible += 1
			var head: Vector3 = person.global_position + Vector3.UP
			if camera.is_position_in_frustum(head):
				in_view += 1
				if camera.global_position.distance_to(head) < 8.0:
					nearby += 1
	var sleeping := roundi(crowd.people.size() * crowd.sleepers) if night else 0
	var expected: int = crowd.people.size() - sleeping
	if clustered:
		expected = mini(expected, crowd.detail_budget)
	_check(visible == expected, "Unexpected active population")
	return {"frame_p50": _percentile(elapsed, .5), "frame_p95": _percentile(elapsed, .95),
		"frame_max": _percentile(elapsed, 1), "gpu_p50": _percentile(draw, .5),
		"gpu_p95": _percentile(draw, .95), "update_p50": _percentile(cpu, .5),
		"update_p95": _percentile(cpu, .95), "active": visible, "in_view": in_view, "within_8m": nearby}


func _case(number: int, fox: bool, count: int, night := false) -> void:
	var village: Node3D = villages.near[number]
	crowd._move_to(null)
	camera.global_position = village.to_global(Vector3(28, 8, 0))
	camera.look_at(village.to_global(Vector3(0, 1, 0)), village.global_basis.y)
	for i in 12:
		await RenderingServer.frame_post_draw
	var baseline := _memory()
	crowd.fox_enabled = fox
	crowd.fox_summer_count = villages.entries.size()
	crowd.fox_winter_count = villages.entries.size()
	crowd.count = 32 if count < 0 else count
	crowd.scale_by_size = count < 0
	var expected: int = mini(crowd.population_request(villages.entries[number]), 94 if fox else 125)
	var start := Time.get_ticks_usec()
	var previous := start
	var arrival := []
	var updates := []
	for frame in 1800:
		var before := Time.get_ticks_usec()
		crowd._process(STEP)
		updates.append((Time.get_ticks_usec() - before)*.001)
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		arrival.append((now - previous)*.001)
		previous = now
		if crowd.population_ready() or crowd._load_failed:
			break
	_check(crowd.population_ready() and crowd.village == village and crowd._wearing_foxes == fox, "Incorrect village population")
	_check(crowd.people.size() == expected, "Incorrect count")
	if failed:
		return
	var row := {"site": number, "winter": village.is_cold, "fox": fox, "night": night,
		"count": expected, "scaled": count < 0, "arrival_frames": arrival.size(),
		"ready_ms": snappedf((previous-start)*.001, .01), "arrival_max": _percentile(arrival, 1),
		"arrival_cpu_max": _percentile(updates, 1)}
	row.street = await _view(false, night)
	var memory := _memory() - baseline
	row.static_mib = snappedf(memory.x, .01)
	row.video_mib = snappedf(memory.y, .01)
	if not night:
		row.near = await _view(true, false)
	row.merge(_routes())
	if clustered:
		row.budget = crowd.detail_budget
	print("S8 " if "s8" in OS.get_cmdline_user_args() else ("S7 " if clustered else "V9 "), JSON.stringify(row))


## Diagnostic close-up. Same twelve animated residents and camera in every pass.
## Move them only in this benchmark, after the regular day measurements.
func _detail() -> void:
	var sample: Array[Node3D] = []
	var fur: Array[Node3D] = []
	var springs: Array[SpringBoneSimulator3D] = []
	for person in crowd.people:
		var hair := person._figure.find_child("Hair", true, false) as SpringBoneSimulator3D
		if hair == null or sample.size() == 12:
			person.hide()
			person.process_mode = Node.PROCESS_MODE_DISABLED
			continue
		var k := sample.size()
		var x := 8.0 + 1.45 * (k / 4)
		var z := (float(k % 4) - 1.5) * 1.08
		person.position = Vector3(x, crowd.get_ground(Vector3(x, 0, z)), z)
		person.rotation = Vector3(0, PI/2, 0)
		person.reset_physics_interpolation()
		person._clips.play(&"walk")
		hair.reset()
		springs.append(hair)
		for name in ["Fur", "FurFar"]:
			var layer := person._figure.find_child(name, true, false) as Node3D
			if layer:
				fur.append(layer)
		sample.append(person)
	camera.global_position = crowd.to_global(Vector3(14.6, 3.1, 0))
	camera.look_at(crowd.to_global(Vector3(9.4, 1.0, 0)), crowd.global_basis.y)
	var close := 0
	for person in sample:
		if person.global_position.distance_to(camera.global_position) < 8.0 and camera.is_position_in_frustum(person.global_position + Vector3.UP):
			close += 1
	_check(sample.size() == 12 and close == 12, "Expected twelve close residents")
	var rows := []
	for mode in ["normal", "no_fur", "no_springs", "normal"]:
		for layer in fur:
			layer.visible = mode != "no_fur"
		for hair in springs:
			hair.active = mode != "no_springs"
		var draw := []
		var elapsed := []
		var previous := Time.get_ticks_usec()
		for frame in range(-24, 90):
			await RenderingServer.frame_post_draw
			var now := Time.get_ticks_usec()
			if frame >= 0:
				elapsed.append((now - previous)*.001)
				draw.append(RenderingServer.viewport_get_measured_render_time_gpu(gpu))
			previous = now
		rows.append({"mode": mode, "gpu_p50": _percentile(draw, .5), "frame_p50": _percentile(elapsed, .5),
			"frame_p95": _percentile(elapsed, .95)})
	print("Detail ", JSON.stringify({"winter": crowd.village.is_cold, "fox": crowd._wearing_foxes,
		"close": close, "fur_nodes": fur.size(), "passes": rows}))


func _run() -> void:
	if not RenderingServer.get_rendering_device():
		push_error("Run V9 with Forward+ and a window, not headless")
		quit(1)
		return
	var details := "detail" in OS.get_cmdline_user_args()
	quick = "quick" in OS.get_cmdline_user_args() or details
	root.get_node("Saves").folder = "user://test/saves"
	root.get_node("Settings").path = "user://test/settings.cfg"
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_VIEWPORT
	root.content_scale_size = Vector2i(1920, 1080)
	game = load("res://world/first_flight.tscn").instantiate()
	world = game.get_node("World")
	villages = game.get_node("Villages")
	crowd = villages.get_node("People")
	var rollout := "s8" in OS.get_cmdline_user_args()
	clustered = rollout or "s7" in OS.get_cmdline_user_args()
	if clustered:
		var home: IgnBodyDef = world.system.bodies.filter(func(body: IgnBodyDef) -> bool: return body.id == &"home")[0]
		var plans := home.terrain.plan_settlements(home.radius_km, 100000, {"inspection": true, "summary": true, "cache": "require"})
		if plans.is_empty():
			push_error("S7 needs the bundled settlement plans")
			quit(1)
			return
	root.add_child(game)
	crowd.set_process(false) # Time exactly one live crowd callback per frame.
	game.new_game()
	game.player.leave()
	game.set_process(false)
	game._screen.hide()
	game.get_node("Rain").set_quality(0)
	world.cloud_quality = 0
	world.cloud_shadows = false
	camera = Camera3D.new()
	game.add_child(camera)
	camera.make_current()
	Engine.max_fps = 0
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	root.scaling_3d_scale = 1.0
	gpu = root.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(gpu, true)
	print("V9 device: ", RenderingServer.get_video_adapter_name(), " MSAA: ", root.msaa_3d)
	if rollout:
		for cold in [false, true]:
			var largest := _site(cold)
			if largest < 0:
				_check(false, "Missing climate")
				break
			await _place(largest)
			print("S8 town: ", largest, " homes ", villages.entries[largest].homes, " clusters ", villages.entries[largest].cluster_count)
			for fox in [false, true]:
				await _case(largest, fox, -1)
				if failed:
					break
		RenderingServer.viewport_set_measure_render_time(gpu, false)
		game.free()
		await create_timer(.3).timeout
		quit(1 if failed else 0)
		return
	if clustered:
		var number: int = villages.entries.find_custom(func(entry: Dictionary) -> bool: return entry.seed == 416514628)
		if number >= 0:
			await _place(number)
			for budget in [64, 125]:
				crowd.detail_budget = budget
				await _case(number, false, -1)
		else:
			_check(false, "Missing cached S7 town")
		RenderingServer.viewport_set_measure_render_time(gpu, false)
		game.free()
		await create_timer(.3).timeout
		quit(1 if failed else 0)
		return
	for cold in [false, true]:
		var number := _site(cold)
		if number < 0:
			_check(false, "No suitable village")
			break
		await _place(number)
		print("V9 site: ", number, " viewport: ", root.get_texture().get_size(), " cold: ", cold)
		for fox in [false, true]:
			var counts := [-1] if quick else [0, 14, 32, -1, 64, 80, 94]
			if not fox and not quick:
				counts.append(125)
			for count in counts:
				if failed:
					break
				await _case(number, fox, count)
				if details and not failed:
					await _detail()
			if failed:
				break
		if not failed and not quick:
			game._wait_for_sun(Vector2(-80, -10))
			for i in 45:
				await process_frame
			_check(villages.dark > .5, "Expected nighttime lighting")
			for fox in [false, true]:
				await _case(number, fox, -1, true)
		if failed:
			break
	RenderingServer.viewport_set_measure_render_time(gpu, false)
	await process_frame
	game.free()
	await create_timer(.3).timeout
	quit(1 if failed else 0)
