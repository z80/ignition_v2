extends TestCase
## Coming down: the countdown for the last possible burn, and what engines and crashes do to the ground.

var scene: Node
var world: IgnWorldView
var player: Walker
var fleet: Fleet
var vessel: Vessel:
	get:
		return scene.vessel


func before() -> void:
	scene = preload("res://world/first_flight.tscn").instantiate()
	world = scene.get_node("World")
	world.pixels_per_cell = 30.0
	player = scene.get_node("Player")
	fleet = scene.fleet
	tree.root.add_child(scene)


func after() -> void:
	Engine.time_scale = 1.0
	tree.paused = false
	if player.is_active():
		player.leave()
	scene.free()
	Actions.activate(Actions.Set.MAP)


## The lander alone, above a place of a body. `down`, `along`: m/s over the ground.
func _above(reference: int, up: Vector3, height: float, down: float, along: float) -> Vessel:
	scene.design = ReadyMade.get_design(&"Robin")
	scene.start_again()
	for i in 2:
		await tree.physics_frame
	var data := vessel.write()
	var body: IgnBodyDef = world.system.bodies[reference]
	var far := body.radius_km * 1000.0 + height
	up = up.normalized()
	var east := Vector3.UP.cross(up).normalized()
	var spin := TAU / (body.rotation_period_hours * 3600.0) * far * sqrt(1.0 - up.y * up.y)
	var speed := up * -down + east * (along + spin)
	data["state"] = "flying"
	data["reference"] = reference
	data["place"] = [up.x * far, up.y * far, up.z * far]
	data["velocity"] = [speed.x, speed.y, speed.z]
	data["momentum"] = [0.0, 0.0, 0.0]
	var turn := Quaternion(Vector3.UP, up) if up.dot(Vector3.UP) > -0.999 else Quaternion(Vector3.RIGHT, PI)
	data["turn"] = [turn.w, turn.x, turn.y, turn.z]
	vessel.read(data)
	vessel._process(0.0)
	_separate_robin()
	return vessel


func _separate_robin() -> void:
	for k in 3:
		vessel.activate_stage()
	vessel.core.throttle = 0.0
	for stage in fleet.get_stages():
		fleet.remove(stage)


## Place the centre of mass independently of pitch. The warning follows the ground track.
func _aircraft_pass(height: float, velocity: Vector3) -> void:
	var strip: Node3D = scene._strip
	var axes := strip.global_basis * Basis(Vector3.RIGHT, Vector3.FORWARD, Vector3.UP) * Basis(Vector3.RIGHT, deg_to_rad(6.0))
	var centre := world.get_ground(strip.global_position) + strip.global_basis.y * height
	var pose := Transform3D(axes, centre - axes * vessel.center_of_mass)
	vessel.global_transform = pose
	vessel.ground_velocity = strip.global_basis * velocity
	vessel.core.from_body(world, pose, vessel.ground_velocity, Vector3.ZERO)
	vessel._change_state(Vessel.State.TOUCHING)
	vessel._update_instruments()


func test_aircraft_ground_warning() -> void:
	var cue: BurnCountdown = scene._hud._countdown
	for craft: StringName in [&"Skylark", &"Peregrine", &"Raven"]:
		scene.design = ReadyMade.get_design(craft)
		scene.start_again()
		cue._process(0.2)
		check(cue.describe().is_empty(), "%s: parked" % craft)
		_aircraft_pass(24.0, Vector3(0, -2, -15))
		if vessel.jet_cockpit:
			check(vessel.toggle_wheels(), "retract the gear")
		cue._process(0.2)
		var words := cue.describe()
		check(words.size() == 3 and words[0].begins_with("Ground in ") and words[1] == "" and words[2] == FlightHud.PALE, "%s: gentle descent with the nose up: %s" % [craft, words])
		check_near(cue._ground_in, 12.0, 0.2, "ground track, not the nose or a ballistic fall")
		check(cue.burn.is_empty() and not cue._tick.playing and not cue._now.playing, "no burn advice or sounds")
		if vessel.gear_up:
			check(vessel.toggle_wheels(), "lower the gear")
		_aircraft_pass(24.0, Vector3(0, -6, -40))
		cue._process(0.2)
		check_equal(cue.describe(), ["Ground in 4.0 s", "", FlightHud.ORANGE], "orange with gear down")
		_aircraft_pass(24.0, Vector3(0, -12, -60))
		cue._process(0.2)
		check_equal(cue.describe(), ["Ground in 2.0 s", "", BurnCountdown.RED], "red on a steep descent")
		check(not cue._tick.playing and not cue._now.playing, "silent even in the red zone")
		vessel.wheels_down = 1
		cue._process(0.01)
		check(cue.describe().is_empty(), "first wheel contact hides the cue immediately")
		vessel.wheels_down = 0
		vessel.instruments.ground_height = 10.0
		cue._process(0.2)
		check(cue.describe().is_empty(), "suppress at exactly 10 m")
		_aircraft_pass(10.5, Vector3(0, -5, -20))
		cue._process(0.2)
		check(not cue.describe().is_empty(), "just above the cutoff")
		_aircraft_pass(9.5, Vector3(0, -5, -20))
		cue._process(0.01)
		check(cue.describe().is_empty(), "hide before the next prediction during flare")
		_aircraft_pass(32.0, Vector3(0, -2, -5))
		cue._process(0.2)
		check(cue.describe().is_empty(), "no warning beyond 15 seconds")
		_aircraft_pass(29.0, Vector3(0, -2, -5))
		cue._process(0.2)
		check(not cue.describe().is_empty(), "within the 15-second horizon")
		for velocity in [Vector3.UP * 20.0, Vector3.ZERO]:
			_aircraft_pass(24.0, velocity)
			cue._process(0.2)
			check(cue.describe().is_empty(), "no projected contact")


func test_aircraft_ground_ahead() -> void:
	scene.design = ReadyMade.get_design(&"Peregrine")
	scene.start_again()
	var cue: BurnCountdown = scene._hud._countdown
	_aircraft_pass(50.0, Vector3(200, 0, -200))
	cue._process(0.2)
	check(absf(vessel.instruments.vertical_speed) < 0.2, "flying level")
	check(not cue.describe().is_empty(), "terrain rising ahead of a level aircraft")
	await _over_the_sea(&"Raven", 80.0, 10.0, 60.0)
	cue._process(0.2)
	check_near(cue._ground_in, 8.0, 0.3, "predict water contact, not the seabed")
	scene.design = ReadyMade.get_design(&"Sparrow")
	scene.start_again()
	cue._process(0.01)
	check(cue.describe().is_empty(), "no stale aircraft warning after switching to a rocket")


func test_full_thrust_at_the_last_moment() -> void:
	for where: Array in [[2, 4000.0, 30.0, 90.0, "Moon"], [3, 9000.0, 120.0, 260.0, "Mars"]]:
		await _above(where[0], Vector3(1.0, 0.2, 0.3), where[1], where[2], where[3])
		vessel.set_process(false)
		scene.pilot.set_process(false)
		var countdown: BurnCountdown = scene._hud._countdown
		countdown.set_process(false)
		scene.pilot.autopilot = false
		scene.pilot.aim = Pilot.Aim.BACKWARD
		scene.pilot.holds = true
		var first := -1.0
		var began := -1.0
		var time := 0.0
		var slowest := 0
		while time < 400.0 and vessel.state == Vessel.State.FLYING:
			var delta := 0.02
			time += delta
			scene.pilot._process(delta)
			var i := vessel.instruments
			if BurnCountdown._matters(vessel) or began > 0.0:
				var before_ := Time.get_ticks_usec()
				countdown.look(vessel)
				slowest = maxi(slowest, Time.get_ticks_usec() - before_)
				if began < 0.0 and not countdown.burn.is_empty() and countdown.burn["possible"]:
					if first < 0.0 and time > 8.0: # The nose has turned by now.
						first = time + countdown.wait
					if countdown.wait <= delta:
						began = time
						vessel.core.throttle = 1.0
			vessel._process(delta)
			if began > 0.0 and (i["vertical_speed"] > -1.0 or i["surface_speed"] < 1.5):
				break
		var feet: float = vessel.center_of_mass.y - vessel.lowest.y
		var above: float = vessel.instruments["ground_height"] - feet
		check(began > 0.0, "%s: the moment comes" % where[4])
		check(absf(began - first) < 1.5, "%s: at the time that was said long before: %.1f and %.1f s" % [where[4], first, began])
		check(vessel.state != Vessel.State.DESTROYED and above > -0.5 and above < 60.0, "%s: stops %.1f m above the ground, state %d, %.1f m/s" % [where[4], above, vessel.state, vessel.instruments["surface_speed"]])
		check(slowest < 60000, "%s: calculated in %.1f ms" % [where[4], slowest / 1000.0])
		vessel.core.throttle = 0.0


func test_it_says_when_it_is_too_late() -> void:
	await _above(2, Vector3(1.0, 0.2, 0.3), 1200.0, 260.0, 0.0)
	var countdown: BurnCountdown = scene._hud._countdown
	countdown.set_process(false)
	countdown.look(vessel)
	check(not countdown.burn["possible"] and countdown.burn["speed"] > 20.0, "too late: %s" % countdown.burn)
	check("Too late" in countdown.describe()[0], countdown.describe()[0])
	var data := vessel.write()
	for part: Dictionary in data["parts"]:
		part["fuel"] = minf(part["fuel"], 30.0)
	data["place"] = data["place"].map(func(x: float) -> float: return x * 1.2)
	vessel.read(data)
	vessel._process(0.0)
	countdown.look(vessel)
	check("fuel" in countdown.describe()[0], countdown.describe()[0])


func _wait(condition: Callable, frames: int) -> void:
	for i in frames:
		if condition.call():
			return
		await tree.physics_frame


## In water 2.4 km deep. `down`, `along`: m/s.
func _over_the_sea(kind: StringName, height: float, down: float, along: float, nose_up := false) -> Vessel:
	return await _above_site(kind, &"home", -9.8, -105.9, height, down, along, nose_up)


func _above_site(kind: StringName, body: StringName, latitude: float, longitude: float,
		height: float, down: float, along: float, nose_up: bool) -> Vessel:
	scene.design = ReadyMade.get_design(kind)
	scene.start_again()
	for i in 2:
		await tree.physics_frame
	var ship := vessel
	world.place(body, latitude, longitude, height)
	var up := world.get_vertical(Vector3.ZERO)
	var side := up.cross(Vector3.RIGHT if absf(up.x) < 0.8 else Vector3.FORWARD).normalized()
	var speed := up * -down + side * along
	ship.core.from_body(world, Transform3D(Basis(Quaternion(Vector3.UP, up if nose_up else speed.normalized())), Vector3.ZERO), speed, Vector3.ZERO)
	ship._change_state(Vessel.State.FLYING)
	ship._process(0.0)
	ship.core.throttle = 0.0
	return ship


func test_water_is_hard_for_the_fast() -> void:
	for way: Array in [[200.0, 60.0, "steep"], [12.0, 300.0, "flat"], [20.0, 0.0, "a little too fast"]]:
		var ship := await _over_the_sea(&"Sparrow", 45.0, way[0], way[1])
		var deepest := 0.0
		for i in 900:
			await tree.physics_frame
			if ship.state == Vessel.State.DESTROYED:
				break
			deepest = minf(deepest, ship.core.get_instruments(world)["height"])
		check_equal(ship.state, Vessel.State.DESTROYED, way[2])
		check(deepest > -5.0, "%s: at the surface, not %.0f m below it" % [way[2], -deepest])
		check(scene._is_wrecked and scene.agency.is_hurt("Lin") or way[2] != "steep", "the usual end")
		check_equal(world.get_craters(&"home").size(), 0, "no crater in the sea")


func test_a_capsule_floats() -> void:
	var ship := await _over_the_sea(&"Sparrow", 14.0, 5.0, 0.0, true)
	for k in 3:
		ship.activate_stage()
	ship.core.throttle = 0.0
	for stage in fleet.get_stages():
		fleet.remove(stage)
	var up := world.get_vertical(Vector3.ZERO)
	var upside_down := Basis(Quaternion(Vector3.UP, (up * -1.0 + up.cross(Vector3.RIGHT) * 0.2).normalized()))
	ship._change_state(Vessel.State.FLYING)
	ship.core.from_body(world, Transform3D(upside_down, up * -10.0 - upside_down * ship.center_of_mass), up * -6.0, Vector3.ZERO) # The worst way.
	Engine.time_scale = 2.0
	await _wait(func() -> bool: return ship.state in [Vessel.State.RESTING, Vessel.State.DESTROYED], 8000)
	check_equal(ship.state, Vessel.State.RESTING, "it survives")
	var i := ship.core.get_instruments(world)
	check(absf(i["height"]) < 2.0, "at the surface: %.1f m" % i["height"])
	check(Vector3(i["nose"]).dot(i["up"]) > 0.8, "with its nose up: %.2f" % Vector3(i["nose"]).dot(i["up"]))
	check(scene.can_finish(), "and home")


## It has its own oxygen. But the water presses against it, so it does not become a submarine.
func test_an_engine_goes_on_under_water() -> void:
	var ship := await _over_the_sea(&"Sparrow", 9.0, 5.0, 0.0)
	await _wait(func() -> bool: return ship.core.get_instruments(world)["height"] < -1.0, 600)
	check_equal(ship.state, Vessel.State.TOUCHING, "slowly into the water")
	ship.activate_stage()
	ship.core.throttle = 1.0
	Engine.time_scale = 3.0
	await tree.physics_frame
	await tree.physics_frame
	ship._update_instruments()
	var at_first: float = ship.instruments["thrust"]
	check(at_first > 90000.0, "it burns: %.0f N" % at_first)
	var deepest := 0.0
	for k in 1800:
		await tree.physics_frame
		deepest = minf(deepest, ship.core.get_instruments(world)["height"])
	ship._update_instruments()
	check(ship.instruments["thrust"] > 1000.0 and ship.instruments["thrust"] < at_first * 0.75, "weaker down there: %.0f N" % ship.instruments["thrust"])
	check(deepest < -10.0 and deepest > -90.0, "%.0f m deep at most" % -deepest)
	scene._camera.make_current()
	for k in 3:
		await tree.process_frame
	check(world.get_height_of(scene._camera.global_position) < 0.0, "the camera goes along")
	# Without thrust the water lifts it again.
	ship.core.throttle = 0.0
	await _wait(func() -> bool: return ship.core.get_instruments(world)["height"] > -3.0, 9000)
	check(ship.core.get_instruments(world)["height"] > -3.0, "up again")


## Saved in the water and loaded again: nothing has crashed.
func test_loading_under_water() -> void:
	var ship := await _over_the_sea(&"Sparrow", 9.0, 5.0, 0.0)
	await _wait(func() -> bool: return ship.core.get_instruments(world)["height"] < -1.0, 600)
	ship.activate_stage()
	ship.core.throttle = 1.0
	Engine.time_scale = 3.0
	await _wait(func() -> bool: return ship.core.get_instruments(world)["height"] < -12.0, 3000)
	Engine.time_scale = 1.0
	var deep: float = ship.core.get_instruments(world)["height"]
	check_equal(scene._saves.save("sea", null), OK, "saved %.0f m deep" % -deep)
	scene.load_game("sea")
	for i in 60:
		await tree.physics_frame
	check_equal(vessel.state, Vessel.State.TOUCHING, "still swims")
	check(absf(vessel.core.get_instruments(world)["height"] - deep) < 5.0, "where it was: %.0f m" % vessel.core.get_instruments(world)["height"])
	scene.go_to_base()
	check(is_instance_valid(vessel) == false or vessel == null or vessel.state != Vessel.State.DESTROYED, "and may be left there")
	check(fleet.get_ships().size() == 1, "it is still known")
	Saves.delete("sea")


## Nobody looks: the same limits.
func test_far_away_ships_and_the_sea() -> void:
	for way: Array in [[8.0, Vessel.State.RESTING], [30.0, Vessel.State.DESTROYED]]:
		var ship := await _over_the_sea(&"Sparrow", 5.0, way[0], 0.0, true)
		ship.is_followed = false
		ship.set_process(false)
		ship.hand_over()
		for k in 400:
			if ship.state != Vessel.State.FLYING:
				break
			ship.go_on(0.02, false)
		check_equal(ship.state, way[1], "with %.0f m/s: %.1f at the water" % [way[0], ship.ground_velocity.length()])
		if ship.state == Vessel.State.RESTING:
			fleet.remove(ship)
		await tree.process_frame


func test_robin_at_olympus_mons() -> void:
	await _mars_landing(18.0, 34.0, "Olympus Mons", 300.0)


func test_robin_at_jezero() -> void:
	await _mars_landing(17.95323, 160.4334, "Jezero", 70.0)


func test_robin_at_hellas() -> void:
	await _mars_landing(-33.16683, -50.03167, "Hellas", 70.0)


func test_mars_moons_approach_plans() -> void:
	await _above_site(&"Robin", &"rust", 0, 0, 52000, 0, 0, true)
	_separate_robin()
	var def := world.get_body_def()
	var radius := def.radius_km * 1000.0 + 52000.0
	var speed := sqrt(def.surface_gravity / radius) * def.radius_km * 1000.0
	var relative := speed - TAU * radius / (def.rotation_period_hours * 3600.0)
	world.place(&"rust", 0, 0, 52000 - world.get_height_of(world.get_point(0, 0)))
	vessel.core.from_body(world, Transform3D.IDENTITY, Vector3.RIGHT * relative, Vector3.ZERO)
	vessel._process(0.0)
	var panel: BurnPanel = scene._map._panel
	panel._process(0.0)
	var space := IgnStarSystem.create(world.system)
	check_equal(panel._satellites.get_child_count(), 2, "both destinations from Mars")
	for id: StringName in [&"phobos", &"deimos"]:
		var moon := world.system.bodies[space.get_body_ids().find(id)]
		var wanted := FlightGuide.get_height_at(vessel, id)
		check(wanted > FlightGuide.SMALL_MOONS[id].floor, "approach clears the relief")
		check(moon.radius_km * 1000 + wanted < space.get_sphere_of_influence(id), "inside reference boundary")
		for button: Button in panel._satellites.get_children():
			if button.text == "To " + moon.display_name:
				button.pressed.emit()
		check_equal(scene.pilot.guide.target, id, "button sets guide destination")
		var encounters := vessel.path.filter(func(leg): return leg.body == id)
		check(not encounters.is_empty(), "trajectory enters " + String(id))
		if not encounters.is_empty():
			check_near(encounters[0].lowest, wanted, 180.0, "predicted periapsis above datum")
			check(not encounters[0].hits, "clear flyby before powered braking")
	var plan := vessel.plan.duplicate()
	check(not scene.pilot.guide.fly_to_satellite(vessel, &"moon").is_empty(), "Moon is not a child of Mars")
	check_equal(vessel.plan, plan, "failed request preserves the plan")


func test_mars_moons_resume_correction() -> void:
	# The deadline is an absolute flight time. Losing it after load can spend
	# another correction on the same encounter instead of waiting for the next one.
	var guide := FlightGuide.new()
	guide.travel_to(&"deimos")
	guide._corrections = 2
	guide._next_correction = 4124.5
	var saved: Dictionary = JSON.parse_string(JSON.stringify(guide.write(), "", false, true))
	var resumed := FlightGuide.new()
	resumed.read(saved)
	check_equal(resumed.goal, FlightGuide.Goal.TRAVEL, "still travelling")
	check_equal(resumed.target, &"deimos", "same encounter")
	check_equal(resumed._corrections, 2, "same correction budget")
	check_equal(resumed._next_correction, 4124.5, "same correction deadline")
	resumed.travel_to(&"phobos")
	check_equal(resumed._next_correction, 0.0, "no stale deadline for a different flight")


func test_mars_moons_slow_braking_cues() -> void:
	for site in [[&"phobos", 0.57, -117.0], [&"deimos", -0.12, -122.0]]:
		await _above_site(&"Robin", site[0], site[1], site[2], 90.0, 3.0, 0.0, true)
		_separate_robin()
		vessel.legs_out = true
		vessel._process(0.0)
		var countdown: BurnCountdown = scene._hud._countdown
		check(BurnCountdown._matters(vessel), "show a cue even below 9 m/s")
		countdown.look(vessel)
		check(countdown.burn.get("possible", false) and countdown.wait > 0.0, "time to brake over actual terrain")
		check(not countdown.describe().is_empty(), "braking readout available")


func test_phobos_rubble_sea_touchdown() -> void:
	await _small_moon_touchdown(&"phobos", 25.0, -52.0, "Rubble Sea")


func test_deimos_ivory_plains_touchdown() -> void:
	await _small_moon_touchdown(&"deimos", 30.0, 106.0, "Ivory Plains")


func _small_moon_touchdown(body: StringName, latitude: float, longitude: float, site: String) -> void:
	await _above_site(&"Robin", body, latitude, longitude, 15.0, 0.5, 0.0, true)
	_separate_robin()
	vessel.legs_out = true
	scene.pilot.autopilot = false
	Engine.time_scale = 4.0
	await _wait(func() -> bool: return vessel.state in [Vessel.State.RESTING, Vessel.State.DESTROYED], 4000)
	check_equal(vessel.state, Vessel.State.RESTING, "Robin settles on the " + site)


func _mars_landing(latitude: float, longitude: float, site: String, tolerance: float) -> void:
	# Start relative to the rotating ground, not an inertial direction in space.
	await _above_site(&"Robin", &"rust", latitude, longitude, 400.0, 15.0, 0.0, true)
	_separate_robin()
	var guide: FlightGuide = scene.pilot.guide
	guide.set_goal(FlightGuide.Goal.LAND)
	guide._landing = FlightGuide.Landing.FALL
	vessel.legs_out = true
	scene.pilot.autopilot = true
	Engine.time_scale = 4.0
	await _wait(func() -> bool: return vessel.state in [Vessel.State.RESTING, Vessel.State.DESTROYED], 6000)
	check_equal(vessel.state, Vessel.State.RESTING, "Robin lands at " + site)
	if vessel.state != Vessel.State.RESTING:
		return
	var distance := vessel.global_position.distance_to(world.get_point(latitude, longitude))
	check(distance < tolerance, "%s, %.1f m from landing site" % [site, distance])
	check(vessel.global_basis.y.dot(world.get_vertical(vessel.global_position)) > 0.95, "upright")
	scene.pilot.autopilot = false
	vessel.core.throttle = 1.0
	await _wait(func() -> bool: return vessel.state == Vessel.State.FLYING, 3000)
	check_equal(vessel.state, Vessel.State.FLYING, "takes off again")


func test_engines_dig_and_the_lander_stands_in_it() -> void:
	await _above(2, Vector3(1.0, 0.2, 0.3), 1500.0, 20.0, 0.0)
	var guide: FlightGuide = scene.pilot.guide
	guide.set_goal(FlightGuide.Goal.LAND)
	guide._landing = FlightGuide.Landing.FALL
	vessel.legs_out = true
	scene.pilot.autopilot = true
	Engine.time_scale = 4.0
	await _wait(func() -> bool: return vessel.state in [Vessel.State.RESTING, Vessel.State.DESTROYED], 6000)
	check_equal(vessel.state, Vessel.State.RESTING, "stands on the Moon")
	var craters: Array = world.get_craters(&"moon")
	check_equal(craters.size(), 1, "one crater: %s" % [craters])
	if craters.is_empty():
		return
	var size: float = craters[0][2]
	check(size > 1.2 and size < 6.0, "of a sensible size: %.1f m" % size)
	var beside := world.get_point(craters[0][0], craters[0][1]).distance_to(world.get_ground(vessel.global_position))
	check(beside < 1.5, "right below the ship: %.1f m beside it" % beside)
	check(vessel.global_basis.y.dot(world.get_vertical(vessel.global_position)) > 0.97, "the ship stands upright in it")
	for i in 60:
		await tree.physics_frame
	var feet := vessel.to_global(vessel.lowest)
	check(absf((feet - world.get_ground(feet)).dot(world.get_vertical(feet))) < 0.5, "and on its new ground: %.2f m" % (feet - world.get_ground(feet)).length())
	check(vessel.state == Vessel.State.RESTING, "without sinking in")

	# The start makes it larger.
	scene.pilot.autopilot = false
	vessel.core.throttle = 1.0
	await _wait(func() -> bool: return vessel.instruments["ground_height"] > 40.0, 1500)
	Engine.time_scale = 1.0
	craters = world.get_craters(&"moon")
	check_equal(craters.size(), 1, "still one")
	check(craters[0][2] > size * 1.02, "but larger: %.2f m instead of %.2f" % [craters[0][2], size])

	# Saved, and forgotten in a new game.
	var saved: Dictionary = JSON.parse_string(JSON.stringify(world.get_changes(), "", false, true))
	world.set_changes({})
	check_equal(world.get_craters(&"moon").size(), 0, "a new world has none")
	world.set_changes(saved)
	check_near(world.get_craters(&"moon")[0][2], craters[0][2], 1.0e-6, "loaded again")


func test_crashes() -> void:
	check(Blast.get_crater_size(Blast.get_energy(1000.0, 30.0, 0.0)) < 1.0, "an empty capsule only leaves a mark")
	var full := Blast.get_crater_size(Blast.get_energy(3000.0, 300.0, 1500.0))
	check(full > 7.0 and full < 13.0, "a full lander: %.1f m" % full)
	await _above(2, Vector3(1.0, 0.2, 0.3), 700.0, 150.0, 0.0)
	Engine.time_scale = 4.0
	scene.pilot.autopilot = false
	await _wait(func() -> bool: return vessel.state == Vessel.State.DESTROYED, 3000)
	Engine.time_scale = 1.0
	check_equal(vessel.state, Vessel.State.DESTROYED, "it falls onto the Moon")
	var craters: Array = world.get_craters(&"moon")
	check_equal(craters.size(), 1, "and leaves a crater")
	if craters.is_empty():
		return
	check(craters[0][2] > 5.0 and craters[0][3] > 2.0, "%.1f m wide, %.1f m deep" % [craters[0][2], craters[0][3]])
	# The hole is really there, solid too.
	var place := Vector2(craters[0][0], craters[0][1])
	var middle := world.get_point(place.x, place.y)
	var rim := world.get_point(place.x, place.y + rad_to_deg(craters[0][2] / 54540.0 / cos(deg_to_rad(place.x))))
	var up := world.get_vertical(middle)
	check((rim - middle).dot(up) > 1.5, "the rim is higher: %.1f m" % (rim - middle).dot(up))


func test_the_launch_site_stays_whole() -> void:
	var blast: Blast = scene.blast
	var pad: Vector2 = scene.PAD
	check(not blast.dig(&"home", pad, 10.0, 3.0, 1.0), "not on the pad")
	check(not blast.dig(&"home", pad + Vector2(-100.0, 0.0) / 3490.66, 10.0, 3.0, 1.0), "not in the hall")
	check(blast.dig(&"home", pad + Vector2(60.0, 0.0) / 3490.66, 40.0, 12.0, 1.0), "beside the pad")
	var crater: Array = world.get_craters(&"home")[0]
	check(crater[2] * 1.3 < 60.0 - 21.0, "but only as large as there is room: %.1f m" % crater[2])
	check(blast.dig(&"home", pad + Vector2(400.0, 300.0) / 3490.66, 20.0, 7.0, 1.0), "far away as large as it likes")
	check_near(world.get_craters(&"home")[1][2], 20.0, 0.01, "20 m")
	check(not blast.dig(&"home", Vector2(7.2145, -177.60), 5.0, 1.0, 1.0), "not in the sea")


func test_a_storm_around_the_engine() -> void:
	var blast: Blast = scene.blast
	blast._jets.assign([{"at": Vector3.ZERO, "up": Vector3.UP, "thrust": 800000.0}])
	check(blast.get_storm(Vector3(60.0, 1.0, 0.0)).x > 12.0, "strong at 60 m: %.0f m/s" % blast.get_storm(Vector3(60.0, 1.0, 0.0)).x)
	check(blast.get_storm(Vector3(300.0, 1.0, 0.0)).length() < 5.0, "a breeze at 300 m")
	check(blast.get_storm(Vector3(0.0, 0.0, -50.0)).z < 0.0, "away from it")
