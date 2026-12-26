extends TestCase
## Rocks and plants: always the same, solid where someone walks, and only changes are remembered.

var scene: Node
var world: IgnWorldView
var player: Walker


func before() -> void:
	scene = preload("res://world/first_planet.tscn").instantiate()
	tree.root.add_child(scene)
	world = scene.get_node("World")
	world.pixels_per_cell = 30.0 # Coarse far away: faster tests.
	player = scene.get_node("Player")


func after() -> void:
	player.leave()
	scene.free()
	Actions.activate(Actions.Set.MAP)


func _wait_until_ready() -> void:
	for i in 3000:
		await tree.process_frame
		if world.is_terrain_ready():
			return
	check(false, "ready in time")


func _stand(body: StringName, latitude: float, longitude: float) -> void:
	world.place(body, latitude, longitude, 1.7)
	player.enter(Vector3.ZERO, Vector3.FORWARD)
	await _wait_until_ready()
	for i in 1000:
		await tree.physics_frame
		if player.is_on_floor():
			return


func _of_rule(things: Array, rule: String) -> Array:
	return things.filter(func(thing: Dictionary) -> bool: return thing["rule"] == rule)


## The nearest stone that is solid and small enough to be moved.
func _stone() -> Dictionary:
	for way in 40:
		var found: Array = world.get_things_near(player.global_position, 8.0).filter(func(thing: Dictionary) -> bool:
			return thing["movable"] and thing["scale"] > 0.2 and thing["scale"] < 0.4 and thing["body"].is_valid())
		if not found.is_empty():
			return found[0]
		player.global_position = world.get_ground(player.global_position + Vector3(5.0, 0.0, 0.0)) + Vector3.UP * 0.1
		for i in 20:
			await tree.physics_frame
		await _wait_until_ready()
	return {}


func test_forest_is_always_the_same() -> void:
	await _stand(&"home", 8.0, -177.0)
	var trees := _of_rule(world.get_things_near(Vector3.ZERO, 150.0), "broad_trees")
	check(trees.size() > 20, "a forest")
	for thing: Dictionary in trees:
		check(thing["place"].distance_to(world.get_ground(thing["place"])) < 0.6, "stands on the ground")
	world.place(&"home", 7.2, -177.6, 1.7)
	await _wait_until_ready()
	check(_of_rule(world.get_things_near(Vector3.ZERO, 150.0), "broad_trees").is_empty(), "no trees in the sea")
	world.place(&"home", 8.0, -177.0, 1.7)
	await _wait_until_ready()
	var again := _of_rule(world.get_things_near(Vector3.ZERO, 150.0), "broad_trees")
	check_equal(again.size(), trees.size(), "same number of trees")
	check_equal(world.get_changes(), {}, "nothing to save")


func test_a_kicked_stone_stays_where_it_stops() -> void:
	await _stand(&"rust", 9.0, 21.0)
	var stone: Dictionary = await _stone()
	check(not stone.is_empty(), "found a stone")
	if stone.is_empty():
		return
	var count := world.get_things_near(stone["place"], 60.0).size()
	check(world.push(stone["body"], stone["place"], Vector3(3.0, 1.0, 0.0), 1.0e6), "it moves")
	check_equal(world.get_loose_count(), 1, "a body of its own")
	check_equal(world.get_things_near(stone["place"], 60.0).size(), count, "not doubled")
	for i in 3000:
		await tree.physics_frame
		if world.get_loose_count() == 0:
			break
	check_equal(world.get_loose_count(), 0, "comes to rest")
	check_equal(world.get_things_near(stone["place"], 60.0).size(), count, "not lost")
	var changes := world.get_changes()
	check(changes.has("rust") and changes["rust"].size() == 1, "one change")

	var places: Array = world.get_things_near(stone["place"], 60.0).map(func(thing: Dictionary) -> float: return thing["scale"] if thing["movable"] else 0.0)
	places.sort()
	# Go away and come back.
	world.place(&"home", 8.0, -177.0, 1.7)
	await _wait_until_ready()
	check_equal(world.get_changes(), changes, "remembered on another planet")
	# Forget it, then load it from text as in a save game.
	var stored := JSON.stringify(changes, "", false, true)
	world.set_changes({})
	check_equal(world.get_changes(), {}, "forgotten")
	world.set_changes(JSON.parse_string(stored))
	check_equal(JSON.stringify(world.get_changes(), "", false, true).length() > 50, true, "loaded")
	await _stand(&"rust", 9.0, 21.0)
	check_equal(world.get_changes().get("rust", {}).values()[0].size(), 1, "still one change")


func test_heavy_stones_and_trees_do_not_move() -> void:
	await _stand(&"home", 8.0, -177.0)
	var solid: Array = world.get_things_near(player.global_position, 9.0).filter(func(thing: Dictionary) -> bool: return thing["body"].is_valid() and not thing["movable"])
	for thing: Dictionary in solid:
		check(not world.push(thing["body"], thing["place"], Vector3(5.0, 0.0, 0.0), 1.0e6), "does not move")
	check_equal(world.push(RID(), Vector3.ZERO, Vector3.RIGHT, 1.0), false, "nothing there")
	check_equal(world.get_loose_count(), 0, "nothing rolls")
