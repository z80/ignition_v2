extends SceneTree
## Scripted High-cloud replays. See docs/building.md for scope and metrics.
## Render one frame per sample. Do not settle the four phases between poses.

const PATHS := [
	"pan720", "pan736", "pan1080", "walk", "flight", "fast", "ascent",
	"gap", "low", "middle", "cirrus", "orbit",
]
const COUNT := 33
const DT := 1.0 / 60.0
var world: IgnWorldView
var camera: Camera3D
var weather: MultiMeshInstance3D
var real := false
var seconds := 0.0
var origin: Basis
var focal := 0.0
var failed := false
var timings := false


func _initialize() -> void:
	_run.call_deferred()


func _frames(n: int) -> void:
	for i in n:
		await RenderingServer.frame_post_draw


func _place(path: String, wet: bool) -> void:
	var width := 1920
	var height := 1080
	if path in ["pan720", "pan736"]:
		width = 1280
		height = 720 if path == "pan720" else 736
	root.content_scale_size = Vector2i(width, height)
	focal = (360.0 if width == 1280 else 540.0) / tan(deg_to_rad(31.0))
	camera.fov = rad_to_deg(2.0 * atan(0.5 * height / focal))
	world.place(&"earth" if real else &"home", 0.0 if real else 7.215, 12.0 if real else -177.36, 2.0)
	seconds = 57087.06 if real else 2700.2
	if path in ["low", "middle", "cirrus", "ascent", "orbit"]:
		seconds = 53487.06 if real else 3060.2
	if wet:
		seconds = 160140.0 if real else 20988.0
	world.time_days = seconds / 86400.0
	var centres := world.get_cloud_heights(Vector3.ZERO)
	var altitude := 2100.0 if real else 1580.0
	var tilt := -5.0
	match path:
		"walk":
			altitude = world.get_height()
			tilt = 22.0
		"low", "middle", "cirrus":
			var deck := ["low", "middle", "cirrus"].find(path)
			altitude = centres[deck] + [365.0, 475.0, 260.0][deck]
			tilt = -9.0
		"ascent":
			altitude = 850.0
			tilt = -26.0
		"gap":
			seconds = 57087.06 if real else 2970.2
			world.time_days = seconds / 86400.0
			altitude = world.get_cloud_heights(Vector3.ZERO).x - 400.0
		"orbit":
			altitude = 150000.0 if real else 60000.0
			tilt = -48.0
	world.move(world.get_up() * (altitude - world.get_height()))
	origin = Basis(Vector3.UP, 0.7) * Basis(Vector3.RIGHT, deg_to_rad(tilt))
	camera.basis = origin
	camera.position = Vector3.ZERO
	world.cloud_shadows = wet
	weather.set_quality(2 if wet else 0)


func _pose(path: String, step: int) -> void:
	var elapsed := step * DT
	if path.begins_with("pan"):
		camera.basis = origin * Basis(Vector3.UP, atan(step / focal))
		return
	match path:
		"walk":
			camera.position = origin.x * (2.0 * elapsed)
		"flight", "fast":
			camera.position = -origin.z * elapsed * (250.0 if path == "flight" else 900.0)
		"ascent":
			# Replay a vertical climb in 50 ms steps, below the clock-cut limit.
			elapsed = step * 0.05
			camera.position = Vector3.UP * elapsed * 1500.0
		"gap":
			camera.position = Vector3.UP * elapsed * 1500.0
		_:
			camera.basis = origin * Basis(Vector3.UP, atan(step / focal))
	world.time_days = (seconds + elapsed) / 86400.0


func _replay(path: String, fresh: bool) -> Array[Image]:
	var images: Array[Image] = []
	if weather.is_processing():
		# Rewind particle drift as well as the world clock. Streak lengths
		# can still vary with real frame time, so wet scores are diagnostic.
		weather.set_quality(0)
		weather._drift = Vector3.ZERO
		weather._snow_drift = Vector3.ZERO
		weather.set_quality(2)
	camera.position = Vector3.ZERO
	camera.basis = origin
	world.time_days = seconds / 86400.0
	await _frames(8)
	var size := root.content_scale_size
	var previous := -1
	var decks := 0
	for step in COUNT:
		_pose(path, step)
		if fresh or step == 0:
			world.air_effect.reset_cloud_history()
		await RenderingServer.frame_post_draw
		var stats := world.air_effect.get_cloud_grid_stats()
		var expected := -1
		if not fresh and step > 0 and decks > 0 and stats.active_decks == decks:
			expected = (previous + 1) % 4
		if stats.phase != expected or (path == "flight" and stats.active_decks == 0):
			push_error("%s step %d expected phase %d: %s" % [path, step, expected, stats])
			failed = true
		decks = stats.active_decks
		previous = stats.phase
		var frame := root.get_texture().get_image()
		if frame.get_size() != size:
			push_error("Unexpected viewport size: %s (expected %s)" % [frame.get_size(), size])
			failed = true
		var crop := frame.get_region(Rect2i(size.x / 2 - 160, size.y / 2 - 96, 384, 192))
		images.append(crop)
	return images


# Undo camera yaw in the smaller common part of the captured frames.
# Use the same RGB weights as the wider crop in check_clouds.gd.
func _pan_score(frames: Array[Image]) -> float:
	var total := 0.0
	for step in range(1, COUNT):
		var tangent := step / focal
		var stretch := sqrt(1.0 + tangent * tangent)
		var frame := frames[step]
		for y in range(8, 104):
			for x in range(112, 328):
				var dx := x - 159.5
				var z := 1.0 - tangent * dx / focal
				var u := 159.5 + (dx + step) / z
				var v := 95.5 + (y - 95.5) * stretch / z
				var i := floori(u)
				var j := floori(v)
				var a := frame.get_pixel(i, j).lerp(frame.get_pixel(i + 1, j), u - i)
				var b := frame.get_pixel(i, j + 1).lerp(frame.get_pixel(i + 1, j + 1), u - i)
				var d := a.lerp(b, v - j) - frames[0].get_pixel(x, y)
				total += absf(0.299 * d.r + 0.587 * d.g + 0.114 * d.b)
	return 255.0 * total / ((COUNT - 1) * 216 * 96)


func _compare(path: String, wet: bool) -> void:
	_place(path, wet)
	await _frames(96)
	if path.begins_with("pan"):
		# The first terrain mesh must not appear partway through a pan.
		for n in 300:
			if world.is_terrain_ready():
				break
			await RenderingServer.frame_post_draw
		await _frames(32)
	if timings:
		await _measure(path, wet)
		return
	var sequence := await _replay(path, false)
	var reference := await _replay(path, true)
	if path.begins_with("pan"):
		print(world.get_reference(), " ", path, " aligned=", snappedf(_pan_score(sequence), 0.001))
	var total := 0.0
	var peak := 0.0
	for i in COUNT:
		var diff := 0.0
		for y in range(1, 192, 3):
			for x in range(1, 384, 3):
				var sample := sequence[i].get_pixel(x, y)
				var fresh := reference[i].get_pixel(x, y)
				diff += absf(sample.get_luminance() - fresh.get_luminance())
		var error := 255.0 * diff / (128 * 64)
		total += error
		peak = maxf(error, peak)
	print(world.get_reference(), " ", path, " wet=", wet,
			" mean=", snappedf(total / COUNT, 0.001), " worst=", snappedf(peak, 0.001))


# Keep readbacks out of the timing run. Alternate sweep direction to reduce
# bias from terrain streaming and changes in GPU clocks.
func _measure(path: String, wet: bool) -> void:
	var rid := root.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	var rows := [[], [], [], [], []] if wet else [[], [], []]
	var order := range(rows.size())
	for sweep in 4:
		for mode in order:
			world.cloud_quality = [0, 2, 3, 3, 3][mode]
			world.cloud_shadows = mode == 4
			weather.set_quality(2 if mode >= 3 else 0)
			var times: Array[float] = []
			for i in range(-15, COUNT):
				_pose(path, i)
				await RenderingServer.frame_post_draw
				if i >= 0:
					times.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
			times.sort()
			rows[mode].append(snappedf(times[COUNT >> 1], 0.01))
		order.reverse()
	print(world.get_reference(), " ", path, " Off/Medium/High",
			"/+rain/+shadows" if wet else "", " GPU ms: ", rows)
	RenderingServer.viewport_set_measure_render_time(rid, false)
	world.cloud_quality = 3


func _run() -> void:
	if not RenderingServer.get_rendering_device():
		push_error("The motion replay needs a rendering device")
		quit(1)
		return
	var args := OS.get_cmdline_user_args()
	timings = "timings" in args
	args.erase("timings")
	for arg in args:
		if arg not in PATHS:
			push_error("Unknown motion case: " + arg)
			quit(1)
			return
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_VIEWPORT
	root.content_scale_size = Vector2i(1920, 1080)
	var scene: Node = load("res://world/first_planet.tscn").instantiate()
	world = scene.get_node("World")
	camera = scene.get_node("Explorer")
	weather = scene.get_node("Rain")
	scene.get_node("Screen").hide()
	root.add_child(scene)
	scene.get_node("OnTheGround").hide()
	camera.make_current()
	camera.set_process(false)
	camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	world.time_warp = 0.0
	world.cloud_quality = 3
	weather.storms._flashes = false
	root.scaling_3d_scale = 1.0
	Engine.max_fps = 0
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	for body in [&"home", &"earth"]:
		real = body == &"earth"
		if real:
			world.body = body
			world.system = load("res://bodies/solar_system.tres")
		for path: String in PATHS:
			if not args.is_empty() and path not in args:
				continue
			await _compare(path, false)
			if path in ["walk", "flight", "fast", "ascent"]:
				await _compare(path, true)
	weather.set_quality(0)
	await create_timer(0.35).timeout
	scene.free()
	quit(1 if failed else 0)
