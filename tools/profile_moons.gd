extends SceneTree
## Same script on both revisions; Godot 4.8 Forward+, 1280 x 720, no FPS limit.
## Run once on the expanded system with -- pose to get the common dusk direction.
const SAMPLE := 150
const PASS_STEP := 4.0 # 240 m/s at 60 Hz
const DUSK := Vector3(0.974210, 0.197984, 0.108243)
var world: IgnWorldView
var camera: Camera3D
var target: RID
var expanded := false
var valid := true


func _initialize() -> void:
	_run.call_deferred()


func _ms(start: int) -> float:
	return (Time.get_ticks_usec() - start) / 1000.0


func _settle() -> float:
	var start := Time.get_ticks_usec()
	var steady := 0
	while _ms(start) < 45000.0:
		await RenderingServer.frame_post_draw
		steady = steady + 1 if world.is_terrain_ready() else 0
		if steady >= 3:
			return _ms(start)
	valid = false
	return -1.0


func _frames(label: String, moving := false) -> void:
	var settle := await _settle()
	for k in 30:
		await RenderingServer.frame_post_draw
	var elapsed: Array[float] = []
	var gpu: Array[float] = []
	var pending := 0
	var then := Time.get_ticks_usec()
	for k in SAMPLE:
		if moving:
			var east := Vector3.RIGHT.slide(world.get_up()).normalized()
			world.move(east * PASS_STEP, 65.0)
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		elapsed.append((now - then) / 1000.0)
		then = now
		gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(target))
		if not world.is_terrain_ready():
			pending += 1
	var drain := await _settle() if moving else 0.0
	elapsed.sort()
	gpu.sort()
	print("P7 ", JSON.stringify({"view": label, "settle": settle, "pending": pending, "drain": drain,
		"median": elapsed[75], "p95": elapsed[142], "max": elapsed[-1], "gpu": gpu[75], "cubes": world.get_cube_count()}))


func _place(id: StringName, latitude: float, longitude: float, seconds: float) -> void:
	world.place(id, latitude, longitude, 65.0)
	world.time_days = seconds / 86400.0
	camera.basis = Basis.looking_at(Vector3(1, -0.36, 0), Vector3.UP)
	camera.fov = 62.0


func _run() -> void:
	if not RenderingServer.get_rendering_device():
		push_error("A graphics device is required")
		quit(1)
		return
	DirAccess.make_dir_recursive_absolute("user://test/p7_profile")
	root.get_node("Saves").folder = "user://test/p7_profile"
	root.get_node("Settings").path = "user://test/p7_profile/settings.cfg"
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_VIEWPORT
	root.content_scale_size = Vector2i(1280, 720)
	root.scaling_3d_scale = 1.0
	Engine.max_fps = 0
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	target = root.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(target, true)
	var start := Time.get_ticks_usec()
	var main = load("res://ignition.tscn").instantiate()
	root.add_child(main)
	world = main.get_node("World")
	main._saves.set_process(false)
	await RenderingServer.frame_post_draw
	var menu := _ms(start)
	var startup := Time.get_ticks_msec()
	expanded = world.system.bodies.any(func(body): return body.id == &"phobos")
	print("P7 machine ", RenderingServer.get_video_adapter_name(), " ", root.get_texture().get_size(), " expanded=", expanded)
	for i in 30:
		await RenderingServer.frame_post_draw
	main.new_game()
	main._menu.hide()
	for i in 120:
		await RenderingServer.frame_post_draw
	var openings := []
	for i in 4:
		await process_frame
		start = Time.get_ticks_usec()
		main._toggle_map()
		await RenderingServer.frame_post_draw
		openings.append(_ms(start))
		for frame in 12:
			await RenderingServer.frame_post_draw
		main._toggle_map()
		for frame in 12:
			await RenderingServer.frame_post_draw
	print("P7 ", JSON.stringify({"view":"start", "start":startup, "menu":menu, "opens":openings}))
	main.free()
	await process_frame
	var scene: Node = load("res://world/first_planet.tscn").instantiate()
	root.add_child(scene)
	world = scene.get_node("World")
	camera = scene.get_node("Explorer")
	camera.set_process(false)
	scene.get_node("Screen").hide()
	scene.get_node("OnTheGround").hide()
	world.time_warp = 0.0
	Engine.max_fps = 0
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	world.place(&"rust", 10, 140, 18)
	world.time_days = 178680.0 / 86400.0
	camera.fov = 40.0
	camera.basis = Basis.looking_at(DUSK, Vector3.UP)
	if OS.get_cmdline_user_args().has("pose"):
		print("Dusk ", world.get_direction(&"phobos"))
	else:
		await _frames("dusk")
		if expanded:
			var image := root.get_texture().get_image()
			for id in [&"phobos", &"deimos"]:
				var pixel := Vector2i(camera.unproject_position(world.get_direction(id)))
				if not Rect2i(16, 0, 1248, 720).has_point(pixel):
					valid = false
					continue
				var contrast := image.get_pixelv(pixel).get_luminance() - image.get_pixelv(pixel + Vector2i(16,0)).get_luminance()
				print("P7 disk ", id, " contrast=", contrast)
				valid = valid and contrast > 0.06
		_place(&"rust", 10, 20, 178680)
		await _frames("Mars", true)
		if expanded:
			_place(&"phobos", 29.2, -73.0, 3990)
			await _frames("Phobos", true)
			_place(&"deimos", 24.1, 108.0, 4880)
			await _frames("Deimos", true)
	RenderingServer.viewport_set_measure_render_time(target, false)
	scene.free()
	root.get_node("Sound").silence()
	await create_timer(0.35).timeout
	quit(0 if valid else 1)
