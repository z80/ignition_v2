extends TestCase
## Coming home: the end of a mission, and what happens to people after a crash.

var scene: Node
var world: IgnWorldView
var player: Walker
var fleet: Fleet
var agency: Agency
var vessel: Vessel:
	get:
		return scene.vessel


func before() -> void:
	scene = preload("res://world/first_flight.tscn").instantiate()
	world = scene.get_node("World")
	world.pixels_per_cell = 30.0
	player = scene.get_node("Player")
	fleet = scene.fleet
	agency = scene.agency
	tree.root.add_child(scene)
	for i in 3:
		await tree.process_frame


func after() -> void:
	tree.paused = false
	Engine.time_scale = 1.0
	if player.is_active():
		player.leave()
	scene.free()
	Actions.activate(Actions.Set.MAP)


func _press(action: StringName) -> void:
	var event := InputEventAction.new()
	event.action = action
	event.pressed = true
	scene._unhandled_input(event)


## The rocket of the player stands somewhere else on Earth, as after a landing.
func _land_somewhere() -> void:
	world.place(&"home", 8.0, -177.0, 0.0)
	vessel.put(world.get_place_transform(8.0, -177.0, 3.0, 0.0))
	vessel.story["began"] = world.get_time_seconds() - 4000.0
	vessel.story["landed"].append("moon")
	vessel._process(0.0)
	fleet._process(0.1)


func _answer() -> String:
	for i in 600:
		await tree.process_frame
		if tree.paused:
			break
	check(tree.paused, "a report")
	var words: String = scene._question._words.text
	(scene._question._answers.get_child(0) as Button).pressed.emit()
	return words


func _is_at_base() -> bool:
	return player.is_active() and world.get_reference() == &"home" and scene.people.to_local(player.global_position).distance_to(scene.BASE) < 12.0


func test_a_new_game_begins_with_an_empty_pad() -> void:
	scene.new_game()
	check(fleet.get_ships().is_empty(), "no rocket")
	check(_is_at_base(), "on foot between the hall and the pad")
	check(vessel == null, "none to get into")
	for i in 40:
		await tree.process_frame
	check_equal(scene.people.event, Spectators.Event.NOTHING, "nothing to see")
	check(not scene.can_finish(), "and nothing to finish")
	scene.enter_hangar()
	scene._leave_hangar()
	check(fleet.get_ships().is_empty(), "still empty after a look into the hangar")
	scene.enter_hangar()
	scene.hangar._on_launch()
	check(vessel != null and fleet.is_on_pad(vessel), "until one is built")


func test_finish_the_mission() -> void:
	scene.start_again()
	check(not scene.can_finish(), "not on the launch pad")
	var pilot_name: String = scene._person
	_land_somewhere()
	check(scene.can_finish(), "landed on Earth")
	scene._update_words()
	check("finish" in scene._hud.message, scene._hud.message)
	_press(&"finish_mission")
	var words: String = await _answer()
	check("Moon" in words and pilot_name in words and "Sparrow" in words, words)
	check(_is_at_base(), "back at the base")
	check_equal(player.who, pilot_name, "as the same person")
	check(not player.is_hurt, "and healthy")
	check(fleet.get_ships().is_empty(), "the ship is gone, the pad empty")
	check(agency.get_standing().is_empty(), "nobody is left behind")

	# The same on foot, beside the ship.
	scene.start_again()
	_land_somewhere()
	scene.get_out()
	check(scene.can_finish(), "beside the ship")
	_press(&"finish_mission")
	await _answer()
	check(_is_at_base() and fleet.get_ships().is_empty(), "both are home")

	# Without a ship, and from mission control.
	scene.start_again()
	_land_somewhere()
	scene.get_out()
	scene.enter_hangar()
	check_equal(agency.get_standing().size(), 1, "somebody was left behind")
	var lines: Array = scene._get_mission_lines()
	check_equal(lines.filter(func(line: Dictionary) -> bool: return line.get("can_fetch", false)).size(), 2, "the ship and he can be fetched")
	for line: Dictionary in lines:
		if line.get("can_fetch", false):
			scene._fetch(line["key"])
	check(agency.get_standing().is_empty() and fleet.get_ships().is_empty(), "both are gone")


func test_not_from_another_planet() -> void:
	scene.start_again()
	world.place(&"moon", 5.0, 10.0, 0.0)
	vessel.put(world.get_place_transform(5.0, 10.0, 3.0, 0.0))
	vessel._process(0.0)
	check(not scene.can_finish(), "nobody comes to the Moon to fetch him")
	scene.get_out()
	check(not scene.can_finish(), "on foot neither")


func test_after_a_crash() -> void:
	scene.start_again()
	var victim: String = scene._person
	vessel._change_state(Vessel.State.TOUCHING)
	vessel.wakes.emit()
	vessel.destroy(80.0)
	check("hurt" in scene._crash, scene._crash)
	check(agency.is_hurt(victim), "he is hurt")
	check(scene._is_wrecked and not player.is_active(), "the crater can be looked at")
	_press(&"leave_vessel")
	check(_is_at_base() and player.who == victim and player.is_hurt, "limps around at home")
	await tree.process_frame
	check_equal(player._model.find_children("*", "BoneAttachment3D", true, false).size() >= 4, true, "with collar and crutch")

	# He cannot fly, but others can.
	check(agency.get_free(victim) != victim, "somebody else has to fly")
	_press(&"next_ship")
	check(player.who != victim and not player.is_hurt, "continue as %s" % player.who)
	for i in 5:
		await tree.process_frame
	check(scene.people.find(victim).is_hurt, "the crowd sees him limping")

	# One flight later he is well again.
	scene.start_again()
	check(scene._person != victim, "not on board")
	vessel.wakes.emit()
	check(agency.is_hurt(victim), "not yet: it has only begun")
	_land_somewhere()
	_press(&"finish_mission")
	await _answer()
	check(not agency.is_hurt(victim), "well again")
	check(agency.get_free(victim) == victim, "and can fly")


func test_everybody_is_hurt() -> void:
	for who in Agency.PEOPLE:
		agency.hurt(who)
	var next := agency.get_free("Lin")
	check(next in Figure.CROWD, "%s comes from the crowd" % next)
	check(ResourceLoader.exists("res://world/residents/crowd/%s_suit.glb" % next.to_lower()), "and has a space suit")
	agency.lift_off()
	agency.hurt("Ada")
	var saved: Dictionary = JSON.parse_string(JSON.stringify(agency.write_hurt()))
	agency.read_hurt({})
	check(agency.can_fly("Lin"), "forgotten in a new game")
	agency.read_hurt(saved)
	check(not agency.can_fly("Lin"), "remembered in a save game")
	agency.end_mission()
	check(agency.can_fly("Lin"), "and well after one flight")


func test_undo_makes_him_well() -> void:
	scene.start_again()
	var victim: String = scene._person
	vessel.wakes.emit()
	vessel._change_state(Vessel.State.TOUCHING)
	vessel.destroy(50.0)
	check(agency.is_hurt(victim), "hurt")
	scene.undo_launch()
	check(not agency.is_hurt(victim), "it has never happened")
	check(fleet.is_on_pad(vessel) and pilot_is_on_board(), "on the pad again")


func pilot_is_on_board() -> bool:
	return scene.pilot.active and scene._person in vessel.crew


## The view must be back on the ground at once, wherever the rocket was.
func test_undo_brings_the_view_back() -> void:
	for view: int in [0, 1]:
		Settings.set_value("game", "launch_view", view)
		scene.start_again()
		vessel.wakes.emit()
		var data := vessel.write()
		data["state"] = "flying"
		var up := Vector3(data["place"][0], data["place"][1], data["place"][2]).normalized()
		for k in 3:
			data["place"][k] += up[k] * 4000.0 + up.cross(Vector3.UP)[k] * 3000.0
		vessel.read(data)
		scene._camera.make_current()
		scene.people.people[3].soot = 0.8
		for i in 10:
			await tree.process_frame
		check(vessel.instruments["ground_height"] > 3000.0, "up in the air")
		scene.tower.release()
		scene.undo_launch()
		for i in 10:
			await tree.process_frame
		check(fleet.is_on_pad(vessel), "back on the pad")
		check(absf(scene.tower._arm.rotation.y) < 0.01 and scene.tower._arm.process_mode != Node.PROCESS_MODE_DISABLED, "with its bridge")
		var camera := tree.root.get_viewport().get_camera_3d()
		check(camera == (scene._launch_view if view == 0 else scene._camera), "the usual view of a launch")
		var height := (camera.global_position - world.get_ground(camera.global_position)).dot(world.get_vertical(camera.global_position))
		check(height > 0.4 and height < 40.0, "%.1f m above the ground" % height)
		var away := camera.global_position.distance_to(vessel.to_global(vessel.center_of_mass))
		check(away < 90.0, "%.0f m from the rocket" % away)
		for someone: Spectator in scene.people.people:
			check(someone.soot == 0.0, "clean again")
			if someone.visible:
				check(absf(someone.position.y - scene.people.get_ground(someone.position)) < 0.5, "%s stands on the ground" % someone.who)
	Settings.set_value("game", "launch_view", 0)


## Three ways to somebody else at the base: a key, a click, and walking up to him.
func test_somebody_else_at_the_base() -> void:
	scene.new_game()
	for i in 5:
		await tree.process_frame
	var me: String = scene._person
	var panel: Control = scene._people_panel
	check(panel.visible, "the faces are there")
	check(scene._get_people_at_base().size() >= 6 and me in scene._get_people_at_base(), "%s" % [scene._get_people_at_base()])
	_press(&"next_ship")
	var second: String = scene._person
	check(second != me and player.who == second, "a key: %s" % second)
	_press(&"last_ship")
	check_equal(scene._person, me, "and back")
	for i in 3:
		await tree.process_frame
	var faces := panel.find_children("*", "Button", true, false)
	check_equal(faces.size(), scene._get_people_at_base().size(), "a face for everybody")
	for face: Button in faces:
		if "Ravi" in face.tooltip_text:
			face.pressed.emit()
	check_equal(scene._person, "Ravi", "a click")
	var maya: Spectator = scene.people.find("Maya")
	maya.position = scene.people.to_local(player.global_position + player.get_forward() * 1.5)
	check_equal(scene._find_person_ahead(), "Maya", "right in front of him")
	scene._said_left = 0.0
	scene._update_words()
	check("Maya" in scene._hint.text, scene._hint.text)
	_press(&"use")
	check_equal(scene._person, "Maya", "face to face")
	var ravi: Spectator = scene.people.find("Ravi")
	for i in 2:
		await tree.process_frame
	check(ravi.visible, "he stays where he was")
	agency.hurt("Maya", true)
	check("Maya" in scene._get_people_at_base(), "also as somebody who is hurt")
