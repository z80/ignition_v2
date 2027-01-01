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
	await _wait(func() -> bool: return villages.near.has(villages.get_home()), 200)
	var village: Village = villages.near[villages.get_home()]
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
	var last: Dictionary = entries.filter(func(entry: Dictionary) -> bool: return Vector2(entry["latitude"], entry["longitude"]).distance_to(MIDDLE) < 0.001)[0]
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


func test_discovery_walking_boundary() -> void:
	scene.new_game()
	await _wait(func() -> bool: return villages.near.has(villages.get_home()), 240)
	var village: Village = villages.near[villages.get_home()]
	village.put_right()
	var nav: SurfaceNavigation = scene._navigation
	player.global_position = village.to_global(Vector3(171, 0, 0))
	scene._greet_village(0.2)
	check_equal(nav.places.size(), 1, "171 m away on foot")
	player.global_position = village.to_global(Vector3(169, 0, 0))
	scene._map.show()
	scene._greet_village(0.2)
	check_equal(nav.places.size(), 1, "map view is not a visit")
	scene._map.hide()
	scene._greet_village(0.2)
	check_equal(nav.places.size(), 2, "169 m away on foot")


func test_discover_on_foot() -> void:
	var village := await _visit(7.0, 7.0)
	var nav: SurfaceNavigation = scene._navigation
	await _wait(func() -> bool: return nav.places.size() > 1, 60)
	check_equal(nav.places.size(), 2, "only the base and the village just visited")
	var home := villages.get_home()
	var entry: Dictionary = villages.entries[home]
	var key := StringName("village_home_%d" % entry.seed)
	var found: SurfaceNavigation.Destination = nav.places.get(key)
	check(found != null, "village recorded by terrain seed")
	if not found:
		return
	check_equal(found.kind, &"discovered", "appears under Discovered")
	check_equal(found.title, village.title, "ordinary name")
	check_equal(found.place, Vector2(entry.latitude, entry.longitude), "village centre, not walker position")
	check(not scene._discover_village(home), "no second announcement")
	var panel = scene._destinations
	panel.open(null, true)
	var row := -1
	for i in panel._list.item_count:
		if panel._list.get_item_metadata(i) == key:
			row = i
	check(row >= 0, "in the list")
	if row < 0:
		panel.close()
		return
	panel._list.item_selected.emit(row)
	check(panel._rename.disabled and panel._delete.disabled, "discoveries are read-only")
	panel._select.pressed.emit()
	check(nav.destination == found and nav.visible, "can navigate back")
	check_equal(scene._saves.save("discovery", null), OK, "save the discovery")
	scene.new_game()
	check(not nav.places.has(key), "new game starts without discoveries")
	scene.load_game("discovery")
	check(nav.places.has(key) and scene._foot_destination == nav.places[key], "discovery and selection restored")
	check(not scene._discover_village(home), "no rediscovery after loading")
	Saves.delete("discovery")


func test_discovery_does_not_reveal_residents() -> void:
	people.fox_enabled = true
	people.fox_summer_count = villages.entries.size()
	var village := await _visit(7.0, 7.0)
	var nav: SurfaceNavigation = scene._navigation
	await _wait(func() -> bool: return people._wearing_foxes and nav.places.size() > 1, 60)
	check(people._wearing_foxes, "special population active")
	var saved: Array = nav.write().places
	check_equal(saved.size(), 1, "only the visited village is known")
	if not saved.is_empty():
		check_equal(saved[0].title, village.title, "same village name")
		check_equal(saved[0].kind, "discovered", "same destination group")
		check(not "fox" in JSON.stringify(saved).to_lower(), "no population hint")


func test_discover_from_low_flight() -> void:
	scene.new_game()
	scene.design = ReadyMade.get_design(&"Peregrine")
	scene.start_again()
	var nav: SurfaceNavigation = scene._navigation
	var aircraft: Vessel = scene.vessel
	var home := villages.get_home()
	var centre := world.get_place_transform(MIDDLE.x, MIDDLE.y, 0, 0)
	scene._select_destination(scene._home_base)
	scene._greet_village(0.2)
	check_equal(nav.places.size(), 1, "a parked plane cannot discover from the runway")
	# Altitude and horizontal range are separate, even when the slant distance exceeds 1 km.
	var high := centre * Vector3(0, 1100, 0)
	var far := centre * Vector3(1030, 800, 0)
	var close := centre * Vector3(950, 800, 0)
	check(home not in villages.below(far, 1000), "outside horizontal radius")
	check(home in villages.below(close, 1000), "inside horizontal radius")
	for point: Vector3 in [high, far, close]:
		aircraft.put(Transform3D(centre.basis, point))
		aircraft._change_state(Vessel.State.TOUCHING)
		if point == close:
			scene._map.show()
		scene._greet_village(0.2)
		check_equal(nav.places.size(), 1, "no discovery above the limit, out of range or with the map open")
	scene._map.hide()
	scene._greet_village(0.2)
	check_equal(nav.places.size(), 2, "a low flyover discovers the village")
	check("Discovered" in scene._said and Villages.HOME in scene._said, "named announcement")
	check(aircraft.surface_destination == scene._home_base, "no change to active guidance")
	var key := StringName("village_home_%d" % villages.entries[home].seed)
	if nav.places.has(key):
		scene._select_destination(nav.places[key])
		scene._greet_village(0.2)
		check_equal(nav.places.size(), 2, "passing again adds nothing")
	world.place(&"moon", MIDDLE.x, MIDDLE.y, 0.0)
	check(villages.below(Vector3.ZERO, 1000).is_empty(), "no Earth villages on the Moon")


func test_discovery_shared_names() -> void:
	var nav: SurfaceNavigation = scene._navigation
	var personal := nav.mark("Starfield", &"home", Vector2.ONE)
	var a := nav.discover(&"home", 1, "Starfield", Vector2(2, 3))
	var b := nav.discover(&"home", 2, "Starfield", Vector2(4, 5))
	check(a.title != b.title and a.title != personal.title, "distinct names in the menu")
	check(nav.discover(&"home", 1, "Starfield", a.place) == null, "same seed is not a new village")
	var saved := nav.write()
	saved.places[0].erase("kind") # N2 format.
	nav.read(saved)
	check_equal(nav.places[personal.id].kind, &"personal", "older marks remain editable")
	check_equal(nav.places[b.id].kind, &"discovered", "discovered type retained")
	check_equal(nav.places[a.id].place, a.place, "not merged by title")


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


func test_works() -> void:
	var works: Array = villages.works
	var count := [0, 0, 0, 0]
	for entry: Dictionary in works:
		count[entry["kind"]] += 1
		check(entry["kind"] != Works.Kind.SOLAR or absf(entry["latitude"]) < 46.0, "solar towers only where the sun is high")
	for kind in 4:
		check(count[kind] >= 20, "%d of kind %d" % [count[kind], kind])
	# On level, dry ground, and not one in the other.
	for entry: Dictionary in works.slice(0, 60):
		world.place(&"home", entry["latitude"], entry["longitude"], 0.0)
		var here := world.get_height()
		check(here > 2.0, "dry")
		if entry["kind"] != Works.Kind.WIND:
			for k in 8:
				var beside := Vector3(sin(k * TAU / 8.0), 0.0, cos(k * TAU / 8.0)) * float(entry["size"]) * 0.75
				check(absf(world.get_height_of(world.get_ground(beside)) - here) < 0.6, "level")
		for other: Dictionary in works + villages.entries:
			if other == entry:
				continue
			var way := Vector2(entry["latitude"] - other["latitude"], wrapf(entry["longitude"] - other["longitude"], -180.0, 180.0) * cos(deg_to_rad(entry["latitude"])))
			if way.length() < 1.0:
				check(deg_to_rad(way.length()) * 200000.0 > (float(entry["size"]) + float(other["size"])) * 0.9, "room between them")


func test_works_are_solid_and_stay() -> void:
	scene.new_game()
	await _wait(func() -> bool: return villages.near_works.size() >= 5, 400)
	var kinds := {}
	for plant: Works in villages.near_works.values():
		await _wait(func() -> bool: return plant._steps.is_empty(), 200)
		kinds[plant.kind] = plant
		plant.put_right()
	check_equal(kinds.size(), 4, "one of each kind near the launch site")
	for i in 3:
		await tree.physics_frame
	var space := world.get_world_3d().direct_space_state
	# From above on the hall, the solar tower, a cooling tower's wall, and on a nacelle.
	var mast: Vector2 = kinds[Works.Kind.WIND]._entry["masts"][0]
	for spot: Array in [[Works.Kind.FACTORY, Vector2(-34.0, -22.0), 8.0], [Works.Kind.SOLAR, Vector2(0.0, 0.0), 60.0], [Works.Kind.SOLAR, Vector2(-17.5, 11.0), 8.0],
			[Works.Kind.NUCLEAR, Vector2(-48.0, 14.0), 30.0], [Works.Kind.NUCLEAR, Vector2(-50.0 + 16.3, -80.7), 40.0], [Works.Kind.WIND, mast, 58.0]]:
		var plant: Works = kinds[spot[0]]
		var ground := plant.get_ground(spot[1].x, spot[1].y)
		var from := plant.to_global(Vector3(spot[1].x, ground + 130.0, spot[1].y))
		var to := plant.to_global(Vector3(spot[1].x, ground, spot[1].y))
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(from, to))
		check(not hit.is_empty() and plant.to_local(hit["position"]).y - ground > spot[2], "kind %d is solid at %s" % [spot[0], spot[1]])
		check(not scene.blast.dig(&"home", world.get_place(to), 15.0, 5.0, 0.9), "no crater under it")


func test_talk_in_a_village() -> void:
	await _visit(7.0, 7.0)
	people.set_process(false)
	people.speech_chance_player = 0.0
	people.speech_chance_rocket = 0.0
	people.balloons.clear()
	for person in people.people:
		person.visible = false
	var greta := people.find("Greta")
	greta.show()
	greta.global_position = player.global_position + player.get_forward() * 2.0
	greta._greeted = 100.0
	player._pitch = -0.1
	scene._said_left = 0.0
	await tree.physics_frame
	await tree.process_frame
	await tree.process_frame
	check_equal(scene._talk_target, greta, "villager under the camera")
	var press := InputEventAction.new()
	press.action = &"talk"
	press.pressed = true
	tree.root.push_input(press)
	await tree.physics_frame
	await tree.process_frame
	check_equal(people.balloons.size(), 1, "requested village greeting")
	if not people.balloons.is_empty():
		check_equal(people.balloons[0]["who"], greta, "the selected villager answers")
		check(people.balloons[0]["words"] in people.shared_phrases.waving, "uses the village phrases")
	# Ask the same person again after switching the test village's climate.
	people.village.is_cold = true
	people.somebody_waves(greta, true)
	check_equal(people.balloons.size(), 1, "a direct reply replaces the previous greeting")
	if not people.balloons.is_empty():
		check(people.balloons[0].words in people.cold_phrases.waving, "asked greeting uses cold phrases")
	people.balloons.clear()
	people.event = Crowd.Event.WAITS
	people.speech_chance_rocket = 1.0
	people.speech_chance_player = 1.0
	people.somebody_waves(greta)
	check_equal(people.balloons.size(), 1, "spontaneous comment beside a landed ship")
	if not people.balloons.is_empty():
		check(people.balloons[0].words in people.cold_phrases.landed, "cold landing list beats cold greeting")


func test_cold_phrase_overrides() -> void:
	var village := await _visit(7.0, 7.0)
	people.set_process(false)
	people.winter_everywhere = true
	check_equal(people._get_phrases("Greta", &"waving"), people.shared_phrases, "coats alone do not change dialogue")
	village.is_cold = true
	var cold := Phrases.new()
	people.cold_phrases = cold
	cold.waving.append("cold greeting")
	for occasion: StringName in [&"launch", &"crash", &"glowing", &"blown_away", &"landed", &"waving"]:
		var lines: Array[String] = cold.get(occasion)
		lines.clear()
		check_equal(people._get_phrases("Greta", occasion), people.shared_phrases, "%s: empty cold list" % occasion)
		check(people.get_next_words("Greta", occasion) in people.shared_phrases.get_lines(occasion), "%s: matching regular list" % occasion)
		lines.append("cold " + String(occasion))
		check_equal(people.get_next_words("Greta", occasion), lines[0], "%s: one line is enough" % occasion)
	people.cold_phrases = null
	check_equal(people._get_phrases("Greta", &"landed"), people.shared_phrases, "missing resource uses normal selection")


func test_fox_village_selection() -> void:
	people.fox_enabled = false
	people.fox_seed = 42
	people.fox_summer_count = 3
	people.fox_winter_count = 4
	people._choose_fox_villages()
	check(people._fox_villages.is_empty(), "off overrides both counts")
	people.fox_enabled = true
	people._choose_fox_villages()
	var original := people._fox_villages.duplicate()
	var cold := 0
	for index: int in original:
		if absf(villages.entries[index]["latitude"]) > Village.COLD:
			cold += 1
	check_equal(cold, 4, "four winter villages")
	check_equal(original.size() - cold, 3, "three summer villages")
	people.fox_seed = 83
	people._choose_fox_villages()
	check(people._fox_villages != original, "a different population seed changes the picks")
	people.fox_seed = 42
	people._choose_fox_villages()
	check_equal(people._fox_villages, original, "same seed restores the same villages")
	people.fox_summer_count = 0
	people._choose_fox_villages()
	check_equal(people._fox_villages.size(), 4, "winter only")
	for index: int in people._fox_villages:
		check(original.has(index) and absf(villages.entries[index]["latitude"]) > Village.COLD, "winter choices unchanged")
	people.fox_winter_count = 0
	people._choose_fox_villages()
	check(people._fox_villages.is_empty(), "both counts may be zero")
	people.fox_summer_count = 10000
	people._choose_fox_villages()
	var available := villages.entries.filter(func(entry: Dictionary) -> bool: return absf(entry["latitude"]) <= Village.COLD)
	check_equal(people._fox_villages.size(), available.size(), "no overflow into the other climate")


func test_fox_village_appearance() -> void:
	people.fox_enabled = false
	var village := await _visit(7.0, 7.0)
	await _wait(func() -> bool: return people._undressed.is_empty(), 60)
	var original := {}
	for person in people.people:
		original[person.who] = person._figure.scene_file_path
	people.fox_summer_count = villages.entries.size()
	people.fox_winter_count = 0
	people.fox_enabled = true
	await _wait(func() -> bool: return people._wearing_foxes, 10)
	check_equal(people.people.size(), 14, "same number of villagers")
	var summer := {}
	var appearances := {}
	for person in people.people:
		check(person._figure.scene_file_path.begins_with(Figure.FOLDER + "fox/"), "fox appearance only")
		check(original.has(person.who), "same villager identity")
		summer[person.who] = person._figure.scene_file_path.get_basename()
		appearances[person._figure.scene_file_path] = true
	check_equal(appearances.size(), 14, "every villager has a distinct fox appearance")
	people.winter_everywhere = true
	await _wait(func() -> bool: return people._undressed.is_empty(), 60)
	var cuts := {}
	for person in people.people:
		check(person._figure.scene_file_path.begins_with(summer[person.who] + "_winter"), "same fox in winter clothes")
		cuts[person._coat] = cuts.get(person._coat, 0) + 1
	for cut: String in Figure.FOX_CUTS:
		check_equal(cuts.get(cut, 0), 4, "four of each winter coat: " + cut)
	check_equal(people._get_phrases("Greta", &"waving"), people.shared_phrases, "temperate fox village in winter clothes")
	village.is_cold = true
	check_equal(people._get_phrases("Greta", &"landed"), people.cold_phrases, "cold fox village uses cold landing lines")
	village.is_cold = false
	people.winter_everywhere = false
	people.fox_enabled = false
	await _wait(func() -> bool: return not people._wearing_foxes, 10)
	check(people.village == village, "same village without a reload")
	for person in people.people:
		check_equal(person._figure.scene_file_path, original[person.who], "ordinary appearance restored")


func test_animal_preview_is_separate() -> void:
	var preview := preload("res://world/residents/fox_preview.tscn").instantiate()
	tree.root.add_child(preview)
	check_equal(preview.people.size(), 52, "fourteen fox residents with all available coats")
	for person: Spectator in preview.people:
		check_equal(Figure.ANIMAL_PREVIEW[person.who], "fox", "only foxes at first")
	var toggle := preview.get_node("HUD/Bar/FoxesOnly") as CheckButton
	toggle.button_pressed = false
	var paths := {}
	for person: Spectator in preview.people:
		check(person.who in Figure.ANIMAL_PREVIEW, "only preview residents")
		check(person.who not in Figure.VILLAGERS + Figure.CROWD + Agency.PEOPLE, "not in ordinary populations")
		paths[person._figure.scene_file_path] = true
		var skeleton: Skeleton3D = person._figure.find_child("Skeleton3D")
		var walk := Figure.get_player(person._figure).get_animation(&"walk")
		for bone in ["earL", "earR", "tail0", "tail4"]:
			check(skeleton.find_bone(bone) >= 0, "has " + bone)
			var animated := false
			for track in walk.get_track_count():
				if walk.track_get_path(track).get_concatenated_subnames() == bone:
					animated = true
			check(animated, "walk animates " + bone)
	check_equal(paths.size(), 60, "all fox, cat and wolf residents in both seasons")
	toggle.button_pressed = true
	check_equal(preview.people.size(), 52, "return to foxes alone")
	preview.free()


func test_villager_hair_and_hats() -> void:
	var women := ["Greta", "Lotte", "Wilma", "Anouk", "Freya", "Imani", "Carmen"] + Figure.FOX_ORIGINAL.keys()
	for who: String in women:
		for outfit: String in ["summer"] + Figure.winter_options(who):
			var cold := outfit != "summer"
			var figure := Figure.make(who, false, false, cold, outfit if cold else "")
			var label := "%s %s" % [who, outfit]
			var skeleton: Skeleton3D = figure.find_child("Skeleton3D")
			var last := 0
			while skeleton.find_bone("hair%d" % (last + 1)) >= 0:
				last += 1
			check(last >= 3 and figure.find_child("Hair", true, false) != null, label + ": long hair")
			if last >= 3:
				var a := skeleton.get_bone_global_rest(skeleton.find_bone("hair%d" % (last - 1))).origin
				var b := skeleton.get_bone_global_rest(skeleton.find_bone("hair%d" % last)).origin
				check(2 * b.y - a.y < 0.60, label + ": hair extends below the waist")
			var knit := who == "Freya" or outfit == "short" or who in Figure.FOX_ORIGINAL
			if cold:
				var fur: MeshInstance3D = figure.find_child("Fur", true, false)
				# Check the coat itself, not fur on the cuffs, boots, tail or hat.
				var coat_fur := false
				if fur:
					var surface := fur.mesh.surface_get_arrays(0)
					var points: PackedVector3Array = surface[Mesh.ARRAY_VERTEX]
					for index in surface[Mesh.ARRAY_INDEX]:
						var p := points[index]
						if absf(p.x) < 0.09 and p.z > 0.11 and p.y > 0.08 and p.y < 0.63:
							coat_fur = true
							break
				check(coat_fur, label + ": full fur or fur-trimmed coat")
				if knit and not (who == "Sakura" and outfit == "quilted"):
					check(fur != null and fur.mesh.get_aabb().end.y > 1.90, label + ": full-size pompom")
			figure.free()


func test_parade_coats() -> void:
	var parade := preload("res://world/residents/parade.tscn").instantiate()
	tree.root.add_child(parade)
	var paths := {}
	for person in parade.people:
		paths[person._figure.scene_file_path] = true
	check_equal(paths.size(), 90 + Figure.HAIR_PREVIEWS.size(), "every parade outfit has its own model")
	for style: String in ["twins_high", "twins_low"]:
		check(paths.has(Figure.FOLDER + "crowd/olga_%s.glb" % style), "parade includes " + style)
	check(paths.has(Figure.FOLDER + "ada_rear_braids.glb"), "parade includes Ada with twin rear braids")
	check(paths.has(Figure.FOLDER + "ada_front_braids.glb"), "parade includes Ada with twin front braids")
	check(paths.has(Figure.FOLDER + "ada_front_braids_long.glb"), "parade includes Ada with long front braids")
	for side: String in ["left", "right"]:
		check(paths.has(Figure.FOLDER + "ada_braid_%s.glb" % side), "Ada side braid: " + side)
		check(paths.has(Figure.FOLDER + "ada_braid_%s_long.glb" % side), "Ada long side braid: " + side)
	check(paths.has(Figure.FOLDER + "lin_half_waves_long.glb"), "Lin half-up with matching lengths")
	for cut: String in ["straight", "waves"]:
		check(paths.has(Figure.FOLDER + "lin_half_%s.glb" % cut), "Lin half-up: " + cut)
		check(paths.has(Figure.FOLDER + "lin_buns_%s.glb" % cut), "Lin twin buns: " + cut)
		check(paths.has(Figure.FOLDER + "lin_drape_%s.glb" % cut), "Lin over both shoulders: " + cut)
		for side: String in ["left", "right"]:
			check(paths.has(Figure.FOLDER + "lin_sweep_%s_%s.glb" % [cut, side]), "Lin side sweep: " + cut + side)
	for who: String in ["Lotte", "Anouk"]:
		check(paths.has(Figure.get_villager_path(who, true, "short")), "short coat for " + who)
		check(paths.has(Figure.get_villager_path(who, true)), "original coat kept for " + who)
	var everyday: int = parade.people.find(parade.find("Imani"))
	parade._select(everyday)
	for path: String in ["imani_winter.glb", "imani_winter_fur.glb", "imani.glb"]:
		parade._other_outfit()
		var wearer: Spectator = parade.people[parade._selected]
		check_equal(wearer._figure.scene_file_path.get_file(), path, "cycle through Imani's outfits")
	parade.free()


## Walking along a street: a nearby snowman in the horizontal field of view, not behind a house.
func _sees_snowman(layout: Dictionary, items: Array[Dictionary], eye: Vector2, forward: Vector2) -> bool:
	var half_fov := atan(tan(deg_to_rad(65.0) / 2.0) * 16.0 / 9.0)
	for item in items:
		var offset: Vector2 = item["at"] - eye
		if item["kind"] == &"christmas_tree" or offset.length() > 35.0 or absf(forward.angle_to(offset)) > half_fov:
			continue
		var clear := true
		for house: Dictionary in layout["houses"]:
			var half: Vector2 = house["half"]
			var start := (eye - (house["at"] as Vector2)).rotated(house["turn"])
			var finish := start + offset.rotated(house["turn"])
			var extent := Vector3(half.x, 1.0, half.y)
			var bounds := AABB(-extent, 2.0 * extent)
			if bounds.intersects_segment(Vector3(start.x, 0, start.y), Vector3(finish.x, 0, finish.y)) != null:
				clear = false
				break
		if clear:
			return true
	return false


func test_winter_scenery() -> void:
	var home: IgnBodyDef = world.system.bodies.filter(func(body: IgnBodyDef) -> bool: return body.id == &"home")[0]
	var tested := 0
	var views := 0
	var seen := 0
	var counts: Array[int] = []
	for entry: Dictionary in home.terrain.get_villages(home.radius_km):
		if absf(entry["latitude"]) <= Village.COLD:
			continue
		var layout := IgnTerrainDef.get_village_plan(entry["size"], entry["seed"])
		var original := layout.duplicate(true)
		var snow := Settlement.get_snow(entry["latitude"])
		var items := Village._winter_places(layout, snow)
		var trees := items.filter(func(item: Dictionary) -> bool: return item["kind"] == &"christmas_tree")
		check_equal(trees.size(), 1, "tree for seed %d" % entry["seed"])
		var count := items.size() - trees.size()
		if snow >= 0.3:
			counts.append(count)
			for way: PackedVector2Array in layout["ways"]:
				if way.size() <= 2:
					continue
				for k in way.size() - 1:
					var eye := way[k].lerp(way[k + 1], 0.5)
					if eye.length() > layout["built"]:
						continue
					for end: Vector2 in [way[k], way[k + 1]]:
						views += 1
						seen += int(_sees_snowman(layout, items, eye, eye.direction_to(end)))
		else:
			check_equal(count, 0, "no snowmen without snow")
		check_equal(items, Village._winter_places(layout, snow), "same scenery on return")
		check_equal(layout, original, "villagers still see the original plan")
		tested += 1
	check(tested > 0, "checked cold villages")
	print("Snowmen: %s to %s across %d villages; %d of %d street views" % [counts.min(), counts.max(), counts.size(), seen, views])
	check(views > 0 and seen >= 0.9 * views, "most views along streets include a snowman")


func test_winter_clothes() -> void:
	for who in Figure.VILLAGERS:
		for is_cold: bool in [false, true]:
			check(ResourceLoader.exists(Figure.get_villager_path(who, is_cold)), "clothes for %s" % who)
	var village := await _visit(7.0, 7.0)
	check(not village.is_cold and village.snow == 0.0, "warm at the launch site")
	await _wait(func() -> bool: return people._undressed.is_empty(), 60)
	check(people.people.all(func(one: Spectator) -> bool: return not one._wears_winter), "no coats here")
	# A village far in the north or south.
	player.leave()
	var number := -1
	for k in villages.entries.size():
		if absf(villages.entries[k]["latitude"]) > 60.0:
			number = k
	check(number >= 0, "there are some")
	world.place(&"home", villages.entries[number]["latitude"], villages.entries[number]["longitude"], 3.0)
	var camera := Camera3D.new()
	scene.add_child(camera)
	camera.make_current()
	await _wait(func() -> bool: return people.village != null and people.village.is_cold and people._undressed.is_empty(), 1200)
	check(people.village != null and people.village.is_cold and people.village.snow > 0.3, "cold and snowy")
	await _wait(func() -> bool: return people.village._steps.is_empty(), 10)
	var trees := 0
	var snowmen := 0
	for child in people.village.get_children():
		if child is MultiMeshInstance3D:
			match child.multimesh.mesh.resource_name:
				"christmas_tree": trees += child.multimesh.instance_count
				"snowman", "snowman_cap": snowmen += child.multimesh.instance_count
	check_equal(trees, 1, "one decorated tree in the square")
	check(snowmen >= 12, "snowmen throughout the village")
	check(people.people.all(func(one: Spectator) -> bool: return one._wears_winter), "everybody has put on a coat")
	for occasion: StringName in [&"waving", &"landed"]:
		var cold: Array[String] = people.cold_phrases.get(occasion)
		check(not cold.is_empty(), "%s: cold dialogue available" % occasion)
		for cycle in 2:
			var remaining := cold.duplicate()
			for k in cold.size():
				remaining.erase(people.get_next_words("Greta", occasion))
			check(remaining.is_empty(), "%s: all cold lines once per cycle" % occasion)


func test_nobody_walks_against_a_wall() -> void:
	await _visit(7.0, 7.0)
	people.sleepers = 0.0
	# From every place to every other one there is a way that leads through no wall.
	var chance := RandomNumberGenerator.new()
	chance.seed = 3
	var found := 0
	for k in 40:
		var from := people.keep_out(Vector3(chance.randf_range(-90.0, 90.0), 0.0, chance.randf_range(-90.0, 90.0)))
		var spot := people._strolls[chance.randi() % people._strolls.size()]
		var to := people.keep_out(Vector3(spot.x, 0.0, spot.y))
		var route := people.find_route(from, to)
		if route.is_empty():
			continue
		found += 1
		check(Vector2(route[-1].x - to.x, route[-1].z - to.z).length() < 0.1, "it ends where he wants to go")
		var before := from
		for corner in route:
			check(people._is_open(before, corner), "nothing in the way")
			before = corner
	check(found >= 34, "%d of 40 ways" % found)
	# Nobody trembles in front of a house: whoever walks for some seconds gets somewhere.
	Engine.time_scale = 4.0
	var stuck := 0
	for round_of in 14:
		var began := {}
		var always := {}
		for one in people.people:
			began[one] = one.position
			always[one] = one.visible
		for i in 60:
			await tree.process_frame
			for one in people.people:
				always[one] = always[one] and one._clips.current_animation in [&"walk", &"run"]
		for one in people.people:
			stuck += int(always[one] and one.position.distance_to(began[one]) < 0.3)
	check_equal(stuck, 0, "times that somebody walked without getting anywhere")


func test_fur() -> void:
	for who in Figure.VILLAGERS:
		var figure := Figure.make(who, false, false, true)
		var fur: MeshInstance3D = figure.find_child("Fur", true, false)
		check(fur != null, "%s wears some fur" % who)
		for part: Array in [["Fur", Fur.LAYERS], ["FurFar", Fur.FAR_LAYERS]]:
			var layers := 0
			var look: Material = (figure.find_child(part[0], true, false) as MeshInstance3D).material_override
			while look:
				layers += 1
				look = look.next_pass
			check_equal(layers, part[1], "layers of %s" % part[0])
		check(fur.skin != null and fur.get_node_or_null(fur.skeleton) is Skeleton3D, "it moves with the body")
		check(figure.find_children("*", "MeshInstance3D", true, false)[0].name != &"Fur", "the body comes first")
		figure.free()
		figure = Figure.make(who, false)
		check(figure.find_child("Fur", true, false) == null, "none in summer")
		figure.free()
