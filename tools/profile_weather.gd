extends SceneTree
## Full weather stack, with no settings writes. See docs/building.md.
## Run with Forward+, not headless. Optional view names follow --.

const VIEWS := ["dry", "rain", "snow", "flight", "storm", "orbit", "earth"]
# Clear, Medium clouds alone, then Simple/High precipitation with the same clouds,
# finally High clouds + moving shadows + High precipitation.
const MODES := [[0, false, 0], [2, false, 0], [2, false, 1], [2, false, 2], [3, true, 2]]
const SWEEPS := 4
const WARM := 12
const SAMPLES := 30
const DT := 1.0 / 60.0
var world: IgnWorldView
var camera: Camera3D
var rain: MultiMeshInstance3D
var gpu: RID
var seconds := 0.0
var moving := false
var enabled := false
var measuring := false
var physics_times: Array[int] = []
var failed := false


func _initialize() -> void:
	_run.call_deferred()


func _physics_sample() -> void:
	if enabled:
		var start := Time.get_ticks_usec()
		rain._physics_process(1.0 / Engine.physics_ticks_per_second)
		if measuring:
			physics_times.append(Time.get_ticks_usec() - start)


func _mode(mode: Array) -> void:
	world.cloud_quality = mode[0]
	world.cloud_shadows = mode[1]
	rain.set_quality(mode[2])
	# Drive the same callbacks explicitly for separate CPU timing.
	rain.set_process(false)
	rain.set_physics_process(false)
	enabled = mode[2] > 0


func _place(view: String) -> void:
	moving = view == "flight"
	camera.position = Vector3.ZERO
	camera.basis = Basis(Vector3.UP, 0.7) * Basis(Vector3.RIGHT, deg_to_rad(-8.0))
	seconds = 20988.0
	if view == "earth":
		world.body = &"earth"
		world.system = load("res://bodies/solar_system.tres")
		world.place(&"earth", 0.0, 12.0, 1.7)
		seconds = 160140.0
	elif view == "snow":
		world.place(&"home", 60.858674185, -160.62499294, 3.0)
		camera.basis = Basis(Vector3.UP, 2.1) * Basis(Vector3.RIGHT, deg_to_rad(-4.0))
		seconds = 21708.0
	else:
		world.place(&"home", 7.215, -177.36, 2.0)
		match view:
			"dry":
				seconds = 3400.0
			"flight":
				# 240 m/s at low level crosses multiple shelter-grid cells per frame.
				world.move(world.get_up() * 45.0)
			"storm":
				world.move(world.get_up() * 700.0)
				var strike := world.get_lightning(Vector3.ZERO, 1924)
				if strike.is_empty():
					push_error("Missing reference strike")
					failed = true
					return
				seconds = strike.time
				var target: Vector3 = world.get_planet_transform() * strike.ground
				camera.look_at(target + world.get_vertical(target) * 1100.0)
			"orbit":
				world.move(world.get_up() * (60000.0 - world.get_height()))
				camera.basis = Basis(Vector3.UP, 0.7) * Basis(Vector3.RIGHT, deg_to_rad(-48.0))
	world.time_days = seconds / 86400.0


func _median(values: Array) -> float:
	var sorted := values.duplicate()
	sorted.sort()
	var i := sorted.size() >> 1
	return sorted[i] if sorted.size() % 2 else (sorted[i] + sorted[i-1]) * 0.5


func _measure(view: String) -> void:
	var blocks := [[], [], [], [], []]
	var updates := [[], [], [], [], []]
	var peaks := [[], [], [], [], []]
	var shelter := [[], [], [], [], []]
	for cycle in SWEEPS:
		for index in MODES.size():
			var mode := index if cycle % 2 == 0 else MODES.size() - 1 - index
			_mode(MODES[mode])
			physics_times.clear()
			var times: Array[float] = []
			var cpu: Array[int] = []
			for frame in range(-WARM, SAMPLES):
				measuring = frame >= 0
				if moving:
					camera.position = camera.basis.z * (SAMPLES * 0.5 - frame) * 240.0 * DT
				world.time_days = (seconds + frame * DT) / 86400.0
				var start := Time.get_ticks_usec()
				if enabled:
					rain._process(DT)
				if measuring:
					cpu.append(Time.get_ticks_usec() - start)
				await RenderingServer.frame_post_draw
				if measuring:
					times.append(RenderingServer.viewport_get_measured_render_time_gpu(gpu))
			measuring = false
			blocks[mode].append(_median(times))
			updates[mode].append(_median(cpu))
			peaks[mode].append(cpu.max())
			if not physics_times.is_empty():
				shelter[mode].append(float(physics_times.reduce(func(a, b): return a + b, 0)) / physics_times.size())
	var summary := []
	var spread := []
	for i in MODES.size():
		var differences := []
		for j in SWEEPS:
			differences.append(blocks[i][j] - blocks[1][j])
		spread.append(snappedf(differences.max() - differences.min(), 0.01))
		var total := _median(blocks[i])
		if total <= 0.0:
			push_error("No usable GPU timestamps for " + view)
			failed = true
		summary.append([snappedf(total, 0.01), snappedf(_median(differences), 0.01),
				roundi(_median(updates[i])), roundi(_median(peaks[i])),
				0 if shelter[i].is_empty() else roundi(_median(shelter[i]))])
	print(view, " ", summary, " delta spread ms ", spread)


func _run() -> void:
	if not RenderingServer.get_rendering_device():
		push_error("Weather profiling requires a rendering device.")
		quit(1)
		return
	var args := OS.get_cmdline_user_args()
	var small := "720p" in args
	if small:
		args.remove_at(args.find("720p"))
	for name in args:
		if name not in VIEWS:
			push_error("Expected one of: " + str(VIEWS))
			quit(1)
			return
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_VIEWPORT
	root.content_scale_size = Vector2i(1280, 720) if small else Vector2i(1920, 1080)
	var scene: Node = load("res://world/first_planet.tscn").instantiate()
	world = scene.get_node("World")
	camera = scene.get_node("Explorer")
	rain = scene.get_node("Rain")
	scene.get_node("Screen").hide()
	root.add_child(scene)
	scene.get_node("OnTheGround").hide()
	camera.make_current()
	camera.set_process(false)
	world.time_warp = 0.0
	root.scaling_3d_scale = 1.0
	Engine.max_fps = 0
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	gpu = root.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(gpu, true)
	physics_frame.connect(_physics_sample)
	print(RenderingServer.get_video_adapter_name(), " | MSAA ", root.msaa_3d, " | flashes ", rain.storms._flashes)
	print("Clear / clouds only / Simple / High / max: [GPU ms, delta from clouds ms, update us, peak us, physics us/tick]")
	for view in VIEWS:
		if not args.is_empty() and view not in args:
			continue
		_mode(MODES[0])
		_place(view)
		if failed:
			break
		_mode(MODES[4])
		for n in 135:
			rain._process(DT)
			await RenderingServer.frame_post_draw
		var weather := world.get_weather(Vector3.ZERO)
		print(view, " ", root.get_texture().get_size(), " rain ", snappedf(weather.rain, 0.01), " snow ", snappedf(weather.snow, 0.01))
		await _measure(view)
	physics_frame.disconnect(_physics_sample)
	_mode(MODES[0])
	RenderingServer.viewport_set_measure_render_time(gpu, false)
	await create_timer(0.35).timeout
	scene.free()
	quit(1 if failed else 0)
