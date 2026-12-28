extends TestCase
## Animals around the camera.

var scene: Node
var world: IgnWorldView
var life: Wildlife


func before() -> void:
	scene = preload("res://world/first_flight.tscn").instantiate()
	world = scene.get_node("World")
	world.pixels_per_cell = 30.0
	tree.root.add_child(scene)
	life = scene.wildlife
	seed(3)


func after() -> void:
	tree.paused = false
	Engine.time_scale = 1.0
	if scene.player.is_active():
		scene.player.leave()
	scene.free()
	Actions.activate(Actions.Set.MAP)


func _wait(condition: Callable, frames: int) -> void:
	for i in frames:
		if condition.call():
			return
		await tree.process_frame


func _all(kind: StringName) -> Array:
	var out := []
	for flock in life.flocks:
		if flock.kind == kind:
			out.append_array(flock.animals)
	return out


func test_animals_at_the_launch_site() -> void:
	scene.new_game()
	Engine.time_scale = 3.0
	await _wait(func() -> bool: return _all(&"gull").size() > 15 and _all(&"bird").size() > 15, 3000)
	check(life._is_coast, "the sea is close")
	check(_all(&"gull").size() > 15, "%d gulls" % _all(&"gull").size())
	check(_all(&"bird").size() > 15, "%d birds" % _all(&"bird").size())
	check(_all(&"dolphin").is_empty(), "no dolphin on land")
	check(_all(&"gull").size() <= life.gulls and _all(&"bird").size() <= life.birds, "not more than wanted")
	await _wait(func() -> bool: return _all(&"gull").any(func(gull: Wildlife.Animal) -> bool: return gull.mood == Wildlife.Mood.SITS and gull.perch != null), 9000)
	check(_all(&"gull").any(func(gull: Wildlife.Animal) -> bool: return gull.perch != null), "one of them sits on the tower or on the roof")
	for animal: Wildlife.Animal in _all(&"gull") + _all(&"bird"):
		check(animal.place.is_finite() and animal.place.y > animal.ground - 12.0, "none is lost or below the ground")
	check(life._drawn[&"gull"].multimesh.visible_instance_count == _all(&"gull").size(), "all are drawn")
	# An explosion: everybody is in the air.
	scene.blast.exploded.emit(scene.tower.global_position, 1.0e9)
	for i in 40:
		await tree.process_frame
	check(_all(&"gull").all(func(gull: Wildlife.Animal) -> bool: return gull.mood == Wildlife.Mood.FLIES), "nobody sits any more")


func test_they_keep_away_from_people() -> void:
	scene.new_game()
	Engine.time_scale = 2.0
	await _wait(func() -> bool: return not _all(&"bird").is_empty(), 3000)
	var flock: Wildlife.Flock = life.flocks.filter(func(one: Wildlife.Flock) -> bool: return one.kind == &"bird")[0]
	flock.is_down = true
	flock.left = 60.0
	flock.center = life._anchor.to_local(scene.player.global_position + scene.player.get_forward() * 3.0)
	for bird in flock.animals:
		bird.seat = flock.center
	for i in 30:
		await tree.process_frame
	check(not flock.is_down and flock.scared > 0.0, "they fly up")
	# And from engines.
	flock.scared = -1.0
	scene.blast._jets.assign([{"at": life._anchor.to_global(flock.center) + Vector3(20.0, 0.0, 0.0), "up": Vector3.UP, "thrust": 120000.0}])
	life._listen(flock)
	check(flock.scared > 0.0, "an engine 20 m away")


func test_no_animals_where_nothing_lives() -> void:
	scene.player.leave()
	var camera := Camera3D.new()
	scene.add_child(camera)
	camera.make_current()
	for place: Array in [[&"moon", 8.0, 107.0, 3.0], [&"home", 7.215, -177.36, 9000.0]]:
		world.place(place[0], place[1], place[2], place[3])
		for i in 120:
			await tree.process_frame
		check(life.flocks.is_empty(), "nothing at %s, %.0f m" % [place[0], place[3]])


## A capsule in the sea has visitors.
func test_dolphins_visit_what_floats() -> void:
	scene.design = ReadyMade.get_design(&"Sparrow")
	scene.start_again()
	for i in 2:
		await tree.physics_frame
	var ship: Vessel = scene.vessel
	for k in 3:
		ship.activate_stage()
	ship.core.throttle = 0.0
	for stage: Vessel in scene.fleet.get_stages():
		scene.fleet.remove(stage)
	world.place(&"home", -9.8, -105.9, 5.0)
	var up := world.get_vertical(Vector3.ZERO)
	ship._change_state(Vessel.State.FLYING)
	ship.core.from_body(world, Transform3D(Basis(Quaternion(Vector3.UP, up)), up * -ship.center_of_mass.y), up * -4.0, Vector3.ZERO)
	Engine.time_scale = 3.0
	await _wait(func() -> bool: return not _all(&"dolphin").is_empty(), 6000)
	check_equal(_all(&"dolphin").size(), life.dolphins, "one group")
	if _all(&"dolphin").is_empty():
		return
	var pod: Wildlife.Flock = life.flocks.filter(func(one: Wildlife.Flock) -> bool: return one.kind == &"dolphin")[0]
	var capsule := func() -> float: return pod.center.distance_to(life._anchor.to_local(ship.to_global(ship.center_of_mass)))
	await _wait(func() -> bool: return capsule.call() < 24.0, 12000)
	check(capsule.call() < 24.0, "they come: %.0f m" % capsule.call())
	var highest := -10.0
	var lowest := 10.0
	for i in 1500:
		await tree.process_frame
		for dolphin in pod.animals:
			highest = maxf(highest, dolphin.place.y - pod.center.y)
			lowest = minf(lowest, dolphin.place.y - pod.center.y)
	check(highest > 1.0 and highest < 2.6, "they jump: %.1f m" % highest)
	check(lowest < -0.8 and lowest > -4.0, "and dive: %.1f m" % lowest)
	check(capsule.call() < 45.0, "and stay for a while")
