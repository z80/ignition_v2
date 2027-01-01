extends SceneTree
## godot --path game --windowed --resolution 1280x720 --audio-driver Dummy --script ../tools/review_outcrops.gd -- outcrops-p51
## Use -- survey headless for radial ground and clearance checks.

const TILE := Vector2i(900, 506)
const MOONS := [&"phobos", &"deimos"]
var sheet := Image.create_empty(2 * TILE.x, 3 * TILE.y, false, Image.FORMAT_RGB8)


func _initialize() -> void:
	_run.call_deferred()


func _survey() -> void:
	var world := IgnWorldView.new()
	world.system = load("res://bodies/home_system.tres")
	root.add_child(world)
	var bare := world.system.duplicate(true) as IgnSystemDef
	for body in bare.bodies:
		if body.terrain:
			for stamp in body.terrain.stamps:
				if stamp.kind == 15:
					stamp.enabled = false
	for moon in MOONS:
		world.system = load("res://bodies/home_system.tres")
		world.place(moon, 0, 0, 1.7)
		var body := world.get_body_def()
		var site := body.terrain.get_placed(body.radius_km).filter(func(item): return item.kind == 15)[0] as Dictionary
		world.place(moon, site.latitude, site.longitude, 5.0)
		var top := world.get_height() - 5.0
		print(moon, " ", site, " top ", top, " ray ", world.look_for_ground(Vector3.ZERO, Vector3.DOWN))
		world.system = bare
		world.place(moon, site.latitude, site.longitude, 0.0)
		print("Exposed at centre: %.2f m. Host relief at 35 m (E, N, W, S):" % (top - world.get_height()))
		for direction in [Vector3.RIGHT, Vector3.FORWARD, Vector3.LEFT, Vector3.BACK]:
			print(world.get_ground(direction * 35.0))
	world.free()


func _capture(explorer, site: Dictionary, moon: StringName, column: int, row: int) -> void:
	var world: IgnWorldView = explorer.world
	var side: Vector3 = [Vector3(31, 0, 47), Vector3(42, 0, -24), Vector3(16, 0, 21)][row]
	var height: float = [53.0, 1.7, 2.8][row]
	var seconds: float = [730.0, 220.0][column]
	if row == 2 and moon == &"deimos":
		# On Deimos the downhill toe is to the north-west, unlike the Phobos site.
		side = Vector3(-26, 0, -12)
		seconds = 5950.0
	world.place(moon, site.latitude, site.longitude, 0.0)
	var at := world.get_place(side)
	var view := {"body": String(moon), "latitude": at.x, "longitude": at.y, "height": height,
		"seconds": seconds, "look": "", "heading": 0.0, "pitch": 0.0, "fov": 58.0}
	explorer.go_to(view)
	var aim := world.get_point(site.latitude, site.longitude)
	aim.y -= [9.0, 4.0][column]
	var ahead := aim.normalized()
	view.heading = rad_to_deg(atan2(-ahead.z, ahead.x))
	view.pitch = rad_to_deg(asin(ahead.y))
	if row == 1:
		view = explorer.OUTCROP_VIEWS[column]
	explorer.go_to(view)
	print(view, " sun ", world.get_sun_elevation())
	var start := Time.get_ticks_msec()
	var frames := 0
	while frames < 60 or Time.get_ticks_msec() - start < 3500:
		await RenderingServer.frame_post_draw
		frames += 1
	var picture := root.get_texture().get_image()
	picture.convert(Image.FORMAT_RGB8)
	picture.resize(TILE.x, TILE.y, Image.INTERPOLATE_LANCZOS)
	sheet.blit_rect(picture, Rect2i(Vector2i.ZERO, TILE), Vector2i(column, row) * TILE)


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() == 1 and args[0] == "survey":
		_survey()
		quit()
		return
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
	var world: IgnWorldView = explorer.world
	for column in MOONS.size():
		var moon: StringName = MOONS[column]
		world.place(moon, 0, 0, 1.7)
		var body := world.get_body_def()
		var site := body.terrain.get_placed(body.radius_km).filter(func(item): return item.kind == 15)[0] as Dictionary
		for row in 3:
			await _capture(explorer, site, moon, column, row)
	var result := sheet.save_jpg(path, 0.95)
	print(path, ": ", error_string(result))
	scene.queue_free()
	await process_frame
	quit(0 if result == OK else 1)
