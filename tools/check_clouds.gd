extends SceneTree
## GPU regression for the two Earth cloud layers. Run with Forward+, not --headless:
## godot --path game --windowed --resolution 960x540 --script ../tools/check_clouds.gd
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


func _read(seconds: float, offset: float, enabled: bool) -> PackedInt32Array:
	world.time_days = seconds / 86400.0
	world.clouds = enabled
	var target := world.get_body_def().air.cloud_height_km * 1000.0 + offset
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


func _run() -> void:
	if not RenderingServer.get_rendering_device():
		push_error("Cloud check requires a rendering device.")
		quit(1)
		return
	var scene: Node = load("res://world/first_planet.tscn").instantiate()
	world = scene.get_node("World")
	camera = scene.get_node("Explorer")
	scene.get_node("Screen").hide()
	root.add_child(scene)
	camera.make_current()
	camera.set_process(false)
	world.time_warp = 0.0
	await _check_shadows()
	_markers()
	await _check(&"home", 7.215, -177.36, 3060.2, 2970.2)
	world.body = &"earth"
	world.system = load("res://bodies/solar_system.tres")
	await _check(&"earth", 0.0, 12.0, 53487.06, 57087.06)
	scene.free()
	quit(1 if failed else 0)
