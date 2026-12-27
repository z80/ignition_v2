extends TestCase
## The people around the launch pad, and what the wind of a rocket does to them.

var scene: Node
var people: Spectators
var player: Walker


func before() -> void:
	scene = preload("res://world/first_flight.tscn").instantiate()
	scene.get_node("World").pixels_per_cell = 30.0
	player = scene.get_node("Player")
	people = scene.people
	tree.root.add_child(scene)
	for i in 3:
		await tree.process_frame


func after() -> void:
	Engine.time_scale = 1.0
	if player.is_active():
		player.leave()
	scene.free()
	Actions.activate(Actions.Set.MAP)


func test_figures() -> void:
	for who: String in Agency.PEOPLE + Figure.CROWD:
		var figure := Figure.make(who, false)
		var clips := Figure.get_player(figure)
		for clip: StringName in Figure.CLIPS + ([&"get_up"] as Array[StringName]):
			check(clips.has_animation(clip), "%s can %s" % [who, clip])
		var mesh: ArrayMesh = (figure.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D).mesh
		var count := mesh.surface_get_array_index_len(0) / 3
		check(count < (6000 if who in Figure.CROWD else 26000), "%s: %d triangles" % [who, count])
		figure.free()
	# Nobody's hair comes through the helmet.
	for who in Agency.PEOPLE:
		var figure := Figure.make(who, true)
		var mesh: ArrayMesh = (figure.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D).mesh
		var farthest := 0.0
		for point: Vector3 in mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]:
			if point.y > 1.02:
				farthest = maxf(farthest, point.distance_to(Vector3(0.0, 1.24, 0.01)))
		check(farthest < 0.33, "%s fits into the helmet: %.3f m" % [who, farthest])
		check(figure.find_child("Hair", true, false) == null, "%s has no long hair in it" % who)
		figure.free()


func test_everybody_gets_up_again() -> void:
	seed(4)
	for up: Vector3 in [Vector3.UP, Vector3(0.3, -0.5, 0.8).normalized()]:
		for wind: float in [18.0, 30.0, 70.0]:
			var ahead := up.cross(Vector3.RIGHT).normalized()
			var tumble := Tumble.new(Vector3.ZERO, Basis(up.cross(ahead), up, ahead), up * 2.0)
			var time := 0.0
			var highest := 0.0
			while tumble.phase != Tumble.Phase.DONE and time < 60.0:
				time += 0.01
				var ground := tumble.place - up * tumble.place.dot(up)
				tumble.step(0.01, ground, up, 9.81, ahead * wind * maxf(1.0 - time / 6.0, 0.0))
				highest = maxf(highest, tumble.place.dot(up))
			var way := tumble.place - up * tumble.place.dot(up)
			check(time > 2.0 and time < 25.0, "wind %.0f m/s: on his feet after %.1f s" % [wind, time])
			check(tumble.body.y.dot(up) > 0.99, "and upright")
			check(way.length() > 3.0 and way.length() < 160.0 and highest < 45.0, "%.0f m away, %.1f m high" % [way.length(), highest])


func test_a_launch_with_people() -> void:
	seed(4)
	scene.start_again()
	Engine.time_scale = 4.0
	for i in 60:
		await tree.process_frame
	check_equal(people.event, Spectators.Event.READY, "they see that somebody has got in")
	var there := people.people.filter(func(one: Spectator) -> bool: return one.visible)
	check(there.size() >= people.people.size() - 1 and there.size() >= 15, "%d people are there" % there.size())
	for one in people.people:
		one.position = one.stand
	scene.pilot.autopilot = false
	scene.vessel.core.throttle = 1.0
	scene.vessel.activate_stage()
	var blown := {}
	for i in 3000:
		await tree.process_frame
		for one: Spectator in there:
			if one.tumble:
				blown[one.who] = true
		if scene.vessel.instruments["ground_height"] > 1500.0:
			break
	check(blown.size() >= 4 and blown.size() < there.size(), "%d of %d are blown away" % [blown.size(), there.size()])
	for one: Spectator in there:
		var name_: String = one.who
		var flat := Vector2(one.position.x, one.position.z)
		check(one.tumble == null and one.basis.y.y > 0.75, "%s stands again" % name_)
		check(flat.length() > Spectators.PAD - 0.5 and flat.length() < 200.0, "%s is %.0f m from the pad" % [name_, flat.length()])
		check(absf(one.position.y - people.get_ground(one.position)) < 0.3, "%s is on the ground" % name_)
		check((one.soot > 0.0) == blown.has(name_), "%s: soot" % name_)


func test_an_explosion() -> void:
	scene.start_again()
	for i in 20:
		await tree.process_frame
	var energy := Blast.get_energy(8000.0, 50.0, 3000.0)
	scene.blast.exploded.emit(people.to_global(Vector3(0.0, 2.0, 0.0)), energy)
	var hit := people.people.filter(func(one: Spectator) -> bool: return one.tumble != null)
	check(hit.size() > 3, "%d people are thrown over" % hit.size())
	var kick := Tumble.get_kick(Vector3.ZERO, energy, Vector3(500.0, 0.0, 0.0), Vector3.UP)
	check(kick.length() < 3.0, "at 500 m nobody falls: %.1f m/s" % kick.length())


func test_the_player_too() -> void:
	scene.start_again(false)
	Engine.time_scale = 3.0
	for i in 400:
		await tree.physics_frame
		if player.world.is_solid_near(player) and player.is_on_floor():
			break
	var began := player.global_position
	var blows := [true]
	player.storm = func(_point: Vector3) -> Vector3: return Vector3(12.0, 0.0, 0.0) if blows[0] else Vector3.ZERO
	for i in 60:
		await tree.physics_frame
	check(player.is_tumbling(), "he is blown away")
	blows[0] = false
	for i in 1500:
		await tree.physics_frame
		if not player.is_tumbling():
			break
	check(not player.is_tumbling(), "and gets up")
	var way := player.global_position - began
	check(way.length() > 2.0 and way.length() < 80.0, "%.1f m away" % way.length())
	for i in 30:
		await tree.physics_frame
	check(player.is_on_floor(), "on his feet")
