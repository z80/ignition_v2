extends TestCase
## The resident on solid ground, with real physics.

var scene: Node
var world: IgnWorldView
var player: Walker


func before() -> void:
	scene = preload("res://world/first_planet.tscn").instantiate()
	tree.root.add_child(scene)
	world = scene.get_node("World")
	world.pixels_per_cell = 30.0 # Coarse far away: faster tests.
	player = scene.get_node("Player")


func after() -> void:
	for action: StringName in [&"walk_forward", &"sprint", &"jump"]:
		Input.action_release(action)
	player.leave()
	scene.free()
	Actions.activate(Actions.Set.MAP)


func test_mars_moons_explorer_shortcuts() -> void:
	var explorer = scene.get_node("Explorer")
	var normal_fov: float = explorer.fov
	var event := InputEventKey.new()
	event.pressed = true
	event.shift_pressed = true
	var bodies := [&"rust", &"phobos", &"phobos", &"deimos", &"deimos", &"phobos", &"phobos", &"phobos", &"phobos"]
	for i in bodies.size():
		event.physical_keycode = (KEY_1 + i) as Key
		explorer._unhandled_input(event)
		check_equal(world.get_reference(), bodies[i], "Shift + %d" % (i + 1))
		check_equal(world.time_warp, 0.0, "frozen for comparison")
		if i == 0:
			var phobos := world.get_direction(&"phobos")
			var deimos := world.get_direction(&"deimos")
			check(phobos.y > 0.1 and deimos.y > 0.1, "both above the Martian horizon")
			check(phobos.angle_to(deimos) < deg_to_rad(0.5 * explorer.fov), "both in the picture")
			var moment := world.time_days
			world.time_days += 60.0 / 86400.0
			check(world.get_direction(&"phobos").y < phobos.y and world.get_direction(&"deimos").y > deimos.y,
					"Phobos descends while Deimos climbs in the eastern sky")
			explorer._unhandled_input(event)
			check_equal(world.time_days, moment, "repeatable after advancing the clock")
		elif i == 2 or i == 4 or i == 8:
			check(world.get_direction(&"rust").y > 0.1, "Mars above the horizon")
			var width := 2.0 * rad_to_deg(asin(106404.0182 / world.get_distance(&"rust")))
			check_near(width, 16.7 if i == 4 else 42.5, 0.5, "Mars angular diameter")
		elif i == 6 or i == 7:
			check_near(world.get_height_above_ground(), 98.0 if i == 6 else 420.0, 0.01, "low pass or landing approach")
		else:
			check_equal(explorer.fov, normal_fov, "restore the normal lens")
			check(world.get_height_above_ground() > 3000.0, "approach from space")
	event.shift_pressed = false
	event.ctrl_pressed = true
	var heights := [2890.0, 1.7, 700.0, 965.0, 1.7, 180.0]
	for i in heights.size():
		event.physical_keycode = (KEY_1 + i) as Key
		explorer._unhandled_input(event)
		check_equal(world.get_reference(), &"deimos", "Ctrl + %d" % (i + 1))
		check_near(world.get_height_above_ground(), heights[i], 0.01, "Deimos camera clearance")
		if i >= 4:
			check(world.get_direction(&"rust").y > 0.15, "Mars above the overlook")
	event.physical_keycode = KEY_0
	for moon in [&"deimos", &"phobos"]:
		event.ctrl_pressed = moon == &"deimos"
		event.shift_pressed = moon == &"phobos"
		explorer._unhandled_input(event)
		check_equal(world.get_reference(), moon, "outcrop on " + String(moon))
		check_near(world.get_height_above_ground(), 1.7, 0.01, "outcrop at eye height")
	event.ctrl_pressed = true
	event.shift_pressed = true
	for i in explorer.PHOBOS_SITES.size():
		event.physical_keycode = (KEY_1 + i) as Key
		explorer._unhandled_input(event)
		var site: Dictionary = explorer.PHOBOS_SITES[i]
		check_equal(world.get_reference(), &"phobos", site.name)
		check_near(world.get_current_longitude(), site.longitude, 0.00001, site.name)
		check_near(world.get_height_above_ground(), site.height, 0.01, site.name)
	event.shift_pressed = false
	event.ctrl_pressed = false
	event.alt_pressed = true
	for i in explorer.DEIMOS_SITES.size():
		event.physical_keycode = (KEY_1 + i) as Key
		explorer._unhandled_input(event)
		var site: Dictionary = explorer.DEIMOS_SITES[i]
		check_equal(world.get_reference(), &"deimos", site.name)
		check_near(world.get_current_longitude(), site.longitude, 0.00001, site.name)
		check_near(world.get_height_above_ground(), site.height, 0.01, site.name)
	event.alt_pressed = false
	event.physical_keycode = KEY_1
	explorer._unhandled_input(event)
	check_equal(world.get_reference(), &"home", "plain 1 still goes to the beach")
	check_equal(explorer.fov, normal_fov, "restore the lens after the moon views")
	event.physical_keycode = KEY_0
	explorer._unhandled_input(event)
	check_near(world.get_current_latitude(), 7.4083552, 0.00001, "0 still goes to the cave")


func _stand(body: StringName, latitude: float, longitude: float) -> void:
	world.place(body, latitude, longitude, 1.7)
	player.enter(Vector3.ZERO, Vector3.FORWARD)
	for i in 2000:
		await tree.physics_frame
		if world.is_solid_near(player) and player.is_on_floor():
			break
	check(player.is_on_floor(), "stands on " + body)


func test_outcrop_footing() -> void:
	var explorer = scene.get_node("Explorer")
	for place in explorer.OUTCROP_VIEWS + explorer.PHOBOS_SITES + explorer.DEIMOS_SITES:
		if place.height != 1.7:
			continue
		await _stand(place.body, place.latitude, place.longitude)
		player.leave()


func test_mars_moons_climb_and_jetpack() -> void:
	# A surveyed uphill line on each formation. Last two values: compass heading and metres.
	# These are short climbs, not a claim that every face can be scaled on foot.
	for site: Array in [
		[&"phobos", "Monolith", 28.98004, -69.03413, 60, 10.0],
		[&"phobos", "West rockfall", -1.678064, -61.67043, 150, 5.0],
		[&"phobos", "Chasm spur", -12.65676, 31.84742, 300, 10.0],
		[&"phobos", "Shelf shoulder", -2.372237, -44.0, 0, 10.0],
		[&"deimos", "Giant", 29.01309, 90.2871, 330, 10.0],
		[&"deimos", "Dark Islands", 23.59518, 117.1678, 330, 10.0],
		[&"deimos", "Voltaire Falls", -16.805, 77.429, 300, 5.0],
		[&"deimos", "Buried rim", -18.38662, 8.43004, 30, 10.0],
	]:
		await _stand(site[0], site[2], site[3])
		player.set_heading(site[4])
		var start := player.global_position
		Input.action_press(&"walk_forward")
		for i in 720:
			await tree.physics_frame
			if (player.global_position - start).slide(Vector3.UP).length() >= site[5]:
				break
		Input.action_release(&"walk_forward")
		# In low gravity the last step over a crest can carry the walker off the surface.
		for i in 600:
			await tree.physics_frame
			if i >= 12 and player.is_on_floor() and player.velocity.length() < 0.1:
				break
		var delta := player.global_position - start
		check(delta.slide(Vector3.UP).length() >= site[5] - 0.25 and delta.y > 0.8, "%s climb: %s" % [site[1], delta])
		check(player.is_on_floor(), "%s footing after climb" % site[1])
		# Equip only the test walker. Hold through ignition, without changing normal jump tuning.
		player.has_jetpack = true
		Input.action_press(&"sprint")
		Input.action_press(&"jump")
		for i in 180:
			await tree.physics_frame
		Input.action_release(&"jump")
		Input.action_release(&"sprint")
		var gap := _above_ground()
		check(player._flies and gap > 9.0 and not player.is_on_ceiling(), "%s jetpack clearance %.2f m" % [site[1], gap])
		player.has_jetpack = false
		player.leave()


func test_phobos_shelf_shelter() -> void:
	# Start on the exposed slope. Entering on the overhang itself puts us on its roof.
	var explorer = scene.get_node("Explorer")
	explorer.go_to(explorer.PHOBOS_SITES[6])
	explorer._change_mode()
	for i in 2000:
		await tree.physics_frame
		if world.is_solid_near(player) and player.is_on_floor():
			break
	check(player.is_on_floor(), "stands below the shelf")
	var start := player.global_position
	Input.action_press(&"walk_forward")
	for i in 1600:
		await tree.physics_frame
		if player.global_position.x - start.x >= 19.5:
			break
	Input.action_release(&"walk_forward")
	var eye := player.global_position + Vector3.UP * 1.7
	var roof := world.look_for_ground(eye, Vector3.UP)
	check(player.global_position.x - start.x >= 19.5, "walks into the shelter: %s" % eye)
	check(roof > 1.0 and roof < 7.0, "shelter clearance above eye %.2f m" % roof)
	var query := PhysicsRayQueryParameters3D.create(eye, eye + Vector3.UP * 10)
	query.exclude = [player.get_rid()]
	var hit := world.get_world_3d().direct_space_state.intersect_ray(query)
	check(not hit.is_empty(), "solid roof above the walker")
	if not hit.is_empty():
		check_near(hit.position.y - eye.y, roof, 0.25, "shelf underside collision")


func test_phobos_north_descent() -> void:
	for latitude in [25.0, 9.0, -6.0]:
		await _stand(&"phobos", latitude, -52.0)
		player.leave()


func test_deimos_northern_climb() -> void:
	for site in [Vector2(30, 106), Vector2(41, 127), Vector2(41, 138), Vector2(27, 137)]:
		await _stand(&"deimos", site.x, site.y)
		player.leave()


func _above_ground() -> float:
	return (player.global_position - world.get_ground(player.global_position)).dot(world.get_vertical(player.global_position))


func _highest_of_a_jump() -> float:
	var start := world.get_height_of(player.global_position)
	var highest := 0.0
	Input.action_press(&"jump")
	await tree.physics_frame
	await tree.physics_frame
	Input.action_release(&"jump")
	for i in 2000:
		await tree.physics_frame
		highest = maxf(highest, world.get_height_of(player.global_position) - start)
		if player.is_on_floor():
			break
	return highest


func test_walks_on_the_ground() -> void:
	await _stand(&"home", 7.45, -177.2)
	var start := player.global_position
	Input.action_press(&"walk_forward")
	for i in 240:
		await tree.physics_frame
		check(absf(_above_ground()) < 0.25, "on the ground, not in or above it")
	Input.action_release(&"walk_forward")
	check_near(player.global_position.distance_to(start), 2.0 * player.walk_speed, 0.4, "two seconds of walking")
	await tree.physics_frame
	await tree.physics_frame
	var stop := player.global_position
	for i in 60:
		await tree.physics_frame
	check(player.global_position.distance_to(stop) < 0.01, "stops at once and does not slide")


func test_walk_inside_olympus_mons() -> void:
	await _stand(&"rust", 18.0, 34.0)
	var start := player.global_position
	Input.action_press(&"walk_forward")
	for i in 240:
		await tree.physics_frame
		check(absf(_above_ground()) < 0.25, "walking on the crater floor")
	Input.action_release(&"walk_forward")
	check(player.global_position.distance_to(start) > player.walk_speed, "can cross the summit floor")


func test_mars_lava_tube_entrances() -> void:
	for site: Array in [[18.04331, 160.3278, 138.0], [-33.06678, -50.14926, 132.0]]:
		var inward := Vector3.RIGHT.rotated(Vector3.UP, deg_to_rad(site[2]))
		world.place(&"rust", site[0], site[1], 1.7)
		player.enter(-inward * 5.0, inward)
		for i in 2000:
			await tree.physics_frame
			if world.is_solid_near(player) and player.is_on_floor():
				break
		check(player.is_on_floor(), "outside the entrance")
		var start := player.global_position
		Input.action_press(&"walk_forward")
		for i in 1600:
			await tree.physics_frame
			if (player.global_position - start).dot(inward) > 20.0:
				break
		Input.action_release(&"walk_forward")
		var walked := (player.global_position - start).dot(inward)
		check(walked > 19.0, "walks into the tube: %.1f m" % walked)
		var roof := world.look_for_ground(player.global_position + Vector3.UP * 1.7, Vector3.UP)
		check(roof > 0.5 and roof < 10.0, "rock overhead, %.1f m clearance" % roof)
		player.leave()


func test_mars_moons_hop_leap_and_pack() -> void:
	for site in [[&"phobos", 25, -52], [&"deimos", 30, 106]]:
		await _stand(site[0], site[1], site[2])
		var gravity := world.get_body_def().surface_gravity
		var highest := 0.0
		Input.action_press(&"jump")
		for tick in 1000:
			await tree.physics_frame
			if tick == 1:
				Input.action_release(&"jump")
			highest = maxf(highest, _above_ground())
			if tick > 2 and player.is_on_floor():
				break
		check_near(highest, player.hop_height, 0.05, "gentle hop")
		check(player.is_on_floor(), "back on the ground in under eight seconds")
		Input.action_press(&"sprint")
		Input.action_press(&"jump")
		await tree.physics_frame
		await tree.physics_frame
		Input.action_release(&"jump")
		Input.action_release(&"sprint")
		check_near(player.velocity.y, sqrt(2.0 * 9.81 * player.jump_height), 0.03, "full running jump")
		check(2.0 * player.velocity.y / gravity > 35.0, "long ballistic flight still available")
		player.leave()
		await _stand(site[0], site[1], site[2])
		player.has_jetpack = true
		Input.action_press(&"jump")
		for tick in 120:
			await tree.physics_frame
		check(player._flies and player.velocity.y > 4.0, "pack ignited")
		Input.action_release(&"jump")
		for tick in 144:
			await tree.physics_frame
		check_near(player.velocity.y, -1.5, 0.05, "controlled descent after release")
		player.has_jetpack = false
		player.leave()


func test_jumps_higher_on_the_moon() -> void:
	await _stand(&"home", 7.45, -177.2)
	check_near(await _highest_of_a_jump(), player.jump_height, 0.1, "on Earth")
	await _stand(&"moon", 8.0, 107.0)
	check_near(await _highest_of_a_jump(), player.jump_height * 9.81 / 1.62, 0.7, "on the Moon")


## Holding the key in the air: only with a jetpack.
func test_jetpack_only_if_he_has_one() -> void:
	await _stand(&"home", 7.45, -177.2)
	check(not player.has_jetpack, "for now nobody has one")
	for has: bool in [false, true]:
		player.has_jetpack = has
		var start := world.get_height_of(player.global_position)
		var highest := 0.0
		Input.action_press(&"jump")
		for i in 240:
			await tree.physics_frame
			highest = maxf(highest, world.get_height_of(player.global_position) - start)
		Input.action_release(&"jump")
		check(highest > 4.0 if has else highest < player.jump_height + 0.2, "with it: %s, %.1f m" % [has, highest])


func test_moving_the_origin_is_not_felt() -> void:
	await _stand(&"home", 7.45, -177.2)
	var place := world.get_place(player.global_position)
	var height := world.get_height_of(player.global_position)
	var other: Node3D = scene.get_node("OnTheGround")
	var between := other.global_position - player.global_position
	world.move_origin(Vector3(700.0, 0.0, -500.0))
	check(world.get_place(player.global_position).distance_to(place) < 1.0e-4, "same place")
	check_near(world.get_height_of(player.global_position), height, 0.01, "same height")
	check((other.global_position - player.global_position).distance_to(between) < 0.01, "others too")
	for i in 30:
		await tree.physics_frame
	check(player.is_on_floor(), "still stands")


func test_swims() -> void:
	world.place(&"home", 7.2145, -177.56, 1.7)
	check(world.get_ground(Vector3.ZERO).distance_to(Vector3(0.0, -1.7, 0.0)) < 0.01, "at sea")
	player.enter(Vector3.ZERO, Vector3.FORWARD)
	for i in 900:
		await tree.physics_frame
	check_near(world.get_height_of(player.global_position), -1.05, 0.1, "the head stays above the water")


## Out of the rocket on the launch pad: not into the tower.
func test_gets_out_beside_the_tower() -> void:
	var game: Node = preload("res://world/first_flight.tscn").instantiate()
	game.get_node("World").pixels_per_cell = 30.0
	tree.root.add_child(game)
	for kind: StringName in [&"Sparrow", &"Albatross"]:
		game.design = ReadyMade.get_design(kind)
		game.start_again()
		for i in 10:
			await tree.physics_frame
		game.get_out()
		var walker: Walker = game.player
		for i in 1500:
			await tree.physics_frame
			if walker.world.is_solid_near(walker) and walker.is_on_floor():
				break
		check(walker.is_on_floor(), "%s: stands" % kind)
		var tower: Node3D = game.tower
		var beside := tower.to_local(walker.global_position)
		check(maxf(absf(beside.x), absf(beside.z)) > 1.3, "%s: not in the tower: %s" % [kind, beside])
		# He can walk away.
		var start := walker.global_position
		var away := walker.global_position - tower.global_position
		walker._forward = (away - walker.up_direction * away.dot(walker.up_direction)).normalized()
		Input.action_press(&"walk_forward")
		for i in 360:
			await tree.physics_frame
		Input.action_release(&"walk_forward")
		check(walker.global_position.distance_to(start) > 4.0, "%s: walks away, %.1f m" % [kind, walker.global_position.distance_to(start)])
	game.player.leave()
	game.free()
