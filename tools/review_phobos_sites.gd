extends SceneTree
## godot --path game --windowed --resolution 1280x720 --audio-driver Dummy --script ../tools/review_phobos_sites.gd -- phobos-p52

const TILE := Vector2i(900, 506)
var sheet: Image


func _initialize() -> void:
	_run.call_deferred()


func _capture(explorer, view: Dictionary, index: int) -> void:
	explorer.go_to(view)
	print(view.name, " sun ", explorer.world.get_sun_elevation())
	var start := Time.get_ticks_msec()
	var frames := 0
	while frames < 60 or Time.get_ticks_msec() - start < 3500:
		await RenderingServer.frame_post_draw
		frames += 1
	var picture := root.get_texture().get_image()
	picture.convert(Image.FORMAT_RGB8)
	picture.resize(TILE.x, TILE.y, Image.INTERPOLATE_LANCZOS)
	sheet.blit_rect(picture, Rect2i(Vector2i.ZERO, TILE), Vector2i(index % 2, floori(index / 2.0)) * TILE)


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or not args[0].is_valid_filename() or DisplayServer.get_name() == "headless":
		push_error("Run with graphics and a new comparison name after --")
		quit(1)
		return
	var path := ProjectSettings.globalize_path("res://../docs/images/%s.jpg" % args[0]).simplify_path()
	if FileAccess.file_exists(path):
		push_error("Choose a new name: " + path)
		quit(1)
		return
	var scene: Node = load("res://world/first_planet.tscn").instantiate()
	root.add_child(scene)
	scene.get_node("Screen").hide()
	var explorer = scene.get_node("Explorer")
	var views: Array[Dictionary] = [
		{"name": "Monolith from above", "body": "phobos", "latitude": 27.850384, "longitude": -67.06894,
			"height": 93.0, "seconds": 2680.0, "look": "", "heading": 134.54, "pitch": -26.04, "fov": 58.0},
	]
	views.append_array(explorer.PHOBOS_SITES.slice(0, 6))
	# Height is relative to the upper surface. Here the camera is 1.7 m above the sheltered slope.
	views.append({"name": "Under the shelf", "body": "phobos", "latitude": -1.999947, "longitude": -44.41612,
		"height": -20.771, "seconds": 4180.0, "look": "", "heading": 90.0, "pitch": 12.0, "fov": 76.0})
	sheet = Image.create_empty(2 * TILE.x, ceili(views.size() / 2.0) * TILE.y, false, Image.FORMAT_RGB8)
	for i in views.size():
		await _capture(explorer, views[i], i)
	var result := sheet.save_jpg(path, 0.95)
	print(path, ": ", error_string(result))
	scene.queue_free()
	await process_frame
	quit(0 if result == OK else 1)
