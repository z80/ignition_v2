extends TestCase
## The rocket on the pad, its flight and the way home, in the scene of the game.

var scene: Node
var world: IgnWorldView
var player: Walker
var vessel: Vessel:
	get:
		return scene.vessel


func before() -> void:
	scene = preload("res://world/first_flight.tscn").instantiate()
	world = scene.get_node("World")
	world.pixels_per_cell = 30.0 # Coarse far away: faster tests.
	player = scene.get_node("Player")
	tree.root.add_child(scene)


func after() -> void:
	Engine.time_scale = 1.0
	if player.is_active():
		player.leave()
	scene.free()
	Actions.activate(Actions.Set.MAP)


func _wait_until(condition: Callable, frames: int, what: String) -> void:
	for i in frames:
		if condition.call():
			break
		await tree.physics_frame
	check(condition.call(), what)


func _is(state: Vessel.State) -> Callable:
	return func() -> bool: return vessel.state == state


## Flies with the pilot in fixed steps, much faster than in the game.
func _fly_until(condition: Callable, steps: int, what: String) -> void:
	for i in steps:
		if condition.call() or vessel.state != Vessel.State.FLYING:
			break
		scene.pilot._process(0.05)
		vessel._process(0.05)
	check(condition.call(), "%s (height %.0f m, %.0f m/s, %s)" % [what, vessel.instruments["height"], vessel.instruments["surface_speed"], scene.pilot.guide.text])


func _launch() -> void:
	scene.board()
	scene.pilot.autopilot = true
	Engine.time_scale = 4.0
	await _wait_until(_is(Vessel.State.FLYING), 1200, "leaves the pad")
	Engine.time_scale = 1.0
	vessel.set_process(false)
	scene.pilot.set_process(false)


func test_rocket_is_described_by_its_scene() -> void:
	check_equal(vessel.state, Vessel.State.RESTING, "stands on the pad")
	check_equal(vessel.core.get_part_names().size(), vessel.find_children("*", "RocketPart", true, false).size(), "every part of the scene")
	check_near(vessel.core.get_mass(), 6700.0, 700.0, "mass with fuel")
	var stages := vessel.core.get_stages()
	var speed := 0.0
	for stage: Dictionary in stages:
		speed += stage["speed_change"]
	check(speed > 3000.0, "enough for an orbit: %.0f m/s" % speed)
	var up := world.get_vertical(vessel.global_position)
	check(vessel.global_basis.y.dot(up) > 0.9999, "upright")
	check_near(vessel.core.get_instruments(world)["surface_speed"], 0.0, 1.0e-3, "at rest on the turning ground")


func test_boarding_and_leaving() -> void:
	check(player.is_active(), "begins on foot")
	scene.board()
	check(not player.is_active() and scene.pilot.active, "in the rocket")
	scene.get_out()
	check(player.is_active() and not scene.pilot.active, "on foot again")
	var up := world.get_vertical(vessel.global_position)
	var beside := player.global_position - vessel.global_position
	check((beside - up * beside.dot(up)).length() > 1.5, "beside the rocket, not in it")


func test_physics_hands_over_without_a_jump() -> void:
	scene.board()
	await _wait_until(func() -> bool: return world.is_solid_near(vessel) or vessel.state == Vessel.State.RESTING, 600, "solid ground")
	vessel.core.throttle = 1.0
	vessel.activate_stage()
	await _wait_until(func() -> bool: return vessel._height() > Vessel.LEAVE_GROUND - 12.0, 1200, "climbs")
	var place := vessel.core.get_instruments(world)
	var before_height: float = place["height"]
	var before_speed: float = place["surface_speed"]
	await _wait_until(_is(Vessel.State.FLYING), 300, "leaves Godot's physics")
	await tree.process_frame
	await tree.process_frame
	var after_: Dictionary = vessel.core.get_instruments(world)
	check(after_["surface_speed"] > before_speed and after_["surface_speed"] < before_speed + 12.0, "speed goes on")
	check(after_["height"] - before_height > 5.0 and after_["height"] - before_height < 40.0, "height goes on")
	check(vessel.global_position.length() < 20.0, "the world goes along")


func test_guide_flies_to_orbit_and_home() -> void:
	await _launch()
	var orbit := func() -> bool: return vessel.instruments["periapsis"] > vessel._top_of_air()
	_fly_until(orbit, 12000, "reaches an orbit")
	check(not vessel.has_part(&"MainEngine"), "the lower stage has fallen off")
	check(tree.get_nodes_in_group(&"debris").size() == 1, "and flies on by itself")

	# Saved and loaded here, everything is as before.
	var height: float = vessel.instruments["height"]
	var fuel: float = vessel.instruments["fuel"]
	var saved: Dictionary = bytes_to_var(var_to_bytes(scene._write()))
	scene.start_again()
	check_equal(vessel.core.get_part_names().size(), 13, "a new rocket")
	scene._read(saved)
	vessel.set_process(false)
	scene.pilot.set_process(false)
	vessel._process(0.0)
	check_equal(vessel.state, Vessel.State.FLYING, "in flight after loading")
	check_near(vessel.instruments["height"], height, 0.01, "same height")
	check_near(vessel.instruments["fuel"], fuel, 1.0e-6, "same fuel")
	check(orbit.call(), "same orbit")

	scene.pilot.autopilot = true
	scene.pilot.guide.return_home()
	_fly_until(func() -> bool: return vessel.core.get_part_names().size() == 3, 20000, "only the capsule is left")
	await _wait_until(vessel.core.is_shape_ready, 600, "new shape for the air")
	var expected: Dictionary = vessel.core.get_landing(world)
	check(expected["lands"], "comes down")
	_fly_until(func() -> bool: return vessel.state == Vessel.State.TOUCHING, 20000, "comes near the ground")
	check(vessel.instruments["surface_speed"] < 9.0, "slowly, with the parachute")
	var here := world.get_place(vessel.global_position)
	check(here.distance_to(Vector2(expected["latitude"], expected["longitude"])) < 0.6, "where the map has shown it: %s, now %s" % [expected, here])
	check(here.distance_to(vessel.home) < 4.0, "near the launch pad")
	vessel.set_process(true)
	scene.pilot.set_process(true)
	Engine.time_scale = 4.0
	await _wait_until(_is(Vessel.State.RESTING), 2400, "comes to rest")
	scene.get_out()
	check(player.is_active(), "gets out")


## Somebody who only does what the sentences say, a little late, and never points exactly.
func test_guide_does_not_change_its_mind() -> void:
	await _launch()
	scene.pilot.autopilot = false
	var burns := 0
	var said := PackedStringArray()
	var reaction := 0.0
	for i in 16000:
		scene.pilot._process(0.05)
		var guide: FlightGuide = scene.pilot.guide
		var words := guide.text
		var gist := words.left(16)
		if said.is_empty() or said[-1] != gist:
			said.append(gist)
			reaction = 1.2 # s
		reaction -= 0.05
		if reaction <= 0.0:
			var push := vessel.core.throttle
			if "Engines off" in words or "Turn to" in words:
				push = 0.0
			elif "ull thrust" in words or "Lean" in words or "Keep going" in words:
				push = 1.0
			if "Press Space" in words:
				vessel.activate_stage()
			if push > 0.0 and vessel.core.throttle == 0.0:
				burns += 1
			vessel.core.throttle = push
		if guide.direction != Vector3.ZERO:
			vessel.core.hold = IgnVessel.HOLD_DIRECTION
			vessel.core.aim(world, guide.direction.rotated(vessel.instruments["east"], 0.10).rotated(vessel.instruments["north"], -0.10))
		vessel._process(0.05)
		if words.begins_with("You are in orbit"):
			break
	check(vessel.instruments["periapsis"] > vessel._top_of_air(), "in orbit: " + ", ".join(said))
	check(burns <= 2, "not again and again, but %d burns: %s" % [burns, ", ".join(said)])


func test_hits_the_ground_hard() -> void:
	scene.board()
	vessel.core.throttle = 1.0
	vessel.activate_stage()
	await _wait_until(func() -> bool: return vessel._height() > 40.0, 1200, "climbs")
	vessel.core.throttle = 0.0
	await _wait_until(_is(Vessel.State.DESTROYED), 1200, "breaks")
	scene.start_again()
	check_equal(vessel.state, Vessel.State.RESTING, "the next one is ready")


func test_places_stand_still() -> void:
	var pad: Node3D = scene.get_node("LaunchSite")
	await tree.process_frame
	var place := world.get_place(pad.global_position)
	check(place.distance_to(vessel.home) < 1.0e-4, "at its place")
	world.move_origin(Vector3(300.0, 20.0, -400.0))
	check(world.get_place(pad.global_position).distance_to(vessel.home) < 1.0e-4, "also after the origin has moved")
