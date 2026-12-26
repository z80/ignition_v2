extends TestCase
## The extension inside Godot: definitions, positions and the drawn orbits.

const HOME := "res://bodies/home_system.tres"
const REAL := "res://bodies/solar_system.tres"
const DAY := 86400.0


func test_both_systems_are_valid() -> void:
	for path: String in [HOME, REAL]:
		var def: IgnSystemDef = load(path)
		check_equal(def.check(), PackedStringArray(), path)
		check(IgnStarSystem.create(def).get_body_ids().size() == def.bodies.size(), "all bodies exist")


func test_periods_match_reality() -> void:
	var space := IgnStarSystem.create(load(REAL))
	var expected := {"earth": 365.256, "moon": 27.32, "mars": 686.98, "jupiter": 4332.6, "io": 1.769, "neptune": 60190.0}
	for id: String in expected:
		var days := space.get_orbital_period(id) / DAY
		check_near(days / expected[id], 1.0, 0.004, "period of " + id)


func test_home_system_is_a_small_copy() -> void:
	var space := IgnStarSystem.create(load(HOME))
	var home: IgnBodyDef = load(HOME).bodies[1]
	check_near(home.get_orbital_speed(), 1401.0, 1.0, "orbital speed")
	check_near(space.get_orbital_period(&"moon") / DAY, 4.84, 0.05, "month")
	check(space.get_distance(&"moon", &"home", 0.0) < 0.5 * space.get_sphere_of_influence(&"home"), "the moon is held safely")


func test_problems_are_explained() -> void:
	var def := IgnSystemDef.new()
	check(def.check().size() == 1, "an empty system is reported")
	var sun := IgnBodyDef.new()
	sun.id = &"sun"
	var lost := IgnBodyDef.new()
	lost.id = &"Lost One"
	lost.parent_id = &"nowhere"
	var inside := IgnBodyDef.new()
	inside.id = &"inside"
	inside.parent_id = &"sun"
	inside.semi_major_axis_km = 250.0
	var bodies: Array[IgnBodyDef] = [lost, inside, sun]
	def.bodies = bodies
	var text := "\n".join(def.check())
	check(text.contains("nowhere"), "missing parent: " + text)
	check(text.contains("collides"), "orbit inside the star: " + text)


func test_view_draws_orbits_through_the_bodies() -> void:
	for path: String in [HOME, REAL]:
		var view := IgnSpaceView.new()
		view.system = load(path)
		view.km_per_unit = 1.0e6
		tree.root.add_child(view)
		for days: float in [0.0, 123.456]:
			view.time_days = days
			for body in view.system.bodies:
				if body.parent_id == &"":
					continue
				var line := view.get_orbit_line(body.id)
				check_equal(line.size(), view.orbit_points + 1, "points")
				check(line[0].distance_to(view.get_body_position(body.id)) < 1e-3 * line[0].length() + 1e-6, "starts at " + body.id)
				check_equal(line[0], line[-1], "closed")
				# Smooth: the direction never changes much from one point to the next.
				var sharpest := 0.0
				for i in range(1, line.size() - 1):
					var before := line[i] - line[i - 1]
					var next := line[i + 1] - line[i]
					sharpest = maxf(sharpest, rad_to_deg(before.angle_to(next)))
				if body.parent_id == &"sun":
					check(sharpest < 3.0, "%s bends by %.2f degrees" % [body.id, sharpest])
		view.queue_free()


func test_focus_keeps_small_things_exact() -> void:
	# Neptune is 4.5 billion km away. Seen from there, its surroundings must not suffer.
	var view := IgnSpaceView.new()
	view.system = load(REAL)
	view.km_per_unit = 1.0
	view.focus = &"neptune"
	tree.root.add_child(view)
	check_equal(view.get_body_position(&"neptune"), Vector3.ZERO, "focus in the middle")
	view.focus = &"earth"
	var moon := view.get_body_position(&"moon")
	check_near(moon.length(), view.get_star_system().get_distance(&"moon", &"earth", 0.0) / 1000.0, 0.1, "distance of the Moon")
	view.queue_free()


func test_view_follows_changes_of_the_definition() -> void:
	var view := IgnSpaceView.new()
	var def: IgnSystemDef = load(HOME).duplicate(true)
	view.system = def
	view.focus = &"home"
	tree.root.add_child(view)
	var before := view.get_body_position(&"moon").length()
	for body in def.bodies:
		if body.id == &"moon":
			body.semi_major_axis_km *= 0.5
	check_near(view.get_body_position(&"moon").length() / before, 0.5, 1e-4, "distance after the change")
	view.queue_free()


func test_time_runs() -> void:
	var view := IgnSpaceView.new()
	view.system = load(HOME)
	tree.root.add_child(view)
	view.time_warp = 86400.0
	for i in 5:
		await tree.process_frame
	check(view.time_days > 0.0, "time passes")
	view.time_warp = 0.0
	var stopped := view.time_days
	await tree.process_frame
	check_equal(view.time_days, stopped, "time stands still")
	view.queue_free()
