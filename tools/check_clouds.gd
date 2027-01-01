extends SceneTree
## GPU regression for cloud rendering on both Earths. Run with Forward+, not --headless:
## godot --path game --windowed --resolution 960x540 --script ../tools/check_clouds.gd
## Append -- 1080p to exercise the six-ray curtain path in a full HD viewport.
## Append -- grid for matched pans and partial tiles across live viewport resizes.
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
	# Both decks in range, middle deck only, then no volumes in orbit.
	for altitude in [2000.0, 7050.0, 60000.0]:
		world.move(world.get_up() * (altitude - world.get_height()))
		var tilt := -8.0 if altitude < 3000.0 else (-68.0 if altitude == 7050.0 else -48.0)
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
		if (altitude < 60000.0 and changed < 50) or (altitude == 60000.0 and changed > 5):
			push_error("Volume range regression at %s m" % altitude)
			failed = true


# A transparent foreground can dim the raw HDR sun by much more than the
# entire sky brightness after clouds. That loss must not be subtracted last.
func _check_daylight() -> void:
	var fov := camera.fov
	camera.fov = 18.0
	world.place(&"home", 7.215, -177.36, 2.0)
	world.time_days = 3160.0 / 86400.0
	var veil := MeshInstance3D.new()
	veil.mesh = QuadMesh.new()
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_color = Color(0.4, 0.4, 0.4, 0.18)
	veil.material_override = material
	camera.add_child(veil)
	veil.position.z = -3.0
	for quality in [2, 3]:
		world.cloud_quality = quality
		for body in [&"sun", &"moon", &"rust"]:
			camera.look_at(world.get_direction(body))
			veil.hide()
			var sky := await _shadow_view(false)
			veil.show()
			var covered := await _shadow_view(false)
			var centre := Vector2i(sky.get_size() / 2)
			var dark := 0
			for y in range(-16, 16):
				for x in range(-16, 16):
					var p := centre + Vector2i(x, y)
					if covered.get_pixelv(p).get_luminance() < 0.5 * sky.get_pixelv(p).get_luminance():
						dark += 1
			print("Daylight ", body, " quality ", quality, " dark pixels: ", dark)
			if dark > 0 or sky.get_pixelv(centre).get_luminance() < 0.2:
				push_error("Daylight compositing regression: " + String(body))
				failed = true
	veil.free()
	camera.fov = fov


# A hidden coastline used to cut holes in the jet: the ocean wrote depth
# between the before and after passes, so the jet was treated as ocean light.
func _check_jet() -> void:
	var fov := camera.fov
	camera.fov = 62.0
	world.place(&"home", 7.215, -177.36, 2.0)
	world.time_days = 3060.2 / 86400.0
	world.move(world.get_up() * (4400.0 - world.get_height()))
	camera.basis = Basis(Vector3.UP, deg_to_rad(60.0)) * Basis(Vector3.RIGHT, deg_to_rad(-50.0))
	var engine: Node3D = load("res://parts/turbojet.tscn").instantiate()
	camera.add_child(engine)
	engine.rotation.z = PI / 2.0
	engine.position = Vector3(-1.2, 0.0, -10.0)
	var plume = load("res://parts/modules/turbojet_module.gd").JetPlume.new()
	plume.radius = engine.get_node("Engine").flame_radius
	plume.strength = 1.0
	plume.world = world
	engine.add_child(plume)
	for frame in 100:
		await RenderingServer.frame_post_draw
	var unlit := 0.0
	for quality in [2, 3]:
		world.cloud_quality = quality
		plume.hide()
		var background := await _shadow_view(false)
		var centre := Vector2i(background.get_size() / 2)
		unlit = background.get_pixelv(centre).b
		for reheat in [false, true]:
			plume.reheat = reheat
			plume.show()
			var lit := await _shadow_view(false)
			var weakest := 1.0
			for step in 6:
				var along := lerpf(0.4, 3.8 if reheat else 1.5, step / 5.0)
				var x := centre.x + roundi((along - 1.2) * centre.y / (10.0 * tan(deg_to_rad(31.0))))
				var p := Vector2i(x, centre.y)
				weakest = minf(weakest, lit.get_pixelv(p).b - background.get_pixelv(p).b)
			print("Jet over coast: quality ", quality, ", reheat ", reheat, ", minimum blue gain ", weakest)
			if weakest < 0.045:
				push_error("Exhaust interrupted by distant clouds")
				failed = true
	# An opaque foreground must still block the plume. Also check removal
	# after a running engine leaves the tree, without a final throttle update.
	var blocker := MeshInstance3D.new()
	blocker.mesh = QuadMesh.new()
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = Color.BLACK
	blocker.material_override = material
	camera.add_child(blocker)
	blocker.position.z = -5.0
	var blocked := await _shadow_view(false)
	var centre := Vector2i(blocked.get_size() / 2)
	blocker.free()
	engine.free()
	var stopped := await _shadow_view(false)
	if blocked.get_pixelv(centre).b > 0.25 or absf(stopped.get_pixelv(centre).b - unlit) > 0.04:
		push_error("Exhaust visible behind a solid or after engine removal")
		failed = true
	camera.fov = fov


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


# A repeatable High baseline for later temporal work. Rotate a fixed camera,
# then compare the same world directions, not the same screen pixels. Bilinear
# resampling introduces a small residual, so report the score, not a pass mark.
func _pan_score() -> void:
	var focal := 540.0 / tan(deg_to_rad(31.0))
	root.content_scale_size = Vector2i(1920, 1080)
	camera.fov = 62.0
	world.time_days = 2700.2 / 86400.0
	world.move(world.get_up() * (1580.0 - world.get_height()))
	var start := Basis(Vector3.UP, 0.7) * Basis(Vector3.RIGHT, deg_to_rad(-5.0))
	camera.basis = start
	for frame in 120:
		await RenderingServer.frame_post_draw
	var first := await _shadow_view(false)
	var sum := 0.0
	var crop := Rect2i(912, 452, 256, 96)
	for shift in range(1, 33):
		var tangent := shift / focal
		camera.basis = start * Basis(Vector3.UP, atan(tangent))
		# One pan step per frame: waiting here would test a stationary refresh.
		await RenderingServer.frame_post_draw
		var picture := root.get_texture().get_image()
		var stretch := sqrt(1.0 + tangent * tangent)
		for y in range(crop.position.y, crop.end.y):
			for x in range(crop.position.x, crop.end.x):
				var dx := x - 959.5
				var z := 1.0 - tangent * dx / focal
				var u := 959.5 + (dx + shift) / z
				var v := 539.5 + (y - 539.5) * stretch / z
				var i := floori(u)
				var j := floori(v)
				var a := picture.get_pixel(i, j).lerp(picture.get_pixel(i + 1, j), u - i)
				var b := picture.get_pixel(i, j + 1).lerp(picture.get_pixel(i + 1, j + 1), u - i)
				var d := a.lerp(b, v - j) - first.get_pixel(x, y)
				sum += absf(0.299 * d.r + 0.587 * d.g + 0.114 * d.b)
	print("1080p frozen-clock pan: mean aligned difference ", snappedf(255.0 * sum / (32 * crop.get_area()), 0.001))


# Called after the 1080p pan. Check dispatch sizes as well as the images:
# a renderer silently refreshing all phases would also pass a still-image test.
func _expect_grid(phase: int, rays: int, decks: int, label: String) -> void:
	await RenderingServer.frame_post_draw
	var status := world.air_effect.get_cloud_grid_stats()
	if status.phase != phase or status.rays_per_deck != rays or status.active_decks != decks:
		push_error("Cloud history %s: %s" % [label, status])
		failed = true


func _check_interleaving() -> void:
	var effect := world.air_effect
	effect.reset_cloud_history()
	await _expect_grid(-1, 130351, 2, "full refresh")
	var before: int = effect.get_cloud_grid_stats().rebuilds
	var counts := [32776, 32640, 32535, 32400]
	for step in 8:
		camera.position += camera.basis.x * 4.0
		world.time_days += 1.0 / (60.0 * 86400.0)
		await _expect_grid(step % 4, counts[step % 4], 2, "moving phase %d" % step)
	# Change only the coordinate origin. The same physical eye needs no reset.
	world.move_origin(camera.position)
	camera.position = Vector3.ZERO
	await _expect_grid(0, counts[0], 2, "origin shift")
	if effect.get_cloud_grid_stats().rebuilds != before:
		push_error("Continuous flight unexpectedly reset the cloud grid")
		failed = true
	# Advance through several discontinuities, then resume ordinary cadence.
	var saved_time := world.time_days
	world.time_warp = 10000.0
	for step in 3:
		await _expect_grid(-1, 130351, 2, "time warp")
	world.time_warp = 0.0
	await _expect_grid(0, counts[0], 2, "warp stopped")
	world.time_days = saved_time
	await _expect_grid(-1, 130351, 2, "restore after warp")
	world.time_days += 300.0 / 86400.0
	await _expect_grid(-1, 130351, 2, "clock jump")
	world.time_days -= 300.0 / 86400.0
	await _expect_grid(-1, 130351, 2, "rewind")
	world.place(&"home", 7.215, -177.36, 1500.0)
	await _expect_grid(-1, 130351, 2, "place")
	var other := Camera3D.new()
	root.add_child(other)
	other.make_current()
	await _expect_grid(-1, 130351, 2, "new camera")
	camera.make_current()
	other.free()
	await _expect_grid(-1, 130351, 2, "camera return")
	world.move(world.get_up() * (7050.0 - world.get_height()))
	await _expect_grid(-1, 130351, 1, "middle deck only")
	await _expect_grid(0, counts[0], 1, "middle deck phase")
	world.move(world.get_up() * (60000.0 - world.get_height()))
	await _expect_grid(-1, 0, 0, "orbit")
	world.place(&"home", 7.215, -177.36, 1500.0)
	await _expect_grid(-1, 130351, 2, "orbit return")
	print("4 px grid: ", effect.get_cloud_grid_stats(), " phases: ", counts)
	world.cloud_quality = 2
	await _expect_grid(-1, 0, 0, "Medium")
	if effect.get_cloud_grid_stats().allocated_bytes != 0:
		push_error("Volume history was not released on leaving High")
		failed = true
	world.cloud_quality = 3
	await _expect_grid(-1, 130351, 2, "High restored")
	root.content_scale_size = Vector2i(1271, 723)
	await _expect_grid(-1, 319 * 182, 2, "resize")
	await _expect_grid(0, 160 * 91, 2, "partial first phase")
	await _expect_grid(1, 159 * 91, 2, "partial second phase")


# Freeze the clock. Match focal lengths at 720 and 736 pixels, so the same
# scene rays land eight rows apart. A change in volume pitch between these
# sizes used to shift whole patches of the middle bank during a pan.
func _check_shared_grid() -> void:
	var mode := root.content_scale_mode
	var size := root.content_scale_size
	var scale := root.scaling_3d_scale
	var fov := camera.fov
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_VIEWPORT
	root.scaling_3d_scale = 1.0
	world.cloud_quality = 3
	world.place(&"home", 7.215, -177.36, 1000.0)
	world.move(world.get_up() * (3710.0 - world.get_height()))
	world.time_days = 3060.2 / 86400.0
	var start := Basis(Vector3.UP, 0.7) * Basis(Vector3.RIGHT, deg_to_rad(-6.0))
	var focal := 360.0 / tan(deg_to_rad(31.0))
	var reference: Array[Image] = []
	var shifts := [0, 4, 8, 12, 16]
	for h: int in [720, 736]:
		root.content_scale_size = Vector2i(1280, h)
		camera.fov = rad_to_deg(2.0 * atan(0.5 * h / focal))
		camera.basis = start
		for frame in 80:
			await RenderingServer.frame_post_draw
		for j in shifts.size():
			camera.basis = start * Basis(Vector3.UP, atan(shifts[j] / focal))
			var picture := await _shadow_view(false)
			var crop := picture.get_region(Rect2i(592, h / 2 - 88, 256, 96))
			if h == 720:
				reference.append(crop)
				continue
			var error := 0.0
			for y in crop.get_height():
				for x in crop.get_width():
					error += absf(crop.get_pixel(x, y).get_luminance() - reference[j].get_pixel(x, y).get_luminance())
			error *= 255.0 / (crop.get_width() * crop.get_height())
			print("Matched grid, pan ", shifts[j], " px: mean difference ", snappedf(error, 0.001))
			if error > 0.45:
				push_error("Changing viewport height changed the volume grid")
				failed = true
	# Partial tiles must not read beyond the last node. Add a border of one
	# full tile and check the same rays at the old right and bottom edges.
	var odd: Image
	for pad: int in [0, 16]:
		root.content_scale_size = Vector2i(1271, 723) + Vector2i.ONE * pad * 2
		camera.fov = rad_to_deg(2.0 * atan((361.5 + pad) / focal))
		var picture := await _shadow_view(false)
		if picture.get_size() != root.content_scale_size:
			push_error("Did not obtain the requested partial tile viewport")
			failed = true
			break
		if pad == 0:
			odd = picture
			continue
		var mismatches := 0
		for edge: Rect2i in [Rect2i(1264, 0, 7, 723), Rect2i(0, 720, 1264, 3)]:
			for y in range(edge.position.y, edge.end.y):
				for x in range(edge.position.x, edge.end.x):
					if absf(odd.get_pixel(x, y).get_luminance() - picture.get_pixel(x + pad, y + pad).get_luminance()) > 0.05:
						mismatches += 1
		print("Partial right and bottom tiles: ", mismatches, " changed samples")
		if mismatches > 30:
			push_error("Partial volume tile differs from the same tile in a larger viewport")
			failed = true
	await _pan_score()
	await _check_interleaving()
	root.content_scale_size = size
	root.content_scale_mode = mode
	root.scaling_3d_scale = scale
	camera.fov = fov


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
	await _check_daylight()
	await _check_jet()
	if "grid" in OS.get_cmdline_user_args():
		await _check_shared_grid()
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
