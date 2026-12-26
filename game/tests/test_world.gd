extends TestCase
## Places in real size: from the ground of a planet to its moon.

const HOME: IgnSystemDef = preload("res://bodies/home_system.tres")
const REAL: IgnSystemDef = preload("res://bodies/solar_system.tres")

var world: IgnWorldView


func before() -> void:
	world = IgnWorldView.new()
	world.system = HOME
	world.body = &"home"
	tree.root.add_child(world)


func after() -> void:
	world.free()


func test_place_and_axes() -> void:
	world.place(&"home", 13.5, 50.692, 1.7)
	check_near(world.get_current_latitude(), 13.5, 1.0e-9, "latitude")
	check_near(world.get_current_longitude(), 50.692, 1.0e-9, "longitude")
	check_near(world.get_height(), 1.7, 1.0e-6, "height")
	check(world.get_up().is_equal_approx(Vector3.UP), "up is +Y")
	world.move(Vector3(0.0, 0.0, -1000.0))
	check(world.get_current_latitude() > 13.7, "-Z is north")
	check_near(world.get_current_longitude(), 50.692, 1.0e-6, "straight north")
	world.move(Vector3(1000.0, 0.0, 0.0))
	check(world.get_current_longitude() > 50.9, "+X is east")
	world.move(Vector3(0.0, -5000.0, 0.0), 1.7)
	check_near(world.get_height(), 1.7, 1.0e-6, "not below the ground")


func test_one_step_on_the_real_earth() -> void:
	world.body = &"earth"
	world.system = REAL
	world.place(&"earth", 48.0, 11.0, 100.0)
	for i in 1000:
		world.move(Vector3(0.0, 0.001, 0.0))
	check_near(world.get_height(), 101.0, 1.0e-4, "millimetres add up on a planet of 6371 km")


func test_day_and_night() -> void:
	world.place(&"home", 0.0, 0.0, 1.7)
	var highest := -90.0
	var lowest := 90.0
	var day: float = 4.25228571 / 24.0
	for i in 100:
		world.time_days = day * i / 100.0
		var elevation := world.get_sun_elevation()
		var sunlight := world.get_sunlight()
		if elevation > 40.0:
			check(sunlight.b > 0.5 and sunlight.r > sunlight.b, "bright and a little warm")
			check(world.get_skylight().b > world.get_skylight().r, "the sky is blue")
		elif elevation < -20.0:
			check(sunlight.r < 1.0e-6, "no sunlight at night")
			check(world.get_current_exposure() > 2.0 * world.exposure, "the eye adapts")
		highest = maxf(highest, elevation)
		lowest = minf(lowest, elevation)
	check(highest > 65.0 and lowest < -65.0, "the sun rises and sets")


func test_journey_to_the_moon() -> void:
	world.place(&"home", 10.0, 0.0, 1.7)
	check(world.is_turning_with_ground(), "stands on the ground")
	var before := world.get_distance(&"moon")
	var jumped := false
	for i in 100000:
		var distance := world.get_distance(&"moon")
		if world.get_reference() == &"moon" and world.get_height() < 1.0:
			break
		var step := clampf(world.get_height(), 100.0, 2.0e5) * 0.1
		world.move(world.get_direction(&"moon") * step)
		# Changes of the reference and of the axes must not be felt.
		var change := distance - world.get_distance(&"moon")
		if world.get_height() > 10.0 and absf(change - step) > 1.0:
			jumped = true
	check_equal(world.get_reference(), &"moon", "arrived")
	check(before > 1.0e7 and world.get_distance(&"moon") < 5.5e4, "at its ground")
	check(not jumped, "without a jump")
	check(world.is_turning_with_ground(), "stands on the new ground")
	check_equal(world.get_skylight(), Color(0, 0, 0, world.get_skylight().a), "black sky")


func test_scene_starts() -> void:
	var scene: Node = preload("res://world/first_planet.tscn").instantiate()
	tree.root.add_child(scene)
	var explorer := scene.get_node("Explorer")
	var view: IgnWorldView = scene.get_node("World")
	for place: Dictionary in explorer.PLACES:
		explorer.go_to(place)
		check_equal(view.get_reference(), StringName(place["body"]), place["name"])
		check_near(view.get_sun_elevation(), place["sun"], 1.0, "sun of " + place["name"])
	scene.free()
	Actions.activate(Actions.Set.MAP)
