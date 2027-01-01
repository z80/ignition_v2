extends SceneTree
## Forward+ comparison sheet, run from the repository root:
## godot --path game --windowed --resolution 1280x720 --audio-driver Dummy --script ../tools/review_mars_moons.gd -- mars-moons-p1
## Pass a new name for each review to preserve previous comparisons.
## Add `match` after the name for flight (left) and map (right) with matching poses.

const TILE := Vector2i(960, 540)
var sheet := Image.create_empty(TILE.x * 2, TILE.y * 3, false, Image.FORMAT_RGB8)


func _initialize() -> void:
	_review.call_deferred()


func _capture(slot: int) -> void:
	# Allow background terrain jobs and map textures to finish before reading the viewport.
	var start := Time.get_ticks_msec()
	var frames := 0
	while frames < 60 or Time.get_ticks_msec() - start < 3000:
		await RenderingServer.frame_post_draw
		frames += 1
	var picture := root.get_texture().get_image()
	picture.convert(Image.FORMAT_RGB8)
	picture.resize(TILE.x, TILE.y, Image.INTERPOLATE_LANCZOS)
	var offset := Vector2i(slot % 2, floori(slot / 2.0)) * TILE
	sheet.blit_rect(picture, Rect2i(Vector2i.ZERO, TILE), offset)


func _review() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty() or not args[0].is_valid_filename() or DisplayServer.get_name() == "headless":
		push_error("Run with graphics and one comparison name after --")
		quit(1)
		return
	var path := ProjectSettings.globalize_path("res://../docs/images/%s.jpg" % args[0]).simplify_path()
	if FileAccess.file_exists(path):
		push_error("Choose a new comparison name: " + path)
		quit(1)
		return
	var scene: Node = load("res://world/first_planet.tscn").instantiate()
	root.add_child(scene)
	var explorer = scene.get_node("Explorer")
	var world: IgnWorldView = scene.get_node("World")
	scene.get_node("Screen").hide()
	if args.size() == 2 and args[1] == "match":
		await _compare(scene, world, explorer, path)
		return
	for i in 5: # Original pair of views per moon plus dusk on Mars.
		var place: Dictionary = explorer.MARS_VIEWS[i]
		explorer.go_to(place)
		print("%s: sunlight %.2f°, height %.1f m" % [place.name, world.get_sun_elevation(), world.get_height_above_ground()])
		await _capture(0 if i == 0 else i + 1)
		if i == 0:
			# Catch the local sunset extinguishing the distant moons. Compare their centres
			# with nearby sky, sampling the actual projected locations rather than fixed pixels.
			for id: StringName in [&"phobos", &"deimos"]:
				var point: Vector2 = explorer.unproject_position(world.get_direction(id))
				var pixel := Vector2i(point * Vector2(TILE) / root.get_visible_rect().size)
				if not Rect2i(Vector2i(16, 0), TILE - Vector2i(32, 0)).has_point(pixel):
					push_error("Outside dusk view: " + String(id))
					quit(1)
					return
				var disk := sheet.get_pixelv(pixel).get_luminance()
				var sky := sheet.get_pixelv(pixel + Vector2i(16, 0)).get_luminance()
				print(id, ": disk ", disk, ", sky ", sky)
				if disk < sky + 0.06:
					push_error("Moon lost at dusk: " + String(id))
					quit(1)
					return
	var pilot = load("res://vessels/pilot.gd").new()
	scene.add_child(pilot)
	var map = load("res://vessels/flight_map.gd").new()
	map.world = world
	map.pilot = pilot
	scene.add_child(map)
	world.time_days = 0.0
	map.toggle()
	map._focus = &"rust"
	map._distance = 1.85
	map._yaw = -0.45
	map._pitch = -0.85
	await _capture(1)
	var result := sheet.save_jpg(path, 0.95)
	print(path, ": ", error_string(result))
	scene.queue_free()
	await process_frame
	quit(0 if result == OK else 1)


func _compare(scene: Node, world: IgnWorldView, explorer: Camera3D, path: String) -> void:
	sheet = Image.create_empty(TILE.x * 2, TILE.y * 2, false, Image.FORMAT_RGB8)
	var views: Array = explorer.get_script().get_script_constant_map()["MARS_VIEWS"]
	var poses: Array[Transform3D] = []
	var space := IgnStarSystem.create(world.system)
	var fov := explorer.fov
	var system := world.system
	for row in 2:
		var place: Dictionary = views[1 + 2 * row]
		explorer.call("go_to", place)
		var id := StringName(place.body)
		var spin := Basis(space.get_orientation(id, place.seconds))
		var rotation := Basis(Vector3.UP, deg_to_rad(place.longitude)) * Basis(Vector3.BACK, deg_to_rad(place.latitude - 90.0)) * Basis(Vector3.UP, PI / 2.0)
		var axes := spin * rotation
		poses.append(Transform3D(axes * explorer.basis, axes.y * world.get_distance(id) * 0.001))
		await _capture(2 * row)
		# Both sides of the 3-pixel radius switch, then back out. A black centre
		# indicates a missing far mesh, a reversed face or a gap in the hand-off.
		var radius: float = world.get_body_def().radius_km * 1000.0
		var scale := 0.5 * root.get_visible_rect().size.y / tan(deg_to_rad(fov * 0.5))
		for pixels: float in [5.0, 3.1, 2.9, 2.4, 3.1, 5.0]:
			world.place(id, place.latitude, place.longitude, radius * (scale / pixels - 1.0))
			for frame in 10:
				await RenderingServer.frame_post_draw
			var picture := root.get_texture().get_image()
			var centre := Vector2i(Vector2(picture.get_size()) * 0.5)
			var peak := 0.0
			for x in range(-1, 2):
				for y in range(-1, 2):
					peak = maxf(peak, picture.get_pixelv(centre + Vector2i(x, y)).get_luminance())
			print(id, " radius ", pixels, " px, peak ", peak)
			if peak < 0.05:
				push_error("Lost " + String(id) + " at the terrain switch")
				quit(1)
				return
	scene.queue_free()
	await process_frame
	var map := IgnSpaceView.new()
	map.system = system
	map.km_per_unit = 1.0
	map.orbit_width = 0.0
	root.add_child(map)
	var camera := Camera3D.new()
	camera.fov = fov
	camera.environment = Environment.new()
	camera.environment.background_mode = Environment.BG_COLOR
	camera.environment.background_color = Color.BLACK
	root.add_child(camera)
	for row in 2:
		var place: Dictionary = views[1 + 2 * row]
		map.focus = StringName(place.body)
		map.time_days = place.seconds / 86400.0
		camera.transform = poses[row]
		await _capture(2 * row + 1)
	var result := sheet.save_jpg(path, 0.95)
	print(path, ": ", error_string(result))
	quit(0 if result == OK else 1)
