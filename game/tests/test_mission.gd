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
	check(Agency.expect(1, 0, Agency.MOON_DAYS) < 0.1, "a capsule is enough for the Moon")
	check(Agency.expect(1, 0, 46.0) > 2.0, "but not for Mars")
	check(Agency.expect(3, 3, Agency.MARS_DAYS) < 0.5, "with crew quarters it is")
	check_near(Agency.expect(2, 1, 20.0), 0.525, 0.03, "two share one bed")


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
	check_equal(agency.get_time_left(vessel), INF, "for as long as he likes")

	_put_far_away(vessel)
	var left := agency.get_time_left(vessel)
	check(left > 19.0 * DAY and left < 21.0 * DAY, "%.1f days" % (left / DAY))
	var warned := []
	agency.exposed.connect(func(name: String, _ship: Vessel, level: float) -> void: warned.append([name, level]))
	agency.live(14.0 * DAY)
	check(agency.get_dose(who) > 0.68 and warned.is_empty() and agency.get_exposed(vessel).is_empty(), "%.2f, no reason to worry" % agency.get_dose(who))
	agency.live(1.5 * DAY)
	check_equal(warned, [[who, 0.75]], "a warning")
	agency.live(0.1 * DAY)
	check_equal(warned.size(), 1, "only once")
	scene.pilot._process(0.0)
	check("fly home" in scene.pilot.guide.text and who in scene.pilot.guide.text, scene.pilot.guide.text)
	check(scene._hud._describe_crew().begins_with("Radiation 77 %"), scene._hud._describe_crew())

	var saved: Dictionary = bytes_to_var(var_to_bytes(scene._write()))
	var before := agency.get_dose(who)
	scene._read(JSON.parse_string(JSON.stringify(saved, "", false, true)))
	check_near(agency.get_dose(who), before, 1e-6, "also after loading")
	var guide: FlightGuide = scene.pilot.guide
	check("crew quarters" in guide.fly_to_planet(vessel, &"rust"), "the guide does not fly to Mars like that")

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
	check_equal(vessel.crew.size(), 2, "two on board")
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


func _put_into_orbit(which: Vessel, far := 260000.0) -> void:
	var data := which.write()
	data["state"] = "flying"
	data["reference"] = 1
	data["place"] = [far, 0.0, 0.0]
	data["velocity"] = [0.0, 0.0, -sqrt(9.81 * 200000.0 * 200000.0 / far)]
	data["momentum"] = [0.0, 0.0, 0.0]
	which.read(data)
	which._process(0.0)
	scene.pilot.guide.set_goal(FlightGuide.Goal.STAY)


## A bed for everybody, and an engine that needs several revolutions to leave.
func test_the_long_distance_ship() -> void:
	scene.design = ReadyMade.get_design(&"Stork")
	scene.start_again()
	var guide: FlightGuide = scene.pilot.guide
	check_equal(vessel.get_beds(), 3, "three beds")
	check_equal(vessel.get_seats(), 3, "three seats")
	scene.pilot.autopilot = true
	Engine.time_scale = 4.0
	await _wait(func() -> bool: return vessel.state == Vessel.State.FLYING, 2500)
	Engine.time_scale = 1.0
	_hold_still()
	await _fly(6000.0, func() -> bool: return guide.goal != FlightGuide.Goal.ORBIT, "into an orbit")
	var stages := vessel.core.get_stages()
	var left: float = stages.reduce(func(sum: float, stage: Dictionary) -> float: return sum + stage["speed_change"], 0.0)
	check(left > 2600.0, "a long way is left: %.0f m/s" % left)
	check(scene.agency.forecast(vessel, Agency.MARS_DAYS * DAY) < 0.5, "thick walls: %.2f" % scene.agency.forecast(vessel, Agency.MARS_DAYS * DAY))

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
	await _fly(100000.0, func() -> bool: return vessel.state == Vessel.State.TOUCHING, "through the air")
	check(vessel.instruments["surface_speed"] < 10.5, "with its parachutes: %.1f m/s" % vessel.instruments["surface_speed"])


## Two launches, one ship: Stork takes Robin along. Robin lands, Stork waits, and Stork alone goes home.
func test_to_mars_and_back() -> void:
	scene.design = ReadyMade.get_design(&"Stork")
	scene.start_again()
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
	check(vessel.get_beds() >= vessel.crew.size(), "a bed for everybody")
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
	check_equal(vessel.crew.size(), 2, "both are there")
	await _fly(4.0e7, func() -> bool: return guide.goal == FlightGuide.Goal.RETURN, "home")
	check_equal(vessel.instruments["body"], "home", "at Earth")
	check(agency.get_worst(vessel) > 0.05 and agency.get_exposed(vessel).is_empty(), "with %.0f %% of the radiation" % (agency.get_worst(vessel) * 100.0))
	await _fly(100000.0, func() -> bool: return vessel.state == Vessel.State.TOUCHING, "through the air")
	check(vessel.instruments["surface_speed"] < 10.5, "with its parachutes: %.1f m/s" % vessel.instruments["surface_speed"])


func test_the_big_ship_and_its_lander() -> void:
	scene.design = ReadyMade.get_design(&"Albatross")
	scene.start_again()
	var guide: FlightGuide = scene.pilot.guide
	check_equal(vessel.vessel_name, "Albatross", "the big ship")
	check_equal(vessel.ships.size(), 2, "carries another one")
	check_equal(vessel.crew.size(), 2, "with a crew of two")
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
	check(ship != null and ship.crew.size() == 1 and vessel.crew.size() == 1, "one stays, one goes down")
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
	check_equal(vessel.crew.size(), 2, "both are there")
	check_equal(fleet.get_ships().size(), 2, "the lander stays behind")
	await _fly(400000.0, func() -> bool: return guide.goal == FlightGuide.Goal.RETURN, "home")
	await _fly(100000.0, func() -> bool: return vessel.state == Vessel.State.TOUCHING, "through the air")
	check_equal(vessel.instruments["body"], "home", "at home")
	check(vessel.instruments["surface_speed"] < 10.5, "with its parachutes: %.1f m/s" % vessel.instruments["surface_speed"])
