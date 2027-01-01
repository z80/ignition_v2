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


func _cluster_stats(plans: Array, entries: Array, works: Array, km: float) -> Dictionary:
	var totals := {"attempts_total": plans[0].scatter_attempts, "candidates": plans.size(), "sites": entries.size(), "works": works.size(), "requested_clusters": 0,
		"clusters": 0, "relocated": 0, "reduced": 0, "downgraded": 0, "rejected": 0, "selected": 0,
		"served": 0, "facilities": 0, "reroutes": 0, "satellite_moves": 0, "bins": {}, "attempts": {}}
	for site: Dictionary in plans:
		var key := _key(site.requested_category, site.requested_latitude)
		var bin: Dictionary = totals.bins.get_or_add(key, {"requested": 0, "placed": 0})
		bin.requested += 1
		totals.requested_clusters += site.requested_clusters
		for metric in site.attempts:
			totals.attempts[metric] = totals.attempts.get(metric, 0) + site.attempts[metric]
		if site.settlement_fixed:
			_check(site.placed and site.category == site.requested_category and site.centre_shift_m < 0.001, "Manual override lost")
		if not site.placed:
			totals.rejected += 1
			continue
		var placed: Dictionary = totals.bins.get_or_add(_key(site.category, site.latitude), {"requested": 0, "placed": 0})
		placed.placed += 1
		totals.clusters += site.cluster_count
		totals.relocated += int(site.centre_shift_m > 0.001)
		totals.reduced += int(site.category == site.requested_category and (site.homes < site.requested_homes or site.cluster_count < site.requested_clusters))
		totals.downgraded += int(site.category != site.requested_category)
		totals.reroutes += site.rerouted_links
		totals.satellite_moves += site.moved_satellites
		totals.selected += int(site.industry_selected)
		totals.served += int(site.facilities > 0)
		totals.facilities += site.facilities
	_check(totals.facilities + 4 == works.size(), "Facility mismatch")
	_check(totals.sites + totals.rejected == totals.candidates, "Settlement mismatch")
	totals.nearest_km = _spacing(entries, km)
	return totals


## Four fresh processes write four tiles to the same review sheet, in order 0..3.
func _aerial(game: Node, camera: Camera3D, world: IgnWorldView, villages: Villages, tile: int) -> void:
	var number := villages.entries.find_custom(func(site: Dictionary) -> bool: return site.seed == 416514628)
	if number < 0 or not tile in range(4):
		push_error("Missing S6 town or invalid tile")
		quit(1)
		return
	var town: Dictionary = villages.entries[number]
	world.place(&"home", town.latitude, town.longitude, 1100.0)
	game._wait_for_sun(Vector2(28, 72))
	world.time_warp = 0.0
	camera.position = Vector3(0, 0, 260)
	camera.look_at(Vector3(0, -1100, 0))
	camera.fov = 63.0
	var banner := ColorRect.new()
	banner.size = Vector2(1920, 76)
	banner.color = Color("142a3d")
	root.add_child(banner)
	var caption := Label.new()
	caption.position = Vector2(32, 10)
	caption.add_theme_font_size_override("font_size", 38)
	caption.text = "%s    /    %d homes    /    %d clusters    /    %d facilities" % [
		"Linear" if tile >= 2 else "Radial", town.homes, town.cluster_count, town.facilities]
	banner.add_child(caption)
	for frame in 1000:
		await RenderingServer.frame_post_draw
		if frame > 240 and villages.near.has(number) and villages.near[number]._steps.is_empty() and villages.near_works.size() >= town.facilities:
			break
	for frame in 45:
		await RenderingServer.frame_post_draw
	_check(villages.near.has(number) and villages.near_works.size() >= town.facilities, "Incomplete aerial scene")
	var capture := root.get_texture().get_image()
	capture.convert(Image.FORMAT_RGB8)
	capture.resize(960, 540, Image.INTERPOLATE_LANCZOS)
	var output := ProjectSettings.globalize_path("res://../docs/images/settlement_s6.png")
	var sheet := Image.create(1920, 1080, false, Image.FORMAT_RGB8) if tile == 0 else Image.load_from_file(output)
	sheet.blit_rect(capture, Rect2i(0, 0, 960, 540), Vector2i(tile % 2 * 960, tile / 2 * 540))
	_check(sheet.save_png(output) == OK, "Cannot write aerial sheet")
	print("S6 aerial ", tile, " homes ", town.homes, " clusters ", town.cluster_count, " facilities ", town.facilities)
	game.free()
	await create_timer(.3).timeout
	quit(1 if failed else 0)


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var clustered := "s6" in args
	if args.size() < 2 or not RenderingServer.get_rendering_device():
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
	var plans := []
	var aerial := "aerial" in args
	if aerial:
		var tile := args[-1].to_int()
		rule.industry = float(tile % 2)
		plans = home.terrain.plan_settlements(home.radius_km, 12, {"inspection": true, "linear": tile >= 2})
	elif clustered:
		var mode := "require" if "cached" in args else "off"
		plans = home.terrain.plan_settlements(home.radius_km, 10000, {"inspection": true, "summary": true, "cache": mode})
		row.cache = home.terrain.settlement_cache_info().status
		if plans.is_empty():
			push_error("No settlement catalogue: " + row.cache)
			quit(1)
			return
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
	if aerial:
		await _aerial(game, camera, world, villages, args[-1].to_int())
		return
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
	var tag := "S6" if clustered else "S1f"
	print(tag, "_memory ", OS.get_process_id())
	row.merge(_cluster_stats(plans, entries, works, home.radius_km) if clustered else _distribution(home, entries, works))
	if not failed:
		print(tag, " ", JSON.stringify(row))
	await process_frame
	game.free()
	await create_timer(.3).timeout
	quit(1 if failed else 0)
