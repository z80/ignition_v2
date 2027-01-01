extends SceneTree
## Forward+ comparison sheet, run from the repository root:
## godot --path game --windowed --resolution 1280x720 --audio-driver Dummy --script ../tools/review_mars_moons.gd -- mars-moons-p1
## Pass a new name for each review to preserve previous comparisons.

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
	if args.size() != 1 or not args[0].is_valid_filename() or DisplayServer.get_name() == "headless":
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
	for i in explorer.MARS_VIEWS.size():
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
