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
		check(count < (6000 if who in Figure.CROWD else 28000), "%s: %d triangles" % [who, count])
		figure.free()
	# The volunteers need the same helmet clearance as the agency crew.
	for who: String in Agency.PEOPLE + Figure.CROWD.slice(0, Figure.VOLUNTEERS):
		var figure := Figure.make(who, true)
		var mesh: ArrayMesh = (figure.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D).mesh
		var farthest := 0.0
		for point: Vector3 in mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]:
			if point.y > 1.02:
				farthest = maxf(farthest, point.distance_to(Vector3(0.0, 1.24, 0.01)))
		check(farthest <= 0.33 - 0.003, "%s leaves 3 mm inside the helmet: %.3f m" % [who, farthest])
		check(figure.find_child("Hair", true, false) == null, "%s has no long hair in it" % who)
		figure.free()


func test_blinking() -> void:
	for who: String in Agency.PEOPLE + Figure.CROWD + Figure.VILLAGERS + [Spectators.GUEST]:
		var villager := who in Figure.VILLAGERS
		var has_suit := who in Agency.PEOPLE or who in Figure.CROWD.slice(0, Figure.VOLUNTEERS)
		var coats := Figure.winter_options(who)
		var outfits := 1 + coats.size() if villager else (2 if has_suit else 1)
		for alternate in outfits:
			var coat: String = coats[alternate - 1] if alternate > 0 and villager else ""
			var figure := Figure.make(who, alternate == 1 and has_suit, false, alternate > 0 and villager, coat)
			var lids := figure.find_child("Blink", true, false) as Figure.Blink
			check(lids != null, "%s has eyelids in outfit %d" % [who, alternate])
			if lids:
				check(lids.bone_name == &"head" and lids.visible, "%s has detailed eyes on the head" % who)
				check_equal(lids._look.get_shader_parameter(&"closed"), 0.0, "%s starts with eyes open" % who)
				check_equal(lids._look.get_shader_parameter(&"iris"), Figure.Blink.Eyes.FIT[who][4], "%s keeps the iris colour" % who)
				var gaze: Vector3 = lids._look.get_shader_parameter(&"gaze")
				check_near(gaze.length(), 1.0, 0.00001, "%s has a unit gaze direction" % who)
				check_equal(lids.get_child_count(), 2, "%s: two lids" % who)
				check(lids.get_child(0).material_override == lids.get_child(1).material_override, "both blink together")
			figure.free()
	var first := Figure.make("Ada", false)
	var second := Figure.make("Ada", true)
	var a := first.find_child("Blink", true, false) as Figure.Blink
	var b := second.find_child("Blink", true, false) as Figure.Blink
	check(a._look != b._look, "each figure controls its own eyes")
	a._process(-a._elapsed + 0.0375)
	check_near(a._look.get_shader_parameter(&"closed"), 0.5, 0.001, "closing")
	a._process(0.06)
	check_equal(b._look.get_shader_parameter(&"closed"), 0.0, "only the first figure blinks")
	check_near(a._look.get_shader_parameter(&"closed"), 1.0, 0.001, "shut")
	a._process(0.0875)
	check_near(a._look.get_shader_parameter(&"closed"), 0.5, 0.001, "opening more slowly")
	a._process(0.1)
	check(a._look.get_shader_parameter(&"closed") == 0.0 and a._elapsed < 0.0, "open again and waiting for the next blink")
	first.free()
	second.free()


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


func test_the_crowd_looks_at_the_rocket() -> void:
	scene.start_again(false)
	Engine.time_scale = 4.0
	for i in 240:
		await tree.process_frame
	check_equal(people.event, Spectators.Event.WAITS, "a rocket, and nobody in it")
	var there := people.people.filter(func(one: Spectator) -> bool: return one.visible)
	check(there.size() > 35, "%d people" % there.size())
	var looking := 0
	for one: Spectator in there:
		var flat := Vector3(one.position.x, 0.0, one.position.z)
		check(flat.length() > (26.0 if one.who == Spectators.GUEST else 30.0) and flat.length() < 66.0, "%s stands %.0f m away" % [one.who, flat.length()])
		looking += int(one.basis.z.dot(-flat.normalized()) > 0.8)
	check(looking > there.size() * 0.6, "%d of %d look at the rocket" % [looking, there.size()])


func test_the_view_from_the_crowd() -> void:
	scene.start_again()
	var view: LaunchCamera = scene._launch_view
	check(view.current, "a launch begins behind the people")
	await scene._switch_camera()
	check(scene._camera.current and not scene._camera.free_orbit, "the key shows the rocket")
	scene._camera._process(0.0)
	scene._switch_camera()
	check(scene._camera.current and scene._camera.free_orbit, "free orbit is also available near the pad")
	scene._switch_camera()
	check(view.current and not scene._camera.free_orbit, "and the people again")
	var before_ := view.transform
	scene.pilot.autopilot = false
	scene.vessel.core.throttle = 1.0
	scene.vessel.activate_stage()
	var time := 0.0
	var began := -1.0
	var shaken := 0.0
	while time < 12.0 and view.current:
		await tree.process_frame
		time += scene.get_process_delta_time()
		if began < 0.0 and scene.vessel.state != Vessel.State.RESTING:
			began = time
		shaken = maxf(shaken, view.basis.get_rotation_quaternion().angle_to(before_.basis.get_rotation_quaternion()))
	check(scene._camera.current, "then the game looks at the rocket")
	check_near(time - began, LaunchCamera.LASTS, 0.8, "some seconds after the lift-off")
	check(shaken > deg_to_rad(0.08), "the picture shakes: %.2f degrees" % rad_to_deg(shaken))


func test_crash_camera_settles() -> void:
	scene.start_again()
	var ship: Vessel = scene.vessel
	var camera: FlightCamera = scene._camera
	var launch: LaunchCamera = scene._launch_view
	ship._change_state(Vessel.State.TOUCHING)
	# A powered impact leaves non-zero readings on the last instrument panel.
	ship.instruments.thrust = 200000.0
	ship.instruments.rocket_thrust = 200000.0
	ship.instruments.air_pressure = 32000.0
	ship.air_show.heat = 0.7
	launch._process(0.25)
	camera.make_current()
	camera._process(0.25)
	check(camera._shake > 0.0 and launch._shake > 0.0, "both views shake before impact")
	ship.destroy(150.0)
	for i in 60:
		camera._process(1.0 / 60.0)
	check_equal(camera._shake, 0.0, "no flight shake after the impact settles")
	var still := camera.global_transform
	camera._process(0.1)
	check(camera.global_transform.is_equal_approx(still), "stable view of the crater")
	scene._switch_camera()
	camera._process(0.1)
	check(camera.free_orbit and camera._shake == 0.0, "switching to free orbit cannot restart the shake")
	launch.make_current()
	for i in 60:
		launch._process(1.0 / 60.0)
	check(launch._shake == 0.0 and launch.transform.is_equal_approx(launch._at), "the crowd view settles too")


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


## One of the residents. With the monument, he walks around it, never through it.
func test_the_man_at_the_monument() -> void:
	scene.new_game()
	var monument: Monument = scene.get_node("LaunchSite/Monument")
	for i in 3:
		await tree.physics_frame
	var straight := PhysicsRayQueryParameters3D.create(monument.global_position + monument.global_basis.y + monument.global_basis.x * 12.0, monument.global_position + monument.global_basis.y)
	var guest := people.find(Spectators.GUEST)
	check(not monument.visible and guest != null and guest.visible, "he is there, but not the monument")
	var lids := guest.find_child("Blink", true, false) as Figure.Blink
	check(lids != null and lids.is_processing(), "the guest blinks at the base")
	if lids:
		lids._process(-lids._elapsed + Figure.Blink.CLOSE + Figure.Blink.HOLD * 0.5)
		check(lids.visible and lids._look.get_shader_parameter(&"closed") == 1.0, "the guest closes his eyes")
		lids._process(Figure.Blink.HOLD + Figure.Blink.OPEN)
		check_equal(lids._look.get_shader_parameter(&"closed"), 0.0, "the guest opens his eyes again")
	check(not guest.haunt.is_finite() and not Spectators.GUEST in scene._get_people_at_base(), "a resident like the others, who never flies")
	for one in people.people:
		check(one == guest or one.stand.distance_to(guest.stand) > 1.5, "%s has his own place" % one.who)
	check(monument.get_world_3d().direct_space_state.intersect_ray(straight).get("collider") != monument, "nobody runs into it")
	scene.shows_monument = true
	check(monument.visible, "until the story brings them")
	check(monument.position.distance_to(Spectators.MONUMENT) < 0.01, "the crowd knows where it stands")
	check(not Spectators.GUEST in Agency.get_everybody(), "still nobody's crew")
	Engine.time_scale = 5.0
	var quarters := {}
	var nearest := INF
	var farthest := 0.0
	for i in 6000:
		await tree.process_frame
		var beside := guest.position - Spectators.MONUMENT
		beside.y = 0.0
		nearest = minf(nearest, beside.length())
		farthest = maxf(farthest, beside.length())
		quarters[int(floorf(atan2(beside.z, beside.x) / (PI / 2.0)))] = true
		if quarters.size() == 4 and i > 500:
			break
	check_equal(quarters.size(), 4, "all the way around")
	check(nearest > Spectators.MONUMENT_SIZE - 0.1 and farthest < 7.5, "close to it, but not in it: %.1f to %.1f m" % [nearest, farthest])
	# It is solid, and nothing digs it out.
	for i in 5:
		await tree.physics_frame
	var from := monument.global_position + monument.global_basis.y * 1.0 + monument.global_basis.x * 12.0
	var ray := PhysicsRayQueryParameters3D.create(from, monument.global_position + monument.global_basis.y * 1.0)
	check_equal(monument.get_world_3d().direct_space_state.intersect_ray(ray).get("collider"), monument, "solid")
	var place: Vector2 = scene.world.get_place(monument.global_position)
	check(not scene.blast.dig(&"home", place, 8.0, 2.0, 1.0), "no crater below it")
	# His name, for whoever comes close.
	player.global_position = guest.global_position + guest.global_basis.x * 1.5
	for i in 3:
		await tree.process_frame
	scene._update_words()
	check_equal(scene._hint.text, Spectators.GUEST_NAME, "his name")
	scene.start_again()
	for i in 5:
		await tree.process_frame
	check(guest.position.distance_to(guest.stand) < 0.6, "watches the launch from beside it")
	guest.blow_away(Vector3(-8.0, 5.0, 0.0))
	for i in 3000:
		await tree.process_frame
		if guest.tumble == null:
			break
	check(guest.tumble == null and guest.basis.y.y > 0.9, "on his feet again")
	scene.shows_monument = false
	check(not monument.visible and people.find(Spectators.GUEST) == guest and not guest.haunt.is_finite(), "a resident again")


## Blue and ticking: the others keep a respectful distance, whatever happens.
func test_nobody_stands_beside_somebody_who_glows() -> void:
	scene.new_game()
	Engine.time_scale = 4.0
	var hot := people.find("Ravi")
	scene.agency.hurt("Ravi", true)
	for i in 5:
		await tree.process_frame
	check(hot.visible and hot.glows and hot.is_hurt and hot._figure.has_node("Glow"), "he glows")
	for k in 6: # In the middle of a group.
		people.people[k].position = hot.position + Vector3(1.0, 0.0, 0.0).rotated(Vector3.UP, k)
	var closest := func() -> float: return people.people.reduce(func(least: float, one: Spectator) -> float:
		return minf(least, one.position.distance_to(hot.position)) if one != hot and one.visible else least, INF)
	for i in 400:
		await tree.process_frame
	check(closest.call() > 2.2, "nobody within %.1f m" % closest.call())
	hot.soot = 0.5
	for i in 3:
		await tree.process_frame
	check(hot._skin.material_overlay == hot._dirt and hot._dirt.next_pass != null, "black and blue")
	hot.soot = 0.0
	for i in 3:
		await tree.process_frame
	check(hot._skin.material_overlay != null, "still blue")
	# A rocket on the pad: they want to stand in groups, but not with him.
	scene.start_again(false)
	people.gather()
	for i in 900:
		await tree.process_frame
	check(closest.call() > 2.2, "nobody within %.1f m while they watch" % closest.call())
	scene.agency.lift_off()
	scene.agency.end_mission()
	for i in 3:
		await tree.process_frame
	check(not hot.glows and hot._skin.material_overlay == null and not hot._figure.has_node("Glow"), "well again")


## Waving, and sometimes a few words with it.
func _talk_setup() -> Spectator:
	scene.new_game()
	for frame in 5:
		await tree.process_frame
	people.set_process(false)
	people.balloons.clear()
	for person in people.people:
		person.visible = false
	var ada := people.find("Ada")
	ada.show()
	ada.process_mode = Node.PROCESS_MODE_INHERIT
	ada.position = people.to_local(player.global_position + player.get_forward() * 2.0)
	ada._greeted = 100.0
	people.speech_chance_player = 0.0
	people.speech_chance_rocket = 0.0
	player._pitch = -0.1
	scene._said_left = 0.0
	await tree.physics_frame
	await tree.process_frame
	await tree.process_frame # The HUD reads the physics target during _process.
	return ada


func _press_talk_key(key: Key) -> void:
	for down in [true, false]:
		var input := InputEventKey.new()
		input.keycode = key
		input.physical_keycode = key
		input.pressed = down
		tree.root.push_input(input)
	await tree.physics_frame
	await tree.process_frame


func test_talk_on_foot() -> void:
	var ada := await _talk_setup()
	var other := people.find("Edwin")
	other.show()
	other.global_position = player.global_position + player.get_forward() * 1.4 + player.camera.global_basis.x * 0.4
	await tree.physics_frame
	await tree.process_frame
	await tree.process_frame
	check_equal(scene._talk_target, ada, "camera finds the astronaut")
	check("F: continue as Ada" in scene._hint.text and "T: Talk" in scene._hint.text, "both hints: " + scene._hint.text)
	check(Actions.conflicts(&"talk", "key:T").is_empty(), "T is free on foot")
	var own := Phrases.new()
	own.waving.assign(["Hello!", "How are you?"])
	people.own_phrases["Ada"] = own
	people.event = Crowd.Event.NOTHING
	ada._is_going = true
	ada._route.assign([ada.position + Vector3.RIGHT * 4.0])
	var before := ada.position
	await _press_talk_key(KEY_T)
	check_equal(people.balloons.size(), 1, "bypasses probability and cooldown")
	if people.balloons.is_empty():
		return
	var first: String = people.balloons[0]["words"]
	var held := InputEventKey.new()
	held.keycode = KEY_T
	held.physical_keycode = KEY_T
	held.pressed = true
	held.echo = true
	tree.root.push_input(held)
	check(not scene._talk_requested, "holding a key does not request another reply")
	for i in 10:
		ada.live(0.05)
	check_equal(ada.position, before, "stops walking")
	check(ada.global_basis.z.dot(-player.get_forward()) > 0.97, "turns to the player")
	check_equal(ada._clips.current_animation, "wave", "waves")
	check("T: Talk" in scene._hint.text, "can ask again")
	Actions.bind(&"talk", 0, "key:G")
	await _press_talk_key(KEY_T)
	check_equal(people.balloons[0]["words"], first, "old binding does nothing")
	check("G: Talk" in scene._hint.text, "hint follows the binding")
	await _press_talk_key(KEY_G)
	Actions.bind(&"talk", 0, "key:T")
	check(people.balloons.size() == 1 and people.balloons[0]["words"] != first, "next sentence, not another balloon")
	check_near(ada._reply_left, people.balloon_seconds, 0.01, "fresh reply duration")
	for i in 85:
		ada.live(0.05)
	check(ada.position.distance_to(before) > 0.1 and ada._greeted > 0.0, "continues along the route, automatic wave waits")
	ada.talk_to(player)
	ada.blow_away(Vector3.UP * 10.0)
	check(people.balloons.is_empty() and not ada.can_talk(), "blast interrupts speech")
	for phase in [Tumble.Phase.FLIES, Tumble.Phase.LIES, Tumble.Phase.GETS_UP]:
		ada.tumble.phase = phase
		ada.talk_to(player)
		check(people.balloons.is_empty(), "cannot reply during a tumble")


func test_talk_line_of_sight() -> void:
	var ada := await _talk_setup()
	var ahead := player.get_forward()
	var wall := StaticBody3D.new()
	var collision := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.7, 4.0, 0.7)
	collision.shape = box
	wall.add_child(collision)
	scene.add_child(wall)
	wall.global_position = player.global_position + ahead + player.up_direction
	await _press_talk_key(KEY_T)
	check(scene._talk_target == null and people.balloons.is_empty(), "a wall blocks the conversation")
	wall.free()
	ada.global_position = player.global_position + ahead * 5.2
	await _press_talk_key(KEY_T)
	check(scene._talk_target == null and people.balloons.is_empty(), "out of reach")
	ada.global_position = player.global_position - ahead * 2.0
	await _press_talk_key(KEY_T)
	check(scene._talk_target == null, "not someone behind the player")
	ada.global_position = player.global_position + ahead * 3.0
	player.through_the_eyes = true
	ada.is_hurt = true
	await _press_talk_key(KEY_T)
	check(scene._talk_target == ada and people.balloons.size() == 1, "can greet an upright injured astronaut in first person")


func test_talk_to_standing_crew() -> void:
	var ada := await _talk_setup()
	ada.hide()
	var place: Vector2 = scene.world.get_place(player.global_position + player.get_forward() * 2.5)
	scene.agency.leave_standing("Ada", {"body": "home", "latitude": place.x, "longitude": place.y, "heading": 0.0})
	var waiting: Crowd = scene.agency.waiting
	var astronaut := waiting.find("Ada")
	await tree.process_frame
	await tree.process_frame
	await _press_talk_key(KEY_T)
	check_equal(scene._talk_target, astronaut, "a crew member left standing on the surface")
	check_equal(waiting.balloons.size(), 1, "replies without joining a crowd")
	check_equal(astronaut._clips.current_animation, "wave", "waves back")
	scene.agency.pick_up("Ada")
	check(waiting.balloons.is_empty() and waiting.people.is_empty(), "taking over removes the reply")


func test_words_above_their_heads() -> void:
	scene.new_game()
	Engine.time_scale = 4.0
	check(people.shared_phrases != null and people.shared_phrases.waving.size() > 20, "lines for everybody")
	check_equal(people.speech_chance_player, 1.0, "always for the player")
	check_equal(people.speech_chance_rocket, 0.1, "seldom for a rocket")
	people.speech_chance_rocket = 0.0
	people.wave_pause = Vector2(3.0, 4.0)
	for i in 5:
		await tree.process_frame
	var ada := people.find("Ada")
	ada.position = people.to_local(player.global_position + player.get_forward() * 4.0)
	ada._is_going = false
	ada._wait = 100.0
	ada._greeted = -1.0
	for i in 200:
		await tree.process_frame
		if not people.balloons.is_empty():
			break
	check(people.balloons.any(func(balloon: Dictionary) -> bool: return balloon["who"] == ada), "she waves and says something")
	check_near(people.balloons[0]["left"] + people.balloons[0]["age"], people.balloon_seconds, 0.01, "for four seconds")
	var time := 0.0
	var mine: Dictionary = people.balloons[0]
	while mine in people.balloons and time < 10.0:
		await tree.process_frame
		time += tree.root.get_process_delta_time()
	check(time < 5.0, "then it is gone: %.1f s" % time)
	# Never: also a chance of nothing is possible.
	people.balloons.clear()
	ada.greets = false
	for k in 50:
		people.somebody_waves(ada)
	check(people.balloons.is_empty(), "nobody speaks to a rocket")
	ada.greets = true
	people.somebody_waves(ada)
	check_equal(people.balloons.size(), 1, "but to the player")
	# Each message has its full time: the next one does not push it away.
	var first: Dictionary = people.balloons[0]
	first["age"] = 3.0
	for k in 20:
		people.somebody_waves(ada)
	check(people.balloons.size() == 1 and people.balloons[0]["words"] == first["words"], "one thing after the other")
	people.balloons.clear()
	ada.greets = false
	people.speech_chance_rocket = 0.3
	var count := 0
	seed(3)
	for k in 1000:
		people.somebody_waves(ada)
		count += people.balloons.size()
		people.balloons.clear()
	check(count > 240 and count < 360, "%d of 1000 waves" % count)

	# Every line once before one comes back, and lines of his own.
	var own := Phrases.new()
	own.waving.assign(["One.", "Two.", "Three."])
	people.own_phrases["Edwin"] = own
	for round_ in 4:
		var said := {}
		for k in 3:
			said[people.get_next_words("Edwin", &"waving")] = true
		check_equal(said.size(), 3, "all three: %s" % [said.keys()])
	check(people.get_next_words("Edwin", &"launch") in own.waving, "without lines for a launch he uses the others")
	check(people.get_next_words("Maya", &"launch") in people.shared_phrases.launch, "she has none of her own")

	# What fits to the moment.
	people.player_place = ada.position
	people.has_player = true
	people.event = Spectators.Event.NOTHING
	ada.greets = true
	scene.agency.hurt(people.away, true)
	check_equal(people._get_occasion(ada), &"glowing", "to somebody who glows")
	scene.agency.hurt(people.away)
	check_equal(people._get_occasion(ada), &"crash", "with a crutch")
	scene.agency.read_hurt({})
	check_equal(people._get_occasion(ada), &"waving", "otherwise anything")
	people.event = Spectators.Event.LAUNCH
	check_equal(people._get_occasion(ada), &"launch", "at a launch")
	ada.soot = 0.5
	check_equal(people._get_occasion(ada), &"blown_away", "with a black face")
	for occasion: StringName in [&"waving", &"launch", &"crash", &"glowing", &"blown_away"]:
		for line in people.shared_phrases.get_lines(occasion):
			check(line.length() < 75, "short enough: " + line)


## A balloon does not take the place of one that has gone.
func test_balloons_keep_their_places() -> void:
	scene.new_game()
	for i in 5:
		await tree.process_frame
	var drawer: Control = scene.find_children("*", "Control", true, false).filter(func(node: Node) -> bool:
		return node.get_script() == preload("res://world/residents/balloons.gd"))[0]
	people.set_process(false)
	drawer.set_process(false)
	people.balloons.clear()
	var before_size := tree.root.size
	tree.root.size = Vector2i(1600, 900) # Without a window it is tiny, and has no room for words.
	await tree.process_frame
	var camera := tree.root.get_camera_3d()
	for k in 3:
		var someone := people.find(["Ada", "Maya", "Otto"][k])
		someone.visible = true
		someone.position = people.to_local(camera.global_position - camera.global_basis.z * (9.0 + k))
		people.balloons.append({"who": someone, "words": "Number %d says something." % k, "age": 0.0, "left": 4.0})
	drawer._place_all()
	check_equal(drawer._placed.size(), 3, "all three have a place")
	var before := {}
	for one: Dictionary in drawer._placed:
		before[one["words"]] = one["box"]
		for other: Dictionary in drawer._placed:
			check(one == other or not (one["box"] as Rect2).intersects(other["box"]), "none hides another one")
	people.balloons.pop_front()
	drawer._place_all()
	check_equal(drawer._placed.size(), 2, "one has gone")
	for one: Dictionary in drawer._placed:
		check_equal(one["box"], before[one["words"]], "the others stay where they are")
	tree.root.size = before_size


## The stage that Space fires, with its key beside it.
func test_next_stage() -> void:
	scene.hangar.launched.emit(ReadyMade.get_design(&"Sparrow"))
	for i in 5:
		await tree.process_frame
	var stages: Array = scene.pilot.vessel.core.get_stages()
	check_equal(FlightHud.get_next_stage(stages), 3, "the main engine on the pad")
	check_equal(FlightHud.get_next_stage([stages[0]]), -1, "nothing is left")
	check_equal(FlightHud.get_next_stage([]), -1, "not even a stage")


## Nobody has short hair any more: from below the waist down to the lower leg.
func test_long_hair() -> void:
	var ends := []
	for who: String in ["Lin", "Ada", "Maya", "Nina", "Tess", "Priya", "Olga", "Zoe", "Ines", "Lena", "Amara", "Sofia", "Mei", "Ruth", "Elsa", "Aisha", "Vera", "Judy", "Noor", "Rosa"]:
		var figure := Figure.make(who, false)
		var skeleton: Skeleton3D = figure.find_child("Skeleton3D")
		var last := 0
		while skeleton.find_bone("hair%d" % (last + 1)) >= 0:
			last += 1
		check(last >= 3, "%s has joints in her hair" % who)
		var a := skeleton.get_bone_global_rest(skeleton.find_bone("hair%d" % (last - 1))).origin
		var b := skeleton.get_bone_global_rest(skeleton.find_bone("hair%d" % last)).origin
		ends.append(b.y + (b.y - a.y)) # The last bone is as long as the one before.
		figure.free()
	check(ends.max() < 0.60, "the shortest ends below the waist: %.2f m" % ends.max())
	check(ends.min() > 0.12 and ends.min() < 0.24, "the longest at the lower leg: %.2f m" % ends.min())


func test_twin_buns_with_loose_hair() -> void:
	for style: String in ["buns_straight", "buns_waves"]:
		var model := Figure.make("Lin", false, false, false, style)
		tree.root.add_child(model)
		var rig: Skeleton3D = model.find_child("Skeleton3D")
		var hair: SpringBoneSimulator3D = rig.find_child("Hair", true, false)
		check_equal(hair.setting_count, 1, style + ": only the loose layer swings")
		var part: MeshInstance3D = model.find_children("*", "MeshInstance3D", true, false)[0]
		var surface := part.mesh.surface_get_arrays(0)
		var points: PackedVector3Array = surface[Mesh.ARRAY_VERTEX]
		var weights: PackedFloat32Array = surface[Mesh.ARRAY_WEIGHTS]
		var bones: PackedInt32Array = surface[Mesh.ARRAY_BONES]
		var sides := {}
		var rigid := true
		for i in points.size():
			if points[i].y > 1.46 and absf(points[i].x) > 0.15:
				sides[signf(points[i].x)] = true
				for j in range(4 * i, 4 * i + 4):
					if weights[j] > 0 and part.skin.get_bind_name(bones[j]) != &"head":
						rigid = false
		check(sides.size() == 2 and rigid, style + ": both buns stay on the head")
		var player := Figure.get_player(model)
		var last := rig.find_bone(hair.get_end_bone_name(0))
		for motion in [&"idle", &"walk", &"run", &"look_up", &"wave", &"fall"]:
			player.play(motion, 0.0)
			player.seek(player.current_animation_length * 0.25, true)
			var tip := rig.get_bone_global_pose(last).origin
			check(tip.is_finite(), style + ": " + motion)
			if motion == &"run" or motion == &"look_up":
				check(tip.z < -0.15, style + ": loose layer behind body in " + motion)
		model.free()
		var suited := Figure.make("Lin", true, false, false, style)
		check_equal(suited.scene_file_path, Figure.FOLDER + "lin_suit.glb", style + ": helmet bob")
		suited.free()


func test_half_up_hair() -> void:
	for style: String in ["half_straight", "half_waves", "half_waves_long"]:
		var model := Figure.make("Lin", false, false, false, style)
		tree.root.add_child(model)
		var rig: Skeleton3D = model.find_child("Skeleton3D")
		var hair: SpringBoneSimulator3D = rig.find_child("Hair", true, false)
		check_equal(hair.setting_count, 2, style + ": independent layers")
		var player := Figure.get_player(model)
		for i in 2:
			var root := "hair0" if i == 0 else "half0"
			check_equal(hair.get_root_bone_name(i), root, style + ": correct root")
			check_equal(rig.get_bone_parent(rig.find_bone(root)), rig.find_bone("head"), style + ": tied to head")
		var back := rig.find_bone(hair.get_end_bone_name(0))
		var upper := rig.find_bone(hair.get_end_bone_name(1))
		if style == "half_waves_long":
			var heights := []
			for joint in [back, upper]:
				var end := rig.get_bone_global_rest(joint).origin
				var previous := rig.get_bone_global_rest(rig.get_bone_parent(joint)).origin
				heights.append(2 * end.y - previous.y)
			check_near(heights[1], heights[0], 0.015, "upper and loose ends match at mid-calf")
		for motion in [&"idle", &"walk", &"run", &"look_up", &"wave", &"fall"]:
			player.play(motion, 0.0)
			player.seek(player.current_animation_length * 0.25, true)
			var local := rig.get_bone_global_pose(rig.find_bone("chest")).affine_inverse()
			var lower_tip := local * rig.get_bone_global_pose(back).origin
			var upper_tip := local * rig.get_bone_global_pose(upper).origin
			if style != "half_waves_long":
				check(upper_tip.y > lower_tip.y, style + ": shorter top layer in " + motion)
			if motion == &"run" or motion == &"look_up":
				check(upper_tip.z < -0.2 and lower_tip.z < -0.1, style + ": behind torso in " + motion)
		model.free()
		var suited := Figure.make("Lin", true, false, false, style)
		check(suited.find_child("Hair", true, false) == null, style + ": helmet bob")
		suited.free()


func test_shoulder_hair() -> void:
	for style: String in ["drape_straight", "drape_waves"]:
		var model := Figure.make("Lin", false, false, false, style)
		tree.root.add_child(model)
		var rig: Skeleton3D = model.find_child("Skeleton3D")
		var hair: SpringBoneSimulator3D = rig.find_child("Hair", true, false)
		check_equal(hair.setting_count, 3, style + ": back and two independent front sections")
		var player := Figure.get_player(model)
		for motion in [&"idle", &"walk", &"run", &"look_up", &"wave", &"fall"]:
			player.play(motion, 0.0)
			player.seek(player.current_animation_length * 0.25, true)
			var chest := rig.get_bone_global_pose(rig.find_bone("chest"))
			for i in hair.setting_count:
				var tip := rig.get_bone_global_pose(rig.find_bone(hair.get_end_bone_name(i))).origin
				var local_tip := chest.affine_inverse() * tip
				check(local_tip.is_finite(), style + ": " + motion)
				if i > 0:
					check(local_tip.z > 0.1 and absf(local_tip.x) > 0.05, style + ": shoulder clearance")
				elif motion == &"look_up":
					check(local_tip.z < -0.1, style + ": back stays behind waist")
		# Check both knee lifts before spring simulation. The lower locks lead
		# the knee and the back clears the returning heel without shortening.
		player.play(&"run", 0.0)
		for phase in [0.25, 0.75]:
			player.seek(player.current_animation_length * phase, true)
			var side := "L" if phase < 0.5 else "R"
			var knee := rig.get_bone_global_pose(rig.find_bone("shin" + side)).origin
			var lock := rig.get_bone_global_pose(rig.find_bone("lock" + side + "4")).origin
			var back := rig.get_bone_global_pose(rig.find_bone("hair6")).origin
			check(lock.z > knee.z + 0.10, style + ": clears raised knee " + side)
			check(back.z < -0.32, style + ": rear sweep on stride " + side)
		player.play(&"idle")
		for frame in 30:
			player.advance(1.0 / 60.0)
		for joint in ["lockL0", "lockR0", "hair0"]:
			var rotation := rig.get_bone_pose_rotation(rig.find_bone(joint))
			check(rotation.angle_to(Quaternion.IDENTITY) < 0.01, style + ": release " + joint)
		model.free()
		var suited := Figure.make("Lin", true, false, false, style)
		check(suited.find_child("Hair", true, false) == null, style + ": keep helmet bob")
		suited.free()


func test_side_swept_hair() -> void:
	for cut: String in ["straight", "waves"]:
		for side: String in ["left", "right"]:
			var style := "sweep_%s_%s" % [cut, side]
			var model := Figure.make("Lin", false, false, false, style)
			tree.root.add_child(model)
			var rig: Skeleton3D = model.find_child("Skeleton3D")
			var hair: SpringBoneSimulator3D = rig.find_child("Hair", true, false)
			var player := Figure.get_player(model)
			check_equal(hair.setting_count, 2, style + ": back and one shoulder")
			var prefix := "lockL" if side == "left" else "lockR"
			check_equal(hair.get_root_bone_name(1), prefix + "0", style + ": correct shoulder")
			var sign_of_side := 1.0 if side == "left" else -1.0
			for motion in [&"idle", &"walk", &"run", &"look_up", &"wave", &"fall"]:
				player.play(motion, 0.0)
				player.seek(player.current_animation_length * 0.25, true)
				var chest := rig.get_bone_global_pose(rig.find_bone("chest"))
				var tip := rig.get_bone_global_pose(rig.find_bone(hair.get_end_bone_name(1))).origin
				var local_tip := chest.affine_inverse() * tip
				check(local_tip.x * sign_of_side > 0.03 and local_tip.z > 0.12, style + ": " + motion)
			model.free()
			var suited := Figure.make("Lin", true, false, false, style)
			check(suited.find_child("Hair", true, false) == null, style + ": keep helmet bob")
			suited.free()


func test_side_braids() -> void:
	for style: String in ["braid_left", "braid_right", "braid_left_long", "braid_right_long"]:
		var model := Figure.make("Ada", false, false, false, style)
		tree.root.add_child(model)
		var rig: Skeleton3D = model.find_child("Skeleton3D")
		var hair: SpringBoneSimulator3D = rig.find_child("Hair", true, false)
		check_equal(hair.setting_count, 1, style + ": one swinging braid")
		var chest := rig.find_bone("chest")
		check_equal(rig.get_bone_parent(rig.find_bone("hair0")), chest, style + ": follows shoulder")
		var last := rig.find_bone(hair.get_end_bone_name(0))
		var player := Figure.get_player(model)
		var sign_of_side := 1.0 if style.begins_with("braid_left") else -1.0
		if style.ends_with("_long"):
			var end := rig.get_bone_global_rest(last).origin
			var previous := rig.get_bone_global_rest(rig.get_bone_parent(last)).origin
			check_near(2 * end.y - previous.y, 0.123, 0.01, style + ": ankle-length chain")
		for motion in [&"idle", &"walk", &"run", &"look_up", &"wave", &"fall"]:
			player.play(motion, 0.0)
			player.seek(player.current_animation_length * 0.25, true)
			var tip := rig.get_bone_global_pose(last).origin
			var local_tip := rig.get_bone_global_pose(chest).affine_inverse() * tip
			check(sign_of_side * local_tip.x > 0.05, style + ": correct side in " + motion)
			check(local_tip.z > (0.30 if motion == &"run" else 0.22), style + ": coat clearance in " + motion)
		model.free()
		var suited := Figure.make("Ada", true, false, false, style)
		check(suited.find_child("Hair", true, false) == null, style + ": keep helmet bun")
		suited.free()


func test_twin_ponytails_and_braids() -> void:
	for style: String in Figure.HAIR_PREVIEWS:
		if not (style.begins_with("twins_") or style.begins_with("front_braids") or style == "rear_braids"):
			continue
		var who: String = Figure.HAIR_PREVIEWS[style].who
		var model := Figure.make(who, false, false, false, style)
		tree.root.add_child(model)
		var rig: Skeleton3D = model.find_child("Skeleton3D")
		var hair: SpringBoneSimulator3D = rig.find_child("Hair", true, false)
		check_equal(hair.setting_count, 2, style + ": independent springs")
		var player := Figure.get_player(model)
		var front := style.begins_with("front_braids")
		for i in 2:
			var prefix := "hair" if i == 0 else "hairR"
			var root := rig.find_bone(prefix + "0")
			check_equal(hair.get_root_bone_name(i), prefix + "0", style + ": separate tie")
			check_equal(rig.get_bone_parent(root), rig.find_bone("chest" if front else "head"), style + ": anchor")
			var last := rig.find_bone(hair.get_end_bone_name(i))
			for motion in [&"idle", &"walk", &"run", &"look_up", &"wave", &"fall"]:
				player.play(motion, 0.0)
				player.seek(player.current_animation_length * 0.25, true)
				var tip := rig.get_bone_global_pose(last).origin
				check(tip.is_finite(), style + ": " + motion)
				if front:
					var chest := rig.get_bone_global_pose(rig.find_bone("chest"))
					check((chest.affine_inverse() * tip).z > 0.12, style + ": stays in front of chest")
				elif motion == &"look_up":
					check(tip.z < -0.20, style + ": stays behind waist")
		model.free()
		var original := Figure.make(who, false)
		check_equal(original.scene_file_path.get_file(), who.to_lower() + ".glb", who + ": ordinary outfit unchanged")
		original.free()
		var suited := Figure.make(who, true, false, false, style)
		check(suited.find_child("Hair", true, false) == null, who + ": no hanging hair in a helmet")
		suited.free()


## Check the animated chain before the springs add motion: a high tie should not
## rotate the lower tail into the waist as the wearer tracks a launch.
func test_ponytail_look_up() -> void:
	for who: String in ["Olga", "Lena", "Lotte", "Aoi", "Hina", "Koharu"]:
		var outfits := ["summer"]
		if who in Figure.VILLAGERS or who in Figure.FOX_ORIGINAL:
			outfits.append_array(Figure.winter_options(who))
		for outfit: String in outfits:
			var figure := Figure.make(who, false, false, outfit != "summer", outfit if outfit != "summer" else "")
			tree.root.add_child(figure)
			var skeleton: Skeleton3D = figure.find_child("Skeleton3D")
			var player := Figure.get_player(figure)
			var label := "%s %s" % [who, outfit]
			player.play(&"look_up", 0.0)
			for phase in [0.0, 0.25, 0.5, 0.75]:
				player.seek(phase * player.current_animation_length, true)
				var hips := skeleton.get_bone_global_pose(skeleton.find_bone("hips")).origin
				var lower := skeleton.get_bone_global_pose(skeleton.find_bone("hair6")).origin
				check(lower.z < hips.z - 0.20, "%s: ponytail behind hips at phase %s" % [label, phase])
			player.play(&"idle")
			for frame in 30:
				player.advance(1.0 / 60.0)
			var root := skeleton.get_bone_pose_rotation(skeleton.find_bone("hair0"))
			check(root.angle_to(Quaternion.IDENTITY) < 0.01, label + ": release on returning to idle")
			figure.free()


## The inner side of the ponytail must swing with the outer side, not stay on the head.
func test_ponytail_weights() -> void:
	for who in ["Olga", "Lena", "Lotte", "Aoi", "Hina", "Koharu"]:
		var figure := Figure.make(who, false)
		var part: MeshInstance3D = figure.find_children("*", "MeshInstance3D", true, false)[0]
		var surface := part.mesh.surface_get_arrays(0)
		var points: PackedVector3Array = surface[Mesh.ARRAY_VERTEX]
		var bones: PackedInt32Array = surface[Mesh.ARRAY_BONES]
		var weights: PackedFloat32Array = surface[Mesh.ARRAY_WEIGHTS]
		var samples := 0
		var pinned := 0.0
		for i in points.size():
			var p := points[i]
			if p.y < 0.985 or p.y > 1.088 or absf(p.x) > 0.085 or p.z > -0.205:
				continue
			samples += 1
			for j in range(4 * i, 4 * i + 4):
				if weights[j] > 0 and not String(part.skin.get_bind_name(bones[j])).begins_with("hair"):
					pinned = maxf(pinned, weights[j])
		check(samples > 0 and pinned < 0.001, "%s: ponytail below the nape follows hair bones only" % who)
		figure.free()
