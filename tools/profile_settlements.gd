extends SceneTree
## S1f: one seed and density per process, to isolate the native village-plan cache.
## See docs/building.md. No player saves or project resources are written.

const FRAMES := 360
const MIB := 1048576.0
var failed := false


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		failed = true
		push_error(message)


func _summary(values: Array) -> Dictionary:
	values.sort()
	var result := {}
	for p in [0, 5, 50, 95, 99, 100]:
		result["p%d" % p] = snappedf(values[maxi(0, ceili(values.size() * p / 100.0) - 1)], 0.001)
	return result


func _spacing(entries: Array, radius_km: float) -> Dictionary:
	var nearest := []
	var points := PackedVector3Array()
	for site: Dictionary in entries:
		points.append(Villages._get_up(site))
	for i in points.size():
		var chord := 2.0
		for j in points.size():
			if i != j:
				chord = minf(chord, points[i].distance_to(points[j]))
		nearest.append(2.0 * radius_km * asin(chord / 2.0))
	return _summary(nearest)


func _key(category: String, latitude: float) -> String:
	return category + ("/winter" if absf(latitude) > Village.COLD else "/temperate")


func _distribution(home: IgnBodyDef, entries: Array, works: Array) -> Dictionary:
	var trace := home.terrain.trace_settlements(home.radius_km)
	var bins := {}
	var facilities := 0
	var selected := 0
	var served := 0
	var fixed := 0
	var actual := {}
	var manual_works := 0
	for stamp: IgnTerrainStamp in home.terrain.stamps:
		if stamp.enabled and stamp.kind == 10:
			manual_works += 1
	for site: Dictionary in entries:
		if site.settlement_fixed:
			fixed += 1
			continue
		var key := _key(site.requested_category, site.latitude)
		actual[key] = actual.get(key, 0) + 1
		if site.industry_selected:
			selected += 1
	var traced_selected := 0
	for row: Dictionary in trace:
		var key := _key(row.category, row.latitude)
		if not bins.has(key):
			bins[key] = {"requested": 0, "placed": 0, "mask": 0, "ground": 0, "slope": 0,
				"occupied": 0, "industry": 0, "facilities": 0, "served": 0}
		var bin: Dictionary = bins[key]
		bin.requested += 1
		bin[row.outcome] += 1
		if row.industry:
			bin.industry += 1
			traced_selected += 1
		if row.facilities > 0:
			bin.served += 1
			served += 1
			bin.facilities += row.facilities
			facilities += row.facilities
	for key in bins:
		_check(bins[key].placed == actual.get(key, 0), "Placement mismatch: " + key)
	_check(fixed == 2 and bins.size() == 10 and actual.size() == 10, "Unexpected category or climate coverage")
	_check(traced_selected == selected and facilities + manual_works == works.size(), "Industry mismatch")
	return {"bins": bins, "attempts": trace.size(), "sites": entries.size(), "fixed": fixed,
		"selected": selected, "served": served, "works": works.size(), "manual_works": manual_works,
		"nearest_km": _spacing(entries, home.radius_km)}


func _queries(world: IgnWorldView) -> Dictionary:
	var times := []
	var points := PackedVector3Array()
	for i in 512:
		points.append(Vector3((i % 32 - 16) * 40, 0, (i / 32 - 8) * 40))
	for batch in 9:
		var start := Time.get_ticks_usec()
		for point in points:
			world.get_ground(point)
		if batch > 0:
			times.append((Time.get_ticks_usec() - start) / float(points.size()))
	return _summary(times)


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2 or not RenderingServer.get_rendering_device():
		push_error("Expected Forward+ with a window and -- <seed> <density>")
		quit(1)
		return
	root.get_node("Saves").folder = "user://test/saves"
	root.get_node("Settings").path = "user://test/settings.cfg"
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_VIEWPORT
	root.content_scale_size = Vector2i(1920, 1080)
	var game: Node = load("res://world/first_flight.tscn").instantiate()
	var world: IgnWorldView = game.get_node("World")
	var villages: Villages = game.get_node("Villages")
	var home: IgnBodyDef = world.system.bodies.filter(func(body: IgnBodyDef) -> bool: return body.id == &"home")[0]
	var rule: IgnTerrainScatter = home.terrain.scatters.filter(func(s: IgnTerrainScatter) -> bool: return s.kind == 8)[0]
	rule.seed = args[0].to_int()
	rule.village_density_multiplier = args[1].to_float()
	var row := {"seed": rule.seed, "density": rule.village_density_multiplier, "gpu": RenderingServer.get_video_adapter_name()}
	# Measure the ordinary, untraced resource calls, including dictionary conversion.
	var start := Time.get_ticks_usec()
	var entries := home.terrain.get_villages(home.radius_km)
	var middle := Time.get_ticks_usec()
	var works := home.terrain.get_works(home.radius_km)
	row.villages_ms = (middle - start) * .001
	row.works_ms = (Time.get_ticks_usec() - middle) * .001
	root.add_child(game)
	_check(entries == villages.entries and works.size() == villages.works.size(), "Live map does not match measured map")
	game.new_game()
	game.player.leave()
	game.set_process(false)
	game._screen.hide()
	game.get_node("Rain").set_quality(0)
	world.cloud_quality = 0
	world.cloud_shadows = false
	var camera := Camera3D.new()
	game.add_child(camera)
	camera.make_current()
	Engine.max_fps = 0
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	root.scaling_3d_scale = 1.0
	var gpu := root.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(gpu, true)
	world.place(&"home", 7.10822, -177.27267, 180.0)
	game._wait_for_sun(Vector2(12, 85))
	world.time_warp = 0.0
	camera.rotation.x = deg_to_rad(-19.0)
	camera.position.z = 720.0
	for frame in 600:
		await RenderingServer.frame_post_draw
		if frame >= 179 and villages.near.has(villages.get_home()) and villages.near[villages.get_home()]._steps.is_empty():
			break
	_check(villages.near.has(villages.get_home()) and villages.dark < 0.5, "Expected a daylight pass at Little Apogee")
	_check(root.get_texture().get_size() == Vector2(1920, 1080), "Wrong viewport size")
	row.query_us = _queries(world)
	var elapsed := []
	var draw := []
	var previous := Time.get_ticks_usec()
	for frame in FRAMES:
		camera.position.z = 720.0 - 4.0 * frame
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		elapsed.append((now - previous) * .001)
		previous = now
		draw.append(RenderingServer.viewport_get_measured_render_time_gpu(gpu))
	row.frame_ms = _summary(elapsed)
	row.gpu_ms = _summary(draw)
	row.static_mib = OS.get_static_memory_usage() / MIB
	row.video_mib = RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED) / MIB
	row.near = villages.near.size()
	row.near_works = villages.near_works.size()
	_check(root.get_camera_3d() == camera and row.gpu_ms.p50 > 0, "Missing benchmark camera or GPU timestamps")
	RenderingServer.viewport_set_measure_render_time(gpu, false)
	print("S1f_memory ", OS.get_process_id()) # Sample process memory before the diagnostic trace.
	row.merge(_distribution(home, entries, works))
	if not failed:
		print("S1f ", JSON.stringify(row))
	await process_frame
	game.free()
	await create_timer(.3).timeout
	quit(1 if failed else 0)
