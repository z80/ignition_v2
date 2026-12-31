extends SceneTree
## Forward+ viewport timings. Run in a window, but render a full 1080p viewport.
## godot --path game --windowed --resolution 960x540 --disable-vsync --script ../tools/profile_clouds.gd

const VIEWS := ["coast", "bank", "gap", "edge", "overhead", "transition", "orbit"]
const BLOCK := 36
var world: IgnWorldView
var camera: Camera3D


func _initialize() -> void:
	_run.call_deferred()


func _frames(count: int) -> void:
	for i in count:
		await RenderingServer.frame_post_draw


func _place(view: String) -> void:
	world.place(&"home", 7.215, -177.36, 1000.0)
	world.time_days = (2970.2 if view == "gap" else 3060.2) / 86400.0
	var height := 1600.0
	var tilt := -8.0
	match view:
		"coast":
			height = 30.0
			tilt = 8.0
		"edge":
			height = 2000.0
		"overhead":
			height = 400.0
			tilt = 78.0
		"transition":
			height = 11000.0
			tilt = -48.0
		"orbit":
			height = 60000.0
			tilt = -48.0
	world.move(world.get_up() * (height - world.get_height()))
	camera.basis = Basis(Vector3.UP, 0.7) * Basis(Vector3.RIGHT, deg_to_rad(tilt))


func _median(values: Array) -> float:
	values.sort()
	var mid := values.size() >> 1
	if values.size() % 2 == 1:
		return values[mid]
	return 0.5 * (values[mid] + values[mid - 1])


func _measure(view: String) -> void:
	var rid := root.get_viewport_rid()
	var blocks := [[], [], [], []]
	# Reverse the sweep every block so warming up doesn't favour one setting.
	for cycle in 4:
		for i in 4:
			var quality := i if cycle % 2 == 0 else 3 - i
			world.cloud_quality = quality
			await _frames(12)
			var times: Array[float] = []
			for frame in BLOCK:
				await RenderingServer.frame_post_draw
				times.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
			blocks[quality].append(_median(times))
	var medians: Array[float] = []
	var deltas: Array[float] = []
	for series: Array in blocks:
		var differences: Array[float] = []
		for i in 4:
			differences.append(series[i] - blocks[0][i])
		deltas.append(snappedf(_median(differences), 0.01))
		medians.append(snappedf(_median(series.duplicate()), 0.01))
	if medians.min() <= 0.0:
		push_error("No usable GPU timings for " + view)
		quit(1)
		return
	print(view, "  GPU ms ", medians, "  over Off ", deltas)


func _run() -> void:
	if not RenderingServer.get_rendering_device():
		push_error("Cloud profiling requires a rendering device.")
		quit(1)
		return
	var views := OS.get_cmdline_user_args()
	for name in views:
		if name not in VIEWS:
			push_error("Expected one of: " + str(VIEWS))
			quit(1)
			return
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_VIEWPORT
	root.content_scale_size = Vector2i(1920, 1080)
	var scene: Node = load("res://world/first_planet.tscn").instantiate()
	world = scene.get_node("World")
	camera = scene.get_node("Explorer")
	scene.get_node("Screen").hide()
	root.add_child(scene)
	scene.get_node("Rain").active = false # Measure clouds alone even if the player enabled rain.
	scene.get_node("OnTheGround").hide()
	camera.make_current()
	camera.set_process(false)
	world.time_warp = 0.0
	world.cloud_shadows = false
	root.scaling_3d_scale = 1.0
	Engine.max_fps = 0
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	RenderingServer.viewport_set_measure_render_time(root.get_viewport_rid(), true)
	await _frames(60)
	print(root.get_texture().get_size(), " scale ", root.scaling_3d_scale, "  Off, Simple, Medium, High")
	for view in VIEWS:
		if not views.is_empty() and view not in views:
			continue
		_place(view)
		world.cloud_quality = 3
		await _frames(120)
		await _measure(view)
	RenderingServer.viewport_set_measure_render_time(root.get_viewport_rid(), false)
	scene.free()
	quit()
