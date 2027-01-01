extends SceneTree
## Forward+ at 1280x720, --script ../tools/review_moon_sites.gd -- phobos|deimos|lookouts fresh-name
## Rows are sites; adjacent pairs show P5.1 / current from orbit, approach, low pass and on foot.

const TILE := Vector2i(640, 360)
const HOME := preload("res://bodies/home_system.tres")
const SITES := {
	"phobos": [
		[29.2, -68.6, 3990, 10, 130, 31],
		[-1.8, -61.6, 2800, -145, 82, 8],
		[-12.54, 31.64, 1250, 149, 100, 13],
		[-2, -44, 4030, -40, 82, 9],
	],
	"deimos": [
		[29.6, 89.9, 1610, -171, 165, 14],
		[24.1, 116.85, 4880, 31, 87, 10],
		[-17.667, 78.1479, 2750, 122, 46, 1],
		[-17.9224, 8.7126, 12940, 20, 52, 0],
	],
}


func _initialize() -> void:
	_run.call_deferred()


func _baseline(moon: String) -> IgnSystemDef:
	var system := HOME.duplicate(true) as IgnSystemDef
	for body in system.bodies:
		if String(body.id) != moon:
			continue
		for stamp in body.terrain.stamps:
			if (stamp.kind == 15 and stamp.seed != 427) or stamp.resource_name == "The Buried Crater":
				stamp.enabled = false
		for path in body.terrain.paths:
			if path.resource_name.begins_with("The Chasm"):
				path.enabled = false
		body.terrain.things = body.terrain.things.filter(func(rule): return rule.id != &"phobos_talus")
	return system


func _view(explorer, moon: String, site: Array, level: int) -> Dictionary:
	var world: IgnWorldView = explorer.world
	world.place(moon, site[0], site[1], 0.0)
	var ahead := Vector3.RIGHT.rotated(Vector3.UP, deg_to_rad(site[3]))
	var distance: float = [0, 3.5 * site[4], 1.3 * site[4], site[4]][level]
	var at := world.get_place(-ahead * distance)
	var height: float = [world.get_body_def().radius_km * 1400.0, distance * 0.91, distance * 0.31, 1.7][level]
	var view := {"body": moon, "latitude": at.x, "longitude": at.y, "height": height,
		"seconds": site[2], "look": moon if level == 0 else "", "heading": site[3], "pitch": 0.0, "fov": 62.0}
	explorer.go_to(view)
	if level != 0:
		var aim := world.get_point(site[0], site[1])
		aim.y -= site[5]
		view.heading = rad_to_deg(atan2(-aim.z, aim.x))
		view.pitch = rad_to_deg(asin(aim.normalized().y))
	return view


func _scale(scene: Node, explorer, lander: bool) -> void:
	var world: IgnWorldView = explorer.world
	var ahead: Vector3 = (-explorer.basis.z).slide(Vector3.UP).normalized()
	var right := ahead.cross(Vector3.UP)
	var figure = load("res://world/residents/figure.gd")
	var person: Node3D = figure.make("Lin", true)
	scene.add_child(person)
	person.position = world.get_ground(ahead * 8.0 + right * 3.5)
	person.basis = Basis.looking_at(-ahead, world.get_vertical(person.position))
	figure.get_player(person).play(&"idle")
	if not lander:
		return
	# Use Robin's own flight stage and deployed legs, at native scale, not a launch stack.
	var ship = load("res://vessels/robin.tscn").instantiate()
	ship.get_node("LanderCabin/TankMedium/EngineSmall/Interstage").free()
	ship.get_node("LanderCabin").position = Vector3.ZERO
	ship.legs_out = true
	for leg in ship.find_children("*", "LegModule", true, false):
		leg.put(true)
	ship.world = world
	ship.set_process(false)
	ship.set_physics_process(false)
	scene.add_child(ship)
	var ground := world.get_ground(ahead * 12.0 - right * 7.7)
	var along := world.get_ground(ground + ahead * 2.0) - world.get_ground(ground - ahead * 2.0)
	var across := world.get_ground(ground + right * 2.0) - world.get_ground(ground - right * 2.0)
	var up := across.cross(along).normalized()
	var turn := Basis.looking_at(ahead, up)
	ship.put(Transform3D(turn, ground - turn * ship.lowest))
	print("Robin foot ", ship.lowest, " grade ", rad_to_deg(up.angle_to(Vector3.UP)))


func _capture(sheet: Image, slot: Vector2i, size: Vector2i) -> void:
	var start := Time.get_ticks_msec()
	var frames := 0
	while frames < 40 or Time.get_ticks_msec() - start < 2200:
		await RenderingServer.frame_post_draw
		frames += 1
	var picture := root.get_texture().get_image()
	picture.convert(Image.FORMAT_RGB8)
	picture.resize(size.x, size.y, Image.INTERPOLATE_LANCZOS)
	sheet.blit_rect(picture, Rect2i(Vector2i.ZERO, size), slot * size)


func _lookouts() -> Image:
	# Revisit the personal marks from traverse_moons.gd at walking eye height, without HUD cues.
	var size := Vector2i(960, 540)
	var sheet := Image.create_empty(size.x * 2, size.y * 2, false, Image.FORMAT_RGB8)
	var scene: Node = load("res://world/first_planet.tscn").instantiate()
	root.add_child(scene)
	scene.get_node("Screen").hide()
	var explorer = scene.get_node("Explorer")
	var world: IgnWorldView = explorer.world
	var marks := [Vector2(28.77906, -66.43225), Vector2(27.36249, 111.1326)]
	var targets := [Vector2(29.2, -68.6), Vector2(24.1, 116.85)]
	for row in 2:
		explorer.go_to(explorer.MARS_VIEWS[5] if row == 0 else explorer.DEIMOS_VIEWS[0])
		await _capture(sheet, Vector2i(0, row), size)
		var view := {"body": "phobos" if row == 0 else "deimos", "latitude": marks[row].x,
			"longitude": marks[row].y, "height": scene.get_node("Player").eye_height, "look": "",
			"pitch": 0.0, "heading": 0.0, "seconds": 2750.0 if row == 0 else 4880.0, "fov": 65.0}
		explorer.go_to(view)
		var aim := world.get_point(targets[row].x, targets[row].y)
		view.heading = rad_to_deg(atan2(-aim.z, aim.x))
		view.pitch = rad_to_deg(asin(aim.normalized().y)) - (9 if row == 0 else 2)
		explorer.go_to(view)
		await _capture(sheet, Vector2i(1, row), size)
	scene.queue_free()
	await process_frame
	return sheet


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2 or args[0] not in ["phobos", "deimos", "lookouts"] or not args[1].is_valid_filename() or DisplayServer.get_name() == "headless":
		quit(1)
		return
	var moon := args[0]
	var path := ProjectSettings.globalize_path("res://../docs/images/%s.jpg" % args[1]).simplify_path()
	if FileAccess.file_exists(path):
		push_error("Choose a new name: " + path)
		quit(1)
		return
	var sheet := await _lookouts() if moon == "lookouts" else await _compare(moon)
	var result := sheet.save_jpg(path, 0.96)
	print(path, ": ", error_string(result))
	quit(0 if result == OK else 1)


func _compare(moon: String) -> Image:
	var sheet := Image.create_empty(TILE.x * 8, TILE.y * 4, false, Image.FORMAT_RGB8)
	var views := []
	for current in [true, false]:
		var scene: Node = load("res://world/first_planet.tscn").instantiate()
		var world: IgnWorldView = scene.get_node("World")
		if not current:
			world.system = _baseline(moon)
		root.add_child(scene)
		scene.get_node("Screen").hide()
		var explorer = scene.get_node("Explorer")
		var props := Node3D.new()
		scene.add_child(props)
		for row in 4:
			for level in 4:
				for prop in props.get_children():
					prop.free()
				if current:
					views.append(_view(explorer, moon, SITES[moon][row], level))
				var view: Dictionary = views[row * 4 + level].duplicate()
				# Same lat/lon, surface clearance, heading, pitch, lens and time in both scenes.
				explorer.go_to(view)
				if level == 3:
					_scale(props, explorer, row == 0 or (moon == "deimos" and row in [1,3]))
				var slot := Vector2i(level * 2 + int(current), row)
				await _capture(sheet, slot, TILE)
				print(moon, " ", slot, " altitude ", view.height)
		scene.queue_free()
		await process_frame
	return sheet
