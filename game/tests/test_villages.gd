extends TestCase
## Villages: where they are, that nothing destroys them, and the people in them.

const MIDDLE := Vector2(7.10822, -177.27267) ## Of the one at the launch site.

var scene: Node
var world: IgnWorldView
var player: Walker
var villages: Villages
var people: Villagers


func before() -> void:
	scene = preload("res://world/first_flight.tscn").instantiate()
	world = scene.get_node("World")
	world.pixels_per_cell = 30.0
	player = scene.get_node("Player")
	villages = scene.villages
	people = scene.villagers
	tree.root.add_child(scene)
	seed(6)


func after() -> void:
	Engine.time_scale = 1.0
	if player.is_active():
		player.leave()
	scene.free()
	Actions.activate(Actions.Set.MAP)


func _wait(condition: Callable, frames: int) -> void:
	for i in frames:
		if condition.call():
			return
		await tree.process_frame


## On foot in the village at the launch site, at a place of its plan.
func _visit(x: float, z: float) -> Village:
	scene.new_game()
	for i in 3:
		await tree.process_frame
	await _wait(func() -> bool: return villages.near.has(villages.entries.size() - 1), 200)
	var village: Village = villages.near[villages.entries.size() - 1]
	village.put_right()
	player.global_position = world.get_ground(village.to_global(Vector3(x, 0.0, z)))
	world.move_origin(player.global_position)
	player.global_position = world.get_ground(player.global_position) + world.get_vertical(player.global_position) * 0.1
	player.velocity = Vector3.ZERO
	await _wait(func() -> bool: return people.village == village and world.is_solid_near(player), 600)
	return village


func test_places() -> void:
	var home: IgnBodyDef = world.system.bodies.filter(func(body: IgnBodyDef) -> bool: return body.id == &"home")[0]
	var entries: Array = home.terrain.get_villages(home.radius_km)
	check(entries.size() > 80, "%d villages" % entries.size())
	check_equal(entries, home.terrain.get_villages(home.radius_km), "the same every time")
	var last: Dictionary = entries[-1]
	check_near(last["latitude"], MIDDLE.x, 1.0e-4, "the last one is at the launch site")
	world.place(&"home", 7.215, -177.36, 0.0)
	var away := world.get_ground(Vector3.ZERO).distance_to(world.get_point(MIDDLE.x, MIDDLE.y))
	check(away > 350.0 and away < 600.0, "%.0f m from the pad" % away)
	# Its mill can be seen from the pad.
	var up := world.get_vertical(Vector3.ZERO)
	for house: Dictionary in IgnTerrainDef.get_village_plan(last["size"], last["seed"])["houses"]:
		if house["kind"] == Village.MILL:
			var frame := world.get_place_transform(last["latitude"], last["longitude"], 0.0, last["heading"])
			var foot := world.get_ground(frame * Vector3(house["at"].x, 0.0, house["at"].y))
			var eye := world.get_ground(Vector3.ZERO) + up * 1.5
			var way := foot + up * 5.0 - eye
			var hit := world.look_for_ground(eye, way.normalized())
			check(hit < 0.0 or hit > way.length(), "the mill is in sight")
	for entry: Dictionary in entries.slice(0, 40):
		world.place(&"home", entry["latitude"], entry["longitude"], 0.0)
		var here := world.get_height()
		check(here > 5.0 and here < 1200.0, "dry: %.0f m" % here)
		for k in 8:
			var beside := Vector3(sin(k * TAU / 8.0), 0.0, cos(k * TAU / 8.0)) * float(entry["size"]) * 0.6
			check(absf(world.get_height_of(world.get_ground(beside)) - here) < 9.0, "nearly level")


func test_plans() -> void:
	for number in range(1, 25):
		var plan: Dictionary = IgnTerrainDef.get_village_plan(170.0 + number * 4.0, number)
		var houses: Array = plan["houses"]
		check(houses.size() >= 14 and houses.size() < 60, "%d houses" % houses.size())
		check_equal(houses.filter(func(house: Dictionary) -> bool: return house["kind"] == Village.MILL).size(), 1, "one mill")
		for a: Dictionary in houses:
			for b: Dictionary in houses:
				if a != b:
					var way := ((b["at"] as Vector2) - (a["at"] as Vector2)).rotated(a["turn"]).abs() - (a["half"] as Vector2)
					check(way.x > 0.0 or way.y > 0.0, "no house in another one")
			# The door is reached by a path: nothing else stands in front of it.
			var door: Vector2 = a["at"] + Vector2(0.0, a["half"].y + 1.2).rotated(-float(a["turn"]))
			for b: Dictionary in houses:
				var inside := (door - (b["at"] as Vector2)).rotated(b["turn"]).abs() - (b["half"] as Vector2)
				check(inside.x > 0.0 or inside.y > 0.0, "room in front of the door")


func test_nothing_destroys_a_house() -> void:
	var village := await _visit(8.0, 8.0)
	var houses: Array = village.plan["houses"]
	for house: Dictionary in houses.slice(0, 6):
		var at: Vector2 = house["at"]
		var place := world.get_place(village.to_global(Vector3(at.x, 0.0, at.y)))
		check(not scene.blast.dig(&"home", place, 12.0, 4.0, 0.9), "no crater under it")
		# Beside it there may be a small one, that ends at the wall.
		var beside := at + Vector2(0.0, -(house["half"] as Vector2).y - 6.0).rotated(-float(house["turn"]))
		var there := world.get_place(village.to_global(Vector3(beside.x, 0.0, beside.y)))
		check(villages.get_free_radius(&"home", there) < 4.6, "the wall is near")
	check(villages.get_free_radius(&"home", Vector2(7.215, -177.36)) > 200.0, "the pad is far away")
	check(villages.get_free_radius(&"moon", MIDDLE) == INF, "not on the Moon")
	for i in 3:
		await tree.physics_frame
	# Solid: a ray from the front ends at the wall, not behind the house.
	var space := world.get_world_3d().direct_space_state
	for house: Dictionary in houses:
		var place: Transform3D = house["place"]
		var from := village.to_global(place * Vector3(0.9, 1.0, house["half"].y + 3.0))
		var to := village.to_global(place * Vector3(0.9, 1.0, 0.0))
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(from, to))
		check(not hit.is_empty(), "house of kind %d is solid" % house["kind"])


func test_people() -> void:
	var village := await _visit(7.0, 7.0)
	check_equal(village.title, Villages.HOME, "its name")
	var there := people.people.filter(func(one: Spectator) -> bool: return one.visible)
	check(there.size() >= people.people.size() * (1.0 - people.sleepers) - 1, "%d people are there" % there.size())
	Engine.time_scale = 6.0
	var began: Array = there.map(func(one: Spectator) -> Vector3: return one.position)
	for i in 700:
		await tree.process_frame
		for one: Spectator in there:
			if one.tumble == null and i % 20 == 0:
				var free := people.keep_out(one.position)
				check(Vector2(free.x - one.position.x, free.z - one.position.z).length() < 0.5, "%s is in no wall" % one.who)
	var walked := 0
	for k in there.size():
		walked += int((there[k] as Spectator).position.distance_to(began[k]) > 4.0)
		check((there[k] as Spectator).position.length() < village.built + 30.0, "still in the village")
		check_near((there[k] as Spectator).position.y, people.get_ground(there[k].position), 0.3, "on the ground")
	check(walked >= 4, "%d of them have gone for a walk" % walked)
	# They say other things than those at the launch site.
	var shared := scene.people.shared_phrases as Phrases
	for occasion: StringName in [&"waving", &"launch", &"crash", &"glowing", &"blown_away", &"landed"]:
		var words := people.get_next_words("Greta", occasion)
		check(words != "" and not words in shared.get_lines(occasion), "their own words: %s" % words)
	# An explosion throws them over, and they get up again.
	var victim: Spectator = there[0]
	people._on_exploded(people.to_global(victim.position + Vector3(6.0, 0.0, 0.0)), 1.0e9)
	check(victim.tumble != null, "he is blown away")
	await _wait(func() -> bool: return victim.tumble == null, 3000)
	check(victim.tumble == null and victim.basis.y.dot(Vector3.UP) > 0.8, "and gets up again")


func test_a_ship_in_the_village() -> void:
	scene.new_game()
	scene.design = ReadyMade.get_design(&"Robin")
	scene.start_again()
	for i in 3:
		await tree.physics_frame
	# The lander, put down in a field at the edge of the village.
	var vessel: Vessel = scene.vessel
	for k in 3:
		vessel.activate_stage()
	vessel.core.throttle = 0.0
	for stage: Vessel in scene.fleet.get_stages():
		scene.fleet.remove(stage)
	vessel._process(0.0)
	var place := MIDDLE + Vector2(0.028, 0.02)
	world.place(&"home", place.x, place.y, 0.0)
	vessel.put(world.get_place_transform(place.x, place.y, 0.3 - vessel.lowest.y, 0.0))
	scene.pilot.autopilot = false
	Engine.time_scale = 3.0
	await _wait(func() -> bool: return people.event == Crowd.Event.READY or vessel.state == Vessel.State.DESTROYED, 3000)
	check(vessel.state != Vessel.State.DESTROYED, "it stands: %s" % vessel.state)
	check_equal(people.event, Crowd.Event.READY, "they have seen it, %.0f m from the well" % people.watched.length())
	check(people.village != null, "in the village")
	await _wait(func() -> bool:
		return people.people.filter(func(one: Spectator) -> bool: return one.visible and Vector2(one.position.x - people.watched.x, one.position.z - people.watched.z).length() < 40.0).size() >= 5, 6000)
	var around := people.people.filter(func(one: Spectator) -> bool: return one.visible and Vector2(one.position.x - people.watched.x, one.position.z - people.watched.z).length() < 40.0)
	check(around.size() >= 5, "%d of them stand around it" % around.size())
	check_equal(people._get_occasion(around[0]), &"landed", "Is that thing yours?")
