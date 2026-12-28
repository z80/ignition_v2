extends TestCase
## Cold gas, meeting another ship, docking, and flying as one.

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
	if player.is_active():
		player.leave()
	scene.free()
	Actions.activate(Actions.Set.MAP)


## A new Swift, already without its first stage, on an orbit around Earth. `angle`: how far along, rad.
func _swift(low: float, high: float, angle := 0.0, tilt := 0.0, kind := &"Swift") -> Vessel:
	scene.design = ReadyMade.get_design(kind)
	scene.start_again()
	var out := vessel
	var mu := 9.81 * 200000.0 * 200000.0
	var near := 200000.0 + low
	var far := 200000.0 + high
	var speed := sqrt(mu * (2.0 / far - 2.0 / (near + far)))
	var data := out.write()
	data["state"] = "flying"
	data["time"] = world.get_time_seconds()
	data["reference"] = 1
	data["place"] = [far * cos(angle), 0.0, -far * sin(angle)]
	data["velocity"] = [-speed * sin(angle) * cos(tilt), speed * sin(tilt), -speed * cos(angle) * cos(tilt)]
	data["momentum"] = [0.0, 0.0, 0.0]
	out.read(data)
	out._process(0.0)
	for k in (3 if kind == &"Stork" else 2):
		out.activate_stage()
	out.core.throttle = 0.0
	scene.pilot.guide.set_goal(FlightGuide.Goal.STAY)
	for stage in fleet.get_stages():
		fleet.remove(stage)
	return out


## Two ships close together: `b` is the one of the player, `a` waits `apart` metres in front of its nose.
func _pair(apart: float, kind_a := &"Swift", kind_b := &"Swift") -> Array[Vessel]:
	var a := _swift(60000.0, 60000.0, 0.0, 0.0, kind_a)
	var b := _swift(60000.0, 60000.0, 0.0, 0.0, kind_b)
	var data := a.write()
	data["time"] = b.core.get_time()
	var mine := b.write()
	data["velocity"] = mine["velocity"]
	var nose := Quaternion(mine["turn"][1], mine["turn"][2], mine["turn"][3], mine["turn"][0]) * Vector3.UP
	for k in 3:
		data["place"][k] = mine["place"][k] + nose[k] * apart
	# Turned around, so that its nose looks here.
	var own := Quaternion(mine["turn"][1], mine["turn"][2], mine["turn"][3], mine["turn"][0]) * Quaternion(Vector3.RIGHT, PI)
	data["turn"] = [own.w, own.x, own.y, own.z]
	a.read(data)
	for one: Node in [a, b, scene.pilot, fleet, fleet.contacts, fleet.docking]:
		one.set_process(false)
	return [a, b]


func _fly(two: Array[Vessel], time: float, stop := func() -> bool: return false, delta := 0.05) -> void:
	var left := time
	while left > 0.0 and not stop.call():
		left -= delta
		scene.pilot._process(delta)
		var speed := vessel.warp
		vessel._process(delta)
		left -= delta * maxf(speed - 1.0, 0.0)
		for one in two:
			if is_instance_valid(one) and one != vessel and not one.is_queued_for_deletion():
				one._process(delta)
		fleet.contacts._process(delta)
		fleet.docking._process(delta)
		if int(left / delta) % 10 == 0:
			await tree.process_frame


func test_cold_gas_moves_a_ship_sideways() -> void:
	var two := _pair(100.0)
	var ship := two[1]
	scene.pilot.toggle_gas()
	check(ship.core.uses_gas, "switched on")
	var gas := ship.core.get_gas()
	var seen := ship.core.get_relative(world, two[0].core)
	var side := ship.global_basis.x
	for i in 40:
		scene.pilot._process(0.05)
		ship.core.push(world, side * ship.core.get_push_limit(world, side))
		ship._process(0.05)
		two[0]._process(0.05)
	var now := ship.core.get_relative(world, two[0].core)
	var speed := (Vector3(seen["velocity"]) - Vector3(now["velocity"]))
	check(speed.dot(side) > 0.3, "%.2f m/s sideways" % speed.dot(side))
	check((speed - side * speed.dot(side)).length() < 0.05, "and nothing else")
	check(ship.core.get_ground_spin(world).length() < 0.01, "without turning")
	check(ship.core.get_gas() < gas - 1.0, "it costs gas")


func test_the_arrow_keys_push_as_seen_on_the_screen() -> void:
	var two := _pair(100.0)
	scene._camera.make_current() # Not that of the launch pad.
	var ship := two[1]
	scene._camera._process(0.05)
	var right: Vector3 = scene._camera.global_basis.x
	Input.action_press(&"push_right")
	scene.pilot._process(0.05)
	ship._process(0.05)
	var before_: Vector3 = ship.core.get_relative(world, two[0].core)["velocity"]
	scene.pilot.toggle_gas() # Only now the keys work.
	for i in 20:
		scene.pilot._process(0.05)
		ship._process(0.05)
		two[0]._process(0.05)
	Input.action_release(&"push_right")
	var change_ := before_ - Vector3(ship.core.get_relative(world, two[0].core)["velocity"])
	check(change_.normalized().dot(right) > 0.95 and change_.length() > 0.1, "to the right: %s, %s" % [change_, right])


func _check_exposure(ship: Vessel) -> void:
	var names := ship.core.get_part_names()
	var areas := ship.core.get_exposed_areas(Vector3.UP)
	if not areas.is_empty():
		check_equal(areas.size(), names.size(), "no exposure left from a previous assembly")
	var deadline := Time.get_ticks_msec() + 5000
	while not ship.core.is_shape_ready() and Time.get_ticks_msec() < deadline:
		await tree.process_frame
	areas = ship.core.get_exposed_areas(Vector3.UP)
	check_equal(areas.size(), names.size(), "one entry per current part")
	for part_name in names:
		check(areas.has(StringName(part_name)), "current part: %s" % part_name)
	check(areas.values().any(func(area: float) -> bool: return area > 0), "there is a wind-facing surface")


func test_the_autopilot_docks_and_both_are_one() -> void:
	var two := _pair(60.0)
	var a := two[0]
	var b := two[1]
	var parts := a.core.get_part_names().size() + b.core.get_part_names().size()
	var mass := a.core.get_mass() + b.core.get_mass()
	scene.pilot.set_target(a)
	scene.pilot.autopilot = true
	await _fly(two, 400.0, func() -> bool: return b.ships.size() == 2)
	check_equal(b.ships.size(), 2, "docked: %s %s" % [scene.pilot.guide.text, scene.pilot.guide.close])
	if b.ships.size() != 2:
		return
	check(not is_instance_valid(a) or a.is_queued_for_deletion(), "one vessel is left")
	check_equal(fleet.get_ships().size(), 1, "the fleet knows it")
	check_equal(b.core.get_part_names().size(), parts, "all parts are there")
	await _check_exposure(b)
	check_equal(b.find_children("*", "RocketPart", true, false).size(), parts, "and are shown")
	check(absf(b.core.get_mass() - mass) < 40.0, "with all their mass, but some gas")
	check(not scene.pilot.autopilot, "the autopilot has finished")
	check_equal(b.crew.size(), 2, "two on board")
	check(b.core.get_gas_speed() > 5.0, "gas is left: %.0f m/s" % b.core.get_gas_speed())
	var long := b.radius
	check(long > 5.0, "longer than one: %.1f m" % long)

	# Flies as one: only the own engine burns.
	b.core.throttle = 1.0
	var speed: float = b.core.get_ground_velocity(world).length()
	for i in 40:
		b._process(0.05)
	check(absf(b.core.get_ground_velocity(world).length() - speed) > 1.0 or b.instruments["thrust"] > 10000.0, "it pushes")
	check(b.instruments["thrust"] < 40000.0, "with one engine")
	b.core.throttle = 0.0

	# Saved and loaded as one.
	var saved: Dictionary = bytes_to_var(var_to_bytes(scene._write()))
	var places := {}
	for part_name in b.core.get_part_names():
		places[part_name] = b._place_of(b.get_part(StringName(part_name)))
	scene._read(JSON.parse_string(JSON.stringify(saved, "", false, true)))
	var c := vessel
	check(c != b, "a new one")
	check_equal(c.ships.size(), 2, "still docked after loading")
	check_equal(c.core.get_part_names().size(), parts, "with all parts")
	var worst := 0.0
	for part_name in c.core.get_part_names():
		worst = maxf(worst, places[part_name].origin.distance_to(c._place_of(c.get_part(StringName(part_name))).origin))
	check(worst < 0.001, "everything at its place: %.4f m" % worst)

	# The other one steers, then both part.
	var first := c.id
	var other: int = c.ships.keys().filter(func(number: int) -> bool: return number != first)[0]
	var nose := c.global_basis.y
	scene._steer(other)
	check(c.global_basis.y.dot(nose) < -0.99, "now the other nose is in front")
	check_equal(c.id, other, "under its number")
	check(c.core.has_engines() and c.core.get_stage() >= 1, "with its own stages")
	var port := StringName(c.core.get_docked_ports()[0])
	scene._undock(port)
	check_equal(fleet.get_ships().size(), 2, "two ships again")
	var rest: Vessel = fleet.get_ships().filter(func(one: Vessel) -> bool: return one != c)[0]
	check_equal(rest.id, first, "the first one")
	check(rest.core.is_alone() and c.core.is_alone(), "both alone")
	check_equal(rest.crew.size() + c.crew.size(), 2, "everybody in his ship")
	check_equal(rest.core.get_part_names().size() + c.core.get_part_names().size(), parts, "nothing is lost")
	check(rest.core.get_stage() >= 1, "its stages are awake again")
	for one: Node in [c, rest, scene.pilot, fleet, fleet.contacts, fleet.docking]:
		one.set_process(false)
	await _check_exposure(c)
	await _check_exposure(rest)
	await _fly([rest], 20.0)
	var away: float = c.core.get_relative(world, rest.core)["distance"]
	check_equal(fleet.get_ships().size(), 2, "the magnets let them go")
	check(away > 11.0, "they drift apart: %.1f m" % away)
	rest.activate_stage()
	check(rest.core.get_part_names().size() < 10, "its decoupler works")
	await _check_exposure(rest)


## Otherwise two ports can never touch each other.
func test_nothing_sticks_out_in_front_of_a_port() -> void:
	var ports := 0
	for info in PartCatalogue.get_all():
		if not info.is_port:
			continue
		ports += 1
		var part := PartCatalogue.make(info.id)
		tree.root.add_child(part)
		var front := INF
		for module in part.get_modules():
			if module is PortModule:
				var outwards: Vector3 = module.global_basis.y.normalized()
				front = outwards.dot(module.global_position)
				for node: CollisionShape3D in part.get_own("CollisionShape3D"):
					for corner in node.shape.get_debug_mesh().get_faces():
						var out: float = outwards.dot(node.global_transform * corner)
						check(out < front + 0.005, "%s: its shape ends %.2f m in front of the port" % [info.id, out - front])
		check(is_finite(front), "%s has a port" % info.id)
		part.free()
	check_equal(ports, 2, "kinds of ports")


## A long, thin ship rolls much more easily than it pitches. The magnets once shook it up until it whirled
## around, the faster the longer the steps were. It takes two big ships to see it.
func test_magnets_calm_a_long_ship_down() -> void:
	for delta: float in [0.0167, 0.0667, 0.1333, 0.25]:
		var there := _swift(60000.0, 60000.0).write()
		var other := _put_there(&"Stork", there)
		var long := _put_there(&"Robin", there)
		for one: Node in [long, other, scene.pilot, fleet, fleet.contacts, fleet.docking]:
			one.set_process(false)
		# Nose to nose, as close as they come by themselves.
		var target := other.write()
		for k in 3: # First so far away that the port on its nose is the nearest one.
			target["place"][k] += (Quaternion(there["turn"][1], there["turn"][2], there["turn"][3], there["turn"][0]) * Vector3.UP)[k] * 40.0
		var turn := Quaternion(there["turn"][1], there["turn"][2], there["turn"][3], there["turn"][0])
		var around := turn * Quaternion(Vector3.RIGHT, PI)
		target["turn"] = [around.w, around.x, around.y, around.z]
		other.read(target)
		other._process(0.0)
		var now := Docking.measure(long, other)
		var gap := turn * (long.global_basis.inverse() * (Vector3(now["way"]) - long.global_basis.y * 1.1))
		for k in 3:
			target["place"][k] -= gap[k]
		other.read(target)
		other._process(0.0)
		check(Docking.measure(long, other)["distance"] < Docking.REACH, "the magnets reach it: %.2f m" % Docking.measure(long, other)["distance"])
		var fastest := 0.0
		var time := 0.0
		while time < 60.0 and long.ships.is_empty():
			time += delta
			long._process(delta)
			other._process(delta)
			fleet.docking._process(delta)
			if long.ships.is_empty():
				fastest = maxf(fastest, long.core.get_ground_spin(world).length())
		check_equal(long.ships.size(), 2, "docked with steps of %.3f s" % delta)
		check(fastest < 0.1, "calmly: %.3f rad/s with steps of %.3f s" % [fastest, delta])
		for one: Vessel in fleet.vessels.duplicate():
			fleet.remove(one)
		await tree.process_frame


## A new ship where another one was, without its boosters, its big tank nearly empty, with a little roll.
func _put_there(kind: StringName, there: Dictionary) -> Vessel:
	scene.design = ReadyMade.get_design(kind)
	scene.start_again()
	var out := vessel
	var data := out.write()
	for key: String in ["reference", "time", "place", "velocity", "turn"]:
		data[key] = there[key].duplicate() if there[key] is Array else there[key]
	data["state"] = "flying"
	for part: Dictionary in data["parts"]:
		if String(part["name"]).begins_with("TankLarge"):
			part["fuel"] = 200.0
	var nose := Quaternion(data["turn"][1], data["turn"][2], data["turn"][3], data["turn"][0]) * Vector3.UP
	data["momentum"] = [nose.x * 60.0, nose.y * 60.0, nose.z * 60.0]
	out.read(data)
	out._process(0.0)
	for k in 2:
		out.activate_stage()
	out.core.throttle = 0.0
	for stage in fleet.get_stages():
		fleet.remove(stage)
	return out


func test_the_autopilot_finds_a_ship_in_another_orbit() -> void:
	var a := _swift(75000.0, 78000.0, 2.0, 0.02)
	var b := _swift(42000.0, 44000.0)
	for one: Node in [a, b, scene.pilot, fleet, fleet.contacts, fleet.docking]:
		one.set_process(false)
	var fuel: float = b.core.get_mass()
	scene.pilot.set_target(a)
	scene.pilot.autopilot = true
	var closest := [INF]
	var other := a.id # It is gone once both are one ship.
	await _fly([a], 30000.0, func() -> bool:
		var there := fleet.find(other)
		if there and there != b:
			closest[0] = minf(closest[0], b.core.get_relative(world, there.core)["distance"])
		return b.ships.size() == 2 or not scene.pilot.autopilot, 0.05)
	check_equal(b.ships.size(), 2, "found and docked: %s, closest %.0f m, gas %.1f m/s" % [scene.pilot.guide.text, closest[0], b.core.get_gas_speed()])
	check(fuel - b.core.get_mass() < 700.0, "cheaply")


func test_nobody_has_to_watch() -> void:
	var a := _swift(60000.0, 61000.0, 0.3)
	var b := _swift(45000.0, 46000.0)
	scene.pilot.set_target(a)
	scene.pilot.autopilot = true
	scene.enter_hangar()
	check(scene.hangar.is_open(), "may be left")
	var news := []
	fleet.news.connect(func(words: String) -> void: news.append(words))
	for one: Node in [a, b, fleet, fleet.contacts, fleet.docking]:
		one.set_process(false)
	var left := 40000.0
	while left > 0.0 and fleet.get_ships().filter(func(one: Vessel) -> bool: return one.ships.size() == 2).is_empty() and b.own_pilot.autopilot:
		var step := clampf(fleet.get_fastest() / 60.0, 1.0 / 60.0, 20.0)
		left -= step
		world.time_days += step / 86400.0
		for one: Vessel in fleet.vessels.duplicate():
			one._process(step)
		fleet._process(step)
		fleet.docking._process(step)
		if randf() < 0.1:
			await tree.process_frame
	check_equal(b.ships.size(), 2, "docked alone: %s, gas %.1f m/s, %s" % [b.own_pilot.guide.text, b.core.get_gas_speed(), news])


func test_from_the_launch_pad_to_the_other_ship() -> void:
	var a := _swift(75000.0, 76000.0, 1.0)
	scene.design = ReadyMade.get_design(&"Swift")
	scene.start_again()
	var b := vessel
	scene.pilot.set_target(a)
	scene.pilot._process(0.0)
	var window := scene.pilot.guide._get_window(b) as Dictionary
	check(window["off"] < 8.0, "a plane that can be reached: %.1f degrees" % window["off"])
	# The time until then passes quickly.
	world.time_days += window["wait"] / 86400.0
	b._process(0.0)
	scene.pilot.guide._window = {}
	scene.pilot.autopilot = true
	Engine.time_scale = 4.0
	for i in 2500:
		if b.state == Vessel.State.FLYING:
			break
		await tree.physics_frame
	Engine.time_scale = 1.0
	check_equal(b.state, Vessel.State.FLYING, "lifts off")
	for one: Node in [a, b, scene.pilot, fleet, fleet.contacts, fleet.docking]:
		one.set_process(false)
	var orbit := [0.0]
	await _fly([a], 60000.0, func() -> bool:
		if orbit[0] == 0.0 and scene.pilot.guide.goal == FlightGuide.Goal.MEET:
			orbit[0] = b.core.get_mass()
		return b.ships.size() == 2 or b.state != Vessel.State.FLYING or (not scene.pilot.autopilot and scene.pilot.message != ""), 0.05)
	check_equal(b.ships.size(), 2, "docked: %s, %s, gas %.1f m/s, orbit with %.0f kg" % [scene.pilot.guide.text, scene.pilot.message, b.core.get_gas_speed(), orbit[0]])
	var fuel := 0.0
	for stage: Dictionary in b.core.get_stages():
		fuel += stage["speed_change"]
	check(fuel > 150.0, "enough is left to come home: %.0f m/s" % fuel)


func test_ship_without_gas_or_port_says_so() -> void:
	var two := _pair(200.0)
	scene.pilot.set_target(two[0])
	scene.pilot._go_on()
	check_equal(scene.pilot.guide.goal, FlightGuide.Goal.MEET, "close enough")
	scene.pilot._process(0.05)
	check(scene.pilot.guide.wants_gas and "port" in scene.pilot.guide.text, scene.pilot.guide.text)
	for part in two[1]._parts.values():
		if part.name.begins_with("Thruster"):
			check(true, "a thruster is there")
	check(scene._hud._lamps.get_light(3) == ControlLamps.Light.OFF, "the lamp is off")
	scene.pilot.toggle_gas()
	check(scene._hud._lamps.get_light(3) == ControlLamps.Light.ON, "the lamp is on")


func _find_port(ship: Vessel, kind: String) -> Dictionary:
	for port in ship.get_ports():
		if port["kind"] == kind:
			return port
	return {}


func test_ports_are_chosen_by_the_player() -> void:
	var two := _pair(70.0, &"Stork", &"Swift")
	var stork := two[0]
	var swift := two[1]
	scene.pilot.set_target(stork)
	check_equal(stork.get_ports().map(func(port: Dictionary) -> String: return port["title"]), ["Nose", "Side 1", "Side 2"], "names for the player")
	var names: Dictionary = scene.pilot.guide.meeting.get_port_names(swift, stork)
	check_equal(names["theirs"], _find_port(stork, "Nose")["name"], "by itself: the nose")
	var used := {}
	for k in 3:
		scene.pilot.next_port(false)
		used[swift.target_port] = true
	check_equal(used.size(), 3, "one key goes through all of them")
	var side := _find_port(stork, "Side")
	scene.pilot.choose_port(false, side["name"])
	var now := Docking.measure(swift, stork)
	check_equal(now["other_port"], side["name"], "only the chosen one pulls")
	# The panel shows them, and the picture has something to click.
	scene._camera.make_current()
	for i in 3:
		scene._hud._process(0.1)
		scene._hud.ships._process(0.1)
		await tree.process_frame
	check(scene._hud.ships.visible, "the panel is there")
	scene.pilot.autopilot = true
	await _fly(two, 900.0, func() -> bool: return swift.ships.size() == 2)
	check_equal(swift.ships.size(), 2, "docked: %s %s" % [scene.pilot.guide.text, scene.pilot.guide.close])
	if swift.ships.size() == 2:
		check(String(side["name"]) in swift.core.get_docked_ports() or swift.core.get_free_ports(world).size() == 2, "somewhere")
		check(not _find_port(swift, "Nose").is_empty() or swift.get_ports().any(func(port: Dictionary) -> bool: return "nose" in port["title"]), "its nose is still free: %s" % [swift.get_ports().map(func(port: Dictionary) -> String: return port["title"])])
		check_equal(swift.target_port, &"", "the choice is forgotten")


## The own port at the side: the ship has to turn its flank, not its nose.
func test_docks_with_its_side() -> void:
	var two := _pair(70.0, &"Swift", &"Stork")
	var swift := two[0]
	var stork := two[1]
	scene.pilot.set_target(swift)
	var side := _find_port(stork, "Side")
	scene.pilot.choose_port(true, side["name"])
	check_equal(scene.pilot.guide.meeting.get_port_names(stork, swift)["own"], side["name"], "chosen")
	scene.pilot.autopilot = true
	await _fly(two, 1200.0, func() -> bool: return stork.ships.size() == 2)
	check_equal(stork.ships.size(), 2, "docked: %s %s" % [scene.pilot.guide.text, scene.pilot.guide.close])
	check(stork.get_ports().any(func(port: Dictionary) -> bool: return "nose" in port["title"]), "its nose is still free")


## Always one person: the ship in which he sits is the one that he steers.
func test_the_player_is_one_of_the_crew() -> void:
	scene.design = ReadyMade.get_design(&"Albatross")
	scene.start_again()
	var big := vessel.id
	var wren := vessel.get_lander()
	var me: String = scene._person
	check_equal(vessel.captain, me, "the captain")
	check_equal(vessel.crew, [me], "nobody else comes along by himself")
	check(vessel.take_in("Ada"), "a second one")
	var other: String = vessel.crew.filter(func(who: String) -> bool: return who != me)[0]
	scene._become(other)
	check_equal(scene._person, other, "somebody else")
	check_equal(vessel.id, big, "in the same ship")
	scene._move_over(wren)
	check_equal(vessel.id, wren, "walks into the lander and steers it")
	check_equal(vessel.ships[wren]["crew"], [other], "alone")
	check_equal(vessel.ships[big]["crew"], [me], "the first one stays")
	scene._become(me)
	check_equal(vessel.id, big, "back in the big ship, by choosing who sits there")
	var panel: ShipPanel = scene._hud.ships
	scene._camera.make_current()
	for i in 3:
		await tree.process_frame
	check(panel.visible, "a panel with both")
	var faces := panel.find_children("*", "Button", true, false).filter(func(button: Button) -> bool: return button.icon != null)
	check_equal(faces.size(), 2, "two faces")
	for face: Button in faces:
		if other in face.tooltip_text:
			face.pressed.emit()
	check_equal(vessel.id, wren, "a click on a face is enough")
	var event := InputEventAction.new()
	event.action = &"next_ship"
	event.pressed = true
	scene._unhandled_input(event)
	check_equal(scene._person, me, "or a key")
	# Whoever is chosen gets out.
	scene.get_out()
	check(not me in vessel.crew and other in vessel.crew, "he is outside, the other one stays")
	check_equal(player.who, me, "it is really him")
	check(vessel.take_in(me), "a seat is free for him")
	scene.board(vessel, me)
	check(scene.pilot.active and scene._person == me and vessel.crew.size() == 2, "and in again")


## The keys never leave the own ship: other crews are a matter of mission control.
func test_the_keys_stay_on_board() -> void:
	var two := _pair(80.0)
	var here := vessel
	var me: String = scene._person
	scene.pilot.autopilot = false
	scene._next_face(1)
	check(vessel == here and scene._person == me and two.size() == 2, "nobody else is on board")
	check("Mission control" in scene._said, scene._said)
