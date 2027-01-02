extends TestCase
## One world: vessels and stages go on while the player is elsewhere.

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


## Lets the time of the world go by for everything that the player does not fly.
func _pass(time: float, step := 20.0, stop := func() -> bool: return false) -> void:
	var left := time
	while left > 0.0 and not stop.call():
		var now := minf(step, left)
		left -= now
		world.time_days += now / 86400.0
		for other in fleet.vessels.duplicate():
			if not other.is_followed:
				other._process(now)
		fleet._process(now)
		await tree.process_frame


## Puts the vessel of the pad into a path around Earth: heights of the lowest and highest point, m.
func _in_orbit(kind: StringName, low: float, high: float, upwards := false) -> Vessel:
	scene.design = ReadyMade.get_design(kind)
	scene.start_again()
	return _throw(vessel, low, high, upwards)


func _throw(which: Vessel, low: float, high: float, at_low := false) -> Vessel:
	var mu := 9.81 * 200000.0 * 200000.0
	var near := 200000.0 + low
	var far := 200000.0 + high
	var r := near if at_low else far
	var speed := sqrt(mu * (2.0 / r - 2.0 / (near + far)))
	var data := which.write()
	data["state"] = "flying"
	data["time"] = world.get_time_seconds()
	data["reference"] = 1
	data["place"] = [r, 0.0, 0.0]
	data["velocity"] = [0.0, 0.0, -speed]
	data["momentum"] = [0.0, 0.0, 0.0]
	which.read(data)
	which._process(0.0)
	return which


## Set saved skin temperatures, not editor ratings. The live process decides what fails.
func _heat(ship: Vessel, values: Dictionary, empty_tanks := false) -> void:
	var data := ship.write()
	for part: Dictionary in data.parts:
		if values.has(StringName(part.name)):
			part.temperature = values[StringName(part.name)]
			if empty_tanks:
				part.fuel = 0.0
	ship.read(data)
	ship._process(0.0)


func _tandem() -> Vessel:
	var design := VesselDesign.new()
	design.add(&"capsule", -1, Transform3D.IDENTITY)
	design.attach(&"tank_small", &"Top", 0, &"Bottom")
	design.attach(&"capsule", &"Top", 1, &"Bottom")
	design.parts[0].people.append("Lin")
	design.parts[2].people.append("Ada")
	scene.design = design
	scene.start_again()
	return _throw(vessel, 60000, 60000)


func test_a73c_breakup_blast_and_crew_transfer() -> void:
	var ship := _tandem()
	var tank := ship.design.parts[1].name
	var first := ship.design.parts[0].name
	var second := ship.design.parts[2].name
	check_equal(ship.crew.size(), 2, "two occupied capsules")
	var mass_before := ship.core.get_mass()
	var tank_mass: float = ship.get_part(tank).dry_mass + ship.core.get_part_state(tank).fuel
	var axis := ship.global_basis.y
	var velocity := ship.core.get_ground_velocity(world)
	_heat(ship, {tank: 700.0})
	check_equal(fleet.get_ships().size(), 2, "split at threshold")
	var other := fleet.find_crew("Ada")
	check(other != null and other != ship, "survivor in her own piece")
	if not other or other == ship:
		return
	check(ship.has_part(first) and other.has_part(second) and not ship.has_part(tank), "correct parts")
	check_near(ship.core.get_mass() + other.core.get_mass(), mass_before - tank_mass, 0.01, "lost fuel counted once")
	var ahead := (ship.core.get_ground_velocity(world) - velocity).dot(axis)
	var behind := (other.core.get_ground_velocity(world) - velocity).dot(axis)
	check(ahead > 1 and behind < -1, "opposing fuel impulses: %.2f and %.2f m/s" % [ahead, behind])
	check_equal(scene._person, "Lin", "original pilot survives")
	check_equal(other.design.parts.size(), 1, "separated design intact")
	var save: Dictionary = bytes_to_var(var_to_bytes(scene._write()))
	scene._read(save)
	ship = fleet.find_crew("Lin")
	other = fleet.find_crew("Ada")
	check(ship and other and ship != other, "both pieces reload")
	_heat(ship, {first: 450.0})
	check(vessel == other and scene._person == "Ada" and scene.pilot.active, "switch to previously separated survivor")
	check(scene.agency.is_hurt("Lin") and not scene.agency.is_hurt("Ada"), "only destroyed seat affected")


func test_a73c_empty_tank_and_simultaneous_loss() -> void:
	var ship := _tandem()
	var tank := ship.design.parts[1].name
	var first := ship.design.parts[0].name
	var second := ship.design.parts[2].name
	var velocity := ship.core.get_ground_velocity(world)
	_heat(ship, {tank: 700.0, first: 450.0}, true)
	check_equal(ship.core.get_part_names(), PackedStringArray([second]), "only surviving seat left")
	check(scene._person == "Ada" and vessel == ship, "control transfers across a failed joint")
	check((ship.core.get_ground_velocity(world) - velocity).length() < 0.02, "empty tank gives no blast or spring impulse")
	check_equal(ship.get_places()[0].people, ["Ada"] as Array[String], "seat retained")
	_heat(ship, {second: 450.0})
	check(not scene.pilot.active and player.is_active(), "last seat lost: back on foot")
	check(fleet.get_ships().is_empty(), "no empty vessel left")


func test_nacelle_thermal_separation() -> void:
	var plane := _in_orbit(&"Raven Mk II", 60000, 60000)
	var ducts := plane.design.parts.filter(func(p: VesselDesign.Part) -> bool: return p.id == &"intake_adjustable")
	var left: StringName = ducts[0].name
	var right: StringName = ducts[1].name
	var left_engine: StringName = plane.design.parts[ducts[0].parent].name
	var right_engine: StringName = plane.design.parts[ducts[1].parent].name
	while not plane.core.is_shape_ready():
		await tree.process_frame
	var front := plane.core.get_exposed_areas(Vector3.DOWN)
	check(front[left] > 0.5 and front[right] > 0.5, "both intakes catch the flow")
	check_near(front[left_engine] + front[right_engine], 0.0, 0.01, "both motors shielded")
	var before := plane.core.copy()
	_heat(plane, {left: 700.0})
	while not plane.core.is_shape_ready():
		await tree.process_frame
	var after_loss := plane.core.get_exposed_areas(Vector3.DOWN)
	check(not after_loss.has(left) and after_loss.has(right), "lost intake no longer intercepts heat")
	check(after_loss[left_engine] > 0.5, "newly exposed motor front")
	check_near(after_loss[right_engine], 0.0, 0.01, "the other motor stays shielded")
	check_near(after_loss[right], front[right], 0.02, "other inlet retains exposure")
	check_equal(before.get_exposed_areas(Vector3.DOWN), front, "prediction copy retains original owners")


func test_a73c_warning_and_wing_failure() -> void:
	var plane := _in_orbit(&"Raven Mk II", 60000, 60000)
	var wings := plane.design.parts.filter(func(p: VesselDesign.Part) -> bool: return p.id == &"wing_cranked")
	var left: StringName = wings[0].name
	var right: StringName = wings[1].name
	var mass_before := plane.core.get_mass()
	plane.warp_index = 3
	_heat(plane, {left: 690.0})
	check(plane.has_part(left) and not plane.heat_warning.is_empty(), "warning before failure")
	check(plane.heat_load > 0.95 and plane.warp_index == 0, "critical heat interrupts warp")
	_heat(plane, {left: 700.0})
	check(not plane.has_part(left) and plane.has_part(right), "only one wing lost")
	check(plane.core.get_mass() < mass_before, "recomputed mass")
	var exposed := plane.core.get_exposed_areas(Vector3.BACK)
	check(not exposed.has(left) and exposed[right] > 1.0, "no ghost wing in wind")
	check(plane.heat_warning.is_empty() and plane.state == Vessel.State.FLYING, "still flying")


func test_a73c_docked_port_failure() -> void:
	var ship := _in_orbit(&"Albatross", 60000, 60000)
	var mother := ship.id
	var lander := ship.get_lander()
	check(ship.take_in("Ada") and ship.move_person("Ada", lander), "one crew member on each side")
	var link := ship.get_port_of(lander)
	var before := ship.core.get_part_names().size()
	_heat(ship, {link: 700.0})
	var other := fleet.find_crew("Ada")
	check(other != null and other != ship, "docking joint severed")
	if not other or other == ship:
		return
	check(ship.id == mother and other.id == lander, "identities preserved")
	check(ship.ships.is_empty() and other.ships.is_empty(), "independent command")
	check_equal(ship.core.get_part_names().size() + other.core.get_part_names().size(), before - 1, "only the port lost")
	check(other.core.get_stage() >= 0, "detached member's stages wake up")
	check(ship.core.get_docked_ports().is_empty() and other.core.get_docked_ports().is_empty(), "no ghost port joint")


func test_a73c_entry_cascade() -> void:
	var design := VesselDesign.new()
	design.add(&"capsule", -1, Transform3D.IDENTITY)
	design.attach(&"heat_shield", &"Top", 0, &"Bottom")
	scene.design = design
	scene.start_again()
	var ship := vessel
	var start := ship.write()
	start.state = "flying"
	start.reference = 1
	start.place = [0.0, 212000.0, 0.0]
	start.velocity = [0.0, -5000.0, 0.0]
	start.turn = [1.0, 0.0, 0.0, 0.0]
	start.parts[1].temperature = 2399.0 # Just below the limit: actual heating must cross it.
	ship.read(start)
	ship.core.is_shape_ready()
	ship._process(0.05)
	check(not ship.has_part(&"HeatShield") and ship.has_part(&"Capsule"), "hot shield fails first")
	check(ship.core.get_exposed_areas(Vector3.UP).Capsule > 2.4, "newly exposed capsule")
	for i in 30:
		if ship.state == Vessel.State.DESTROYED:
			break
		ship._process(0.025)
	check(ship.state == Vessel.State.DESTROYED and not scene.pilot.active, "further heating destroys capsule")


func test_a_mission_goes_on_while_building() -> void:
	var ship := _in_orbit(&"Sparrow", 60000.0, 80000.0)
	check_equal(ship.crew, ["Lin"] as Array[String], "Lin is on board")
	var low: float = ship.instruments["periapsis"]
	scene.enter_hangar()
	check(scene.hangar.is_open() and not scene.pilot.active, "in the hangar")
	check(is_instance_valid(ship) and not ship.is_followed, "the ship is still there")
	check(world.time_warp == 1.0, "and the clock runs")
	await _pass(6.0 * 3600.0, 60.0)
	check_equal(ship.state, Vessel.State.FLYING, "still in flight after six hours")
	ship._update_instruments()
	check_near(ship.instruments["periapsis"], low, 400.0, "in the same orbit")
	check(not ship.visible, "too far away to be drawn")

	var sparrow := ReadyMade.get_design(&"Sparrow")
	scene.hangar.launched.emit(sparrow)
	check(vessel != ship and scene.pilot.active, "the next rocket is on the pad")
	check_equal(vessel.vessel_name, "Sparrow 2", "with a name of its own")
	check(vessel.crew != ship.crew, "and somebody else on board: %s" % [vessel.crew])
	check_equal(fleet.get_ships().size(), 2, "two missions")

	scene.take_over(ship)
	check(vessel == ship and ship.is_followed and scene.pilot.active, "back in the first one")
	check_equal(scene._person, "Lin", "as Lin")
	check(ship.global_position.length() < 20.0, "the world is around it again")
	check_near(world.time_warp, 0.0, 0.0, "it moves the clock")
	check_equal(fleet.get_ships().size(), 2, "the other one waits on the pad")


func test_everything_is_saved_and_loaded() -> void:
	var ship := _in_orbit(&"Heron", 50000.0, 90000.0)
	ship.set_plan(PackedFloat64Array([ship.core.get_time() + 4000.0, 100.0, 0.0, 0.0]))
	scene.pilot.autopilot = true
	scene.enter_hangar()
	scene.hangar.launched.emit(ReadyMade.get_design(&"Sparrow"))
	ship.instruments = ship.core.get_instruments(world)
	var height: float = ship.instruments["height"]
	check_equal(scene._saves.save("fleet", null), OK, "saved")
	scene.new_game()
	check_equal(fleet.vessels.size(), 0, "a new world is empty")
	scene.load_game("fleet")
	check_equal(fleet.get_ships().size(), 2, "both are there again")
	check_equal(vessel.vessel_name, "Sparrow", "in the one on the pad")
	var other: Vessel = fleet.get_ships().filter(func(one: Vessel) -> bool: return one != vessel)[0]
	check_equal(other.vessel_name, "Heron", "the other one")
	check_near(other.core.get_instruments(world)["height"], height, 40.0, "where it was")
	check_equal(other.get_burn_count(), 1, "with its plan")
	check(other.own_pilot.autopilot, "and its autopilot")
	check(other.crew[0] != vessel.crew[0], "everybody at his place")
	Saves.delete("fleet")


func test_old_stages_fall_down_or_stay() -> void:
	# From a round orbit: stays. From a path into the air: burns up. From a hop: hits the ground.
	var fates := {}
	for path: Array in [["stays", 40000.0, 60000.0], ["burns", -20000.0, 60000.0], ["falls", -150000.0, 30000.0]]:
		scene.design = ReadyMade.get_design(&"Sparrow")
		scene.start_again()
		var ship := _throw(vessel, path[1], path[2])
		ship.core.throttle = 0.0
		var before := fleet.get_stages()
		ship.activate_stage()
		ship.activate_stage()
		var stage: Vessel = fleet.get_stages().filter(func(one: Vessel) -> bool: return not one in before)[0]
		check(not stage.is_ship(), "nobody can steer it")
		fates[path[0]] = weakref(stage)
		# The ship itself is not needed any more.
		ship.crew.clear()
		scene.enter_hangar()
		fleet.remove(ship)
	await _pass(3600.0, 10.0)
	check(fates["stays"].get_ref() != null and fates["stays"].get_ref().state == Vessel.State.FLYING, "one flies on")
	check(fates["burns"].get_ref() == null, "one has burnt up")
	check(fates["falls"].get_ref() == null, "one has hit the ground")
	check_equal(fleet.get_stages().size(), 1, "the fleet knows it")


func test_warns_before_a_crew_needs_its_player() -> void:
	var ship := _in_orbit(&"Sparrow", 5000.0, 90000.0)
	scene.enter_hangar()
	var asked := []
	fleet.needs_player.connect(func(who: Vessel, words: String) -> void: asked.append([who, words]))
	fleet._look_ahead()
	check_equal(fleet._dangers[ship.id]["kind"], "air", "the air is ahead")
	check(fleet.get_fastest() > 20.0 and fleet.get_fastest() < 2000.0, "the clock will slow down: %.0f" % fleet.get_fastest())
	await _pass(3000.0, 5.0, func() -> bool: return not asked.is_empty())
	check(not asked.is_empty() and asked[0][0] == ship, "asks in time")
	check(ship.core.get_instruments(world)["height"] > 28000.0, "before the air begins")
	check(scene._question.visible and tree.paused, "and the clock stops")
	(scene._question._answers.get_child(0) as Button).pressed.emit()
	check(vessel == ship and scene.pilot.active and not tree.paused, "goes there")


## A trace of air on every lap: nobody has to do anything for hours.
func test_thin_air_is_no_reason_to_ask() -> void:
	var ship := _in_orbit(&"Sparrow", 32500.0, 90000.0)
	ship.core.throttle = 0.0
	scene.enter_hangar()
	var asked := []
	fleet.needs_player.connect(func(who: Vessel, words: String) -> void: asked.append([who, words]))
	fleet._look_ahead()
	check_equal(fleet._dangers[ship.id]["kind"], "thin", "it only sinks a little")
	check("lap" in fleet.describe_next(ship), fleet.describe_next(ship))
	var high: float = ship.core.get_instruments(world)["apoapsis"]
	var start := world.get_time_seconds()
	await _pass(3.0 * 1332.0, 5.0, func() -> bool: return not asked.is_empty())
	check(asked.is_empty() and not tree.paused, "nobody asks on three laps: %s" % [asked])
	var i := ship.core.get_instruments(world)
	check(i["apoapsis"] < high - 1000.0 and i["apoapsis"] > 60000.0, "a little lower: %.1f instead of %.1f km" % [i["apoapsis"] / 1000.0, high / 1000.0])
	check(fleet.get_fastest() > 5.0, "the clock may run")
	# But the last lap is worth a question.
	await _pass(40.0 * 1332.0, 20.0, func() -> bool: return not asked.is_empty())
	check(asked.size() == 1 and "air" in asked[0][1], "before it comes down: %s" % [asked])
	check(ship.state == Vessel.State.FLYING and ship.core.get_instruments(world)["height"] > 35000.0, "in time: %.0f m, from %.0f to %.0f" % [ship.core.get_instruments(world)["height"], ship.core.get_instruments(world)["periapsis"], ship.core.get_instruments(world)["apoapsis"]])
	var laps := (world.get_time_seconds() - start) / 1332.0
	check(laps > 8.0, "after %.0f laps" % laps)


## By hand, at full thrust, just above the launch pad: it carries on like that.
func test_a_ship_carries_on_as_it_was_left() -> void:
	scene.board()
	scene._leave()
	scene.start_again()
	var ship := vessel
	await _wait(func() -> bool: return world.is_solid_near(ship) and ship._rested > 5, 600)
	ship.core.throttle = 1.0
	ship.activate_stage()
	Engine.time_scale = 3.0
	await _wait(func() -> bool: return ship._height() > 30.0, 1500)
	Engine.time_scale = 1.0
	check_equal(ship.state, Vessel.State.TOUCHING, "still close to the ground")
	scene.pilot.aim = Pilot.Aim.FORWARD
	var asked := []
	fleet.needs_player.connect(func(_who: Vessel, words: String) -> void: asked.append(words))
	scene.go_to_base()
	check(player.is_active() and scene.hangar.is_near(player.global_position), "on foot at the door of the hangar")
	check(player.who != ship.crew[0] and scene.agency.is_at_home(player.who), "somebody else: %s" % player.who)
	await _pass(30.0, 0.5)
	var i := ship.core.get_instruments(world)
	check(i["ground_height"] > 2500.0 and i["thrust"] > 100000.0, "climbs: %.0f m, %.0f N" % [i["ground_height"], i["thrust"]])
	check(asked.is_empty(), "without asking: %s" % [asked])
	check(fleet.get_fastest() <= Fleet.BUSY_WARP, "in steps small enough")
	_press(&"other_ship")
	check(vessel == ship and scene.pilot.active, "a key, and the player is back")
	check(ship.core.throttle == 1.0 and scene.pilot.aim == Pilot.Aim.FORWARD and not scene.pilot.autopilot, "everything is as he left it")
	# Until the tanks are empty; then it falls, and that is worth a question.
	scene.go_to_base()
	await _pass(600.0, 0.5, func() -> bool: return not asked.is_empty())
	check(not asked.is_empty() and not ship.is_pushing(), "%s" % [asked])
	tree.paused = false


func _press(action: StringName) -> void:
	var event := InputEventAction.new()
	event.action = action
	event.pressed = true
	scene._unhandled_input(event)


## Out and in again at the very moment of the landing: the autopilot starts all the same.
func test_autopilot_after_a_short_walk() -> void:
	scene.board()
	scene.pilot._was_flying = true # He has not noticed yet that it stands.
	scene.get_out()
	scene.board()
	scene.pilot.autopilot = true
	for i in 3:
		await tree.process_frame
	check(scene.pilot.autopilot, "still on")


## The key that goes through all ships with a crew.
func test_next_ship() -> void:
	var first := _in_orbit(&"Sparrow", 60000.0, 80000.0)
	first.core.throttle = 0.0
	scene.enter_hangar()
	scene.hangar.launched.emit(ReadyMade.get_design(&"Sparrow"))
	var second := vessel
	scene.enter_hangar()
	scene.hangar.launched.emit(ReadyMade.get_design(&"Heron"))
	check(vessel != second, "a third one")
	second = vessel
	_press(&"other_ship")
	check(vessel == first and scene._person == first.crew[0], "from the last one to the first")
	_press(&"other_ship")
	check(vessel != first and scene.pilot.active, "and on")
	scene.go_to_base()
	_press(&"other_ship")
	check(vessel == first and not player.is_active(), "from the base to the first one")


## Six are out there: a volunteer comes.
func test_the_base_always_has_somebody() -> void:
	var ship := _in_orbit(&"Sparrow", 60000.0, 80000.0)
	ship.core.throttle = 0.0
	for who: String in Agency.PEOPLE:
		if not who in ship.crew:
			scene.agency.leave_standing(who, {"body": "moon", "latitude": 1.0, "longitude": 2.0, "heading": 0.0})
	check("volunteers" in scene._get_mission_lines()[0]["place"], scene._get_mission_lines()[0]["place"])
	scene._go_to_mission(scene._get_mission_lines()[0]["key"])
	check(player.is_active() and not player.who in Agency.PEOPLE, "a volunteer: %s" % player.who)
	check(scene._get_mission_lines()[0]["here"], "mission control knows it")
	check(is_instance_valid(ship) and not ship.crew.is_empty(), "the crew stays on board")


## Whatever is still to be drawn for the ship that was just left: errors in it fail the whole check.
func test_leaving_through_the_menu_with_everything_on_the_screen() -> void:
	for with_map: bool in [false, true]:
		var ship := _in_orbit(&"Sparrow", 60000.0, 80000.0)
		ship.core.throttle = 0.0
		if with_map:
			scene._map.toggle()
		for i in 3:
			await tree.process_frame
		check(scene._hud.visible, "the display is on")
		scene.pause()
		await tree.process_frame
		scene._menu._leave_with(scene._menu.wants_hangar.emit)
		for i in 3:
			await tree.process_frame
		check(scene.hangar.is_open() and not scene._hud.visible and not scene._map.visible, "in the hangar, nothing is left of it")


## Two ships in the same orbit: `b` starts `apart` metres above the first one and comes down onto it.
func _two_in_orbit(apart: float, closing: float, aside := 0.0) -> Array[Vessel]:
	var a := _in_orbit(&"Sparrow", 60000.0, 60000.0)
	a.core.throttle = 0.0
	scene.pilot.holds = false
	var b: Vessel = scene._spawn(ReadyMade.get_design(&"Sparrow"))
	b.vessel_name = "Other"
	fleet.add(b)
	var data := a.write()
	data["id"] = b.id
	data["name"] = "Other"
	data["crew"] = []
	var nose := Quaternion(data["turn"][1], data["turn"][2], data["turn"][3], data["turn"][0]) * Vector3.UP
	var side := nose.cross(Vector3.FORWARD if absf(nose.dot(Vector3.FORWARD)) < 0.9 else Vector3.RIGHT).normalized()
	for k in 3:
		data["place"][k] += nose[k] * apart + side[k] * aside
		data["velocity"][k] -= nose[k] * closing
	b.is_followed = false
	b.read(data)
	b.core.throttle = 0.0
	a.set_process(false)
	b.set_process(false)
	fleet.set_process(false)
	fleet.contacts.set_process(false)
	return [a, b]


func _fly_both(two: Array[Vessel], steps: int, delta := 1.0 / 60.0) -> void:
	for i in steps:
		for one in two:
			if not is_instance_valid(one) or one.state == Vessel.State.DESTROYED:
				return
			if one.is_followed:
				one._process(delta)
			else:
				one.go_on(two[0].core.get_time() - one.core.get_time(), true)
				one.global_transform = one.core.get_transform(world)
				one._see_whether_near()
		fleet.contacts._process(delta)
		await tree.process_frame


func _get_speed(two: Array[Vessel]) -> Vector3:
	return two[1].core.get_ground_velocity(world) - two[0].core.get_ground_velocity(world)


func test_a73c_nearby_blast() -> void:
	var two := _two_in_orbit(5.0, 0.0, 8.0)
	var neighbor := two[1]
	var initial := neighbor.core.get_ground_velocity(world)
	var spin := neighbor.core.get_ground_spin(world)
	var mass := neighbor.core.get_mass()
	_heat(two[0], {&"LowerTank": 700.0})
	check((neighbor.core.get_ground_velocity(world) - initial).length() > 0.01, "blast pushes a nearby ship")
	check((neighbor.core.get_ground_spin(world) - spin).length() > 0.0001, "off-centre impulse turns it")
	check_equal(neighbor.core.get_mass(), mass, "no invented structural damage")
	check(fleet.get_stages().size() > 0, "remaining lower assembly flies as debris")


func test_ships_in_orbit_do_not_go_through_each_other() -> void:
	# About 13 m long: the lower end of one comes down onto the nose of the other.
	var two := _two_in_orbit(17.0, 2.0)
	var nose := two[0].global_basis.y
	await _fly_both(two, 5)
	check_near(_get_speed(two).dot(nose), -2.0, 0.02, "comes closer")
	var deepest := 0.0
	for i in 60:
		await _fly_both(two, 6)
		var touch := fleet.contacts._ask(two[0], two[1], two, Vector3.ZERO)
		for k in touch.get_collision_count() if touch else 0:
			deepest = maxf(deepest, touch.get_collision_depth(k))
	check(_get_speed(two).dot(nose) > 0.0 and _get_speed(two).dot(nose) < 1.0, "bounces a little: %.2f m/s" % _get_speed(two).dot(nose))
	check(deepest < 0.06, "never inside each other: %.2f m" % deepest)
	check(two[0].core.get_ground_spin(world).length() < 0.05, "a straight hit turns nothing: %.3f" % two[0].core.get_ground_spin(world).length())


func test_a_hit_loses_no_momentum() -> void:
	var two := _two_in_orbit(17.0, 3.0, 0.8)
	var sum := func() -> Vector3:
		return two[0].core.get_ground_velocity(world) * two[0].mass + two[1].core.get_ground_velocity(world) * two[1].mass
	for i in 300:
		for one in two:
			if one.is_followed:
				one._process(1.0 / 60.0)
			else:
				one.go_on(two[0].core.get_time() - one.core.get_time(), true)
				one.global_transform = one.core.get_transform(world)
		var before_: Vector3 = sum.call()
		var speed := _get_speed(two)
		fleet.contacts._process(1.0 / 60.0)
		if _get_speed(two).distance_to(speed) > 0.5:
			check((sum.call() - before_).length() / (two[0].mass + two[1].mass) < 0.001, "%s" % (sum.call() - before_))
			return
		await tree.process_frame
	check(false, "they meet")


func test_a_glancing_hit_makes_them_turn() -> void:
	var two := _two_in_orbit(17.0, 3.0, 1.2)
	await _fly_both(two, 300)
	check(two[0].core.get_ground_spin(world).length() > 0.01, "the first one turns")
	check(two[1].core.get_ground_spin(world).length() > 0.01, "the second one too")


func test_a_hard_hit_destroys_both() -> void:
	var two := _two_in_orbit(60.0, 45.0)
	await _fly_both(two, 180)
	check_equal(two[0].state, Vessel.State.DESTROYED, "the first one")
	check(not is_instance_valid(two[1]) or two[1].state == Vessel.State.DESTROYED, "the second one")
	var impacts := 0
	var nearby := 0
	for child in scene.get_children():
		if child is Explosion and not child.fragments_only:
			var sound: AudioStreamPlayer3D = child._sound
			check_equal(sound.bus, Sound.EFFECTS, "crashes respect the effects volume")
			if sound.stream == preload("res://vessels/sounds/impact.wav"):
				impacts += 1
				check_equal(sound.attenuation_model, AudioStreamPlayer3D.ATTENUATION_DISABLED, "zoom cannot mute our impact")
			else:
				nearby += 1
				check(sound.stream == preload("res://vessels/sounds/boom.wav") and sound.attenuation_model != AudioStreamPlayer3D.ATTENUATION_DISABLED, "other explosions still fade with distance")
	check_equal(impacts, 1, "one foreground impact even when both ships are destroyed")
	check_equal(nearby, 1, "the other ship has its own spatial sound")


func test_pieces_slide_apart_and_stay_apart() -> void:
	var ship := _in_orbit(&"Heron", 60000.0, 60000.0)
	ship.core.throttle = 0.0
	ship.activate_stage()
	ship.core.throttle = 0.0
	ship.activate_stage()
	ship.core.throttle = 0.0
	var stage: Vessel = fleet.get_stages()[0]
	var key := Vector2i(ship.id, stage.id)
	check(fleet.contacts._apart.get(key, true) == false, "still inside each other")
	var two: Array[Vessel] = [ship, stage]
	for one in two:
		one.set_process(false)
	fleet.set_process(false)
	fleet.contacts.set_process(false)
	# Pushed together with force: they must not go through each other.
	var axis := ship.global_basis.y
	ship.core.hit(world, ship.to_global(ship.center_of_mass), axis * -3.0 * ship.mass)
	await _fly_both(two, 60)
	check((ship.global_position - stage.global_position).dot(axis) > -0.05, "blocked: %.2f m" % (ship.global_position - stage.global_position).dot(axis))
	check(absf(_get_speed(two).dot(axis)) < 0.1, "and at rest: %.2f m/s" % _get_speed(two).dot(axis))
	ship.core.hit(world, ship.to_global(ship.center_of_mass), axis * 2.0 * ship.mass)
	await _fly_both(two, 240)
	check(fleet.contacts._apart[key], "apart")
	var away := (ship.global_position - stage.global_position).dot(axis)
	check(away > 3.0, "%.1f m" % away)
	# And back again.
	ship.core.hit(world, ship.to_global(ship.center_of_mass), axis * -5.0 * ship.mass)
	await _fly_both(two, 400)
	check((ship.global_position - stage.global_position).dot(axis) > 0.5, "the second time they collide: %.2f m" % (ship.global_position - stage.global_position).dot(axis))


func test_a_stage_near_the_ground_stays_where_it_is_when_the_ship_flies_on() -> void:
	scene.design = ReadyMade.get_design(&"Heron")
	scene.start_again()
	scene.pilot.autopilot = true
	Engine.time_scale = 3.0
	await _wait(func() -> bool: return vessel._height() > 45.0, 2000)
	vessel.activate_stage()
	var stage: Vessel = fleet.get_stages()[0]
	check(stage.state == Vessel.State.TOUCHING, "Godot's physics moves it")
	await _wait(func() -> bool: return vessel.state == Vessel.State.FLYING, 2000)
	Engine.time_scale = 1.0
	check_equal(vessel.state, Vessel.State.FLYING, "the ship flies on")
	var up := world.get_vertical(vessel.global_position)
	var away: float = (vessel.global_position - stage.global_position).dot(up)
	check(away > 5.0, "above its stage")
	for i in 20:
		await tree.process_frame
		var now := (vessel.global_position - stage.global_position).dot(up)
		if now < away - 2.0 or now > away + 25.0:
			check(false, "the stage jumps: %.1f m, before %.1f m" % [now, away])
			return
	check(stage.state != Vessel.State.TOUCHING, "calculated by its core")


func test_a_burn_without_autopilot_is_missed() -> void:
	var ship := _in_orbit(&"Sparrow", 60000.0, 80000.0)
	ship.set_plan(PackedFloat64Array([ship.core.get_time() + 200.0, 50.0, 0.0, 0.0]))
	var low: float = ship.instruments["periapsis"]
	scene.enter_hangar()
	fleet._look_ahead()
	check_equal(fleet._dangers[ship.id]["kind"], "burn", "a warning")
	await _pass(260.0, 5.0)
	tree.paused = false
	check_equal(ship.get_burn_count(), 0, "missed")
	check_near(ship.core.get_instruments(world)["periapsis"], low, 300.0, "the path is the same")


func test_the_autopilot_does_burns_alone() -> void:
	var ship := _in_orbit(&"Sparrow", 60000.0, 80000.0)
	ship.core.throttle = 0.0
	ship.activate_stage()
	ship.set_plan(PackedFloat64Array([ship.core.get_time() + 400.0, 60.0, 0.0, 0.0]))
	var speed_before: float = ship.core.get_instruments(world)["apoapsis"] + ship.core.get_instruments(world)["periapsis"]
	scene.pilot.guide.set_goal(FlightGuide.Goal.STAY)
	scene.pilot.autopilot = true
	scene.enter_hangar()
	await _pass(700.0, 4.0)
	check_equal(ship.get_burn_count(), 0, "done")
	check(ship.core.throttle == 0.0, "engines off")
	var i := ship.core.get_instruments(world)
	check(i["apoapsis"] + i["periapsis"] > speed_before + 25000.0, "higher: %.0f and %.0f km" % [i["periapsis"] / 1000.0, i["apoapsis"] / 1000.0])


func test_the_autopilot_reaches_an_orbit_alone() -> void:
	scene.board()
	scene.pilot.autopilot = true
	Engine.time_scale = 4.0
	await _wait(func() -> bool: return vessel.state == Vessel.State.FLYING, 1500)
	Engine.time_scale = 1.0
	var ship := vessel
	check_equal(ship.state, Vessel.State.FLYING, "in the air")
	scene.enter_hangar()
	await _pass(900.0, 1.0, func() -> bool: return ship.state != Vessel.State.FLYING or ship.own_pilot.guide.goal == FlightGuide.Goal.STAY)
	var i := ship.core.get_instruments(world)
	check(ship.state == Vessel.State.FLYING and i["periapsis"] > 28000.0, "reaches it: %.0f km, %s" % [i["periapsis"] / 1000.0, ship.own_pilot.guide.text])
	check_equal(fleet.get_stages().size(), 1, "the lower stage falls behind")
	await _pass(1500.0, 5.0)
	check_equal(fleet.get_stages().size(), 0, "and hits the ground")


func test_the_autopilot_flies_to_the_moon_alone() -> void:
	var ship := _in_orbit(&"Heron", 39000.0, 40000.0)
	ship.core.throttle = 0.0
	for k in 2:
		ship.activate_stage() # The upper stage is next.
	scene.pilot.guide.set_goal(FlightGuide.Goal.STAY)
	scene.pilot.autopilot = true
	scene.enter_hangar()
	var words := []
	fleet.news.connect(func(text: String) -> void: words.append(text))
	await _pass(5.0 * 86400.0, 120.0, func() -> bool: return ship.state != Vessel.State.FLYING or not ship.own_pilot.autopilot)
	check_equal(ship.state, Vessel.State.RESTING, "stands: %s, %s" % [words, ship.own_pilot.guide.text])
	var i := ship.core.get_instruments(world)
	check_equal(i["body"], "moon", "on the Moon")
	check(Vector3(i["nose"]).dot(i["up"]) > 0.9, "upright")
	check(not words.is_empty() and "landed" in words[0], "and reports it: %s" % [words])
	# The player goes there and takes a walk, then he is needed elsewhere.
	scene.take_over(ship)
	check_equal(world.get_reference(), &"moon", "there")
	check(ship.visible and ship.state == Vessel.State.RESTING, "it still stands")
	scene.get_out()
	check(player.is_active() and scene._person == "Lin", "a walk")
	scene.enter_hangar()
	check_equal(scene.agency.get_standing(), ["Lin"] as Array[String], "Lin waits on the Moon")
	check_equal(world.get_reference(), &"home", "while somebody else builds")
	scene._leave_hangar()
	check(scene._person != "Lin", "it is %s" % scene._person)
	var saved: Dictionary = bytes_to_var(var_to_bytes(scene._write()))
	scene._read(saved)
	check_equal(scene.agency.get_standing(), ["Lin"] as Array[String], "also after loading")
	scene.walk_as("Lin")
	check(player.is_active() and world.get_reference() == &"moon", "back on the Moon")
	for k in 3:
		await tree.process_frame
	check(scene._find_boardable() == fleet.get_ships()[0], "beside the lander")


func test_a_launch_that_never_happened() -> void:
	scene.board()
	var time := world.get_time_seconds()
	await _wait(func() -> bool: return world.is_solid_near(vessel) or vessel._rested > 5, 300)
	vessel.core.throttle = 1.0
	vessel.activate_stage()
	check(not scene._before_launch.is_empty(), "remembered")
	Engine.time_scale = 3.0
	await _wait(func() -> bool: return vessel._height() > 60.0, 1500)
	vessel.destroy(80.0)
	Engine.time_scale = 1.0
	scene.undo_launch()
	check(vessel.state == Vessel.State.RESTING and fleet.is_on_pad(vessel) and scene.pilot.active, "on the pad again")
	check_near(world.get_time_seconds(), time, 20.0, "at the old time")
	check_equal(vessel.core.throttle, 0.0, "engines off")
	check_equal(fleet.vessels.size(), 1, "and nothing else")


func _wait(condition: Callable, frames: int) -> void:
	for i in frames:
		if condition.call():
			return
		await tree.physics_frame


func test_a_save_game_from_before() -> void:
	scene.board()
	_throw(vessel, 60000.0, 80000.0)
	var now: Dictionary = scene._write()
	var old := {
		"in_vessel": true, "in_hangar": false, "changes": {}, "guide": {"goal": 1}, "design": now["design"],
		"time_days": now["time_days"], "played": 12.0, "vessel": now["vessels"][0].duplicate(),
	}
	for key: String in ["id", "crew", "design", "pilot"]:
		old["vessel"].erase(key)
	scene._read(scene._upgrade(old))
	check(scene.pilot.active and vessel.state == Vessel.State.FLYING, "in flight")
	check_equal(vessel.crew, ["Lin"] as Array[String], "with Lin")
	check_equal(scene.pilot.guide.goal, FlightGuide.Goal.STAY, "the guide remembers")


func test_the_page_and_the_map_show_all_missions() -> void:
	var ship := _in_orbit(&"Sparrow", 60000.0, 80000.0)
	scene.enter_hangar()
	scene.hangar.launched.emit(ReadyMade.get_design(&"Heron"))
	var page: MissionsPage = scene._menu.missions
	page.refresh()
	check_equal(page._list.get_child_count(), 3, "two ships and the base")
	var lines: Array = scene._get_mission_lines()
	check("Launch site" == lines[0]["title"] and "Edwin" in lines[0]["place"] and not "Lin" in lines[0]["place"], "%s" % lines[0])
	var far: Dictionary = lines.filter(func(line: Dictionary) -> bool: return not line["here"] and line["key"].has("vessel"))[0]
	check("Lin" in far["title"] and "orbit" in far["place"] and far["problem"] == "", "%s" % far)
	var map: FlightMap = scene._map
	map.toggle()
	map._process(0.05)
	var at := map._view.get_place_of(ship.core)
	check_near(at.length(), (200000.0 + ship.core.get_instruments(world)["height"]) / 1.0e6, 0.001, "at its height")
	map.toggle()
	scene._go_to_mission(far["key"])
	check(vessel == ship, "one click, and we are there")
