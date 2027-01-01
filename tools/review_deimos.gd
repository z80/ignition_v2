extends SceneTree
## godot --path game --windowed --resolution 1280x720 --audio-driver Dummy --script ../tools/review_deimos.gd -- deimos-p4
## Append `sites`, `palettes`, `lookouts` or `pair` after a fresh sheet name, or use `-- survey` headless.

const TILE := Vector2i(960, 540)
var sheet: Image


func _initialize() -> void:
	_run.call_deferred()


func _route(world: IgnWorldView, stops: Array) -> void:
	var start := world.get_point(stops[0].x, stops[0].y)
	var previous := start
	var distance := 0.0
	var steepest := 0.0
	var steep_at := Vector2.ZERO
	for k in range(1, stops.size()):
		var a: Vector2 = stops[k - 1]
		var b: Vector2 = stops[k]
		var count := ceili(a.distance_to(b) * 10.0)
		for i in range(1, count + 1):
			var site := a.lerp(b, float(i) / count)
			var point := world.get_point(site.x, site.y)
			var step := point.distance_to(previous)
			var rise := world.get_height_of(point) - world.get_height_of(previous)
			var angle := rad_to_deg(asin(absf(rise) / step))
			if angle > steepest:
				steepest = angle
				steep_at = site
			distance += step
			previous = point
	print(stops, ": %.0f m, gain %.0f m, steepest %.1f° at " % [distance, world.get_height_of(previous) - world.get_height_of(start), steepest], steep_at)


func _survey() -> void:
	var world := IgnWorldView.new()
	world.system = load("res://bodies/home_system.tres")
	root.add_child(world)
	world.place(&"deimos", 30.0, 106.0, 1.7)
	var start := Vector2(30, 106)
	var end := Vector2(27, 137)
	_route(world, [start, end])
	for lat in range(35, 51, 3):
		_route(world, [start, Vector2(lat, 127), Vector2(lat, 138), end])
	for site in world.get_body_def().terrain.stamps:
		var level := world.get_height_of(world.get_point(site.latitude, site.longitude))
		var edge := PackedInt32Array()
		for i in 8:
			var angle := TAU * i / 8.0
			var span := rad_to_deg(site.size / 2500.0)
			var point := world.get_point(site.latitude + span * sin(angle), site.longitude + span * cos(angle) / cos(deg_to_rad(site.latitude)))
			edge.append(roundi(world.get_height_of(point) - level))
		print(site.resource_name, " centre %.1f m, rim above centre " % level, edge)
	world.free()


func _capture(explorer, place: Dictionary, slot: int) -> void:
	explorer.go_to(place)
	var world: IgnWorldView = explorer.world
	print(place.name, ": sun %.2f°, datum %.1f m, light " % [world.get_sun_elevation(), world.get_height()], world.get_direction(&"sun"))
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


func _scene(variant: int) -> Node:
	var scene: Node = load("res://world/first_planet.tscn").instantiate()
	var world: IgnWorldView = scene.get_node("World")
	if variant != 1:
		world.system = world.system.duplicate(true)
		for body in world.system.bodies:
			if body.id != &"deimos":
				continue
			if variant == 0:
				body.terrain.ground_color = Color(0.47, 0.45, 0.43)
				body.terrain.dry_color = Color(0.55, 0.525, 0.50)
			else:
				body.terrain.ground_color = Color(0.39, 0.327, 0.388)
				body.terrain.dry_color = Color(0.50, 0.414, 0.392)
	root.add_child(scene)
	scene.get_node("Screen").hide()
	return scene


func _width(explorer, view: Dictionary) -> float:
	explorer.go_to(view)
	var world: IgnWorldView = explorer.world
	var left := INF
	var right := -INF
	for lat in range(-80, 81, 4):
		for lon in range(-180, 180, 4):
			var x: float = explorer.unproject_position(world.get_point(lat, lon)).x
			left = minf(left, x)
			right = maxf(right, x)
	return right - left


func _match_light(explorer, reference: Dictionary, target: Dictionary) -> void:
	# Same latitude. Find the matching morning hour angle on the other moon.
	var world: IgnWorldView = explorer.world
	explorer.go_to(reference)
	var sun := world.get_direction(&"sun")
	explorer.go_to(target)
	var low: float = target.seconds - 450.0
	var high: float = target.seconds + 450.0
	for i in 16:
		target.seconds = (low + high) * 0.5
		world.time_days = target.seconds / 86400.0
		if world.get_direction(&"sun").x > sun.x:
			low = target.seconds
		else:
			high = target.seconds
	print("Sun direction mismatch %.3f° at %.1f s" % [rad_to_deg(world.get_direction(&"sun").angle_to(sun)), target.seconds])


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() == 1 and args[0] == "survey":
		_survey()
		quit()
		return
	if args.is_empty() or not args[0].is_valid_filename() or DisplayServer.get_name() == "headless":
		push_error("Use graphics and a new sheet name after --")
		quit(1)
		return
	var path := ProjectSettings.globalize_path("res://../docs/images/%s.jpg" % args[0]).simplify_path()
	if FileAccess.file_exists(path):
		push_error("Choose a new sheet name: " + path)
		quit(1)
		return
	var mode := args[1] if args.size() > 1 else "views"
	var rows := 4 if mode == "sites" else 3
	sheet = Image.create_empty(TILE.x * 2, TILE.y * rows, false, Image.FORMAT_RGB8)
	if mode == "palettes":
		for row in 3:
			var scene := _scene(row)
			var explorer = scene.get_node("Explorer")
			await _capture(explorer, explorer.DEIMOS_VIEWS[0], row * 2)
			await _capture(explorer, explorer.DEIMOS_VIEWS[3], row * 2 + 1)
			scene.queue_free()
			await process_frame
	else:
		var scene := _scene(1)
		var explorer = scene.get_node("Explorer")
		var views: Array = explorer.DEIMOS_SITES if mode == "sites" else explorer.DEIMOS_VIEWS
		if mode == "pair":
			var first: Dictionary = explorer.MARS_VIEWS[5]
			var second: Dictionary = views[0].duplicate()
			_match_light(explorer, first, second)
			var width := _width(explorer, first)
			for i in 7:
				var ratio := _width(explorer, second) / width
				if absf(ratio - 1.0) < 0.0005:
					break
				second.height += (ratio - 1.0) * explorer.world.get_distance(&"deimos")
			print("Projected widths: %.1f and %.1f px" % [width, _width(explorer, second)])
			await _capture(explorer, first, 0)
			await _capture(explorer, second, 1)
			var grey := sheet.get_region(Rect2i(0, 0, TILE.x * 2, TILE.y))
			grey.convert(Image.FORMAT_L8)
			grey.convert(Image.FORMAT_RGB8)
			sheet.blit_rect(grey, Rect2i(Vector2i.ZERO, grey.get_size()), Vector2i(0, TILE.y))
			var phobos: Dictionary = views[1].duplicate()
			phobos.merge({"name": "Phobos on foot", "body": "phobos", "longitude": -52.0, "seconds": 2750.0}, true)
			_match_light(explorer, views[1], phobos)
			await _capture(explorer, phobos, 4)
			await _capture(explorer, views[1], 5)
		elif mode == "lookouts":
			var outlook: Dictionary = views[5].duplicate()
			var options := [
				[27, 131, 1.7, 195, -22], [32, 134, 1.7, 155, -16],
				[35, 138, 1.7, 135, -12], [25, 134, 1.7, 224, -17],
				[27, 137, 75, 190, -10], [27, 137, 180, 190, -12],
			]
			for i in options.size():
				var option: Array = options[i]
				outlook.latitude = option[0]
				outlook.longitude = option[1]
				outlook.height = option[2]
				outlook.heading = option[3]
				outlook.pitch = option[4]
				await _capture(explorer, outlook, i)
		else:
			for i in views.size():
				await _capture(explorer, views[i], i)
		scene.queue_free()
		await process_frame
	var result := sheet.save_jpg(path, 0.95)
	print(path, ": ", error_string(result))
	quit(0 if result == OK else 1)
