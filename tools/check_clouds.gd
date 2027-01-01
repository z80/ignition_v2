extends SceneTree
## GPU regression for cloud rendering on both Earths. Run with Forward+, not --headless:
## godot --path game --windowed --resolution 960x540 --script ../tools/check_clouds.gd
## Append -- 1080p to exercise the six-ray curtain path in a full HD viewport.
## The positions and times pick a bank and a gap for the current seeds.

const DISTANCES := [5.0, 40.0, 100.0, 200.0, 500.0]
var world: IgnWorldView
var camera: Camera3D
var failed := false


func _initialize() -> void:
	_run.call_deferred()


func _markers() -> void:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = Color(0.03, 0.03, 0.03)
	for i in DISTANCES.size():
		var distance: float = DISTANCES[i]
		var quad := QuadMesh.new()
		quad.size = Vector2.ONE * 0.115 * distance
		quad.material = material
		var marker := MeshInstance3D.new()
		marker.mesh = quad
		marker.position = Vector3((i - 2) * 0.32, 0.0, -1.0) * distance
		camera.add_child(marker)


func _read(seconds: float, offset: float, enabled: bool, layer := 0) -> PackedInt32Array:
	world.time_days = seconds / 86400.0
	world.clouds = enabled
	var target := world.get_cloud_heights(Vector3.ZERO)[layer] + offset
	world.move(world.get_up() * (target - world.get_height()))
	for frame in 6:
		await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	var result := PackedInt32Array()
	for i in DISTANCES.size():
		var point := camera.to_global(Vector3((i - 2) * 0.32, 0.0, -1.0))
		var pixel := Vector2i(camera.unproject_position(point).round())
		result.append(image.get_pixelv(pixel).r8)
	return result


func _check(body: StringName, latitude: float, longitude: float, bank_time: float, gap_time: float) -> void:
	world.place(body, latitude, longitude, 1000.0)
	camera.basis = Basis(Vector3.UP, 0.7) * Basis(Vector3.RIGHT, deg_to_rad(-8.0))
	var off := await _read(bank_time, 0.0, false)
	var gap := await _read(gap_time, 0.0, true)
	var bank := await _read(bank_time, 0.0, true)
	var above := await _read(bank_time, 300.0, true)
	var back := await _read(bank_time, 0.0, true)
	print(body, "  Off ", off, "  gap ", gap, "  bank ", bank, "  above ", above, "  return ", back)
	# Dark unlit targets must stay dark in a gap and brighten with distance in mist.
	var good := bank[0] < 40 and bank[1] > 60 and bank[2] > bank[1] and bank[4] > 160
	for i in DISTANCES.size():
		good = good and maxi(off[i], maxi(gap[i], above[i])) < 50 and absi(bank[i] - back[i]) < 8
	if not good:
		push_error("Cloud visibility regression on " + String(body))
		failed = true

	world.cloud_quality = 3
	var dense := await _read(bank_time, 0.0, true)
	var clear := await _read(gap_time, 0.0, true)
	var again := await _read(bank_time, 0.0, true)
	print(body, "  High bank ", dense, "  gap ", clear, "  return ", again)
	# A gap at the camera can still have a bank farther along the ray.
	good = dense[0] < 40 and dense[1] > 45 and dense[2] > dense[1] and dense[4] > 130
	for i in DISTANCES.size():
		good = good and absi(dense[i] - again[i]) < 8
	if not good or clear[1] > 45:
		push_error("Volumetric visibility regression on " + String(body))
		failed = true


func _check_upper(seconds: float, layer: int) -> void:
	# Horizontal markers isolate immersion from the distant sheet. The middle
	# bank uses a volume on High; cirrus uses the same local fog in both modes.
	camera.basis = Basis(Vector3.UP, 0.7)
	var clearance := 450.0 if layer == 1 else 180.0
	for quality in [2, 3]:
		world.cloud_quality = quality
		var inside := await _read(seconds, 0.0, true, layer)
		var above := await _read(seconds, clearance, true, layer)
		var below := await _read(seconds, -clearance, true, layer)
		print(world.get_reference(), " layer ", layer, " quality ", quality, " centre ", inside, " above ", above, " below ", below)
		if inside[0] > 40 or inside[4] < 120 or maxi(above[4], below[4]) > 50:
			push_error("Local height / immersion mismatch at layer %s" % layer)
			failed = true


func _shadow_view(enabled: bool) -> Image:
	world.cloud_shadows = enabled
	for frame in 8:
		await RenderingServer.frame_post_draw
	return root.get_texture().get_image()


func _check_shadows() -> void:
	# Fixed coast view below the sheet. Keep clouds ON in both pictures: the
	# landscape should change but the strip of sky above the ocean must not.
	world.clouds = true
	world.place(&"home", 7.215, -177.36, 850.0)
	world.time_days = 2700.2 / 86400.0
	var ahead := Vector3.RIGHT.rotated(Vector3.UP, deg_to_rad(130.0))
	camera.basis = Basis.looking_at(ahead.rotated(ahead.cross(Vector3.UP), deg_to_rad(-22.0)), Vector3.UP)
	for frame in 120:
		await RenderingServer.frame_post_draw
	var clear := await _shadow_view(false)
	var shaded := await _shadow_view(true)
	var restored := await _shadow_view(false)
	var darkened := 0
	var changed_sky := 0
	var sampled := 0
	for y in range(0, clear.get_height(), 8):
		for x in range(0, clear.get_width(), 8):
			var before := clear.get_pixel(x, y).get_luminance()
			var during := shaded.get_pixel(x, y).get_luminance()
			var after := restored.get_pixel(x, y).get_luminance()
			if y < clear.get_height() * 0.04 and x < clear.get_width() * 0.45:
				if absf(before - during) > 0.04:
					changed_sky += 1
			elif y > clear.get_height() * 0.4:
				sampled += 1
				if minf(before, after) - during > 0.035:
					darkened += 1
	print("Cloud shadows: ", darkened, " of ", sampled, " surface samples darkened and recovered; changed sky samples: ", changed_sky)
	if darkened < sampled * 0.05 or changed_sky > 2:
		push_error("Cloud shadow switch did not isolate surface lighting")
		failed = true


func _check_layers() -> void:
	# At these altitudes an upward view sees banks + cirrus, then only cirrus,
	# then nothing. Low clouds and their fog are below the camera in every case.
	world.place(&"home", 7.215, -177.36, 2200.0)
	world.time_days = 2700.2 / 86400.0
	camera.basis = Basis.looking_at(Vector3.UP, Vector3.FORWARD)
	for altitude in [2200.0, 5000.0, 9000.0]:
		world.move(world.get_up() * (altitude - world.get_height()))
		world.cloud_quality = 1
		var simple := await _shadow_view(false)
		world.cloud_quality = 2
		var layered := await _shadow_view(false)
		world.time_days = 3000.2 / 86400.0
		var later := await _shadow_view(false)
		world.time_days = 2700.2 / 86400.0
		var restored := await _shadow_view(false)
		var added := 0
		var moved := 0
		var drifted := 0
		for y in range(0, simple.get_height(), 10):
			for x in range(0, simple.get_width(), 10):
				var now := layered.get_pixel(x, y).get_luminance()
				if absf(simple.get_pixel(x, y).get_luminance() - now) > 0.025:
					added += 1
				if absf(later.get_pixel(x, y).get_luminance() - now) > 0.04:
					moved += 1
				if absf(restored.get_pixel(x, y).get_luminance() - now) > 0.01:
					drifted += 1
		print("Up at ", altitude, " m: changed ", added, ", after clock advance ", moved, ", after reset ", drifted)
		if drifted > 2 or (altitude < 9000.0 and (added < 5 or moved < 5)) or (altitude == 9000.0 and added > 2):
			push_error("Layer visibility regression at %s m" % altitude)
			failed = true
	world.cloud_quality = 1


func _check_volumes() -> void:
	# View a bank from just above it, then the same coast from orbit. High
	# must change the nearby silhouette and fall back to Medium from space.
	world.place(&"home", 7.215, -177.36, 2000.0)
	world.time_days = 3060.2 / 86400.0
	for altitude in [2000.0, 60000.0]:
		world.move(world.get_up() * (altitude - world.get_height()))
		var tilt := -8.0 if altitude < 3000.0 else -48.0
		camera.basis = Basis(Vector3.UP, 0.7) * Basis(Vector3.RIGHT, deg_to_rad(tilt))
		for frame in 60:
			await RenderingServer.frame_post_draw
		world.cloud_quality = 2
		var layered := await _shadow_view(false)
		world.cloud_quality = 3
		var high := await _shadow_view(false)
		world.cloud_quality = 2
		var restored := await _shadow_view(false)
		var changed := 0
		for y in range(0, high.get_height(), 10):
			for x in range(0, high.get_width(), 10):
				var before := layered.get_pixel(x, y).get_luminance()
				var after := restored.get_pixel(x, y).get_luminance()
				var during := high.get_pixel(x, y).get_luminance()
				if absf(before - after) < 0.01 and absf(before - during) > 0.035:
					changed += 1
		print("High at ", altitude, " m: ", changed, " samples differ from Medium")
		if (altitude == 2000.0 and changed < 50) or (altitude == 60000.0 and changed > 5):
			push_error("Volume range regression at %s m" % altitude)
			failed = true


func _check_showers() -> void:
	# The observer starts dry, looking back at a wet column from 5.6 km away.
	# Toggle the distance pass only. Markers already in the camera test depth clipping.
	world.cloud_quality = 2
	for kind: String in ["rain", "snow", "orbit"]:
		var cold := kind == "snow"
		if cold:
			world.place(&"home", 60.858674185, -160.62499294, 3.0)
			world.time_days = 21708.0 / 86400.0
		else:
			world.place(&"home", 7.215, -177.36, 2.0)
			world.time_days = 20988.0 / 86400.0
		var heading := Basis(Vector3.UP, deg_to_rad(240.0 if cold else 60.0))
		var altitude := 60000.0 if kind == "orbit" else 1250.0
		world.move(heading.z * 5600.0 + Vector3.UP * altitude)
		world.move(world.get_up() * (altitude - world.get_height()))
		camera.basis = heading * Basis(Vector3.RIGHT, deg_to_rad(-40.0 if kind == "orbit" else -5.0))
		var dry: bool = world.get_weather(Vector3.ZERO).precipitation == 0.0
		var target := world.get_weather(-heading.z * 5600.0)
		for frame in 70:
			await RenderingServer.frame_post_draw
		var before := await _shadow_view(false)
		world.set_showers(true)
		var during := await _shadow_view(false)
		world.set_showers(false)
		var after := await _shadow_view(false)
		var changed := 0
		for y in range(0, before.get_height(), 10):
			for x in range(0, before.get_width(), 10):
				var a := before.get_pixel(x, y).get_luminance()
				var b := during.get_pixel(x, y).get_luminance()
				var c := after.get_pixel(x, y).get_luminance()
				if absf(a - c) < 0.01 and absf(a - b) > 0.035:
					changed += 1
		var centre := Vector2i(before.get_size() / 2)
		var marker := absf(before.get_pixelv(centre).get_luminance() - during.get_pixelv(centre).get_luminance())
		var expected: bool = changed < 5 if kind == "orbit" else (changed > 40 and target[kind] > 0.4)
		print("Distant ", kind, ": dry=", dry, ", changed=", changed, ", marker delta=", marker)
		if not dry or not expected or marker > 0.01:
			push_error("Distant precipitation regression: " + kind)
			failed = true


func _run() -> void:
	if not RenderingServer.get_rendering_device():
		push_error("Cloud check requires a rendering device.")
		quit(1)
		return
	if "1080p" in OS.get_cmdline_user_args():
		root.content_scale_mode = Window.CONTENT_SCALE_MODE_VIEWPORT
		root.content_scale_size = Vector2i(1920, 1080)
		root.scaling_3d_scale = 1.0
	var scene: Node = load("res://world/first_planet.tscn").instantiate()
	world = scene.get_node("World")
	camera = scene.get_node("Explorer")
	scene.get_node("Screen").hide()
	root.add_child(scene)
	# Exercise the distant pass directly without changing saved preferences.
	scene.get_node("Rain").set_quality(0)
	camera.make_current()
	camera.set_process(false)
	world.time_warp = 0.0
	for quality in [1, 2, 3]:
		world.cloud_quality = quality
		await _check_shadows()
	await _check_layers()
	await _check_volumes()
	_markers()
	await _check_showers()
	await _check(&"home", 7.215, -177.36, 3060.2, 2970.2)
	await _check_upper(20988.0, 1)
	await _check_upper(3060.2, 2)
	world.body = &"earth"
	world.system = load("res://bodies/solar_system.tres")
	await _check(&"earth", 0.0, 12.0, 53487.06, 57087.06)
	await _check_upper(53487.06, 1)
	scene.free()
	quit(1 if failed else 0)
