extends TestCase
## The big ship stays in orbit around the Moon, only a lander goes down: from the hangar to the way home.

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
	tree.paused = false
	Engine.time_scale = 1.0
	if player.is_active():
		player.leave()
	scene.free()
	Actions.activate(Actions.Set.MAP)


func _hold_still() -> void:
	for one: Node in fleet.vessels + ([scene.pilot, fleet, fleet.contacts, fleet.docking] as Array):
		one.set_process(false)


func _go_on_live() -> void:
	for one: Node in fleet.vessels + ([scene.pilot, fleet, fleet.contacts, fleet.docking] as Array):
		one.set_process(true)


## Everything in fixed steps, much faster than in the game.
func _fly(time: float, stop: Callable, what: String) -> void:
	var left := time
	var count := 0
	while left > 0.0 and count < 60000 and not stop.call() and vessel.state == Vessel.State.FLYING:
		var delta := 0.05
		var before_ := vessel.core.get_time()
		scene.pilot._process(delta)
		vessel._process(delta)
		for other: Vessel in fleet.vessels.duplicate():
			if other != vessel:
				other.set_process(false)
				other._process(delta)
		fleet.contacts._process(delta)
		fleet.docking._process(delta)
		left -= maxf(vessel.core.get_time() - before_, delta)
		count += 1
		if count % 25 == 0:
			await tree.process_frame
	check(stop.call(), "%s: %s, %s, %.0f km, %.0f m/s, %d burns, state %d, %s" % [what, vessel.vessel_name, scene.pilot.guide.text, vessel.instruments["height"] / 1000.0,
		vessel.instruments["orbit_speed"], vessel.get_burn_count(), vessel.state, scene.pilot.message])
	if vessel.state == Vessel.State.DESTROYED:
		var around := []
		for other in fleet.vessels:
			var way := other.to_global(other.center_of_mass) - vessel.to_global(vessel.center_of_mass)
			around.append("%s, state %d, %.1f m away, %.1f m/s, radius %.1f" % [other.vessel_name, other.state, way.length(), (other.ground_velocity - vessel.ground_velocity).length(), other.radius])
		check(false, "destroyed with %.1f m/s over the ground, %.1f m above it, near %s" % [vessel.ground_velocity.length(), vessel.instruments["ground_height"], around])


func _wait(condition: Callable, frames: int) -> void:
	for i in frames:
		if condition.call():
			return
		await tree.physics_frame


func _get_fuel(key: StringName) -> float:
	for group: Dictionary in vessel.core.get_tanks():
		if group["key"] == key:
			return group["fuel"]
	return -1.0


func _find(design: VesselDesign, id: StringName) -> int:
	return design.parts.find_custom(func(part: VesselDesign.Part) -> bool: return part.id == id)


## With the hand of the player: what he holds, by this point, to a point of a part of the ship.
func _dock(desk: BuildDesk, parent: int, point: StringName) -> void:
	desk._targets.clear()
	var info := desk.held.parts[0].get_info()
	var theirs := desk.design.parts[parent].get_info().get_point(point)
	for mine in desk.held.get_free_points(0):
		if desk._targets.is_empty() and desk._fits(desk.design.parts[parent].get_info(), theirs, info, mine):
			desk._targets.append(desk._make_target(parent, theirs, info, mine))
	check_equal(desk._targets.size(), 1, "the ports fit")
	desk._problem = desk._find_problem()
	check_equal(desk.get_problem(), "", "there is room")
	check(desk.place(), "docked")


func test_a_ship_is_docked_in_the_hall() -> void:
	var whole := ReadyMade.get_design(&"Albatross")
	scene.enter_hangar()
	var desk: BuildDesk = scene.hangar.desk
	desk.set_design(whole.duplicate())
	var docked := whole.parts.find_custom(func(part: VesselDesign.Part) -> bool: return part.ship == "Wren")
	check(docked > 0, "the lander has its name")
	for k in whole.parts.size():
		if whole.is_docked(k):
			docked = k
	desk.remove_part(docked)
	check_equal(desk.design.get_ship_names(), PackedStringArray(["Albatross"]), "alone")
	check(not desk.take_payload(ReadyMade.get_design(&"Sparrow")), "a ship without a port cannot be docked")
	check(desk.take_payload(ReadyMade.get_design(&"Wren")), "the lander is in the hand")
	_dock(desk, _find(desk.design, &"docking_port"), &"Front")
	check_equal(desk.design.get_ship_names(), PackedStringArray(["Albatross", "Wren"]), "two ships")
	check_equal(desk.design.parts.size(), whole.parts.size(), "as many parts as before")
	var worst := 0.0
	for part in whole.parts:
		var nearest := INF
		for other in desk.design.parts:
			if other.id == part.id:
				nearest = minf(nearest, (other.at.origin - desk.design.parts[0].at.origin).distance_to(part.at.origin - whole.parts[0].at.origin))
		worst = maxf(worst, nearest)
	check(worst < 0.02, "all at the same place: %.3f m" % worst)

	# Each ship has an order of its own.
	desk.design.order_stages()
	var ships := desk.design.get_ships()
	for number in 2:
		var highest := -1
		var used := {}
		for k in ships.size():
			if ships[k] == number and desk.design.parts[k].stage >= 0:
				used[desk.design.parts[k].stage] = true
				highest = maxi(highest, desk.design.parts[k].stage)
		check_equal(used.size(), highest + 1, "stages of ship %d without gaps" % number)
	var text := JSON.stringify(desk.design.to_dictionary())
	var again := VesselDesign.from_dictionary(JSON.parse_string(text))
	check_equal(JSON.stringify(again.to_dictionary()), text, "nothing is lost in a file")
	check_equal(again.get_ship_names(), PackedStringArray(["Albatross", "Wren"]), "not even the names")
	desk.undo()
	check_equal(desk.design.get_ship_names().size(), 1, "undone")


## Loaded on another planet while the launch pad was close by: it must not stay there, not even unseen.
func test_the_launch_pad_does_not_come_along() -> void:
	scene.design = ReadyMade.get_design(&"Robin")
	scene.start_again()
	for i in 5:
		await tree.physics_frame
	var question := PhysicsShapeQueryParameters3D.new()
	question.shape = SphereShape3D.new()
	question.shape.radius = 60.0
	question.collision_mask = 0xFFFFFFFF
	question.transform = vessel.global_transform
	var space := world.get_world_3d().direct_space_state
	var solid := func() -> Array:
		return space.intersect_shape(question, 32).map(func(hit: Dictionary) -> Node: return hit["collider"]).filter(func(node: Node) -> bool:
			var above := node
			while above and not above is Placed:
				above = above.get_parent()
			return above != null)
	check(not solid.call().is_empty(), "the pad is solid here")
	var data := vessel.write()
	data["state"] = "flying"
	data["reference"] = 3
	data["place"] = [112000.0, 0.0, 0.0]
	data["velocity"] = [0.0, 0.0, 0.0]
	data["momentum"] = [0.0, 0.0, 0.0]
	vessel.read(data)
	for i in 5:
		await tree.process_frame # A slow picture can contain several steps of the physics.
		await tree.physics_frame
	check_equal(world.get_reference(), &"rust", "on Mars")
	question.transform = vessel.global_transform
	check_equal(solid.call(), [], "nothing of the launch site")


func test_a_port_at_the_side() -> void:
	scene.enter_hangar()
	var desk: BuildDesk = scene.hangar.desk
	desk.set_design(ReadyMade.get_design(&"Sparrow"))
	var tank := _find(desk.design, &"tank_large")
	check(tank >= 0, "a tank with walls")
	desk.symmetry = 2
	desk.take_new(&"side_port")
	desk.put_on_wall(tank, 0.0, desk.design.parts[tank].get_info().height * 0.5, desk.design.parts[tank].get_info().radius)
	check(desk.place(), "two ports at the sides: " + desk.get_problem())
	desk.symmetry = 1
	check(desk.take_payload(ReadyMade.get_design(&"Wren")), "a lander")
	_dock(desk, _find(desk.design, &"side_port"), &"Front")
	check_equal(desk.design.get_ship_names().size(), 2, "it hangs at the side")
	desk.design.order_stages()
	desk.design.title = "Crooked"
	scene.hangar._on_launch()
	check_equal(vessel.ships.size(), 2, "two ships on the pad")
	check_equal(vessel.core.get_tanks().size(), 2, "with separate tanks")
	var lander := vessel.get_lander()
	check(lander > 0, "one is a lander")

	# Seats.
	check_equal(vessel.crew.size(), 1, "one seat, one astronaut")
	check_equal(vessel.get_seats_of(lander), 2, "two seats in the lander")
	var first := vessel.id
	vessel.change_seats(first, lander)
	check_equal(vessel.ships[lander]["crew"].size(), 1, "moved")
	vessel.change_seats(lander, first)
	check_equal(vessel.ships[first]["crew"].size(), 1, "and back")

	# Saved and loaded.
	var saved: Dictionary = bytes_to_var(var_to_bytes(scene._write()))
	var parts := vessel.core.get_part_names().size()
	scene._read(JSON.parse_string(JSON.stringify(saved, "", false, true)))
	check_equal(vessel.ships.size(), 2, "still two ships after loading")
	check_equal(vessel.core.get_part_names().size(), parts, "with all parts")
	check_equal(vessel.ships[lander]["name"], "Wren", "and their names")
	check_equal(vessel.get_seats_of(lander), 2, "and seats")


const DAY := 86400.0


## A path far above everything, where radiation is.
func _put_far_away(which: Vessel, height := 3.0e6) -> void:
	_put_into_orbit(which, 200000.0 + height)


func test_where_radiation_is() -> void:
	var agency: Agency = scene.agency
	var full := 1.0 / (Agency.LIMIT_DAYS * DAY)
	check_equal(agency.get_rate("home", 0.0), 0.0, "not on Earth")
	check_equal(agency.get_rate("home", 100000.0), 0.0, "not in a low orbit")
	check_near(agency.get_rate("home", 5.0e6) / full, 1.0, 0.02, "far above")
	check_near(agency.get_rate("sun", 4.0e9) / full, 1.0, 0.02, "between the planets")
	check_near(agency.get_rate("moon", 0.0) / full, 0.5, 0.01, "on the Moon the ground hides half the sky")
	check_near(agency.get_rate("rust", 0.0) / full, 0.3, 0.01, "on Mars the air helps too")
	check(agency.get_rate("rust", 40000.0) > agency.get_rate("rust", 0.0) * 2.0, "more in an orbit around it")
	# What it means for the flights.
	check(Agency.expect(false, Agency.MOON_DAYS) < 0.1, "a capsule is enough for the Moon")
	check(Agency.expect(false, 46.0) > 2.0, "but not for Mars")
	check(Agency.expect(true, Agency.MARS_DAYS) < 0.5, "crew quarters are")


func test_radiation_in_a_capsule() -> void:
	scene.design = ReadyMade.get_design(&"Heron")
	scene.start_again()
	var agency: Agency = scene.agency
	var who := vessel.crew[0]
	agency.live(20.0 * DAY)
	check_equal(agency.get_dose(who), 0.0, "nothing on the launch pad")
	_put_into_orbit(vessel)
	agency.live(200.0 * DAY)
	check_equal(agency.get_dose(who), 0.0, "nothing in a low orbit")
	check_equal(agency.get_next_victim(vessel), [], "for as long as he likes")

	_put_far_away(vessel)
	check_equal(agency.get_next_victim(vessel)[0], who, "it says who")
	var left: float = agency.get_next_victim(vessel)[1]
	check(left > 19.0 * DAY and left < 21.0 * DAY, "%.1f days" % (left / DAY))
	var warned := []
	agency.exposed.connect(func(name: String, _ship: Vessel, level: float) -> void: warned.append([name, level]))
	agency.live(14.0 * DAY)
	check(agency.get_dose(who) > 0.68 and warned.is_empty() and agency.get_exposed(vessel).is_empty(), "%.2f, no reason to worry" % agency.get_dose(who))
	agency.live(1.5 * DAY)
	check_equal(warned, [[who, 0.75]], "a warning")
	agency.live(0.1 * DAY)
	check_equal(warned.size(), 1, "only once")
	check(who in scene._hud._describe_crew() and "left" in scene._hud._describe_crew(), scene._hud._describe_crew())

	var saved: Dictionary = bytes_to_var(var_to_bytes(scene._write()))
	var before := agency.get_dose(who)
	scene._read(JSON.parse_string(JSON.stringify(saved, "", false, true)))
	check_near(agency.get_dose(who), before, 1e-6, "also after loading")
	var guide: FlightGuide = scene.pilot.guide
	check_equal(guide.fly_to_planet(vessel, &"rust"), "", "the guide flies wherever the player wants")
	check(who in scene._said and "crew quarters" in scene._said, "but says a word: " + scene._said)

	# On foot the dose goes on, and at home it is forgotten.
	agency.live(4.0 * DAY)
	check(warned.size() == 2 and agency.get_dose(who) > 0.95, "the last warning")
	_put_into_orbit(vessel)
	fleet.remove(vessel)
	scene._go_to_base(who)
	agency.live(1.0)
	check_equal(agency.get_dose(who), 0.0, "at home it is over")
	check(not agency.is_glowing(who) and agency.can_fly(who), "and he can fly again at once")


## Whoever has had too much is home at once. The ship flies on.
func test_too_much_radiation() -> void:
	scene.design = ReadyMade.get_design(&"Heron")
	scene.start_again()
	var agency: Agency = scene.agency
	var who := vessel.crew[0]
	var ship := vessel
	_put_far_away(ship)
	agency.live(21.0 * DAY)
	check(player.is_active() and world.get_reference() == &"home" and player.who == who, "at the launch pad")
	check(agency.is_hurt(who) and agency.is_glowing(who) and not agency.can_fly(who), "hurt, and glowing")
	check(player.is_hurt and player.glows and player._model.has_node("Glow"), "one can see it")
	check(ship in fleet.get_ships() and ship.crew.is_empty(), "the empty ship flies on")
	check(who in scene._report_words and ship.vessel_name in scene._report_words, scene._report_words)
	var saved: Dictionary = JSON.parse_string(JSON.stringify(agency.write_hurt()))
	agency.read_hurt({})
	check(not agency.is_glowing(who), "a new game")
	agency.read_hurt(saved)
	check(agency.is_glowing(who), "he still glows after loading")
	agency.lift_off()
	agency.end_mission()
	check(not agency.is_glowing(who) and agency.can_fly(who), "well again after one flight")


## Only one of two has had too much: the player goes on as the other one.
func test_only_one_goes_home() -> void:
	scene.design = ReadyMade.get_design(&"Albatross")
	scene.start_again()
	var agency: Agency = scene.agency
	check(vessel.take_in("Ada"), "two on board")
	var me: String = scene._person
	var other: String = vessel.crew.filter(func(who: String) -> bool: return who != me)[0]
	_put_far_away(vessel)
	agency.read_doses({me: 0.99, other: 0.2})
	agency.live(1.0 * DAY)
	check(agency.is_glowing(me) and not agency.is_hurt(other), "only one")
	check(scene.pilot.active and scene._person == other and vessel.crew == [other], "the player is %s now" % scene._person)
	scene._process(0.0)
	check(other in scene._said, scene._said)
	# And then the last one, who is not on board but walks on Mars.
	agency.leave_standing("Otto", {"body": "rust", "latitude": 9.0, "longitude": 21.0, "heading": 0.0})
	agency.live(10.0 * DAY)
	check_near(agency.get_dose("Otto"), 0.15, 0.01, "Mars protects a little")
	agency.live(6.0 * DAY)
	check(agency.get_standing() == ["Otto"] and not scene.pilot.active, "%s is home as well" % other)
	agency.live(52.0 * DAY)
	check(agency.get_standing().is_empty() and agency.is_glowing("Otto"), "and at last Otto")


func _set_flight(which: Vessel, reference: int, far: float, tangent: float, inward := 0.0) -> void:
	var data := which.write()
	data["state"] = "flying"
	data["reference"] = reference
	data["place"] = [far, 0.0, 0.0]
	data["velocity"] = [-inward, 0.0, -tangent]
	data["momentum"] = [0.0, 0.0, 0.0]
	which.read(data)
	which._process(0.0)


func _put_into_orbit(which: Vessel, far := 260000.0, reference := 1) -> void:
	_set_flight(which, reference, far, sqrt(world.system.bodies[reference].get_mu() / far))
	scene.pilot.guide.set_goal(FlightGuide.Goal.STAY)


func test_free_flight_camera() -> void:
	scene.start_again()
	_put_into_orbit(vessel)
	var camera: FlightCamera = scene._camera
	camera.make_current()
	camera._process(0.0)
	var surface := camera.global_transform
	var zoom := camera.distance
	scene._switch_camera()
	camera._process(0.0)
	check(camera.current and camera.free_orbit, "away from the pad V selects free orbit")
	check(camera.global_basis.is_equal_approx(surface.basis), "no jump into free orbit")
	check(camera.global_position.distance_to(surface.origin) < 0.01, "same framing")
	var drag := InputEventMouseMotion.new()
	drag.button_mask = MOUSE_BUTTON_MASK_RIGHT
	drag.relative = Vector2(0, PI / (0.005 * float(Settings.get_value("game", "mouse_speed"))))
	camera._unhandled_input(drag)
	camera._process(0.0)
	check(camera.global_basis.y.dot(surface.basis.y) < -0.999, "orbit right over the pole without levelling")
	var inverted := camera.global_transform
	drag.button_mask = MOUSE_BUTTON_MASK_MIDDLE
	drag.relative = Vector2(100, -35)
	camera._unhandled_input(drag)
	camera._process(0.0)
	check(camera.global_position.distance_to(inverted.origin) > 0.1 and camera.global_basis.is_equal_approx(inverted.basis), "frame off centre without rotating")
	vessel.rotate_object_local(Vector3.UP, 1.4)
	camera._process(0.0)
	check(camera.global_basis.is_equal_approx(inverted.basis), "independent of ship roll")
	scene._switch_camera()
	camera._process(0.0)
	check(camera.current and not camera.free_orbit, "V skips an unavailable crowd view")
	check(camera.global_basis.z.dot(inverted.basis.z) > 0.997, "restore horizon without changing sightline")
	check_equal(camera.distance, zoom, "zoom preserved")
	scene._switch_camera()
	var looking := camera.global_basis
	_put_into_orbit(vessel, 2.0e9, 0)
	camera._process(0.0)
	check(world.get_reference() == &"sun" and camera.global_basis.is_equal_approx(looking), "same view in the Sun's frame")


func test_interplanetary_warp_limits() -> void:
	scene.start_again()
	_put_into_orbit(vessel)
	var original := Vessel.WARPS.find(100000.0)
	vessel.warp_index = original
	for rate in [500000.0, 1000000.0]:
		vessel.change_warp(1)
		check_equal(vessel._possible_warp(0.2), rate, "new level available in quiet orbit")
	vessel.change_warp(1)
	check_equal(vessel.warp_index, original + 2, "maximum level")
	vessel.warp = 1000000.0
	vessel.next_event = 120.0
	check(vessel._possible_warp(0.5) <= 60.0, "give the pilot time before a burn")
	check(vessel._possible_warp(3.0) * 3.0 <= 60.0, "a stalled frame cannot skip a burn")
	vessel.next_event = INF
	vessel.most_warp = 37.0
	check_equal(vessel._possible_warp(0.2), 37.0, "another crew has priority")
	check(vessel._possible_warp(3.0) * 3.0 <= 37.0, "a long frame respects the crew warning")
	vessel.most_warp = INF
	vessel.path.append({"body": "moon", "begins": vessel.core.get_time() + 140.0})
	check(vessel._possible_warp(3.0) * 3.0 <= 70.0, "approach the next reference in smaller steps")
	vessel.path.pop_back()
	vessel.path.append({"body": "phobos", "begins": vessel.core.get_time() + 140.0})
	check(vessel._possible_warp(3.0) * 3.0 <= 20.0, "slow down before a small moon")
	vessel.path.pop_back()
	vessel.air_density = 0.01
	check(vessel._possible_warp(0.2) <= Vessel.FASTEST_WITH_FORCES, "no fast coast through the atmosphere")
	vessel.air_density = 0.0
	vessel.change_warp(20)
	vessel.activate_stage()
	vessel.core.throttle = 1.0
	check(vessel.core.has_thrust() and vessel._possible_warp(0.2) <= Vessel.FASTEST_WITH_FORCES, "no fast coast under thrust")


func test_high_warp_approaching_air() -> void:
	scene.start_again()
	var earth: IgnBodyDef = world.system.bodies[1]
	var low := earth.radius_km * 1000.0 + 5000.0
	var high := earth.radius_km * 1000.0 + 90000.0
	_set_flight(vessel, 1, high, sqrt(earth.get_mu() * (2.0 / high - 2.0 / (low + high))))
	var danger := vessel.core.get_danger(world)
	check_equal(danger.get("kind"), "air", "atmosphere ahead")
	vessel.change_warp(Vessel.WARPS.size())
	vessel._process(3.0)
	check(vessel.core.get_time() < danger.get("time", 0.0) and vessel.air_density == 0.0, "even a long frame stops before atmospheric entry")


## A newly computed capture burn must limit this frame, not only the next one.
func test_mars_capture_at_maximum_warp() -> void:
	scene.start_again()
	var mars: IgnBodyDef = world.system.bodies[3]
	var radius := mars.radius_km * 1000.0
	var low := radius + FlightGuide.get_height_above(mars)
	var here := radius + 450000.0
	var excess := 650.0
	var tangent := low / here * sqrt(excess * excess + 2.0 * mars.get_mu() / low)
	var inward := sqrt(excess * excess + 2.0 * mars.get_mu() / here - tangent * tangent)
	_set_flight(vessel, 3, here, tangent, inward)
	vessel.activate_stage()
	vessel.core.throttle = 0.0
	vessel.change_warp(Vessel.WARPS.size())
	scene.pilot.guide.travel_to(&"rust")
	scene.pilot.autopilot = true
	scene.pilot._process(0.05)
	check_equal(vessel.get_burn_count(), 1, "capture planned this frame")
	if vessel.get_burn_count() == 1:
		var ignition := vessel.plan[0] - 0.5 * vessel.core.get_burn_time(vessel.core.get_burn_left(world).length())
		check(ignition > vessel.core.get_time(), "still approaching the burn")
		vessel._process(0.05)
		check(vessel.core.get_time() < ignition, "fast coast stops short of ignition")


## A bed for everybody, and an engine that needs several revolutions to leave.
func test_the_long_distance_ship() -> void:
	scene.design = ReadyMade.get_design(&"Stork")
	scene.start_again()
	var guide: FlightGuide = scene.pilot.guide
	check_equal(vessel.get_seats(), 6, "three places in the capsule and three in the quarters")
	check(vessel.is_sheltered(scene._person), "the player begins behind thick walls")
	scene.pilot.autopilot = true
	Engine.time_scale = 4.0
	await _wait(func() -> bool: return vessel.state == Vessel.State.FLYING, 2500)
	Engine.time_scale = 1.0
	_hold_still()
	await _fly(6000.0, func() -> bool: return guide.goal != FlightGuide.Goal.ORBIT, "into an orbit")
	var stages := vessel.core.get_stages()
	var left: float = stages.reduce(func(sum: float, stage: Dictionary) -> float: return sum + stage["speed_change"], 0.0)
	check(left > 2600.0, "a long way is left: %.0f m/s" % left)
	check(scene.agency.forecast(scene._person, vessel, Agency.MARS_DAYS * DAY) < 0.5, "good enough for Mars")

	# As a trial to the Moon, although nobody can land there.
	vessel.destination = &"moon"
	scene.pilot.autopilot = true
	check_equal(guide.next_step(vessel), "", "a way to the Moon")
	check(vessel.get_burn_count() > 1, "in %d pushes" % vessel.get_burn_count())
	var planned := 0.0
	for k in vessel.get_burn_count():
		planned += Vector3(vessel.plan[k * 4 + 1], vessel.plan[k * 4 + 2], vessel.plan[k * 4 + 3]).length()
	check(planned < 570.0, "with %.0f m/s" % planned)
	await _fly(400000.0, func() -> bool: return vessel.instruments["body"] == "moon" and guide.goal == FlightGuide.Goal.STAY and vessel.get_burn_count() == 0, "around the Moon")
	check(guide._corrections <= 3, "%d corrections" % guide._corrections)
	scene.pilot._process(0.05)
	check(not scene.pilot.autopilot and guide.visited, "it cannot land: " + scene.pilot.message)
	scene.pilot.autopilot = true
	await _fly(400000.0, func() -> bool: return guide.goal == FlightGuide.Goal.RETURN, "home")
	check_equal(vessel.get_people_of_stages().values(), [[scene._person]], "he sits in what will be dropped")
	check(vessel.move_to(scene._person, _find_part(&"capsule_three")), "over into the capsule")
	check_equal(vessel.get_people_of_stages(), {}, "now he comes home")
	await _fly(100000.0, func() -> bool: return vessel.state == Vessel.State.TOUCHING, "through the air")
	check(vessel.instruments["surface_speed"] < 10.5, "with its parachutes: %.1f m/s" % vessel.instruments["surface_speed"])


## The first part of this kind in the ship of the player.
func _find_part(id: StringName) -> StringName:
	for part in vessel.design.parts:
		if part.id == id:
			return StringName(part.name)
	return &""


## Two launches, one ship: Stork takes Robin along. Robin lands, Stork waits, and Stork alone goes home.
func test_mars_parking_before_the_return_window() -> void:
	scene.design = ReadyMade.get_design(&"Stork")
	scene.start_again()
	var guide: FlightGuide = scene.pilot.guide
	var mars: IgnBodyDef = world.system.bodies[3]
	var radius := mars.radius_km * 1000.0
	var low := radius + 38000.0
	var high := radius + 113000.0
	var speed := sqrt(mars.get_mu() * (2.0 / low - 2.0 / (low + high)))
	_set_flight(vessel, 3, low, speed)
	var now := vessel.core.get_time()
	var departure := now + 80.0 * FlightGuide.DAY
	var arrival := departure + 37.0 * FlightGuide.DAY
	check_equal(guide.fly_to_planet(vessel, &"home", departure, arrival), "", "return window")
	check_equal(guide.departs, departure, "preserve the departure date")
	check_equal(vessel.get_burn_count(), 1, "raise the low point before a long wait")
	if vessel.get_burn_count() == 1:
		check(vessel.plan[0] > now and vessel.plan[0] < now + 2000.0, "at the next apoapsis")
		check(vessel.plan[1] > 0.0, "prograde burn")
	guide.fly_to_planet(vessel, &"home", now + 3600.0, arrival)
	check_equal(vessel.get_burn_count(), 0, "no parking burn for an immediate departure")


func test_to_mars_and_back() -> void:
	scene.design = ReadyMade.get_design(&"Stork")
	for who: String in ["Lin", "Ada"]:
		scene.design.seat(who, scene.design.find_free_seat())
	scene.start_again()
	check_equal(vessel.get_people(), ["Lin", "Ada"] as Array[String], "a crew of two")
	var stork := vessel
	var mother := stork.id
	scene.pilot.autopilot = true
	Engine.time_scale = 4.0
	await _wait(func() -> bool: return vessel.state == Vessel.State.FLYING, 2500)
	Engine.time_scale = 1.0
	_hold_still()
	await _fly(6000.0, func() -> bool: return scene.pilot.guide.goal != FlightGuide.Goal.ORBIT, "into an orbit")
	scene.pilot._process(0.05)
	check("no lander" in scene.pilot.message, "asks for a lander: " + scene.pilot.message)

	scene.design = ReadyMade.get_design(&"Robin")
	scene.start_again()
	var robin := vessel.id
	_go_on_live()
	scene.pilot.set_target(stork)
	scene.pilot._process(0.0)
	var window := scene.pilot.guide._get_window(vessel) as Dictionary
	world.time_days += window["wait"] / 86400.0
	vessel._process(0.0)
	scene.pilot.guide._window = {}
	scene.pilot.autopilot = true
	Engine.time_scale = 4.0
	await _wait(func() -> bool: return vessel.state == Vessel.State.FLYING, 2500)
	Engine.time_scale = 1.0
	_hold_still()
	await _fly(60000.0, func() -> bool: return vessel.ships.size() == 2, "to the big ship")
	if vessel.ships.size() != 2:
		return
	var tanks := vessel.core.get_tanks()
	check(tanks.size() == 2, "docked, with %s" % [tanks.map(func(group: Dictionary) -> int: return roundi(group["fuel"]))])

	scene._steer(mother)
	var agency: Agency = scene.agency
	check(vessel.is_sheltered("Lin") and vessel.is_sheltered("Ada"), "behind thick walls")
	check_equal(vessel.crew.size(), 3, "with the one who has brought the lander")
	for who in vessel.crew.duplicate():
		vessel.move_to(who, _find_part(&"crew_quarters"))
	check(vessel.crew.all(vessel.is_sheltered), "all three behind the walls")
	var guide: FlightGuide = scene.pilot.guide
	check_equal(guide.next_step(vessel), "", "a way to Mars")
	check(guide.departs > vessel.core.get_time() and guide.arrives > guide.departs + 30.0 * 86400.0, "leaves in %.0f days, flies %.0f" % [(guide.departs - vessel.core.get_time()) / 86400.0, (guide.arrives - guide.departs) / 86400.0])
	scene.pilot.autopilot = true
	await _fly(4.0e7, func() -> bool: return vessel.instruments["body"] == "rust" and guide.goal == FlightGuide.Goal.STAY and vessel.get_burn_count() == 0 or vessel.id == robin, "around Mars")
	check(vessel.instruments["periapsis"] > 29000.0, "above the air: %.1f km" % (vessel.instruments["periapsis"] / 1000.0))
	await _fly(4000.0, func() -> bool: return vessel.id == robin, "over into the lander")
	stork = fleet.find(mother)
	stork.set_process(false)
	await _fly(60000.0, func() -> bool: return vessel.state == Vessel.State.TOUCHING, "down to the ground")
	vessel.set_process(true)
	scene.pilot.set_process(true)
	Engine.time_scale = 4.0
	await _wait(func() -> bool: return vessel.state == Vessel.State.RESTING, 5000)
	check_equal(vessel.state, Vessel.State.RESTING, "stands on Mars")
	check(vessel.global_basis.y.dot(world.get_vertical(vessel.global_position)) > 0.9, "upright")
	scene.get_out()
	check(player.is_active() and world.get_reference() == &"rust", "a walk")
	scene.board()

	scene.pilot._process(0.0)
	window = scene.pilot.guide._get_window(vessel) as Dictionary
	world.time_days += maxf(window["wait"] - 5.0, 0.0) / 86400.0
	vessel._process(0.0)
	stork._process(0.0)
	scene.pilot.guide._window = {}
	scene.pilot.autopilot = true
	await _wait(func() -> bool: return vessel.state == Vessel.State.FLYING, 9000)
	Engine.time_scale = 1.0
	check_equal(vessel.state, Vessel.State.FLYING, "up again: " + scene.pilot.guide.text)
	_hold_still()
	guide = scene.pilot.guide
	await _fly(90000.0, func() -> bool: return vessel.ships.size() == 2, "to the ship that waits")
	await _fly(9000.0, func() -> bool: return vessel.id == mother and vessel.ships.is_empty(), "everybody into the big ship")
	check_equal(vessel.crew.size(), 3, "all are there")
	await _fly(4.0e7, func() -> bool: return guide.goal == FlightGuide.Goal.RETURN, "home")
	check_equal(vessel.instruments["body"], "home", "at Earth")
	check(agency.get_worst(vessel) > 0.05 and agency.get_worst(vessel) < 1.0, "with %.0f %% of the radiation" % (agency.get_worst(vessel) * 100.0))
	for who in vessel.crew.duplicate():
		vessel.move_to(who, _find_part(&"capsule_three"))
	check_equal(vessel.get_people_of_stages(), {}, "everybody in the capsule")
	await _fly(100000.0, func() -> bool: return vessel.state == Vessel.State.TOUCHING, "through the air")
	check(vessel.instruments["surface_speed"] < 10.5, "with its parachutes: %.1f m/s" % vessel.instruments["surface_speed"])


func test_the_big_ship_and_its_lander() -> void:
	scene.design = ReadyMade.get_design(&"Albatross")
	scene.start_again()
	var guide: FlightGuide = scene.pilot.guide
	check_equal(vessel.vessel_name, "Albatross", "the big ship")
	check_equal(vessel.ships.size(), 2, "carries another one")
	check_equal(vessel.crew.size(), 1, "with only the player")
	var mother := vessel.id
	var wren := vessel.get_lander()
	check_equal(vessel.ships[wren]["name"], "Wren", "a lander")
	check_equal(vessel.core.get_tanks().size(), 2, "with its own tanks")
	scene.pilot.autopilot = true
	Engine.time_scale = 4.0
	await _wait(func() -> bool: return vessel.state == Vessel.State.FLYING, 2500)
	Engine.time_scale = 1.0
	_hold_still()
	await _fly(4000.0, func() -> bool: return guide.goal != FlightGuide.Goal.ORBIT, "into an orbit")
	var left := 0.0
	for stage: Dictionary in vessel.core.get_stages():
		left += stage["speed_change"]
	check(left > 1000.0, "with %.0f m/s left" % left)
	await _fly(400000.0, func() -> bool: return vessel.instruments["body"] == "moon" and guide.goal == FlightGuide.Goal.STAY and vessel.get_burn_count() == 0 or vessel.id == wren, "around the Moon")
	await _fly(4000.0, func() -> bool: return vessel.id == wren, "over into the lander")
	check_equal(fleet.get_ships().size(), 2, "two ships now")
	var ship := fleet.find(mother)
	check(ship != null and ship.crew.is_empty() and vessel.crew.size() == 1, "nobody stays, he goes down")
	ship.set_process(false)
	await _fly(30000.0, func() -> bool: return vessel.state == Vessel.State.TOUCHING, "down to the ground")
	vessel.set_process(true)
	scene.pilot.set_process(true)
	Engine.time_scale = 4.0
	await _wait(func() -> bool: return vessel.state == Vessel.State.RESTING, 5000)
	check_equal(vessel.state, Vessel.State.RESTING, "stands on the Moon")
	check(vessel.global_basis.y.dot(world.get_vertical(vessel.global_position)) > 0.9, "upright")
	scene.get_out()
	check(player.is_active() and world.get_reference() == &"moon", "a walk")
	scene.board()

	# Up again, to the ship that waits.
	scene.pilot.autopilot = true
	await _wait(func() -> bool: return vessel.state == Vessel.State.FLYING, 9000)
	Engine.time_scale = 1.0
	check_equal(vessel.state, Vessel.State.FLYING, "up again: " + scene.pilot.guide.text)
	_hold_still()
	guide = scene.pilot.guide
	await _fly(60000.0, func() -> bool: return vessel.ships.size() == 2, "to the ship that waits")
	check(vessel.core.get_gas_speed() > 1.0, "gas is left")

	# What is left in the tanks of the lander is good for the way home.
	var tanks := vessel.core.get_tanks()
	var big: Dictionary = tanks.filter(func(group: Dictionary) -> bool: return group["member"] == mother)[0]
	var small: Dictionary = tanks.filter(func(group: Dictionary) -> bool: return group["member"] == wren)[0]
	var mass: float = vessel.core.get_mass()
	vessel.pump_into = big["key"]
	for i in 20:
		vessel._process(0.05)
	var pumped: float = _get_fuel(big["key"]) - big["fuel"]
	check_near(pumped, minf(Vessel.PUMP, small["fuel"]), 3.0, "a second of pumping, of %.0f kg" % small["fuel"])
	for i in 200:
		vessel._process(0.05)
	check_equal(vessel.pump_into, &"", "the pump stops by itself")
	check_near(_get_fuel(small["key"]), 0.0, 0.01, "nothing is left in the lander")
	check_near(_get_fuel(big["key"]), big["fuel"] + small["fuel"], 0.1, "everything is in the big ship")
	check_near(vessel.core.get_mass(), mass, 0.1, "and nothing is lost")

	await _fly(9000.0, func() -> bool: return vessel.id == mother and vessel.ships.is_empty(), "everybody into the big ship")
	check_equal(vessel.crew.size(), 1, "he is there")
	check_equal(fleet.get_ships().size(), 2, "the lander stays behind")
	await _fly(400000.0, func() -> bool: return guide.goal == FlightGuide.Goal.RETURN, "home")
	await _fly(100000.0, func() -> bool: return vessel.state == Vessel.State.TOUCHING, "through the air")
	check_equal(vessel.instruments["body"], "home", "at home")
	check(vessel.instruments["surface_speed"] < 10.5, "with its parachutes: %.1f m/s" % vessel.instruments["surface_speed"])


## A cabin on the lower stage, as for a pilot who lands it again. Everybody stays in his half.
func test_people_in_both_halves() -> void:
	var design := ReadyMade.get_design(&"Heron")
	var tank := design.parts.find_custom(func(part: VesselDesign.Part) -> bool: return part.id == &"tank_wide")
	check(tank >= 0, "a lower stage")
	var cabin := design.attach(&"capsule", &"Bottom", tank, &"Top") if false else -1
	if cabin < 0:
		# Beside the wall: only the places matter here.
		cabin = design.add(&"lander_cabin", tank, design.parts[tank].at * Transform3D(Basis.IDENTITY, Vector3(2.4, 1.0, 0.0)))
	design.seat("Lin", cabin)
	design.seat("Ada", 0)
	scene.design = design
	scene._person = "Lin"
	scene.start_again()
	check_equal(vessel.crew.size(), 2, "two on board")
	check_equal(scene._person, "Lin", "the player sits below")
	var upper := vessel
	var falls := vessel.get_people_of_stages()
	check_equal(falls.values(), [["Lin"]], "one can see it coming")
	_put_into_orbit(vessel)
	scene.pilot.autopilot = true
	for i in 6:
		vessel.activate_stage()
		if vessel.crew.size() == 1:
			break
	check_equal(upper.crew, ["Ada"] as Array[String], "she is in the upper half")
	scene._process(0.0)
	check(vessel != upper and scene.pilot.active and scene.pilot.vessel == vessel, "the player goes along with his half")
	check_equal(vessel.crew, ["Lin"] as Array[String], "alone")
	check(vessel.is_ship() and vessel.id > 0 and vessel.id != upper.id and vessel in fleet.get_ships(), "a ship of its own: " + vessel.vessel_name)
	check(vessel.core.get_stages().any(func(stage: Dictionary) -> bool: return stage["speed_change"] > 100.0), "with an engine and fuel")
	vessel.core.throttle = 1.0
	check(vessel.core.has_thrust(), "that runs")
	check(upper.own_pilot != null and upper.own_pilot.autopilot, "the upper half flies on with its autopilot")
	var saved: Dictionary = JSON.parse_string(JSON.stringify(vessel.write(), "", false, true))
	check_equal(saved["seats"].keys(), ["Lin"], "remembered")
	# An accident of this half hurts only its own people.
	vessel.destroy(80.0)
	check(scene.agency.is_hurt("Lin") and not scene.agency.is_hurt("Ada"), "only he is hurt")


## The same inside a ship that is docked to another one: the lower half needs a number of its own.
func test_quarters_fall_off_a_docked_ship() -> void:
	scene.design = ReadyMade.get_design(&"Stork")
	scene.design.seat("Lin", scene.design.parts.find_custom(func(part: VesselDesign.Part) -> bool: return part.id == &"capsule_three"))
	scene.design.seat("Ada", scene.design.find_free_seat())
	scene.start_again()
	_put_into_orbit(vessel)
	vessel.name_ships()
	var other: Vessel = scene._spawn(ReadyMade.get_design(&"Robin"))
	fleet.add(other)
	check(vessel.is_sheltered("Ada") and not vessel.is_sheltered("Lin"), "one here, one there")
	var id := vessel.id
	var port: Dictionary = vessel.core.get_free_ports(world)[0]
	var theirs: Dictionary = other.core.get_free_ports(world)[0]
	vessel.dock(other, StringName(port["name"]), StringName(theirs["name"]))
	fleet.remove(other)
	check_equal(vessel.ships.size(), 2, "docked")
	for i in 8:
		vessel.activate_stage()
		if not "Ada" in vessel.crew:
			break
	var hers := fleet.find_crew("Ada")
	check(hers != null and hers != vessel and hers.id != id, "the quarters are a ship of their own")
	check(vessel.id == id and "Lin" in vessel.crew and not "Lin" in hers.crew, "and he is still in the old one")
	var numbers := {}
	for ship in fleet.vessels:
		for number: int in ship.ships.keys() if not ship.ships.is_empty() else [ship.id]:
			check(not numbers.has(number), "number %d only once" % number)
			numbers[number] = true


## By hand: the clock waits once for a planned burn, and then it lets go.
func test_a_burn_that_nobody_wants() -> void:
	scene.design = ReadyMade.get_design(&"Heron")
	scene.start_again()
	_put_into_orbit(vessel)
	var guide: FlightGuide = scene.pilot.guide
	check_equal(guide.next_step(vessel), "", "a way to the Moon")
	check(vessel.get_burn_count() > 0, "a burn is planned")
	_hold_still()
	var time := vessel.plan[0]
	var slowest := INF
	for i in 40000:
		if vessel.core.get_time() > time + 20000.0:
			break
		if vessel.warp_index < 6:
			vessel.change_warp(1)
		scene.pilot._process(0.05)
		vessel._process(0.05)
		if absf(vessel.core.get_time() - time) < 200.0:
			slowest = minf(slowest, vessel.warp)
	check(slowest < 4.5, "it slows down before the burn: x%.1f" % slowest)
	check(vessel.core.get_time() > time + 20000.0, "and goes on afterwards")
	check_equal(vessel.get_burn_count(), 0, "the burn is off the plan")
	check_equal(guide.goal, FlightGuide.Goal.STAY, "and the journey with it")


## MP8. The test driver operates AIM, staging, throttle and the clock. No AP calls.
func test_manual_mars_journey() -> void:
	scene.design = ReadyMade.get_design(&"Stork")
	scene.start_again()
	var controls: Pilot = scene.pilot
	controls.toggle_aim(Pilot.Aim.RING)
	vessel.activate_stage()
	vessel.core.throttle = 1.0
	Engine.time_scale = 4.0
	await _wait(func() -> bool: return vessel.state == Vessel.State.FLYING, 2500)
	Engine.time_scale = 1.0
	_hold_still()
	var step := 0.05
	for frame in 15000:
		controls._process(step)
		if controls.guide.wants_stage:
			vessel.activate_stage()
		vessel.core.throttle = 1.0 if controls.guide.throttle > 0.0 else 0.0
		vessel._process(step)
		if controls.guide.goal == FlightGuide.Goal.STAY or controls.autopilot:
			break
	vessel.core.throttle = 0.0
	check(not controls.autopilot and vessel.instruments.periapsis > vessel._top_of_air(), "manual parking orbit")
	var chart: TransferPanel = scene._map._transfer
	var map: FlightMap = scene._map
	controls.set_destination(&"rust")
	var key := InputEventAction.new()
	key.action = &"next_step"
	key.pressed = true
	controls._unhandled_input(key)
	var first := controls.guide.departs
	print("MP8 nearest day ", first / DAY, " · ", controls.message, " budget ", MissionRoutes.available(vessel.core))
	check(first > 0.0 and not controls.autopilot, "N finds a date without flying")
	if first <= 0.0:
		return
	map.toggle()
	map._process(0.0)
	check(chart.open(&"rust"), "in-flight planner")
	check_near(chart._chosen.departs, first, 0.001, "N and the chart agree on the nearest usable departure")
	chart._recommend(MissionRoutes.Choice.BALANCED)
	chart._describe()
	print("MP8 chosen day ", chart._chosen.departs / DAY, " flight ", (chart._chosen.arrives - chart._chosen.departs) / DAY)
	check(controls.guide.departs == first, "preview does not commit")
	chart._on_go()
	check(not chart.visible and vessel.wish.size() == 2, "accept a different route: " + chart._failure)
	if chart.visible:
		return
	map.toggle()
	var accepted := vessel.wish.duplicate()
	controls.plan_next()
	map._panel._next.pressed.emit()
	check(controls.guide.departs == accepted[0] and controls.guide.arrives == accepted[1], "both commands honour the selected dates")
	var departure: Dictionary = controls.events().filter(func(e): return e.id == "departure")[0]
	controls.warp_to(departure)
	var error_made := false
	var restored := false
	var missed := false
	var replacement := false
	var captured := false
	var predicted := -1.0
	var closest := INF
	var previous := -1.0
	var burns := []
	var initial_budget := MissionRoutes.available(vessel.core)
	var checked_split := false
	for frame in 95000:
		if controls.autopilot or vessel.state != Vessel.State.FLYING:
			break
		var core := vessel.core
		var now := core.get_time()
		if vessel.instruments.body == "sun" and not restored:
			var snapshot: Dictionary = JSON.parse_string(JSON.stringify(scene._write(), "", false, true))
			scene._read(snapshot)
			_hold_still()
			vessel._process(0.0)
			check(not controls.autopilot and vessel.destination == &"rust" and vessel.wish.size() == 2, "itinerary in the Sun frame after reload")
			for k in 2:
				check_near(vessel.wish[k], accepted[k], 0.000001, "chosen dates survive JSON reload")
			controls._unhandled_input(key)
			restored = true
			continue
		if vessel.instruments.body == "rust":
			closest = minf(closest, vessel.instruments.height)
			if predicted < 0.0 and not vessel.path.is_empty():
				predicted = vessel.path[0].lowest
			if controls.guide.goal == FlightGuide.Goal.STAY and vessel.get_burn_count() == 0 and vessel.instruments.apoapsis < 200000.0:
				captured = true
				break
		controls._process(step)
		if controls.guide.wants_stage:
			vessel.activate_stage()
		if vessel.get_burn_count() > 0:
			var moment := vessel.plan[0]
			var speed := core.get_burn_left(world).length()
			var ignition := moment - core.get_burn_time(speed) * 0.5
			if moment != previous:
				previous = moment
				print("MP8 ", vessel.burn_purpose, " day ", moment / DAY, " speed ", speed, " at ", vessel.instruments.body)
			if not checked_split and vessel.burn_purpose == "Departure":
				checked_split = true
				check(vessel.get_burn_count() > 1 and not vessel.coast_path.is_empty(), "split departure and coast")
			if restored and not missed and vessel.burn_purpose == "Correction":
				# Coast straight through the first scheduled correction, hands off the throttle.
				if now < moment + 60.0 and ignition - now > 60.0:
					vessel.change_warp(10)
				vessel._process(step)
				continue
			if restored and missed and not replacement and vessel.burn_purpose == "Correction":
				map.toggle()
				map._process(0.0)
				map._update_events(0.25)
				map._list.get_child(0).get_child(0).pressed.emit()
				map._draw_burn_handles_for_test()
				check(map._handles.size() == 6 and not vessel.coast_path.is_empty(), "editable replacement and coast comparison")
				map.toggle()
				replacement = true
			if core.is_burning() and vessel.burn_purpose == "Departure" and vessel.get_burn_count() == 1 and speed < 0.8 and not error_made:
				var cut := InputEventAction.new()
				cut.action = &"throttle_cut"
				cut.pressed = true
				controls._unhandled_input(cut)
				map.toggle()
				map._process(0.25)
				var end: Button = map._list.get_child(0).get_child(1)
				check(end.text == "End burn" and not end.disabled, "accept early cutoff from the map")
				end.pressed.emit()
				map.toggle()
				print("MP8 early cutoff ", speed, " m/s")
				error_made = not core.is_burning() and vessel.plan.is_empty()
			elif core.is_burning() or (now >= ignition and controls.guide.direction.dot(vessel.instruments.nose) > 0.985):
				if not core.is_burning() and core.throttle == 0.0:
					burns.append([vessel.burn_purpose, speed])
				vessel.stop_warp()
				var accel := maxf(vessel.instruments.gravity * vessel.instruments.thrust_to_weight, 0.1)
				core.throttle = clampf(speed / (accel * 0.65), 0.004, 1.0)
			elif ignition - now > 45.0:
				vessel.change_warp(10)
		elif restored and not missed and controls.message.contains("not made"):
			missed = true
			check(vessel.destination == &"rust", "a missed burn does not discard Mars")
			map._panel._next.pressed.emit()
			print("MP8 request replacement ", controls.message, " · ", controls.guide.text)
		elif controls.guide.waits > 30.0 and controls.warp_event.is_empty():
			vessel.change_warp(10)
		vessel._process(step)
		if frame % 10000 == 0:
			print("MP8 step ", frame, " day ", now / DAY, " ", controls.guide.text, " · ", vessel.warp)
		if frame % 200 == 0:
			await tree.process_frame
	print("MP8 burns ", burns, " corrections ", controls.guide.correction_log, " departure budget ", initial_budget, " fuel kg ", vessel.instruments.fuel, " predicted/actual m ", predicted, " / ", closest, " apsides ", vessel.instruments.periapsis, " / ", vessel.instruments.apoapsis, " margin ", MissionRoutes.available(vessel.core))
	check(error_made and restored and missed and replacement, "manual escape error, reload, miss and recovery")
	check(predicted > 0.0 and absf(predicted - closest) < 10000.0, "predicted approach agrees within 10 km of closest point during braking")
	check(MissionRoutes.available(vessel.core) > MissionRoutes.HOME_RESERVE, "reserve intact")
	check(captured and not controls.autopilot and vessel.instruments.periapsis > vessel._top_of_air(), "stable manual capture: " + controls.guide.text)


func test_mission_route_choices() -> void:
	var costs := PackedFloat32Array()
	costs.resize(MissionRoutes.WIDTH * MissionRoutes.HEIGHT)
	costs.fill(-1.0)
	var grid := {"first": 0.0, "last": 149.0 * DAY, "shortest": DAY, "longest": 84.0 * DAY, "cost": costs}
	costs[0] = 950.0 # Enough to leave but not to capture with reserve.
	costs[1 + 30 * MissionRoutes.WIDTH] = 750.0
	costs[1 + 40 * MissionRoutes.WIDTH] = 740.0 # Same departure: prefer the cheaper one.
	costs[3 + 8 * MissionRoutes.WIDTH] = 700.0
	costs[8 + 6 * MissionRoutes.WIDTH] = 600.0
	costs[22 + 2 * MissionRoutes.WIDTH] = 710.0
	var modes := MissionRoutes.Choice
	for pair in [[modes.FIRST, 1], [modes.ARRIVAL, 3], [modes.SHORTEST, 22], [modes.CHEAPEST, 8], [modes.BALANCED, 8]]:
		var route := MissionRoutes.rank(grid, pair[0], 1000.0, 100.0)
		check_equal(route.column, pair[1], MissionRoutes.LABELS[pair[0]])
		if pair[0] == modes.FIRST:
			check_near(route.arrives, 42.0 * DAY, 0.01, "ties use cost, not arrival")
	check(MissionRoutes.rank(grid, modes.FIRST, 600.0, 100.0).is_empty(), "no affordable route")


func test_mission_map_and_dates() -> void:
	scene.design = ReadyMade.get_design(&"Stork")
	scene.start_again()
	_put_into_orbit(vessel)
	_hold_still()
	var controls: Pilot = scene.pilot
	var map: FlightMap = scene._map
	map.toggle()
	map._process(0.0)
	map._target_body(&"rust", false)
	map.center_on({"body": &"sun"})
	check_equal(vessel.destination, &"rust", "focus is not a target")
	var now := vessel.core.get_time()
	vessel.add_burn(now + 320.0, Vector3(120.12345, 0, 0))
	var coast: Array = vessel.coast_path.duplicate(true)
	var high: float = vessel.path[0].highest
	vessel.add_burn(now + 970.0, Vector3(14, 0, 0))
	map._process(0.25)
	for index in 2:
		map._list.get_child(index).get_child(0).pressed.emit()
		check_equal(map._panel.index, index, "list selects the right node")
		check_equal(map._centre_burn, index, "centred on the burn")
		map._draw_burn_handles_for_test()
		check_equal(map._handles.size(), 6, "all six arrows")
		for a in map._handles.size():
			check_equal(map._find_handle(map._handles[a][0]), a, "individual hit areas")
	map._panel._process(0.0)
	map._panel._numbers[2].value = 0.018
	check_near(vessel.plan[6], 0.018, 0.00001, "tiny sideways correction")
	check_equal(FlightHud.burn_speed(0.018), "0.018 m/s", "small corrections remain readable in flight")
	check_equal(vessel.coast_path, coast, "same coast after adding and editing nodes")
	map._panel._remove()
	check_equal(vessel.get_burn_count(), 1, "delete the second node")
	vessel.set_burn(0, now + 320, Vector3(42, 1, 0))
	check(vessel.path[0].highest != high and vessel.coast_path == coast, "only powered prediction changes")
	var edited := vessel.plan.duplicate()
	var switches := [controls.holds, controls.aim, controls.autopilot, vessel.warp_index, vessel.core.throttle]
	map._panel._next.pressed.emit()
	controls.plan_next()
	check_equal(vessel.plan, edited, "repeat requests preserve edits")
	check_equal([controls.holds, controls.aim, controls.autopilot, vessel.warp_index, vessel.core.throttle], switches, "planning does not operate controls")
	controls.discard_burn(0)
	check(vessel.coast_path.is_empty() and not vessel.path.is_empty(), "one path without nodes")
	vessel.wish = PackedFloat64Array([now - 1.0, now + 30.0 * DAY])
	var saved: Dictionary = JSON.parse_string(JSON.stringify(scene._write(), "", false, true))
	scene._read(saved)
	_hold_still()
	vessel._process(0.0)
	controls.plan_next()
	check(controls.message.contains("stale") and vessel.wish[0] < now, "missed date isn't quietly changed: " + controls.message)
	check_equal(vessel.destination, &"rust", "Mars is remembered")
	controls.guide.travel_to(&"rust")
	controls.guide.departs = vessel.wish[0]
	controls.guide.arrives = vessel.wish[1]
	vessel.itinerary = {"explicit": true, "departure": vessel.wish[0], "arrival": vessel.wish[1]}
	controls.guide._wait_to_leave(vessel, &"rust")
	check(vessel.itinerary.has("stale") and vessel.itinerary.departure < now and vessel.plan.is_empty(), "do not reroll a player-selected departure")
	controls.set_destination(&"")
	check(vessel.wish.is_empty() and vessel.itinerary.is_empty(), "explicit clear")
	controls.let_go()
	check(map._transfer.open(&"rust"), "inspect without a pilot")
	check(map._transfer._observer and not map._transfer._go.visible, "no acceptance on foot")
	map._transfer._on_go()
	check_equal(vessel.destination, &"", "preview is read-only")


func test_mission_event_warp() -> void:
	scene.design = ReadyMade.get_design(&"Heron")
	scene.start_again()
	_put_into_orbit(vessel)
	_hold_still()
	var controls: Pilot = scene.pilot
	var time := vessel.core.get_time() + 1250.0
	vessel.add_burn(time, Vector3(8, 0, 0))
	controls.warp_to(controls.events()[0])
	check(not controls.warp_event.is_empty(), "start event warp")
	vessel.most_warp = 1.0
	controls._process(0.05)
	check(controls.warp_event.is_empty() and vessel.warp_index == 0, "crew warning interrupts warp")
	vessel.most_warp = INF
	controls.warp_to(controls.events()[0])
	vessel.set_burn(0, time + 60.0, Vector3(10, 0, 0))
	controls._process(0.05)
	check(controls.warp_event.is_empty() and vessel.warp_index == 0, "cancel on edit")
	controls.warp_to(controls.events()[0])
	controls.cancel_event()
	check(controls.warp_event.is_empty() and vessel.warp_index == 0, "cancel by hand")
	var event := controls.events()[0]
	controls.warp_to(event)
	for frame in 600:
		controls._process(0.05)
		vessel._process(0.05)
		if controls.warp_event.is_empty():
			break
	var lead: float = event.at - vessel.core.get_time()
	check(lead >= 44.9 and lead < 54.0, "preparation time: %.2f s" % lead)
	check(vessel.warp_index == 0 and not vessel.core.is_burning() and vessel.core.throttle == 0.0 and vessel.get_burn_count() == 1, "no ignition or missed node")


func test_mission_fresh_intercept() -> void:
	scene.design = ReadyMade.get_design(&"Stork")
	scene.start_again()
	_put_into_orbit(vessel, 5.7e9, 0)
	for stage in 3:
		vessel.activate_stage()
	vessel.core.throttle = 0.0
	_hold_still()
	var controls: Pilot = scene.pilot
	var map: FlightMap = scene._map
	vessel.destination = &"rust"
	vessel.itinerary = {"arrival": vessel.core.get_time() - 1.0, "started": true, "to": "rust"}
	var previous := vessel.itinerary.duplicate(true)
	map.toggle()
	map._process(0.0)
	map._panel._planet.pressed.emit()
	check(map._transfer.visible and map._transfer._origin == &"sun" and map._transfer._to == &"rust", "inspect actual solar flight")
	map._transfer.hide()
	check_equal(vessel.itinerary, previous, "preview left itinerary unchanged")
	check(FlightGuide.encounter(vessel.path, &"rust").is_empty(), "original course misses Mars")
	map._panel._next.pressed.emit()
	check(vessel.burn_purpose == "Intercept" and vessel.get_burn_count() == 1, "new intercept: " + controls.message)
	check(not FlightGuide.encounter(vessel.path, &"rust").is_empty(), "new path encounters Mars")
	check(vessel.destination == &"rust" and not controls.autopilot, "no retarget or automatic ignition")
	var first := vessel.plan.duplicate()
	controls.discard_burn(0)
	controls.guide.travel_to(&"rust")
	controls.guide.departs = vessel.core.get_time() + 1.0 # No longer time to prepare this automatic choice.
	controls.guide.arrives = vessel.itinerary.arrival
	controls.guide._wait_to_leave(vessel, &"rust")
	check(not vessel.itinerary.has("stale") and vessel.plan == first, "replace an unusable automatic date with the next feasible one")


func test_mission_ship_and_planet_targets() -> void:
	scene.design = ReadyMade.get_design(&"Stork")
	scene.start_again()
	_put_into_orbit(vessel)
	_hold_still()
	var stork := vessel.id
	var controls: Pilot = scene.pilot
	var robin: Vessel = scene._spawn(ReadyMade.get_design(&"Robin"))
	fleet.add(robin)
	var number := robin.id
	var now := vessel.core.get_time()
	var dates := PackedFloat64Array([now + 62 * DAY, now + 111 * DAY])
	vessel.wish = dates.duplicate()
	vessel.itinerary = {"explicit": true, "departure": dates[0], "arrival": dates[1], "to": "rust"}
	robin.destination = &"rust"
	robin.get_pilot().set_target(vessel)
	check(robin.get_target() == vessel and robin.destination == &"rust", "Robin can rendezvous without losing Mars")
	controls.set_target(robin)
	check(controls.vessel.wish == dates and vessel.destination == &"rust", "docking target independent of dates")
	var port: Dictionary = vessel.core.get_free_ports(world)[0]
	var other: Dictionary = robin.core.get_free_ports(world)[0]
	vessel.dock(robin, StringName(port.name), StringName(other.name))
	fleet.remove(robin)
	controls.finish_docking("Robin")
	vessel.control(number)
	check(vessel.destination == &"rust" and vessel.wish.is_empty(), "Robin does not inherit Stork's itinerary")
	vessel.control(stork)
	check(vessel.wish == dates and vessel.itinerary.arrival == dates[1], "Stork keeps its dates after docking and switching")
