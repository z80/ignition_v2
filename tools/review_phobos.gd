extends SceneTree
## godot --path game --windowed --resolution 1280x720 --audio-driver Dummy --script ../tools/review_phobos.gd -- phobos-p3
## Add `profiles` after a fresh sheet name to compare crater depths and palettes.
## Add `rim` to inspect the bowl and its silhouette from several directions.
## For just the descent measurements run headless with `-- survey`.

const TILE := Vector2i(960, 540)
var sheet: Image


func _initialize() -> void:
	_run.call_deferred()


func _survey() -> void:
	var world := IgnWorldView.new()
	world.system = load("res://bodies/home_system.tres")
	root.add_child(world)
	world.place(&"phobos", 25.0, -52.0, 4.0)
	var start := world.get_point(25.0, -52.0)
	var last := start
	var length := 0.0
	var steepest := 0.0
	for i in range(1, 311):
		var next := world.get_point(25.0 - i * 0.1, -52.0)
		var distance := next.distance_to(last)
		var rise := world.get_height_of(next) - world.get_height_of(last)
		steepest = maxf(steepest, rad_to_deg(asin(absf(rise) / distance)))
		length += distance
		last = next
	print("Rubble Sea to Stickney at 52° W: %.0f m route, %.0f m drop, steepest sample %.1f°" % [
		length, world.get_height_of(start) - world.get_height_of(last), steepest])
	_survey_rim(world)
	world.free()


func _survey_rim(world: IgnWorldView) -> void:
	# Profiles every 5 degrees, with 20 m spacing along the reference sphere.
	var stamp := world.get_body_def().terrain.stamps[0]
	var radius := world.get_body_def().radius_km * 1000.0
	var up := Vector3.RIGHT.rotated(Vector3.BACK, deg_to_rad(stamp.latitude)).rotated(Vector3.UP, deg_to_rad(stamp.longitude))
	var east := Vector3.UP.cross(up).normalized()
	var slopes := PackedFloat64Array()
	for bearing in range(0, 360, 5):
		var outward := east.rotated(up, deg_to_rad(bearing))
		var previous := Vector3.ZERO
		for metres in range(600, 2701, 20):
			var ray := up * cos(metres / radius) + outward * sin(metres / radius)
			var point := world.get_point(rad_to_deg(asin(ray.y)), rad_to_deg(atan2(-ray.z, ray.x)))
			if metres > 600:
				var rise := world.get_height_of(point) - world.get_height_of(previous)
				slopes.append(rad_to_deg(asin(absf(rise) / point.distance_to(previous))))
			previous = point
	slopes.sort()
	print("Radial slopes across walls and apron: 95th percentile %.1f°, maximum %.1f°" % [
		slopes[floori(slopes.size() * 0.95)], slopes[-1]])
	print("West rim height above floor: %.1f m" % [world.get_height_of(world.get_point(-6, -78)) - world.get_height_of(world.get_point(-6, -52))])


func _capture(explorer, place: Dictionary, slot: int) -> void:
	explorer.go_to(place)
	var world: IgnWorldView = explorer.world
	print(place.name, ": sun %.1f°, altitude %.1f m" % [world.get_sun_elevation(), world.get_height_above_ground()])
	var start := Time.get_ticks_msec()
	var frames := 0
	while frames < 60 or Time.get_ticks_msec() - start < 3000:
		await RenderingServer.frame_post_draw
		frames += 1
	var picture := root.get_texture().get_image()
	picture.convert(Image.FORMAT_RGB8)
	picture.resize(TILE.x, TILE.y, Image.INTERPOLATE_LANCZOS)
	var columns := roundi(float(sheet.get_width()) / TILE.x)
	var offset := Vector2i(slot % columns, floori(float(slot) / columns)) * TILE
	sheet.blit_rect(picture, Rect2i(Vector2i.ZERO, TILE), offset)


func _scene(variant: int) -> Node:
	var scene: Node = load("res://world/first_planet.tscn").instantiate()
	var world: IgnWorldView = scene.get_node("World")
	if variant != 1:
		world.system = world.system.duplicate(true)
		for body in world.system.bodies:
			if body.id != &"phobos":
				continue
			var terrain := body.terrain
			terrain.stamps[0].height *= 0.7 if variant == 0 else 1.2
			if variant == 0:
				terrain.dry_color = Color(0.29, 0.27, 0.28)
			else:
				terrain.ground_color = Color(0.34, 0.24, 0.19)
	root.add_child(scene)
	scene.get_node("Screen").hide()
	return scene


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() == 1 and args[0] == "survey":
		_survey()
		quit()
		return
	if args.is_empty() or not args[0].is_valid_filename() or DisplayServer.get_name() == "headless":
		push_error("Run with graphics and one comparison name after --")
		quit(1)
		return
	var path := ProjectSettings.globalize_path("res://../docs/images/%s.jpg" % args[0]).simplify_path()
	if FileAccess.file_exists(path):
		push_error("Choose a new comparison name: " + path)
		quit(1)
		return
	var compare := args.size() > 1 and args[1] == "profiles"
	sheet = Image.create_empty(TILE.x * (3 if compare else 2), TILE.y * 3, false, Image.FORMAT_RGB8)
	if compare:
		for row in 3:
			var scene := _scene(row)
			var explorer = scene.get_node("Explorer")
			var orbit: Dictionary = explorer.MARS_VIEWS[5].duplicate()
			# The rim itself moves between profiles. Keep the orbital camera fixed relative to the centre.
			explorer.go_to(orbit)
			orbit.seconds = 1980.0
			orbit.height += 5350.0 - explorer.world.get_height()
			await _capture(explorer, orbit, row * 3)
			orbit.seconds = 3000.0
			await _capture(explorer, orbit, row * 3 + 1)
			await _capture(explorer, explorer.MARS_VIEWS[8], row * 3 + 2)
			scene.queue_free()
			await process_frame
	elif args.size() > 1 and args[1] == "rim":
		var scene := _scene(1)
		var explorer = scene.get_node("Explorer")
		var orbit: Dictionary = explorer.MARS_VIEWS[5].duplicate()
		var views := [
			[-6, -52, 5050, 2260], [-6, -52, 5050, 3960],
			[13, -34, 5400, 2400], [-18, -36, 5400, 2400],
			[-6, -14, 5400, 2330], [-6, -87, 5400, 3910],
		]
		for slot in views.size():
			var view: Array = views[slot]
			orbit.latitude = view[0]
			orbit.longitude = view[1]
			orbit.seconds = view[3]
			explorer.go_to(orbit)
			orbit.height += view[2] - explorer.world.get_height()
			await _capture(explorer, orbit, slot)
		scene.queue_free()
		await process_frame
	else:
		var scene := _scene(1)
		var explorer = scene.get_node("Explorer")
		var overhead: Dictionary = explorer.MARS_VIEWS[5].duplicate()
		overhead.seconds = 3000.0
		var rim := {"name": "Inner impact", "body": "phobos", "latitude": -14.0, "longitude": -67.0,
			"height": 380.0, "seconds": 3650.0, "look": "", "heading": 30.0, "pitch": -32.0}
		await _capture(explorer, explorer.MARS_VIEWS[5], 0)
		await _capture(explorer, overhead, 1)
		await _capture(explorer, explorer.MARS_VIEWS[6], 2)
		await _capture(explorer, explorer.MARS_VIEWS[7], 3)
		await _capture(explorer, rim, 4)
		await _capture(explorer, explorer.MARS_VIEWS[8], 5)
		scene.queue_free()
		await process_frame
	var result := sheet.save_jpg(path, 0.95)
	print(path, ": ", error_string(result))
	quit(0 if result == OK else 1)
