extends TestCase
## Rockets on paper: put together, staged, saved, built and flown.


func _load(kind: String) -> VesselDesign:
	var vessel: Vessel = load("res://vessels/%s.tscn" % kind).instantiate()
	var out := VesselDesign.from_vessel(vessel)
	vessel.free()
	return out


## Capsule with everything that it needs to come back.
func _head() -> VesselDesign:
	var out := VesselDesign.new()
	out.add(&"capsule", -1, Transform3D.IDENTITY)
	out.attach(&"chute", &"Bottom", 0, &"Top")
	var shield := out.attach(&"heat_shield", &"Top", 0, &"Bottom")
	out.attach(&"decoupler", &"Top", shield, &"Bottom")
	return out


func _add_stage(design: VesselDesign, above: int, tank: StringName, engine: StringName) -> int:
	var t := design.attach(tank, &"Top", above, &"Bottom")
	return design.attach(engine, &"Top", t, &"Bottom")


## The Sparrow again, by hand.
func _sparrow() -> VesselDesign:
	var out := _head()
	var upper := _add_stage(out, 3, &"tank_small", &"engine_small")
	var ring := out.attach(&"interstage", &"Skirt", upper, &"Skirt")
	_add_stage(out, ring, &"tank_large", &"engine_large")
	out.put_around(&"fin", out.parts.size() - 2, 4, PI / 4.0, 0.15)
	return out


func _stages_of(design: VesselDesign) -> Dictionary:
	var out := {}
	for part in design.parts:
		if part.stage >= 0:
			if not out.has(part.stage):
				out[part.stage] = []
			out[part.stage].append(String(part.id))
	for list: Array in out.values():
		list.sort()
	return out


func test_hangar_camera_help() -> void:
	var hall := Hangar.new()
	tree.root.add_child(hall)
	hall.open(_sparrow())
	var settings := SettingsPage.new()
	tree.root.add_child(settings)
	settings.show_tab(0)
	var hint := hall.screen._view_hint
	check(hint.is_visible_in_tree(), "camera controls visible while building")
	for gesture in ["right-drag", "zoom", "Shift + wheel", "middle mouse button", "focus part", "auto framing"]:
		check(hint.text.contains(gesture), "camera hint explains " + gesture)
	check(settings._hangar_help.text == hint.tooltip_text, "Controls page and hangar give the same detailed help")
	check(hint.tooltip_text.contains("without dragging copies"), "middle click differs from middle drag")
	check(hint.tooltip_text.contains("open Controls") and hint.tooltip_text.contains("wind tunnel"), "aircraft controls help")
	var old := Actions.get_binding(&"focus_part", 0)
	Actions.bind(&"focus_part", 0, "key:J")
	settings._refresh_keys()
	var key := Actions.label(&"focus_part")
	check(hint.text.contains(key + ": focus part"), "current key appears in the hangar immediately")
	check(settings._hangar_help.text.contains("press " + key + " to orbit"), "current key appears in settings")
	Actions.bind(&"focus_part", 0, old)
	settings.free()
	hall.close()
	hall.free()
	Actions.activate(Actions.Set.MAP)


func test_hangar_camera_modes() -> void:
	var hall := Hangar.new()
	tree.root.add_child(hall)
	hall.open(_sparrow())
	var desk := hall.desk
	var camera := hall.camera
	var home := Actions.text_to_event("key:Home") as InputEventKey
	home.pressed = true
	var focus := Actions.text_to_event("key:F") as InputEventKey
	focus.pressed = true
	var wheel := InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel.pressed = true
	var middle := InputEventMouseButton.new()
	middle.button_index = MOUSE_BUTTON_MIDDLE
	middle.pressed = true
	var drag := InputEventMouseMotion.new()
	drag.button_mask = MOUSE_BUTTON_MASK_MIDDLE
	check(camera.automatic, "starts with the whole rocket")
	var orbit := InputEventMouseMotion.new()
	orbit.button_mask = MOUSE_BUTTON_MASK_RIGHT
	orbit.relative = Vector2(15.0, 0.0)
	camera._unhandled_input(orbit)
	check(camera.automatic, "orbiting alone permits automatic framing")
	var start_height := camera._wanted_height
	Input.action_press(&"view_up")
	camera._process(0.1)
	Input.action_release(&"view_up")
	check(not camera.automatic and camera._wanted_height > start_height, "keyboard pan switches to manual")
	Input.action_press(&"view_down")
	camera._process(0.1)
	Input.action_release(&"view_down")
	check_near(camera._wanted_height, start_height, 0.001, "opposite pan returns to the same pivot")
	desk.hovered = desk.design.parts.size() - 1
	hall._unhandled_input(focus)
	check(camera._wanted_center.length() > 0.1, "focus moves off axis for a fin")
	hall._unhandled_input(home)
	check(camera._wanted_center == Vector3.ZERO, "Home restores the rocket axis")
	var full := camera._wanted_distance
	camera._unhandled_input(wheel)
	check(not camera.automatic and camera._wanted_distance < full, "zoom keeps a manual view")
	var zoom := camera._wanted_distance
	var before := camera._wanted_height
	wheel.shift_pressed = true
	camera._unhandled_input(wheel)
	check(camera._wanted_height > before and camera._wanted_distance == zoom, "shift-wheel pans without zooming")
	desk.hovered = 4
	desk._unhandled_input(middle)
	check(desk.held == null, "middle press does not immediately copy")
	drag.relative = Vector2(0.0, 25.0)
	before = camera._wanted_height
	desk._unhandled_input(drag)
	middle.pressed = false
	desk._unhandled_input(middle)
	check(desk.held == null and camera._wanted_height > before, "middle drag over a tank only pans")
	middle.pressed = true
	desk._unhandled_input(middle)
	drag.relative = Vector2(1.0, 1.0)
	desk._unhandled_input(drag)
	middle.pressed = false
	desk._unhandled_input(middle)
	check(desk.held != null, "middle click still copies with slight mouse motion")
	desk.drop()
	var alternate := Actions.text_to_event("joy:3") as InputEventJoypadButton
	alternate.pressed = true
	desk.hovered = 4
	desk._unhandled_input(alternate)
	check(desk.held != null, "non-mouse copy still works immediately")
	desk.drop()
	hall._unhandled_input(home)
	check(camera.automatic and camera._wanted_distance == full, "Home restores automatic framing")
	desk.hovered = 4
	hall._unhandled_input(focus)
	var tank := desk.design.parts[4]
	var middle_y := tank.at.origin.y + tank.get_info().height * tank.stretch * 0.5
	var relative_height := camera._wanted_height - desk._offset
	check_near(relative_height, desk.position.y + middle_y, 0.001, "F targets the tank centre")
	check(not camera.automatic, "focus chooses manual framing")
	zoom = camera._wanted_distance
	desk.remove_part(6)
	for i in 40:
		desk._process(0.05)
		camera._process(0.05)
	check_near(camera._wanted_height - desk._offset, relative_height, 0.001, "upper stage stays in view after removing lower stage")
	check_near(camera._wanted_distance, zoom, 0.001, "stage removal keeps zoom")
	desk.undo()
	check(not camera.automatic and camera._wanted_distance == zoom, "undo keeps the view")
	desk.set_design(_head())
	check(camera.automatic, "opening a design resets manual mode")
	var small := camera._wanted_distance
	_add_stage(desk.design, 3, &"tank_large", &"engine_large")
	desk._show()
	check(camera._wanted_distance > small, "automatic mode follows a growing rocket")
	hall.close()
	hall.free()
	Actions.activate(Actions.Set.MAP)


func test_every_part_is_ready_for_the_hangar() -> void:
	var all := PartCatalogue.get_all()
	check(all.size() >= 20, "%d parts" % all.size())
	check_equal(PermanentName.check_all(all.map(func(info: PartInfo) -> StringName: return info.id)), PackedStringArray(), "names")
	for info in all:
		check(info.title != "" and info.description != "" and info.price > 0.0 and info.dry_mass > 0.0, "%s is described" % info.id)
		check(info.goes_on_walls or not info.points.is_empty(), "%s can be attached" % info.id)
		for point in info.points:
			var at: Transform3D = point["at"]
			check(absf(at.basis.determinant() - 1.0) < 0.001, "%s: point %s is not mirrored" % [info.id, point["name"]])


func test_the_same_rocket_by_hand_and_as_scene() -> void:
	var made := _sparrow()
	made.order_stages()
	var scene := _load("sparrow")
	check_equal(made.parts.size(), scene.parts.size(), "number of parts")
	check_equal(_stages_of(made), _stages_of(scene), "the usual order is the one of the Sparrow")
	var shift: Vector3 = scene.parts[0].at.origin
	for part in scene.parts:
		var fits := made.parts.any(func(other: VesselDesign.Part) -> bool:
			return other.id == part.id and (other.at.origin + shift).distance_to(part.at.origin) < 0.01)
		check(fits, "%s is at the same place" % part.name)
	for part in scene.parts:
		check(part.parent < 0 or part.point != &"" or part.get_info().goes_on_walls, "%s of the scene is attached by points" % part.name)
	check_equal(scene.parts.filter(func(part: VesselDesign.Part) -> bool: return part.twins > 0).size(), 4, "four fins belong together")


func test_heron_is_understood() -> void:
	var heron := _load("heron")
	var usual := heron.duplicate()
	usual.order_stages()
	check_equal(_stages_of(usual), _stages_of(heron), "the usual order is the one of the Heron")
	check_equal(heron.destination, &"moon", "it goes to the Moon")


func test_side_boosters() -> void:
	var design := _sparrow()
	var tank := -1
	for k in design.parts.size():
		if design.parts[k].id == &"tank_large":
			tank = k
	var rings := design.put_around(&"side_decoupler", tank, 2, 0.0, 1.4)
	var twins := design.new_twins()
	for ring in rings:
		design.attach(&"booster", &"Side", ring, &"Side", twins)
	design.order_stages()
	check_equal(_stages_of(design), {
		4: ["booster", "booster", "engine_large"], 3: ["side_decoupler", "side_decoupler"],
		2: ["engine_small", "interstage"], 1: ["decoupler"], 0: ["chute"],
	}, "they burn together with the main engine and fall off first")
	var boosters := design.parts.filter(func(part: VesselDesign.Part) -> bool: return part.id == &"booster")
	for booster: VesselDesign.Part in boosters:
		check_near(booster.at.basis.y.y, 1.0, 1.0e-4, "upright")
		check_near(Vector2(booster.at.origin.x, booster.at.origin.z).length(), 0.9 + 0.18 + 0.6, 0.01, "beside the tank")
	check((boosters[0].at.origin + boosters[1].at.origin).length() < 2.0 * absf(boosters[0].at.origin.y) + 0.01, "opposite")
	for a in design.parts:
		for b in design.parts:
			if a != b and a.parent >= 0 and b.parent >= 0 and design.parts[a.parent] != b and design.parts[b.parent] != a and a.id == &"booster":
				check(not VesselDesign.overlap(a.get_info(), a.at, 1.0, b.get_info(), b.at, b.stretch), "nothing in the way: %s, %s" % [a.name, b.name])


func test_editing_keeps_the_rocket_whole() -> void:
	var design := _sparrow()
	design.order_stages()
	var all := design.parts.size()
	var upper := -1
	for k in design.parts.size():
		if design.parts[k].id == &"tank_small":
			upper = k
	var place := design.parts[upper].at
	var parent_name := design.parts[design.parts[upper].parent].name
	var branch := design.take(upper)
	check_equal(design.parts.size(), 4, "the head stays")
	check_equal(branch.parts.size(), all - 4, "the rest is in the hand")
	check(branch.parts[0].at.is_equal_approx(Transform3D.IDENTITY), "around its first part")
	var parent := design.parts.find_custom(func(part: VesselDesign.Part) -> bool: return part.name == parent_name)
	design.put_in(branch, parent, place, &"Top", &"Bottom", 0)
	design.order_stages()
	check_equal(_stages_of(design), _stages_of(_load("sparrow")), "put back, everything is as before")
	check_equal(design.parts.filter(func(part: VesselDesign.Part) -> bool: return part.twins > 0).size(), 4, "fins still belong together")
	var fin := design.parts.find_custom(func(part: VesselDesign.Part) -> bool: return part.id == &"fin")
	design.remove(design.get_twins(fin))
	check(not design.has(&"fins"), "all four fins go together")
	check_equal(design.get_free_points(0).size(), 0, "the capsule has no free point")


func test_built_upwards_from_the_engine() -> void:
	var design := VesselDesign.new()
	design.add(&"engine_large", -1, Transform3D.IDENTITY)
	design.attach(&"tank_large", &"Bottom", 0, &"Top")
	design.attach(&"decoupler", &"Bottom", 1, &"Top")
	design.attach(&"heat_shield", &"Bottom", 2, &"Top")
	design.attach(&"capsule", &"Bottom", 3, &"Top")
	design.attach(&"chute", &"Bottom", 4, &"Top")
	design.order_stages()
	check_equal(design.parts[0].id, &"capsule", "the crew comes first")
	check_equal(_stages_of(design), {2: ["engine_large"], 1: ["decoupler"], 0: ["chute"]}, "order")
	check(design.parts[0].at.origin.y > 5.0, "nothing has moved")


func test_order_of_the_player() -> void:
	var design := _sparrow()
	design.order_stages()
	var engine := design.parts.find_custom(func(part: VesselDesign.Part) -> bool: return part.id == &"engine_small")
	design.move_stage(engine, -1)
	check_equal(_stages_of(design), {3: ["engine_large"], 2: ["interstage"], 1: ["decoupler", "engine_small"], 0: ["chute"]}, "one stage later")
	design.update_stages()
	check_equal(design.parts[engine].stage, 1, "stays after other changes")
	design.order_stages()
	check_equal(design.parts[engine].stage, 2, "the usual order again")


func test_files() -> void:
	var design := _sparrow()
	design.title = "Test rocket 7"
	design.order_stages()
	var text := JSON.stringify(design.to_dictionary())
	var again := VesselDesign.from_dictionary(JSON.parse_string(text))
	check(again != null, "can be read")
	check_equal(JSON.stringify(again.to_dictionary()), text, "nothing is lost")
	var strange: Dictionary = JSON.parse_string(text)
	strange["parts"][2]["id"] = "part_of_somebody_else"
	check(VesselDesign.from_dictionary(strange) == null, "an unknown part is refused")
	check(VesselDesign.from_dictionary({"format": 99, "parts": []}) == null, "a newer format too")
	check_equal(design.save(), OK, "saved")
	check("Test rocket 7" in VesselDesign.get_saved_titles(), "in the list")
	check(VesselDesign.load_file(VesselDesign.path_of("Test rocket 7")) != null, "loaded")
	DirAccess.remove_absolute(VesselDesign.path_of("Test rocket 7"))


func test_built_rocket_is_like_the_scene() -> void:
	var design := _sparrow()
	design.order_stages()
	var built := design.build()
	var scene: Vessel = load("res://vessels/sparrow.tscn").instantiate()
	tree.root.add_child(built)
	tree.root.add_child(scene)
	check_near(built.core.get_mass(), scene.core.get_mass(), 0.1, "mass")
	var a := built.core.get_stages()
	var b := scene.core.get_stages()
	check_equal(a.size(), b.size(), "stages")
	for k in mini(a.size(), b.size()):
		check_near(a[k]["speed_change"], b[k]["speed_change"], 0.5, "speed of stage %d" % k)
	built.free()
	scene.free()


func _check_whole(design: VesselDesign, when: String) -> bool:
	var names := {}
	var stages := {}
	for k in design.parts.size():
		var part := design.parts[k]
		if part.parent >= k or (part.parent < 0) != (k == 0):
			check(false, "%s: parent of part %d" % [when, k])
			return false
		if names.has(part.name) or not part.at.is_finite() or absf(part.at.basis.determinant() - 1.0) > 0.01:
			check(false, "%s: name or place of part %d" % [when, k])
			return false
		names[part.name] = true
		if part.stage >= 0:
			stages[part.stage] = true
	for stage in stages.size():
		if not stages.has(stage):
			check(false, "%s: stage %d is missing" % [when, stage])
			return false
	return true


## Somebody who clicks around without a plan. Whatever he does, the rocket stays whole.
func test_hundreds_of_random_actions() -> void:
	var desk := BuildDesk.new()
	desk.camera = Camera3D.new()
	desk.add_child(desk.camera)
	tree.root.add_child(desk)
	var chance := RandomNumberGenerator.new()
	chance.seed = 7
	var all := PartCatalogue.get_all()
	desk.set_design(_sparrow())
	var placed := 0
	var refused := 0
	for step in 600:
		var what := chance.randi_range(0, 9)
		var count := desk.design.parts.size()
		var any := chance.randi_range(0, maxi(count - 1, 0))
		if what < 5:
			var info := all[chance.randi_range(0, all.size() - 1)]
			desk.symmetry = [1, 2, 3, 4, 6][chance.randi_range(0, 4)]
			if what < 4 or count == 0:
				desk.take_new(info.id)
			else:
				desk.copy(any)
			_aim_somewhere(desk, chance)
			if desk.get_targets().is_empty():
				desk.drop()
			elif desk.place():
				placed += 1
			else:
				refused += 1
				desk.put_back()
		elif what == 5 and count > 1:
			desk.pick(any)
			if chance.randf() < 0.5:
				desk.put_back()
			else:
				_aim_somewhere(desk, chance)
				if not desk.place():
					desk.drop()
		elif what == 6 and count > 25:
			desk.remove_part(any)
		elif what == 7:
			for k in chance.randi_range(1, 4):
				desk.undo()
		elif what == 8:
			desk.redo()
		elif what == 9 and count > 0 and desk.design.parts[any].stage >= 0:
			desk.remember()
			desk.design.move_stage(any, 1 if chance.randf() < 0.5 else -1)
		if not _check_whole(desk.design, "step %d (%d)" % [step, what]):
			break
		if step % 40 == 0:
			var facts := RocketFacts.new()
			facts.read(desk.design, desk.nodes)
			check(facts.mass > 0.0 and is_finite(facts.speed_change) and facts.get_advice() != "", "step %d can be calculated" % step)
			var text := JSON.stringify(desk.design.to_dictionary())
			check_equal(JSON.stringify(VesselDesign.from_dictionary(JSON.parse_string(text)).to_dictionary()), text, "step %d can be saved" % step)
	check(placed > 60, "%d parts placed, %d refused, %d on the rocket" % [placed, refused, desk.design.parts.size()])
	var vessel := desk.design.build()
	tree.root.add_child(vessel)
	check(vessel.core.get_mass() > 100.0, "even this can be built")
	while vessel.core.get_stage() >= 0:
		vessel.core.activate_stage()
	check(vessel.core.get_part_names().size() > 0, "and staged")
	vessel.free()
	desk.free()


func _aim_somewhere(desk: BuildDesk, chance: RandomNumberGenerator) -> void:
	desk._targets.clear()
	if desk.held == null:
		return
	if desk.design.is_empty():
		desk.find_targets(Vector2.ZERO)
		return
	var info := desk.held.parts[0].get_info()
	if info.goes_on_walls:
		var walls := range(desk.design.parts.size()).filter(func(k: int) -> bool: return desk.design.parts[k].get_info().has_walls)
		if not walls.is_empty():
			var wall: int = walls[chance.randi_range(0, walls.size() - 1)]
			desk.put_on_wall(wall, chance.randf() * TAU, chance.randf() * 3.0, desk.design.parts[wall].get_info().radius)
		return
	var places := []
	for parent in desk.design.parts.size():
		for theirs in desk.design.get_free_points(parent):
			for mine in desk.held.get_free_points(0):
				if desk._fits(desk.design.parts[parent].get_info(), theirs, info, mine):
					places.append([parent, theirs, mine])
	if places.is_empty():
		return
	var chosen: Array = places[chance.randi_range(0, places.size() - 1)]
	for twin in desk.design.get_twins(chosen[0]):
		desk._targets.append(desk._make_target(twin, chosen[1], info, chosen[2]))
	desk._problem = desk._find_problem()


## The same parts at the same places, no matter in which order.
func _is_same(a: VesselDesign, b: VesselDesign) -> bool:
	return a.parts.size() == b.parts.size() and a.parts.all(func(part: VesselDesign.Part) -> bool:
		return b.parts.any(func(other: VesselDesign.Part) -> bool:
			return other.id == part.id and other.at.origin.distance_to(part.at.origin) < 0.02 and absf(other.stretch - part.stretch) < 0.01))


func _fit_below(desk: BuildDesk, parent: int) -> bool:
	var above := desk.design.parts[parent].get_info()
	var root := desk.held.parts[0].get_info()
	var target := desk._make_target(parent, above.get_point(&"Bottom"), root, root.get_point(&"Top"))
	desk._targets = [target]
	desk._problem = desk._find_problem()
	return desk.place()


func test_workbench_split_insert_undo() -> void:
	var hall := Hangar.new()
	tree.root.add_child(hall)
	var desk := hall.desk
	var rocket := _sparrow()
	rocket.order_stages()
	rocket.own_stages = true
	hall.open(rocket.duplicate())
	var full_mass := hall.screen.facts.mass
	var split := rocket.parts.find_custom(func(p: VesselDesign.Part) -> bool: return p.id == &"tank_large")
	var joint := rocket.parts[split].parent
	desk.pick(split)
	var lower := desk.held.duplicate()
	var upper_mass := hall.screen.facts.mass
	check(upper_mass < full_mass, "only the upper half remains on the desk")
	hall.screen._buttons[&"park"].pressed.emit()
	check_equal(desk.bench.size(), 1, "one complete section on the bench")
	check_equal(hall.screen.facts.mass, upper_mass, "the parked stage does not contribute to mass")
	check_equal(hall.screen.facts.price, desk.design.get_price(), "only the active vehicle costs anything")
	check(not desk.design.to_dictionary().has("bench"), "not part of a vehicle file")
	desk.take_new(&"tank_large")
	check(_fit_below(desk, joint), "insert the tank at the split")
	var inserted := desk.design.parts.size() - 1
	desk.take_parked(0)
	check(_is_same(desk.held, lower), "all internal attachments survived")
	check_equal(_stages_of(desk.held), _stages_of(lower), "manual stages retained")
	check(desk.held.own_stages, "manual order is still marked")
	check(_fit_below(desk, inserted), "reattach below the new tank")
	check(desk.bench.is_empty(), "moved rather than copied")
	check_equal(desk.design.parts.size(), rocket.parts.size() + 1, "one extra tank")
	check_equal(desk.design.get_twins(desk.design.parts.size() - 1).size(), 4, "the four fins are still linked")
	check(desk.design.find_loose().is_empty() and desk.design.find_conflicts().is_empty(), "fits")
	var finished := desk.design.duplicate()
	desk.undo()
	check_equal(desk.bench.size(), 1, "undo reattachment restores the section")
	desk.undo()
	check_equal(desk.design.parts.size(), split, "undo insertion")
	desk.undo()
	check(desk.bench.is_empty() and _is_same(desk.design, rocket), "undo split")
	for step in 3:
		desk.redo()
	check(desk.bench.is_empty() and _is_same(desk.design, finished), "redo the complete operation")
	hall.close()
	hall.free()
	Actions.activate(Actions.Set.MAP)


func test_workbench_in_hall_and_panel() -> void:
	var previous := tree.root.size
	tree.root.size = Vector2i(1600, 900)
	var hall := Hangar.new()
	tree.root.add_child(hall)
	var desk := hall.desk
	var screen := hall.screen
	var rocket := _head()
	var tank := rocket.attach(&"tank_large", &"Top", 3, &"Bottom", 0, PI / 3)
	rocket.attach(&"engine_large", &"Top", tank, &"Bottom")
	rocket.order_stages()
	hall.open(rocket.duplicate())
	for step in 40:
		hall.camera._process(0.05)
	hall.camera.is_active = false # Measure placement before automatic reframing.
	hall.camera.reset_physics_interpolation()
	await tree.physics_frame
	await tree.process_frame
	var mouse := tree.root.get_visible_rect().size * Vector2(0.28, 0.4)
	desk.get_mouse = func() -> Vector2: return mouse
	desk.pick(tank)
	desk.take_new(&"tank_small")
	check(_is_same(desk.design, rocket), "switching tools puts the section back")
	desk.put_back()
	desk.pick(tank)
	var click := InputEventAction.new()
	click.action = &"place_part"
	click.pressed = true
	desk._unhandled_input(click)
	check(desk.held == null and desk.bench.size() == 1, "click in empty space parks")
	check_equal(desk._parked.get_child_count(), 1, "one model in the hall")
	await tree.physics_frame
	await tree.physics_frame
	var body := desk._parked.get_child(0).get_child(0) as RocketPart
	var pixel := hall.camera.unproject_position(body.global_transform * (Vector3.UP * body.height * 0.5))
	check(mouse.distance_to(pixel) < 2.0, "parked at the chosen side of the rocket: %s" % pixel)
	check(desk.ray(pixel).is_empty(), "parked parts cannot accept attachments")
	desk.get_mouse = func() -> Vector2: return pixel
	desk._unhandled_input(click)
	check(desk.held != null and desk.bench.is_empty(), "click the parked model to move it")
	desk.put_back()
	check_equal(desk.bench.size(), 1, "cancel brings it back to the hall")
	screen._buttons[&"bench"].pressed.emit()
	check(screen._bench.visible, "expand the workbench")
	await tree.process_frame
	await tree.process_frame
	await tree.process_frame
	var row := screen._bench_rows.get_child(2)
	if DisplayServer.get_name() != "headless":
		var picture := row.get_child(0).get_child(0) as TextureRect
		check(picture.texture != null and picture.texture.get_image().get_used_rect().has_area(), "assembly thumbnail rendered")
	var actions := row.get_child(1).get_child(2)
	actions.get_child(1).pressed.emit()
	check(desk.held != null and desk.bench.size() == 1, "copy leaves the source alone")
	var panel := screen._bench.get_global_transform_with_canvas() * (screen._bench.size * 0.5)
	desk.press_at(mouse)
	desk.release(panel)
	check_equal(desk.bench.size(), 2, "drag onto the panel")
	check_equal(desk._parked.get_child_count(), 1, "the stored copy is out of sight")
	desk.delete_parked(1)
	check_equal(desk.bench.size(), 1, "delete one")
	desk.undo()
	check_equal(desk.bench.size(), 2, "undo deletion")
	desk.redo()
	desk.take_parked(0)
	check(_fit_below(desk, 3), "reattach the rotated stage")
	check(desk.design.parts[tank].at.basis.is_equal_approx(rocket.parts[tank].at.basis), "keep rotation about the joint")
	screen._buttons[&"bench"].pressed.emit()
	check(not screen._bench.visible, "collapse the workbench")
	hall.close()
	hall.free()
	tree.root.size = previous
	Actions.activate(Actions.Set.MAP)


func test_workbench_mirror_and_refusal() -> void:
	var desk := BuildDesk.new()
	tree.root.add_child(desk)
	var plane := ReadyMade.get_design(&"Skylark")
	desk.set_design(plane.duplicate())
	var wing := plane.parts.find_custom(func(p: VesselDesign.Part) -> bool: return p.id == &"wing_tapered")
	var part := plane.parts[wing]
	desk.pick(wing)
	desk.park()
	desk.change_symmetry()
	desk.take_parked(0)
	check(desk.mirror and desk.symmetry == 2, "resume the linked mirror pair")
	check_equal(desk.held.parts[0].get_info().wing, part.get_info().wing, "configured control surfaces survive")
	var where := plane.parts[part.parent].at.affine_inverse() * part.at.origin
	desk.put_on_wall(part.parent, 0, where.y, where.x - part.get_info().wall_distance, true)
	check(desk.place() and _is_same(desk.design, plane), "both wings return in horizontal view")
	desk.copy(desk.design.parts.size() - 2)
	desk.put_on_wall(part.parent, 0, where.y, where.x - part.get_info().wall_distance, true)
	check(not desk.place() and desk.held != null and desk.bench.is_empty(), "a blocked fit is not parking")
	desk.put_back()
	desk.free()


# --- H2: reusable assemblies

func _liquid_booster() -> VesselDesign:
	var out := VesselDesign.new()
	out.add(&"side_decoupler", -1, Transform3D.IDENTITY)
	var tank := out.attach(&"tank_medium", &"Side", 0, &"Side")
	var top := out.attach(&"tank_small", &"Bottom", tank, &"Top")
	out.attach(&"nose_cone", &"Bottom", top, &"Top")
	out.attach(&"engine_small", &"Top", tank, &"Bottom")
	out.put_around(&"fin", tank, 3, 0, 0.05)
	out.order_stages()
	return out


func _booster_host() -> VesselDesign:
	var host := VesselDesign.new()
	host.title = "Carrier"
	host.destination = &"moon"
	host.add(&"tank_wide", -1, Transform3D.IDENTITY)
	host.attach(&"engine_large", &"Top", 0, &"Bottom")
	host.order_stages()
	return host


func _check_boosters(vehicle: VesselDesign) -> void:
	var rings := []
	var engines := []
	var fin_groups := {}
	var names := {}
	for k in vehicle.parts.size():
		var part := vehicle.parts[k]
		check(not names.has(part.name), "unique part name: " + part.name)
		names[part.name] = true
		if part.id == &"side_decoupler":
			rings.append(k)
			check_equal(vehicle.get_branch(k).size(), 8, "each ring carries the complete assembly")
		elif part.id == &"fin" and part.parent != 0:
			check_equal(vehicle.get_twins(k).size(), 3, "three linked fins")
			for twin in vehicle.get_twins(k):
				check_equal(vehicle.parts[twin].parent, part.parent, "fin links stay inside one booster")
			fin_groups[part.twins] = true
		elif part.id == &"engine_small":
			engines.append(k)
	check_equal(fin_groups.size(), 4, "four independent fin groups")
	check_equal(rings.size(), 4, "four side decouplers")
	check_equal(engines.size(), 4, "four liquid boosters")
	for ring: int in rings:
		check_equal(vehicle.get_twins(ring).size(), 4, "one outer symmetry group")
		check_equal(vehicle.parts[ring].stage, 0, "release together after ignition")
	for engine: int in engines:
		check_equal(vehicle.parts[engine].stage, 1, "ignite together")
	check(vehicle.find_loose().is_empty(), "all mounts are connected")
	check_equal(vehicle.find_conflicts(), [], "nothing clips through the carrier or another copy")


func test_merge_heavy_liquid_booster() -> void:
	var hall := Hangar.new()
	tree.root.add_child(hall)
	var desk := hall.desk
	var screen := hall.screen
	screen.assembly_folder = "user://test/assemblies"
	var label := "Heavy liquid booster"
	var path := VesselDesign.path_of(label, screen.assembly_folder)
	DirAccess.remove_absolute(path)
	var source := _liquid_booster()
	hall.open(source.duplicate())
	screen._buttons[&"assembly"].pressed.emit()
	screen._section_name.text = label
	screen._confirm_assembly()
	check(FileAccess.file_exists(path), "commandless booster saved")
	var original := FileAccess.get_file_as_string(path)
	var host := _booster_host()
	# Put an obstacle under only the fourth copy, then rotate the group clear.
	host.put_around(&"fin", 0, 1, -PI / 2, 1.5)
	desk.set_design(host.duplicate())
	screen._buttons[&"merge"].pressed.emit()
	var saved := screen._files.rows.get_children().filter(func(item: Node) -> bool: return item is Button and item.text == label)
	check_equal(saved.size(), 1, "the assembly has its own library row")
	if saved.is_empty():
		hall.free()
		return
	saved[0].pressed.emit()
	check(desk.held == null, "selecting an assembly only previews it")
	screen._files.use.pressed.emit()
	check(desk.merging() and desk.held.parts.size() == 8, "whole booster in hand")
	check("Wall" in desk.mount_label(), "the decoupler mounts on the wall")
	desk.put_on_wall(0, 0, 1.5, 1.25)
	check_equal(desk.get_targets().size(), 1, "one preview before choosing symmetry")
	for step in 3:
		desk.change_symmetry()
	desk.put_on_wall(0, 0, 1.5, 1.25)
	desk._show_ghosts(Vector2.ZERO)
	check_equal(desk._ghosts.size(), 4, "four ghost assemblies")
	for ghost in desk._ghosts:
		check_equal(ghost.find_children("*", "RocketPart", true, false).size(), 8, "all parts are in the preview")
	check(not desk.get_problem().is_empty() and not desk.place(), "one blocked copy refuses all four")
	check_equal(desk.design.parts.size(), host.parts.size(), "no partial merge")
	desk.put_on_wall(0, PI / 4, 1.5, 1.25)
	check_equal(desk.get_problem(), "", "clear after rotating the group")
	check(desk.place(), "one click attaches all four")
	_check_boosters(desk.design)
	check_equal(desk.design.title, "Carrier", "host name")
	check_equal(desk.design.destination, &"moon", "host mission")
	check_equal(FileAccess.get_file_as_string(path), original, "file not modified by placement")
	desk.undo()
	check(_is_same(desk.design, host) and _stages_of(host) == _stages_of(desk.design), "one undo removes all four and restores staging")
	desk.redo()
	check_equal(desk.design.parts.size(), host.parts.size() + 32, "one redo restores all four")
	DirAccess.remove_absolute(path)
	hall.close()
	hall.free()
	Actions.activate(Actions.Set.MAP)


func test_merge_existing_side_decouplers() -> void:
	var desk := BuildDesk.new()
	tree.root.add_child(desk)
	var host := _booster_host()
	var rings := host.put_around(&"side_decoupler", 0, 4, 0, 1.5)
	host.order_stages()
	desk.set_design(host.duplicate())
	var bare := _liquid_booster().copy_branch(1)
	var folder := "user://test/assemblies"
	var path := VesselDesign.path_of("Bare booster", folder)
	check_equal(bare.save_assembly("Bare booster", folder), OK, "save without the ring")
	desk.symmetry = 4
	check(desk.take_merge(VesselDesign.load_file(path)), "import the bare booster")
	check_equal(desk._incoming_points()[0].name, &"Side", "use the tank's side socket")
	var ring := host.parts[rings[0]].get_info()
	var tank := desk.held.parts[0].get_info()
	var target := desk._make_target(rings[0], ring.get_point(&"Side"), tank, tank.get_point(&"Side"))
	desk._targets = [target]
	desk._complete_point(target)
	desk._problem = desk._find_problem()
	check_equal(desk.get_targets().size(), 4, "one per linked decoupler, not sixteen")
	check(desk.place(), "attach to the existing rings: " + desk.get_problem())
	_check_boosters(desk.design)
	desk.undo()
	check(_is_same(desk.design, host), "undo keeps the four original decouplers")
	check_equal(desk.design.get_twins(rings[0]).size(), 4, "their links survive")
	# A partly occupied group must not silently accept three copies.
	desk.design.attach(&"tank_medium", &"Side", rings[1], &"Side")
	desk.take_merge(bare)
	desk._targets = [target]
	desk._complete_point(target)
	check(desk.get_targets().is_empty() and not desk.get_problem().is_empty(), "one occupied socket blocks the group")
	DirAccess.remove_absolute(path)
	desk.free()


func test_merge_mouse_and_independent_copies() -> void:
	var previous := tree.root.size
	tree.root.size = Vector2i(1600, 900)
	var hall := Hangar.new()
	tree.root.add_child(hall)
	var desk := hall.desk
	var host := _booster_host()
	hall.open(host.duplicate())
	hall.camera.is_active = false
	hall.camera.position = Vector3(0, desk._offset + 1.5, 10)
	hall.camera.rotation = Vector3.ZERO
	hall.camera.reset_physics_interpolation()
	await tree.physics_frame
	await tree.physics_frame
	await tree.process_frame
	var centre := Vector2(800, 450)
	var incoming := _liquid_booster()
	var original := incoming.to_dictionary()
	check(desk.take_merge(incoming), "import for actual wall picking")
	desk.find_targets(centre)
	check_equal(desk.get_targets().size(), 1, "ray picks the carrier wall")
	desk._show_ghosts(centre)
	check(desk.mount_pixel().distance_to(centre) < 8, "incoming wall mount is marked at the cursor")
	desk._place_or_park(centre)
	check_equal(desk.design.parts.size(), 10, "click places one booster")
	check(desk.take_merge(incoming), "same file again")
	desk.put_on_wall(0, -PI / 2, 1.5, 1.25)
	check(desk.place(), "second copy at the opposite side")
	check_equal(desk.design.parts.size(), 18, "two complete assemblies")
	var fin := desk.design.parts.find_custom(func(p: VesselDesign.Part) -> bool: return p.id == &"fin")
	desk.remove_part(fin)
	check_equal(desk.design.parts.filter(func(p: VesselDesign.Part) -> bool: return p.id == &"fin").size(), 3, "editing one copy leaves the other intact")
	check_equal(incoming.to_dictionary(), original, "the source is still identical")
	var rings := host.put_around(&"side_decoupler", 0, 4, PI / 2, 1.5)
	desk.set_design(host)
	desk.take_merge(incoming.copy_branch(1))
	var ring := host.parts[rings[0]]
	var socket := ring.get_info().get_point_at(&"Side")
	var pixel := hall.camera.unproject_position(desk._shown.global_transform * ring.at * socket.origin)
	desk.find_targets(pixel)
	check_equal(desk.get_targets().size(), 4, "selecting one socket targets every linked ring")
	desk._show_ghosts(pixel)
	check(desk.mount_pixel().distance_to(pixel) < 1, "selected point is highlighted at the socket")
	desk._place_or_park(pixel)
	check_equal(desk.design.parts.size(), 34, "one click fits all four boosters")
	hall.close()
	hall.free()
	tree.root.size = previous
	Actions.activate(Actions.Set.MAP)


func test_merge_mounts_and_staging_review() -> void:
	var hall := Hangar.new()
	tree.root.add_child(hall)
	var desk := hall.desk
	var screen := hall.screen
	var host := VesselDesign.new()
	host.add(&"tank_wide", -1, Transform3D.IDENTITY)
	host.title = "Manual carrier"
	host.destination = &"moon"
	host.horizontal = true
	host.own_stages = true
	hall.open(host.duplicate())
	var incoming := VesselDesign.new()
	incoming.add(&"tank_medium", -1, Transform3D.IDENTITY)
	incoming.attach(&"tank_small", &"Top", 0, &"Bottom")
	var original := incoming.to_dictionary()
	check(desk.take_merge(incoming), "take a stack with two possible mounts")
	check_equal(desk._mounts.size(), 2, "only the two free ends")
	check_equal(desk._incoming_points()[0].name, &"Top", "first end")
	var cycle := InputEventAction.new()
	cycle.action = &"cycle_mount"
	cycle.pressed = true
	desk._unhandled_input(cycle)
	check_equal(desk.held.parts[0].id, &"tank_small", "the other part becomes the root")
	check_equal(desk._incoming_points()[0].name, &"Bottom", "other end only")
	check(desk.held.find_loose().is_empty(), "reversed stack is still connected")
	desk.park()
	desk.take_parked(0)
	check(desk.merging() and desk._incoming_points()[0].name == &"Bottom", "bench restores the chosen mount")
	desk.cycle_mount()
	check(not _fit_below(desk, 0), "manual order waits for review")
	check(screen._review.visible and desk.design.parts.size() == 1, "original unchanged until confirmed")
	screen._review.canceled.emit()
	screen._review.hide()
	check(desk.bench.size() == 1 and desk.held == null and desk.design.own_stages, "cancel returns the imported section to the bench")
	check_equal(incoming.to_dictionary(), original, "source untouched")
	desk.take_parked(0)
	desk.cycle_mount()
	var turn := InputEventAction.new()
	turn.action = &"rotate_part_left"
	turn.pressed = true
	desk._unhandled_input(turn)
	_fit_below(desk, 0)
	screen._review.confirmed.emit()
	screen._review.hide()
	check(not desk.design.own_stages and desk.design.parts.size() == 3, "confirmation runs automatic staging")
	check(desk.design.horizontal and desk.design.title == host.title and desk.design.destination == host.destination, "host layout, name and goal")
	check_near(desk.design.parts[1].at.basis.x.angle_to(Vector3.RIGHT), PI / 12, 0.0001, "rotation about chosen socket")
	desk.undo()
	check(desk.design.own_stages and desk.bench.size() == 1, "undo restores bench and manual mode")
	# With real stage actions the review must show the exact proposed names in firing order.
	var carrier := _booster_host()
	carrier.own_stages = true
	desk.set_design(carrier)
	desk.take_merge(_liquid_booster())
	desk.put_on_wall(0, 0, 1.5, 1.25)
	desk.place()
	check("SideDecoupler" in screen._stage_text.text and "EngineSmall" in screen._stage_text.text, "stage preview lists ignition and release")
	screen._review.canceled.emit()
	screen._review.hide()
	check(desk.design == carrier and carrier.parts.size() == 2, "cancel does not replace the carrier")
	hall.close()
	hall.free()
	Actions.activate(Actions.Set.MAP)


func test_merge_save_section_and_crew() -> void:
	var hall := Hangar.new()
	tree.root.add_child(hall)
	var desk := hall.desk
	var screen := hall.screen
	screen.assembly_folder = "user://test/assemblies"
	var label := "Uncrewed section"
	var path := VesselDesign.path_of(label, screen.assembly_folder)
	DirAccess.remove_absolute(path)
	var rocket := _sparrow()
	hall.open(rocket.duplicate())
	desk.pick(7)
	var count := desk.held.parts.size()
	screen._save_assembly()
	screen._section_name.text = label
	screen._confirm_assembly()
	check_equal(VesselDesign.load_file(path).parts.size(), count, "only the held branch is saved")
	desk.put_back()
	check(_is_same(desk.design, rocket), "saving a selection need not change the rocket")
	desk.take_new(&"tank_small")
	desk.park()
	screen._save_assembly(0)
	screen._section_name.text = label
	screen._confirm_assembly()
	check_equal(VesselDesign.load_file(path).parts.size(), count, "no silent overwrite")
	screen._confirm_assembly()
	check_equal(VesselDesign.load_file(path).parts.size(), 1, "a parked assembly without an engine or a seat")
	check_equal(desk.bench.size(), 1, "saving a parked item does not consume it")
	DirAccess.remove_absolute(path)
	var crewed := _head()
	crewed.seat("Lin", 0)
	crewed.wish = PackedFloat64Array([100, 200])
	desk.set_design(_booster_host())
	check(desk.take_merge(crewed), "can merge an ordinary vehicle")
	check(desk.held.get_people().is_empty() and desk.held.wish.is_empty(), "no crew or flight date copied")
	check_equal(crewed.get_people(), ["Lin"], "source crew unchanged")
	desk.put_back()
	desk.set_design(ReadyMade.get_design(&"Sparrow"))
	var lander := ReadyMade.get_design(&"Wren")
	check(desk.take_payload(lander) and not desk.merging(), "dock remains a different tool")
	check(desk.held.parts[0].get_info().is_port, "dock uses a port")
	hall.close()
	hall.free()
	Actions.activate(Actions.Set.MAP)


# --- H3: preview before changing the desk. Only use the isolated test library.

func _library_hall() -> Hangar:
	var hall := Hangar.new()
	tree.root.add_child(hall)
	hall.screen.vehicle_folder = "user://test/library/vehicles"
	hall.screen.assembly_folder = "user://test/library/assemblies"
	_clear_library(hall)
	hall.open(ReadyMade.get_design(&"Sparrow"))
	return hall


func _clear_library(hall: Hangar) -> void:
	for folder: String in [hall.screen.vehicle_folder, hall.screen.assembly_folder]:
		for label in VesselDesign.get_saved_titles(folder):
			DirAccess.remove_absolute(VesselDesign.path_of(label, folder))


func _close_library(hall: Hangar) -> void:
	_clear_library(hall)
	hall.close()
	hall.free()
	Actions.activate(Actions.Set.MAP)


func test_library_notes_and_saves() -> void:
	var hall := _library_hall()
	var desk := hall.desk
	var screen := hall.screen
	var folder := screen.vehicle_folder
	var legacy := desk.design.to_dictionary()
	legacy.erase("description")
	check_equal(VesselDesign.from_dictionary(legacy).description, "", "an old design has no notes")
	var notes := "First orbit — training\n\nRetain the shield.\n[Not markup]  Δv · 轨道"
	check(not desk.is_modified(), "starts clean")
	screen._edit_notes()
	screen._notes.text = notes
	screen._notes_dialog.hide()
	screen._apply_notes()
	check_equal(desk.design.duplicate().description, notes, "line breaks and Unicode survive duplication")
	check(desk.is_modified() and "*" in screen._buttons[&"save"].text, "unsaved indicator")
	desk.undo()
	check(not desk.is_modified(), "undo back to saved data")
	desk.redo()
	check_equal(desk.design.description, notes, "one redo for the entire edit")
	screen._save_as()
	screen._save_name.text = "Training"
	screen._save_as_dialog.hide()
	screen._save_as_confirmed()
	var original := VesselDesign.path_of("Training", folder)
	check_equal(VesselDesign.load_file(original).description, notes, "notes from disk")
	check(not desk.is_modified(), "successful Save As clears the marker")
	desk.design.wish = PackedFloat64Array([100, 200])
	desk.design.seat("Lin", 0)
	check(not desk.is_modified(), "crew and departure date are not design edits")
	screen._notes.text = "Second version"
	screen._apply_notes()
	screen._save()
	check(screen._warning.visible, "ask before overwriting")
	screen._warning.hide()
	screen._warning.canceled.emit()
	check_equal(VesselDesign.load_file(original).description, notes, "cancel leaves the original intact")
	screen._request_save("Alternate")
	check_equal(VesselDesign.load_file(original).description, notes, "Save As leaves the original intact")
	screen._notes.text = "Third version"
	screen._apply_notes()
	screen._save()
	screen._warning.hide()
	screen._warning.confirmed.emit()
	check_equal(VesselDesign.load_file(VesselDesign.path_of("Alternate", folder)).description, "Third version", "confirmed overwrite")
	desk.undo()
	check(desk.is_modified(), "undo past the save point is dirty")
	desk.redo()
	check(not desk.is_modified(), "redo to the save point clears the marker")
	desk.take_new(&"fin")
	desk.park()
	check(not desk.is_modified(), "parking a catalogue part does not edit the vehicle")
	screen._notes.text = "Unfinished"
	screen._apply_notes()
	screen._new()
	check(screen._warning.visible and not desk.design.is_empty(), "New waits for confirmation")
	screen._warning.hide()
	screen._warning.canceled.emit()
	screen._open_files()
	screen._files.select("", "Heron")
	screen._files._accept()
	check(screen._warning.visible and desk.design.description == "Unfinished", "Open waits for confirmation")
	screen._warning.hide()
	screen._warning.confirmed.emit()
	check(desk.design.title == "Heron" and desk.bench.size() == 1, "opening replaces only the active design")
	_close_library(hall)


func test_library_stock_and_docking() -> void:
	var hall := _library_hall()
	var screen := hall.screen
	var library := screen._files
	screen._open_files()
	library.tabs[0].pressed.emit()
	check_equal(library.rows.get_child_count(), ReadyMade.get_titles().size(), "all stock designs")
	for item in library.rows.get_children():
		item.pressed.emit()
		check_equal(library.selected.title, item.text, "each row selects its own design")
		check("Mass" in library.figures.text and "Price" in library.figures.text, "calculated data for " + item.text)
		check_equal(hall.desk.design.title, "Sparrow", "preview never changes the host")
	library.tabs[2].pressed.emit()
	check(library.use.disabled and library.selected == null, "an empty tab clears the old preview")
	library.hide()
	hall.desk.set_design(ReadyMade.get_design(&"Swift"))
	screen._open_payloads()
	check(library.visible and library.use.text == "Dock a ship", "dock mode")
	for button in library.rows.get_children():
		check(ReadyMade.get_design(button.text).as_payload() != null, "dock rows have free ports")
	library.select("", "Wren")
	library._accept()
	check(hall.desk.held != null and hall.desk.held.parts[0].get_info().is_port, "the dock action still takes a port")
	hall.desk.put_back()
	_close_library(hall)


func test_library_flight_notes() -> void:
	var before := tree.root.size
	tree.root.size = Vector2i(1600, 900)
	var hall := _library_hall()
	var library := hall.screen._files
	hall.screen._open_files()
	if DisplayServer.get_name() == "headless":
		# The headless display clamps popups to 1 × 1, irrespective of root size.
		library.size = Vector2i(968, 672)
	var seen := {}
	for item in library.rows.get_children():
		item.pressed.emit()
		var memo := library.notes.text
		check(library.read_notes.visible and "\n\n" in memo, "multiline briefing for " + item.text)
		check(not seen.has(memo), "individual briefing for " + item.text)
		seen[memo] = true
		check_equal(memo, library.selected.description, "preview matches " + item.text)
	check_equal(seen.size(), ReadyMade.get_titles().size(), "one briefing per vehicle")
	for i in 3:
		await tree.process_frame
	var compact := library.notes.size.y
	library.notes.scroll_to_line(8)
	library.read_notes.pressed.emit()
	for item in library.rows.get_children():
		if item.text == "Wren":
			item.button_pressed = true
			item.pressed.emit()
	for i in 5:
		await tree.process_frame
	check(not library.preview.visible and library.notes.size.y > compact, "more room to read across selections")
	check_equal(library.notes.get_v_scroll_bar().value, 0.0, "each briefing starts at the top")
	check("Albatross" in library.notes.text, "Wren identifies its carrier")
	library.read_notes.pressed.emit()
	check(library.preview.visible and library.selected.title == "Wren", "return to the same preview")
	var personal := library.selected.duplicate()
	personal.description = "My own landing plan"
	personal.save(hall.screen.vehicle_folder)
	library.tabs[1].pressed.emit()
	check_equal(library.notes.text, personal.description, "a matching stock name does not replace personal notes")
	check_equal(hall.desk.design.title, "Sparrow", "reading a briefing does not open the design")
	check(ReadyMade.get_design(&"Peregrine", false).description.is_empty(), "no new instructions on old aircraft")
	check(ReadyMade.get_design(&"Raven", true, false).description.is_empty(), "no airbrake advice on chute-only aircraft")
	_close_library(hall)
	tree.root.size = before


func test_library_manage_copies() -> void:
	var hall := _library_hall()
	var screen := hall.screen
	var library := screen._files
	var original := ReadyMade.get_design(&"Heron").to_dictionary()
	screen._open_files()
	library.select("", "Heron")
	check(library.rename_button.disabled and library.delete_button.disabled, "stock designs are protected")
	check(library.heading.text == "Heron" and hall.desk.design.title == "Sparrow", "selection is a preview only")
	check("Stage" in library.figures.text and "Mass" in library.figures.text, "performance is calculated")
	library._name_item(false)
	library.new_name.text = "My Heron"
	library._write_copy()
	var first := VesselDesign.path_of("My Heron", screen.vehicle_folder)
	check(FileAccess.file_exists(first) and not library.rename_button.disabled, "a stock duplicate belongs to the player")
	check_equal(library.notes.text, original["description"], "the personal file inherits the flight notes")
	check("Modified" in library.modified.text, "the file has a modification date")
	library._name_item(true)
	library.new_name.text = "Trainer"
	library._write_copy()
	var renamed := VesselDesign.path_of("Trainer", screen.vehicle_folder)
	check(not FileAccess.file_exists(first) and FileAccess.file_exists(renamed), "rename moves the file")
	check_equal(VesselDesign.load_file(renamed).title, "Trainer", "internal name follows file name")
	library._accept()
	screen._notes.text = "Changed on the desk"
	screen._apply_notes()
	screen._save()
	screen._warning.hide()
	screen._warning.confirmed.emit()
	check_equal(ReadyMade.get_design(&"Heron").to_dictionary(), original, "the original ready-made design was not edited")
	screen._open_files()
	library.select(screen.vehicle_folder, "Trainer")
	check_equal(library.notes.text, "Changed on the desk", "preview reads saved notes")
	library._name_item(false)
	library.new_name.text = "Spare"
	library._write_copy()
	check_equal(library.selected.description, "Changed on the desk", "duplicate retains notes")
	library._name_item(true)
	library.new_name.text = "Trainer"
	library._write_copy()
	check(library.naming.visible and FileAccess.file_exists(renamed), "rename refuses an occupied name")
	library.naming.hide()
	library.select(screen.vehicle_folder, "Trainer")
	library._ask_delete()
	check(library.deletion.visible and FileAccess.file_exists(renamed), "delete waits for confirmation")
	library.deletion.hide()
	library._delete_item()
	check(not FileAccess.file_exists(renamed) and hall.desk.is_modified(), "deleted file leaves an unsaved working copy")
	library.hide()
	_close_library(hall)


func test_library_assembly_and_preview() -> void:
	var before := tree.root.size
	tree.root.size = Vector2i(1600, 900)
	var hall := _library_hall()
	var desk := hall.desk
	var screen := hall.screen
	var library := screen._files
	desk.set_design(_liquid_booster())
	screen._save_assembly()
	screen._section_name.text = "Heavy liquid booster"
	screen._section_notes.text = "Attach to a tank wall.\nChoose fourfold symmetry before placement."
	screen._confirm_assembly()
	desk.set_design(_booster_host())
	desk.design.description = "Carrier notes"
	screen._open_files(BuildScreen.FileAction.MERGE)
	library.select(screen.assembly_folder, "Heavy liquid booster")
	check_equal(library.notes.text, screen._section_notes.text, "read assembly notes before merging")
	check("8 parts" in library.figures.text and "0 seats" in library.figures.text, "assembly figures from its own parts")
	library._accept()
	desk.put_on_wall(0, 0, 1.5, 1.25)
	check(desk.place(), "attach the previewed section")
	check_equal(desk.design.description, "Carrier notes", "merge does not overwrite host notes")
	desk.undo()
	check_equal(desk.design.description, "Carrier notes", "undo preserves the host memo")
	screen._open_files()
	library.select(screen.assembly_folder, "Heavy liquid booster")
	library._accept()
	screen._warning.hide()
	screen._warning.confirmed.emit()
	screen._request_save("Spare booster")
	check(FileAccess.file_exists(VesselDesign.path_of("Spare booster", screen.assembly_folder)), "Save As stays in Subassemblies")
	check(not FileAccess.file_exists(VesselDesign.path_of("Spare booster", screen.vehicle_folder)), "no duplicate in vehicles")
	var aircraft := ReadyMade.get_design(&"Peregrine")
	aircraft.title = "Flight trainer"
	aircraft.description = "Runway practice\n\nUse this variant to practise a circuit and landing. Compare approach speeds with the airbrakes extended and retracted."
	aircraft.save(screen.vehicle_folder)
	screen._open_files()
	library.tabs[0].pressed.emit()
	library.select("", "Heron")
	library.tabs[1].pressed.emit()
	for button in library.rows.get_children():
		if button is Button and button.text == aircraft.title:
			button.button_pressed = true
			button.pressed.emit()
	for i in 5:
		await tree.process_frame
	check("kN static" in library.figures.text and "Δv   0 m/s" not in library.figures.text, "air-breathing stages report static thrust")
	check_equal(library.notes.text, aircraft.description, "switching rows changes notes")
	if DisplayServer.get_name() != "headless":
		check(library.picture.texture != null and library.picture.texture.get_image().get_used_rect().has_area(), "rendered aircraft preview")
		check(library.notes.size.y > 100 and library.figures.size.x > 100, "readable preview and notes areas")
	library.hide()
	_close_library(hall)
	tree.root.size = before


func test_ready_made_rockets_have_no_mistakes() -> void:
	for kind: StringName in ReadyMade.get_titles():
		var design := ReadyMade.get_design(kind)
		var facts := RocketFacts.new()
		facts.design = design
		check_equal(facts.get_mistake(), "", kind)
	# But mistakes are found.
	var wrong := ReadyMade.get_design(&"Robin")
	var fin := wrong.parts.find_custom(func(part: VesselDesign.Part) -> bool: return part.id == &"fin")
	var booster := wrong.parts.find_custom(func(part: VesselDesign.Part) -> bool: return part.id == &"booster")
	wrong.parts[fin].at.origin = wrong.parts[booster].at.origin + Vector3.UP
	var facts := RocketFacts.new()
	facts.design = wrong
	check("booster" in facts.get_mistake() and "fin" in facts.get_mistake(), facts.get_mistake())
	var loose := ReadyMade.get_design(&"Sparrow")
	var tank := loose.parts.find_custom(func(part: VesselDesign.Part) -> bool: return part.id == &"tank_large")
	loose.parts[tank].at.origin.y -= 6.0
	check(tank in loose.find_loose(), "a tank that hangs in the air")


## Every part of every rocket can be taken off, and put back at the same place with the mouse.
func test_whatever_is_taken_off_goes_back() -> void:
	var before_ := tree.root.size
	tree.root.size = Vector2i(1600, 900)
	var game: Node = preload("res://world/first_flight.tscn").instantiate()
	game.get_node("World").pixels_per_cell = 30.0
	tree.root.add_child(game)
	game.enter_hangar()
	var hangar: Hangar = game.hangar
	var desk := hangar.desk
	var camera := hangar.camera
	var settle := func() -> void:
		for i in 60:
			desk._process(0.05)
			camera._process(0.05)
	for kind: StringName in ReadyMade.get_titles():
		var whole := ReadyMade.get_design(kind)
		for index in range(1, whole.parts.size()):
			if whole.get_twins(index).min() != index:
				continue
			var part := whole.parts[index]
			var what := "%s, %s" % [kind, part.get_info().title]
			var holder := whole.parts[part.parent].name
			desk.set_design(whole.duplicate())
			settle.call()
			var hung := desk._offset
			desk.pick(index)
			settle.call()
			check(desk._offset > hung - 0.05, "%s: the rest does not sink: %.1f, %.1f m" % [what, hung, desk._offset])
			var parent := desk.design.parts.find_custom(func(one: VesselDesign.Part) -> bool: return one.name == holder)
			if part.point == &"":
				var there := whole.parts[part.parent].at.affine_inverse() * part.at.origin
				desk.put_on_wall(parent, atan2(there.z, there.x), there.y, Vector2(there.x, there.z).length() - part.get_info().wall_distance, true)
			else:
				var above := desk.design.parts[parent]
				var ball: Vector3 = desk._shown.global_transform * above.at * above.get_info().get_point_at(part.parent_point, above.stretch).origin
				var mouse := camera.unproject_position(ball)
				check(Rect2(0.0, 40.0, 1600.0, 860.0).has_point(mouse), "%s: its place can be seen: %s" % [what, mouse])
				desk.find_targets(mouse)
				check(Array(desk.get_marks()).any(func(mark: Vector2) -> bool: return mark.distance_to(mouse) < 1.0), "%s: a green ball" % what)
			check_equal(desk.get_problem(), "", what)
			check(desk.place(), "%s: goes on" % what)
			check(_is_same(desk.design, whole), "%s: as before" % what)
	hangar.close()
	game.free()
	tree.root.size = before_
	Actions.activate(Actions.Set.MAP)


func test_crew_portraits_survive_card_removal() -> void:
	var portraits: Dictionary[String, WeakRef] = {}
	for who in Agency.get_everybody():
		var card := TextureRect.new()
		card.texture = Figure.get_face(who)
		check(card.texture != null, "%s: portrait available" % who)
		if card.texture:
			portraits[who] = weakref(card.texture)
		card.free()
	await tree.process_frame
	for who in portraits:
		var texture: Texture2D = portraits[who].get_ref()
		check(texture != null, "%s: portrait survives card removal" % who)
		check(Figure.get_face(who) == texture, "%s: seat reuses the same texture" % who)


## A volunteer's card disappears after the drop. The seat still needs a live portrait.
func test_volunteer_seat_portrait() -> void:
	var hall := Hangar.new()
	tree.root.add_child(hall)
	var desk := hall.desk
	hall.screen.get_candidates = func(_count: int, seated: Array) -> Array[String]:
		return [] as Array[String] if "Nina" in seated else ["Nina"] as Array[String]
	for craft: StringName in [&"Sparrow", &"Peregrine"]:
		hall.open(ReadyMade.get_design(craft))
		hall.screen._show_category(BuildScreen.PEOPLE)
		for i in 60:
			desk._process(0.05)
			hall.camera._process(0.05)
		await tree.process_frame
		var portrait: WeakRef = weakref(Figure.get_face("Nina"))
		desk.take_person("Nina")
		desk.press_at(Vector2(100, 300))
		desk.release(desk.get_seats()[0].at)
		for i in 5:
			await tree.process_frame
		check_equal(desk.get_seats()[0].who, "Nina", "%s: seated" % craft)
		check(hall.screen._shelf.get_child_count() == 0, "%s: card removed" % craft)
		check(portrait.get_ref() != null, "%s: portrait survives the card" % craft)
		if DisplayServer.get_name() != "headless":
			await RenderingServer.frame_post_draw
			var frame := tree.root.get_texture().get_image()
			var scale := Vector2(frame.get_size()) / tree.root.get_visible_rect().size
			var centre := Vector2i(desk.get_seats()[0].at * scale)
			# Sample the portrait interior, not just the bridge of Nina's glasses.
			var radius := maxi(2, roundi(BuildDesk.FACE * 0.28 * frame.get_height() / 900.0))
			var warm := 0
			for y in range(-radius, radius):
				for x in range(-radius, radius):
					var pixel := frame.get_pixelv(centre + Vector2i(x, y))
					if pixel.r > pixel.b + 0.08:
						warm += 1
			check(warm > radius * radius * 0.4, "%s: portrait instead of white square" % craft)
		hall.close()
	hall.free()
	Actions.activate(Actions.Set.MAP)


## Faces instead of parts: one person in one place, and the list is always full.
func test_people_get_their_places() -> void:
	var before_ := tree.root.size
	tree.root.size = Vector2i(1600, 900)
	var game: Node = preload("res://world/first_flight.tscn").instantiate()
	game.get_node("World").pixels_per_cell = 30.0
	tree.root.add_child(game)
	for i in 3:
		await tree.process_frame
	var hangar: Hangar = game.hangar
	var desk := hangar.desk
	var screen := hangar.screen
	game.enter_hangar()
	desk.set_design(ReadyMade.get_design(&"Stork"))
	for i in 60:
		desk._process(0.05)
		hangar.camera._process(0.05)
	var listed := func() -> Array:
		return screen._shelf.get_children().filter(func(card: Node) -> bool: return not card.is_queued_for_deletion()).map(func(card: Node) -> String: return (card.get_child(1) as Label).text)
	screen._show_category(BuildScreen.PEOPLE)
	var me: String = game._person
	check_equal(desk.design.get_people(), [me], "the player is on board already")
	check(desk.design.parts[desk.design.find_person(me)].get_info().is_sheltered, "behind thick walls")
	check_equal(desk.get_seats().size(), 6, "six places")
	check(listed.call().size() == 6 and not me in listed.call(), "six others in the list: %s" % [listed.call()])
	check("Nina" in listed.call(), "a volunteer moves up")

	# By mouse: Ada onto a free place in the capsule.
	var mouse := {"at": Vector2(100.0, 300.0)}
	desk.get_mouse = func() -> Vector2: return mouse["at"]
	var capsule := desk.design.parts.find_custom(func(part: VesselDesign.Part) -> bool: return part.id == &"capsule_three")
	var free := desk.get_seats().filter(func(seat: Dictionary) -> bool: return seat["part"] == capsule and seat["who"] == "")
	check_equal(free.size(), 3, "three are free in the capsule")
	for seat: Dictionary in desk.get_seats():
		check(Rect2(310.0, 40.0, 960.0, 820.0).has_point(seat["at"]), "between the lists: %s" % seat["at"])
	desk.take_person("Ada")
	desk.press_at(mouse["at"])
	mouse["at"] = free[0]["at"]
	desk.release(mouse["at"])
	check_equal(desk.design.parts[capsule].people, ["Ada"] as Array[String], "she sits there")
	check(not "Ada" in listed.call() and listed.call().size() == 6, "and is not in the list any more")
	var goals := screen.facts.get_goals().map(func(goal: Array) -> String: return goal[0])
	check(goals.any(func(goal: String) -> bool: return "Ada" in goal and "Radiation" in goal), "the hall warns: %s" % [goals])

	# Onto somebody else: he goes back into the list.
	var hers := desk.get_seats().filter(func(seat: Dictionary) -> bool: return seat["who"] == "Ada")[0] as Dictionary
	desk.take_person("Otto")
	desk.put_person(hers["at"])
	check(desk.design.find_person("Ada") < 0 and "Ada" in listed.call(), "she makes room for him")
	desk.undo()
	check_equal(desk.design.parts[capsule].people, ["Ada"] as Array[String], "undone")
	# The player himself: taken off, he is not put back behind the back of the player.
	desk.take_person(me)
	desk.put_person(Vector2(600.0, 5.0))
	check(desk.design.find_person(me) < 0 and listed.call()[0] == me, "in the list, at its beginning")
	desk.set_design(desk.design.duplicate())
	check(desk.design.find_person(me) >= 0, "a new rocket has him on board again")

	# Copies have no people, files neither, and hurt people disappear.
	var quarters := desk.design.find_person(me)
	desk.copy(quarters)
	check(desk.held.get_people().is_empty(), "nobody is copied")
	desk.drop()
	desk.design.title = "Test rocket 8"
	check_equal(desk.design.save(), OK, "saved")
	check(VesselDesign.load_file(VesselDesign.path_of("Test rocket 8")).get_people().is_empty(), "without people")
	DirAccess.remove_absolute(VesselDesign.path_of("Test rocket 8"))
	game.agency.hurt("Maya")
	screen._show_category(BuildScreen.PEOPLE)
	check(not "Maya" in listed.call() and listed.call().size() == 6, "whoever is hurt is not in the list")

	# More than can land.
	for who: String in ["Edwin", "Ravi"]:
		desk.design.seat(who, quarters)
	check(screen.facts.get_goals().any(func(goal: Array) -> bool: return "only 3 can land" in goal[0] and not goal[1]), "four on board, three can land")

	# The date of the flight goes along.
	screen.open_planner()
	check(hangar.planner.visible, "the planner opens in the hall")
	hangar.planner._describe()
	check(me in hangar.planner._facts.text and "To leave" in hangar.planner._facts.text, hangar.planner._facts.text)
	hangar.planner._on_go()
	check_equal(desk.design.wish.size(), 2, "a date")
	var date: float = desk.design.wish[0]
	var on_board := desk.design.get_people()
	hangar._on_launch()
	var vessel: Vessel = game.vessel
	check_equal(vessel.get_people().size(), 4, "everybody is on the launch pad")
	for who in on_board:
		check(who in vessel.crew, "%s is there" % who)
	check(vessel.is_sheltered(me) and not vessel.is_sheltered("Ada"), "each in his place")
	check(game.pilot.active and game._person == me, "the player is still himself")
	check_near(vessel.wish[0], date, 1.0, "and the ship knows the date")
	check(game.design.get_people().is_empty(), "the next rocket is empty again")
	game.free()
	tree.root.size = before_
	Actions.activate(Actions.Set.MAP)


func test_wing_patterns_and_bounds() -> void:
	for id: StringName in [&"wing_rectangular", &"wing_tapered", &"wing_delta", &"wing_swept"]:
		var base := PartCatalogue.get_info(id)
		check(base.category == RocketPart.Category.AIR and base.goes_on_walls and base.fins, "catalogue: " + id)
		var info := base.resized({"span": 4.0, "chord": 2.0, "tip": 1.0, "clip": 0.0, "sweep": 0.0})
		var expected: float = [8.0, 6.0, 4.0, 6.0][info.pattern]
		check_near(info.area, expected, 0.0001, "planform area")
		var mass_per_area := 15.3 if id == &"wing_swept" else 18.0
		check_near(info.dry_mass, mass_per_area * expected, 0.001, "mass follows area and profile")
		var wing := PartCatalogue.make(id) as WingPart
		wing.configure(info.wing)
		var hull := (wing.get_node("Collision") as CollisionShape3D).shape as ConvexPolygonShape3D
		check_equal(hull.points, info.wing_points, "collision uses the generator vertices")
		var skin := (wing.get_node("Model") as MeshInstance3D).mesh
		check(skin.get_faces().size() > 100, "visible skin and wind triangles")
		check_near(skin.get_aabb().size.x, 4, 0.001, "rendered span")
		if id == &"wing_swept":
			wing.configure({"span": 4.0, "chord": 2.0, "tip": 1.0, "sweep": -20.0})
			check_near(wing.settings.sweep, -20.0, 0.001, "forward leading edge sweep")
			var front := -INF
			for point in wing.points:
				if point.x > 3.99:
					front = maxf(front, point.y)
			check_near(front, 1.0 - 4.0 * tan(deg_to_rad(-20.0)), 0.001, "sweep at leading edge")
		if id == &"wing_delta":
			check_equal(wing.points.size(), 25, "pointed tip")
			wing.configure({"span": 4.0, "chord": 2.0, "clip": 25.0})
			check_near(wing.area, 5, 0.001, "clipped delta")
			check_equal(wing.points.size(), 48, "clipped tip has a full section")
		if id == &"wing_rectangular":
			check(not info.wing.has("tip") and not info.wing.has("sweep"), "rectangle stays rectangular")
		var bad := base.resized({"span": -5.0, "chord": 0.5, "tip": 12.0, "thickness": "invalid"})
		check(bad.area > 0 and bad.wing.span == 0.5 and bad.wing.thickness == base.wing.thickness, "bound unsafe inputs")
		check(bad.wing.get("tip", 0.0) <= bad.wing.chord, "tip no wider than root")
		wing.free()


func test_wing_hangar_to_flight() -> void:
	var hall := Hangar.new()
	tree.root.add_child(hall)
	var design := VesselDesign.new()
	design.add(&"capsule", -1, Transform3D.IDENTITY)
	var tank := design.attach(&"tank_large", &"Top", 0, &"Bottom")
	design.attach(&"engine_large", &"Top", tank, &"Bottom")
	design.order_stages()
	hall.open(design)
	var desk := hall.desk
	var screen := hall.screen
	var mass := screen.facts.mass
	var price := screen.facts.price
	screen._show_category(RocketPart.Category.AIR)
	check(screen._cards.has(&"wing_tapered"), "a card in Air")
	desk.symmetry = 2
	desk.take_new(&"wing_tapered")
	check(screen._wing.visible, "settings visible when picked up")
	var fields := screen._wing_fields
	fields.span.value = 5.0
	fields.chord.value = 2.0
	fields.tip.value = 1.0
	fields.dihedral.value = 8.0
	fields.incidence.value = 3.0
	check_near(desk.held.parts[0].get_info().area, 7.5, 0.001, "settings changed the hand")
	desk.put_on_wall(tank, 0.0, 2.0, 0.9)
	check_equal(desk.get_problem(), "", "space for both wings")
	desk._show_ghosts(Vector2.ZERO)
	check_equal(desk._ghosts.size(), 2, "two previews")
	check(desk.place(), "place the wings")
	check(not screen._wing.visible, "back to catalogue")
	check_equal(desk.design.parts.size(), 5, "both placed")
	check_near(screen.facts.mass, mass + 270.0, 0.01, "both wings weighed")
	check_near(screen.facts.price, price + 406.0, 0.01, "both wings priced")
	var a := desk.nodes[3].describe(desk.design.parts[3].at)
	var b := desk.nodes[4].describe(desk.design.parts[4].at)
	check_near(a.center.x, -b.center.x, 0.001, "lateral balance")
	check(a.center.z > 0.2 and b.center.z > 0.2, "tips rise on both wings")
	check(a.fins[0].normal.y < 0.0 and b.fins[0].normal.y < 0.0, "positive incidence both sides")
	check_near(a.fins[0].normal.x, -b.fins[0].normal.x, 0.0001, "mirrored lift")
	check_near(a.fins[0].area, 7.5, 0.001, "area for the core")
	var saved := JSON.stringify(desk.design.to_dictionary())
	desk.pick(4)
	screen._wing_fields.span.value = 3.0
	desk._show_ghosts(Vector2.ZERO, true)
	check_equal(desk._ghosts.size(), 2, "edit previews the original pair")
	check(desk.get_targets().is_empty(), "preview does not place")
	desk.apply_wing()
	check_near(desk.design.parts[3].get_info().wing.span, 3.0, 0.001, "both changed in place")
	check_near(screen.facts.mass, mass + 162.0, 0.01, "balance updates immediately")
	desk.undo()
	check_equal(JSON.stringify(desk.design.to_dictionary()), saved, "undo whole edit")
	desk.redo()
	check_near(desk.design.parts[4].get_info().wing.span, 3.0, 0.001, "redo")
	desk.copy(3)
	check_near(desk.held.parts[0].get_info().wing.span, 3.0, 0.001, "copy dimensions")
	desk.put_on_wall(tank, 0.0, 2.0, 0.9)
	check(not desk.place(), "can't put wings through each other")
	desk.put_back()
	check_near(PartCatalogue.get_info(&"wing_tapered").wing.span, 4.0, 0.001, "catalogue unchanged")
	var again := VesselDesign.from_dictionary(JSON.parse_string(saved))
	check_equal(JSON.stringify(again.to_dictionary()), saved, "JSON round trip")
	var ship := again.build()
	tree.root.add_child(ship)
	check_near(ship.core.get_mass(), mass + 270.0, 0.01, "flight and hangar agree")
	check_near(ship.core.get_center_of_mass().x, 0.0, 0.001, "balanced in flight")
	check(ship.get_part(again.parts[3].name) is WingPart, "wing found on flight vessel")
	var restored := VesselDesign.from_vessel(ship)
	check_equal(restored.parts[4].get_info().wing, again.parts[4].get_info().wing, "scene round trip")
	for wait in 180:
		if ship.core.is_shape_ready():
			break
		await tree.process_frame
	check(is_finite(ship.core.get_air_center()), "wind table ready")
	ship.free()
	hall.close()
	hall.free()
	Actions.activate(Actions.Set.MAP)


func _airframe() -> VesselDesign:
	var design := VesselDesign.new()
	design.add(&"capsule", -1, Transform3D.IDENTITY)
	design.attach(&"tank_large", &"Top", 0, &"Bottom")
	design.attach(&"engine_large", &"Top", 1, &"Bottom")
	design.order_stages()
	return design


func test_wing_controls_and_wind_tunnel() -> void:
	var hall := Hangar.new()
	tree.root.add_child(hall)
	hall.open(_airframe())
	var desk := hall.desk
	var screen := hall.screen
	desk.toggle_layout()
	desk.take_new(&"wing_tapered")
	screen._wing_tab(true)
	screen._wing_role.item_selected.emit(1)
	screen._wing_fields.depth.value = 30
	screen._wing_fields.start.value = 40
	screen._wing_fields.travel.value = 12
	desk.put_on_wall(1, PI / 12, 2.9, 0.9)
	check(desk.place(), "mirrored hinged pair")
	var saved := JSON.stringify(desk.design.to_dictionary())
	var copy := VesselDesign.from_dictionary(JSON.parse_string(saved))
	check_equal(JSON.stringify(copy.to_dictionary()), saved, "control dimensions and handedness saved")
	for k in [3, 4]:
		var wing := desk.nodes[k] as WingPart
		var data := wing.describe(desk.design.parts[k].at)
		check_equal(data.fins.size(), 2, "fixed and moving panels")
		check_near(data.fins[0].area + data.fins[1].area, wing.area, 0.00001, "no extra area")
		var center: Vector3 = (data.fins[0].at * data.fins[0].area + data.fins[1].at * data.fins[1].area) / wing.area
		check(center.is_equal_approx(data.center), "centroid preserved")
		check(wing.flap != null and wing.settings.role == 1, "both have ailerons")
		check_near(wing.settings.depth, 30.0, 0.001, "custom depth")
	check(screen._tunnel.visible, "horizontal view has a tunnel")
	# Wait for the real table, not a fabricated stability value.
	screen.facts.core.is_shape_ready()
	screen._test_stick(1)
	var roll: Dictionary = screen.aircraft
	check(roll.response.y > 100, "roll authority from wings alone")
	check(is_finite(roll.neutral), "pitch neutral point")
	var a := desk.nodes[3] as WingPart
	var b := desk.nodes[4] as WingPart
	check_near(absf(roll.angles[a.name]), deg_to_rad(12), 0.00001, "custom travel")
	check_near(roll.angles[a.name], -roll.angles[b.name], 0.00001, "opposite ailerons")
	check(not a.flap.transform.is_equal_approx(Transform3D.IDENTITY), "moving skin")
	check((a.flap.transform * a.hinge).is_equal_approx(a.hinge), "rotation fixes hinge")
	screen._test_stick(0)
	check(screen.aircraft.response.length() < 0.001, "rocket wheel excluded, ailerons ignore pitch")
	screen._test_stick(-1)
	check(a.flap.transform.is_equal_approx(Transform3D.IDENTITY), "release to rest")
	screen._fuel.value = 0
	check(absf(screen.aircraft.center.y - roll.center.y) > 0.01, "empty tanks move balance")
	check(screen.facts.core.get_center_of_mass().is_equal_approx(roll.center), "real fuel unchanged")
	desk.pick(4)
	check(not screen._tunnel.visible, "no readings for a partial assembly while editing")
	screen._select_role(4)
	screen._wing_fields.trim.value = 16
	desk.apply_wing()
	check_near(desk.design.parts[3].get_info().wing.trim, 12, 0.001, "trim limited to travel")
	check_equal(desk.design.parts[4].get_info().wing.role, 4, "switch both to elevons")
	desk.undo()
	check_equal(JSON.stringify(desk.design.to_dictionary()), saved, "undo restores whole control group")
	desk.toggle_layout()
	check(not screen._tunnel.visible, "upright uses rocket balance")
	hall.close()
	hall.free()
	Actions.activate(Actions.Set.MAP)


func test_wing_pitch_authority_with_fuel_burn() -> void:
	var design := VesselDesign.new()
	design.add(&"capsule", -1, Transform3D.IDENTITY)
	design.attach(&"chute", &"Bottom", 0, &"Top")
	var shield := design.attach(&"heat_shield", &"Top", 0, &"Bottom")
	var ring := design.attach(&"decoupler", &"Top", shield, &"Bottom")
	var tank := design.attach(&"tank_large", &"Top", ring, &"Bottom")
	design.attach(&"engine_large", &"Top", tank, &"Bottom")
	design.order_stages()
	var hall := Hangar.new()
	tree.root.add_child(hall)
	hall.open(design)
	var desk := hall.desk
	var screen := hall.screen
	desk.toggle_layout()
	desk.take_new(&"wing_tapered")
	desk.resize_wing({"chord": 2, "sweep": 18, "dihedral": 5, "incidence": 2, "role": 1, "start": 50, "depth": 32})
	desk.put_on_wall(tank, PI / 12, 3.1, 0.9)
	check(desk.place(), "main wings")
	desk.take_new(&"wing_rectangular")
	desk.resize_wing({"span": 1.55, "chord": 0.85, "role": 2, "start": 8, "depth": 32})
	desk.put_on_wall(tank, 0, 0.5, 0.9)
	check(desk.place(), "horizontal tail")
	desk.take_new(&"wing_delta")
	desk.resize_wing({"span": 1.55, "chord": 1.65, "clip": 25, "role": 3, "start": 8, "depth": 32})
	desk.put_on_wall(tank, PI / 2, 0.85, 0.9)
	check(desk.place(), "vertical tail")
	screen.facts.core.is_shape_ready()
	screen._test_stick(0)
	var full := screen.aircraft
	check_equal(full.angles.size(), 5, "two pairs and a single rudder")
	check(full.response.x > 100 and full.can_balance, "elevators can balance at full fuel")
	check(full.center.y > full.neutral, "stable pitch")
	check(full.sideslip.y < 0 and full.sideslip.z < 0, "restoring roll and yaw")
	screen._test_stick(2)
	check(screen.aircraft.response.z > 100, "rudder yaw authority")
	screen._test_stick(-1)
	screen._fuel.value = 10
	var low := screen.aircraft
	check(low.center.y > low.neutral and not low.can_balance, "still stable but out of elevator authority at low fuel")
	hall.close()
	hall.free()
	Actions.activate(Actions.Set.MAP)


func test_horizontal_hangar_and_handles() -> void:
	var hall := Hangar.new()
	tree.root.add_child(hall)
	hall.open(_airframe())
	var desk := hall.desk
	var old := desk.design.to_dictionary()
	var key := Actions.text_to_event("key:H") as InputEventKey
	key.pressed = true
	desk._unhandled_input(key)
	check(desk.design.horizontal and desk.mirror and hall.camera.horizontal, "horizontal defaults to mirror")
	check_equal(desk.design.to_dictionary().parts, old.parts, "vehicle axes untouched")
	check(not hall._cable.visible and desk._shown.basis.y == Vector3.FORWARD, "nose towards door")
	check(hall.screen._view_hint.text.contains("Nose / tail"), "help changes with layout")
	hall.camera.pan(1.5)
	check_near(hall.camera._wanted_center.z, -1.5, 0.001, "pan along fuselage")
	hall._frame_rocket()
	desk.take_new(&"wing_tapered")
	hall.screen._wing_fields.dihedral.value = 8.0
	hall.screen._wing_fields.incidence.value = 3.0
	desk.put_on_wall(1, PI / 12.0, 2.4, 0.9)
	check_equal(desk.get_problem(), "", "space for high mounts")
	check(desk.place(), "place reflected pair")
	var right := desk.design.parts[3]
	var left := desk.design.parts[4]
	check(right.mirror_pair and left.mirror_pair and right.twins == left.twins, "linked")
	check(right.at.origin.z > 0.1 and left.at.origin.z > 0.1, "same height instead of rotating by 180 degrees")
	check(left.at.is_equal_approx(VesselDesign.mirror_at(right.at)), "mirror transforms")
	var a := right.get_info().wing_points
	var b := left.get_info().wing_points
	for i in a.size():
		check((Basis.FLIP_X * (right.at * a[i])).distance_to(left.at * b[i]) < 0.00001, "same height across the span")
	var before := JSON.stringify(desk.design.to_dictionary())
	hall.camera._process(1.0)
	hall._process(0.0)
	check(hall._mass_mark.position.is_equal_approx(desk._shown.transform * hall.screen.facts.get_center_of_mass()), "mass marker uses the view")
	desk._handle_part = 3
	var handles := desk.wing_handles()
	check_equal(handles.size(), 4, "span, root, tip and sweep")
	var span := handles[0]
	desk._start_drag(span, span.pos)
	desk._drag_to(span.pos + span.vector)
	check_near((desk.nodes[4] as WingPart).settings.span, 5, 0.01, "paired preview")
	desk.finish_drag(false)
	check_equal(JSON.stringify(desk.design.to_dictionary()), before, "cancel without change")
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.position = span.pos
	press.pressed = true
	desk.get_mouse = func() -> Vector2: return press.position
	desk._unhandled_input(press)
	check(not desk._drag.is_empty(), "handle takes priority over picking up the wing")
	var release := press.duplicate() as InputEventMouseButton
	release.position = span.pos + span.vector
	release.pressed = false
	desk._input(release)
	check_near(desk.design.parts[4].get_info().wing.span, 5, 0.01, "drag committed to both")
	desk.undo()
	check_equal(JSON.stringify(desk.design.to_dictionary()), before, "undo drag in one step")
	desk.redo()
	desk.pick(4)
	check(desk.mirror, "taking a pair keeps mirror")
	desk.put_back()
	desk.take_new(&"fin")
	desk.put_on_wall(1, PI / 2, 0.12, 0.9)
	check_equal(desk.get_targets().size(), 1, "one centreline fin")
	desk.put_back()
	var restored := VesselDesign.from_dictionary(JSON.parse_string(before))
	desk.set_design(restored)
	check(desk.design.horizontal and desk.design.parts[3].mirror_pair, "restored view and group")
	var placed: Array = restored.to_dictionary().parts
	desk.toggle_layout()
	check(not desk.design.horizontal and desk._shown.basis == Basis.IDENTITY, "upright again")
	check_equal(desk.design.to_dictionary().parts, placed, "no axis change")
	hall.close()
	hall.free()
	Actions.activate(Actions.Set.MAP)


func test_horizontal_mirror_branches() -> void:
	var desk := BuildDesk.new()
	tree.root.add_child(desk)
	desk.set_design(_airframe())
	desk.toggle_layout()
	desk.take_new(&"side_decoupler")
	desk.put_on_wall(1, PI / 6, 1.6, 0.9)
	check(desk.place(), "two reflected decouplers")
	desk.take_new(&"tank_small")
	var point := desk._make_target(3, desk.design.parts[3].get_info().get_point(&"Side"), desk.held.parts[0].get_info(), PartCatalogue.get_info(&"tank_small").get_point(&"Side"))
	desk._targets = [point]
	desk._complete_point(point)
	check_equal(desk.get_targets().size(), 2, "one tank per mirrored parent")
	check_equal(desk._find_problem(), "", "clearance")
	check(desk.place(), "paired attachment")
	check(desk.design.find_loose().is_empty(), "both tank attachment points touch")
	desk.take_new(&"thruster")
	desk.put_on_wall(5, 0.43, 0.8, desk.design.parts[5].get_info().radius, true)
	check_equal(desk.get_targets().size(), 2, "do not mirror twice")
	check(desk.place(), "asymmetric descendants")
	desk.pick(3)
	check_equal(desk.held.parts.size(), 3, "whole subtree in hand")
	desk.put_on_wall(1, 0.0, 1.8, 0.9)
	desk._show_ghosts(Vector2.ZERO)
	check(desk.place(), "reposition both subtrees")
	for i in range(3, 6):
		var first := desk.design.parts[i]
		var second := desk.design.parts[i + 3]
		check(second.at.is_equal_approx(VesselDesign.mirror_at(first.at)), "reflected descendant")
		check_near(second.at.basis.determinant(), 1, 0.0001, "right-handed frame")
		check(first.twins == second.twins and first.mirror_pair, "paired descendant")
		check(second.reflected != first.reflected, "opposite skins")
	var source := (desk.nodes[5].get_node("Model") as MeshInstance3D).mesh.get_faces()
	var flipped := (desk.nodes[8].get_node("Model") as MeshInstance3D).mesh.get_faces()
	check_equal(source.size(), flipped.size(), "same triangle count")
	for corner in 3:
		var original := desk.design.parts[5].at * source[corner]
		var opposite := desk.design.parts[8].at * flipped[(3 - corner) % 3]
		check(opposite.distance_to(Basis.FLIP_X * original) < 0.0001, "reflected mesh reverses winding")
	var left := desk.nodes[8].describe(desk.design.parts[8].at)
	var right := desk.nodes[5].describe(desk.design.parts[5].at)
	for k in right.jets.size():
		check((Basis.FLIP_X * (right.jets[k].push as Vector3)).is_equal_approx(left.jets[k].push), "reflected jet push")
		check((Basis.FLIP_X * (right.jets[k].at as Vector3)).is_equal_approx(left.jets[k].at), "reflected jet location")
	var data := JSON.stringify(desk.design.to_dictionary())
	desk.remove_part(4)
	check_equal(desk.design.parts.size(), 5, "remove both tanks and thrusters")
	desk.undo()
	check_equal(JSON.stringify(desk.design.to_dictionary()), data, "restore branch links and handedness")
	desk.free()


## A11.1: saved aircraft keep their integral scoops. New body and wall parts
## must reproduce the same installation without sharing collision ownership.
func test_modular_intake_parts() -> void:
	var legacy := PartCatalogue.make(&"jet_fuselage")
	var clean := PartCatalogue.make(&"jet_fuselage_clean")
	var body := PartCatalogue.get_info(&"jet_fuselage_clean")
	var side := PartCatalogue.get_info(&"intake_side")
	check(body.has_walls and body.fuel == 650.0 and body.dry_mass == 245.0, "clean tank")
	check(body.height == 5.6 and body.radius == 0.6, "unchanged body envelope")
	check(side.goes_on_walls and side.points.is_empty() and side.dry_mass == 15.0, "SI-1 wall only")
	check_equal(body.dry_mass + 2 * side.dry_mass, legacy.dry_mass, "pair restores dry mass")
	check_equal(body.price + 2 * side.price, legacy.price, "pair restores cost")
	for socket in ["Top", "Bottom"]:
		check(clean.get_node(socket).transform == legacy.get_node(socket).transform, socket + " unchanged")
	check_equal(legacy.get_own("CollisionShape3D").size(), 3, "old body retains both scoop hulls")
	check_equal(clean.get_own("CollisionShape3D").size(), 1, "no invisible scoop hulls")
	var cylinder: CylinderShape3D = clean.get_node("Collision").shape
	check_near(cylinder.radius, body.radius, 0.00001, "clean collision radius")
	check_near(cylinder.height, body.height, 0.00001, "clean collision length")
	var skin := clean.wind_faces_of(clean.get_node("Model"))
	var original := legacy.wind_faces_of(legacy.get_node("Model"))
	check(not skin.is_empty() and original.size() > skin.size(), "wind mesh omits both scoops")
	var extent := 0.0
	for point in skin:
		extent = maxf(extent, Vector2(point.x, point.z).length())
	# Compare the mesh with the original cylinder at render precision,
	# excluding its appended scoops, and check the nominal radius separately.
	var cylinder_error := 0.0
	for i in skin.size():
		cylinder_error = maxf(cylinder_error, skin[i].distance_to(original[i]))
	print("A11.1 clean radius %.8f m, max difference from legacy cylinder %.8f m" % [extent, cylinder_error])
	check_near(cylinder_error, 0.0, 0.00001, "unchanged original cylindrical wind surface")
	check_near(extent, body.radius, 0.0001, "nothing outside the cylinder")
	clean.free()
	legacy.free()


## A11.8: single centreline mounts and linked side pairs use the same part.
func test_heavy_scoop_geometry() -> void:
	var info := PartCatalogue.get_info(&"intake_heavy")
	check(info.category == RocketPart.Category.ENGINES and info.goes_on_walls, "SI-4 wall entry")
	check(info.points.is_empty() and not info.dual_mount(), "no axial sockets")
	var small := PartCatalogue.get_info(&"intake_side")
	check_equal(info.dry_mass, 2 * small.dry_mass, "mass of two SI-1s")
	check_equal(info.price, 2 * small.price, "price of two SI-1s")
	var scoop := PartCatalogue.make(info.id)
	var model: MeshInstance3D = scoop.get_node("Model")
	var bounds := model.get_aabb()
	check_near(bounds.size.y, info.height, 0.001, "fairing length")
	check_near(bounds.size.z, 2.0 * info.radius, 0.001, "lip width")
	var hull: ConvexPolygonShape3D = scoop.get_node("Collision").shape
	var gap := INF
	var seat := INF
	var chin := 0.0
	for p in hull.points:
		var offset := Vector2(0.6 + info.wall_distance + p.x, p.z).length() - 0.6
		if p.y > 1.3:
			gap = minf(gap, offset)
		if p.y < 0.2:
			seat = minf(seat, offset)
		chin = maxf(chin, p.x + info.wall_distance)
	check(seat < 0.0, "aft saddle intersects the host skin")
	check_near(gap, 0.045, 0.001, "roof clears fuselage at the mouth")
	check_near(chin, 0.477, 0.001, "lower lip envelope")
	var arrays := model.mesh.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var finishes: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
	var throat := INF
	for i in vertices.size():
		if roundi(finishes[i].x) == 4: # Duct, not the outside fairing.
			throat = minf(throat, vertices[i].y)
	check(bounds.end.y - throat > 0.6, "deep recessed duct")
	scoop.free()


func test_heavy_scoop_mount() -> void:
	var desk := BuildDesk.new()
	tree.root.add_child(desk)
	var design := VesselDesign.new()
	design.horizontal = true
	design.add(&"jet_cockpit", -1, Transform3D.IDENTITY)
	var body := design.attach(&"jet_fuselage_clean", &"Top", 0, &"Bottom")
	design.put_around(&"nose_gear", 0, 1, -PI / 2, 1.05)
	var first := design.parts.size()
	for angle: float in [-PI / 2, PI / 2, 0.0]:
		desk.set_design(design.duplicate())
		desk.take_new(&"intake_heavy")
		desk.put_on_wall(body, angle, 3.95, 0.6)
		var count := 2 if angle == 0.0 else 1
		check_equal(desk.get_targets().size(), count, "no duplicate on the centreline")
		check_equal(desk.get_problem(), "", "clear of cockpit and nose gear")
		if not desk.place():
			check(false, "SI-4 placement")
			continue
		var saved := VesselDesign.from_dictionary(JSON.parse_string(JSON.stringify(desk.design.to_dictionary())))
		check_equal(saved.get_twins(first).size(), count, "saved mount count")
		check(saved.find_loose().is_empty() and saved.find_conflicts().is_empty(), "clean reload")
		var part := saved.parts[first]
		check(part.id == &"intake_heavy" and part.parent == body, "saved tank attachment")
		var at := saved.parts[body].at.affine_inverse() * part.at
		check(at.basis.y.is_equal_approx(Vector3.UP), "lip faces forward")
		check_near(at.origin.y, 3.95, 0.0001, "saved station")
		if count == 2:
			var peer := saved.parts[first + 1]
			check(peer.reflected and peer.at.is_equal_approx(VesselDesign.mirror_at(part.at)), "mirrored scoop")
		desk.remove_part(first)
		check_equal(desk.design.parts.size(), first, "remove scoop without removing host")
	desk.free()


func test_modular_intake_mount() -> void:
	var fleet: Array = JSON.parse_string(FileAccess.get_file_as_string("res://tests/a10_jets.json"))
	var design := VesselDesign.from_dictionary(fleet[0])
	var body := 1
	design.parts[body].id = &"jet_fuselage_clean"
	var desk := BuildDesk.new()
	tree.root.add_child(desk)
	desk.set_design(design)
	var first := design.parts.size()
	desk.take_new(&"intake_side")
	desk.put_on_wall(body, 0.0, 4.70, 0.6)
	check_equal(desk.get_problem(), "", "SI-1 clears cockpit and wing roots")
	if not desk.place():
		check(false, "SI-1 pair can be installed")
		desk.free()
		return
	var saved := VesselDesign.from_dictionary(JSON.parse_string(JSON.stringify(desk.design.to_dictionary())))
	check_equal(saved.get_twins(first).size(), 2, "linked pair survives reload")
	check(saved.find_loose().is_empty(), "sockets and wall attachments valid")
	var root := Node3D.new()
	var nodes := saved.build_parts(root)
	var legacy := PartCatalogue.make(&"jet_fuselage")
	for i in [first, first + 1]:
		var part := saved.parts[i]
		var scoop := nodes[i]
		check(part.id == &"intake_side" and part.parent == body, "separate child of tank")
		check(part.reflected == (i != first), "opposite handedness")
		var at := saved.parts[body].at.affine_inverse() * part.at
		var hull: ConvexPolygonShape3D = scoop.get_node("Collision").shape
		var old: ConvexPolygonShape3D = legacy.get_node("RightIntake" if i == first else "LeftIntake").shape
		check_equal(hull.points.size(), old.points.size(), "same contact samples")
		var error := 0.0
		for point in at * hull.points:
			var nearest := INF
			for target in old.points:
				nearest = minf(nearest, point.distance_to(target))
			error = maxf(error, nearest)
		check(error < 0.00001, "SI-1 matches original contact hull on each side")
		var faces: PackedVector3Array = scoop.get_node("Model").mesh.get_faces()
		var bounds := AABB(at * faces[0], Vector3.ZERO)
		for point in at * faces:
			bounds = bounds.expand(point)
		check_near(bounds.position.y, 4.70, 0.0001, "aft seam flush with mounting station")
		check(bounds.end.y > 5.55 and bounds.end.y < 5.6, "lip clears the cockpit")
	legacy.free()
	root.free()
	desk.remove_part(first)
	check_equal(desk.design.parts.size(), first, "remove both without removing body")
	desk.toggle_mirror()
	for angle in [0.0, PI]:
		desk.take_new(&"intake_side")
		desk.put_on_wall(body, angle, 4.70, 0.6)
		check(desk.place(), "place independently")
	desk.remove_part(first)
	check_equal(desk.design.parts.size(), first + 1, "remove only one unlinked scoop")
	check(desk.design.parts[-1].id == &"intake_side", "second scoop retained")
	desk.free()


## A10.1: the aircraft's forward axis is +Y. A rotated segment must not
## introduce a second twist at its aft socket or lose its clocking on reload.
func test_airbrake_segments() -> void:
	var masses := {1: 35.0, 2: 55.0, 4: 90.0}
	for count: int in masses:
		var id := StringName("airbrake_%d" % count)
		var info := PartCatalogue.get_info(id)
		check(info.category == RocketPart.Category.AIR and not info.has_walls, id + ": clear bays")
		check_near(info.dry_mass, masses[count], 0.001, id + ": dry mass")
		var design := VesselDesign.new()
		design.horizontal = true
		design.add(&"jet_cockpit", -1, Transform3D.IDENTITY)
		var body := design.attach(&"jet_fuselage", &"Top", 0, &"Bottom")
		var segment := design.attach(id, &"Top", body, &"Bottom", 0, PI / 4)
		var tail := design.attach(&"tail_cone", &"Top", segment, &"Bottom")
		var saved := VesselDesign.from_dictionary(JSON.parse_string(JSON.stringify(design.to_dictionary())))
		var mount := saved.parts[segment].at
		check(mount.basis.is_equal_approx(Basis(Vector3.UP, -PI / 4)), id + ": 45 degree mount")
		check(saved.parts[tail].at.basis.is_equal_approx(mount.basis), id + ": downstream alignment")
		check((mount * Vector3(0, 1.2, 0)).is_equal_approx(saved.parts[body].at.origin), id + ": forward fit")
		check((saved.parts[tail].at * Vector3(0, 1.2, 0)).is_equal_approx(mount.origin), id + ": rear fit")
		check(saved.find_conflicts().is_empty(), id + ": fits between fuselage and cone")
		var root := Node3D.new()
		var parts := saved.build_parts(root)
		var part := parts[segment]
		var shell: MeshInstance3D = part.get_node("Model")
		var wind := part.wind_faces_of(shell)
		check(not wind.is_empty() and shell.get_aabb().size.is_equal_approx(Vector3.ONE * 1.2), id + ": envelope")
		check_equal(part.bays.size(), count, id + ": panel count")
		for i in count:
			var bay: Node3D = part.bays[i]
			var angle := TAU * i / count + (PI / 2 if count == 2 else 0.0)
			check(bay.basis.z.is_equal_approx(Vector3.BACK.rotated(Vector3.UP, angle)), id + ": clocking")
		_check_airbrake_travel(part)
		part.pose_panels(1.0)
		for bay in part.bays:
			check_near(-rad_to_deg(bay.get_node("Panel").rotation.x), 65, 0.001, id + ": all open")
		check_equal(part.wind_faces_of(shell), wind, id + ": unchanged wind skin")
		for piece: MeshInstance3D in part.get_own("MeshInstance3D"):
			if piece != shell:
				check(part.wind_faces_of(piece).is_empty(), id + ": no moving parts in wind table")
		root.free()


func _check_airbrake_travel(part: RocketPart) -> void:
	# Bay-local checks apply to all clockings. Inside this 90 degree sector
	# the moving geometry cannot reach another bay, even on the quad.
	var bay: Node3D = part.bays[0]
	var panel: MeshInstance3D = bay.get_node("Panel")
	var ram: MeshInstance3D = bay.get_node("Barrel")
	var rod: MeshInstance3D = bay.get_node("Rod")
	var minimum := INF
	var overlap := INF
	var radius := 0.0
	for degree in range(66):
		part.pose_panels(degree / 65.0)
		var angle := -rad_to_deg(panel.rotation.x)
		check_near(angle, degree, 0.001, "panel travel")
		check((panel.transform * part.HINGE).is_equal_approx(part.HINGE), "fixed hinge")
		check((panel.transform * part.EYE).is_equal_approx(rod.position), "moving pin")
		var axis := rod.position - ram.position
		check(ram.position.is_equal_approx(part.BASE) and ram.basis.y.is_equal_approx(axis.normalized()), "barrel follows rod")
		overlap = minf(overlap, part.BARREL + part.ROD - axis.length())
		for piece: MeshInstance3D in [panel, ram, rod]:
			var vertices: PackedVector3Array = piece.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
			for p: Vector3 in piece.transform * vertices:
				minimum = minf(minimum, minf(p.y - part.AFT, part.FRONT - p.y))
				minimum = minf(minimum, minf(0.3 - absf(p.x), p.z - part.FLOOR_Z))
				if degree == 0:
					radius = maxf(radius, Vector2(p.x, p.z).length())
	check_near(radius, 0.6, 0.0001, "flush when shut")
	check(minimum > 0.0, "clear of bay edges and floor: %.4f m" % minimum)
	check(overlap > 0.02, "piston remains engaged")
	part.pose_panels(0.0)
	check(panel.transform.is_equal_approx(Transform3D.IDENTITY), "returns flush")


func test_brake_chute_housings() -> void:
	var pod := PartCatalogue.get_info(&"brake_chute_pod")
	var tail := PartCatalogue.get_info(&"brake_chute_tail")
	var plain := PartCatalogue.get_info(&"tail_cone")
	check(pod.goes_on_walls and pod.points.is_empty(), "pod needs no stack socket")
	check_near(pod.dry_mass, 25.0, 0.001, "pod mass")
	check_near(tail.dry_mass, 50.0, 0.001, "whole cone mass")
	check(not tail.goes_on_walls and tail.points == plain.points, "same axial socket as plain cone")
	check(not pod.chute and not tail.chute, "not staged recovery parachutes")
	for info: PartInfo in [pod, tail]:
		var part := PartCatalogue.make(info.id)
		var model: MeshInstance3D = part.get_node("Model")
		var hatch: MeshInstance3D = part.get_node("Hatch")
		var contact: CollisionShape3D = part.get_node("Collision")
		var size := model.get_aabb().size
		check_near(size.y, 0.9 if info == pod else 1.2, 0.0001, "housing length")
		check_near(size.z, 0.32 if info == pod else 1.2, 0.0001, "housing diameter")
		check(hatch.mesh != null and hatch.position == model.position, "separate coaxial hatch")
		check(contact.shape is ConvexPolygonShape3D and contact.position == model.position, "aligned hull")
		check_near(part.describe(Transform3D.IDENTITY).center.x, model.position.x, 0.0001, "radial mass offset")
		part.free()


## A11.5: exercise the actual stock blueprints, including mirror links after save/load.
func test_stock_intake_fit() -> void:
	var references: Array = JSON.parse_string(FileAccess.get_file_as_string("res://tests/a10_jets.json"))
	for data: Dictionary in references:
		var title := StringName(data.title)
		var single := title == &"Peregrine"
		var stock := ReadyMade.get_design(title)
		var design := VesselDesign.from_dictionary(JSON.parse_string(JSON.stringify(stock.to_dictionary())))
		var old := VesselDesign.from_dictionary(data)
		check_equal(old.parts[1].id, &"jet_fuselage", title + ": A10 blueprint preserved")
		for legacy in [ReadyMade.get_design(title, false), ReadyMade.get_design(title, true, false)]:
			check_equal(legacy.parts[1].id, &"jet_fuselage", title + ": legacy part identity")
		check_equal(design.parts[1].id, &"jet_fuselage_clean", title + ": clean tank")
		check(design.find_loose().is_empty() and design.find_conflicts().is_empty(), title + ": fits after reload")
		var root := Node3D.new()
		var parts := design.build_parts(root)
		var facts := RocketFacts.new()
		facts.read(design, parts)
		check(facts.is_ready(), title + ": ready to launch")
		var stage: Dictionary = facts.stages[0]
		check(not stage.integral_intakes and stage.air_supply == 1.0, title + ": full explicit supply")
		check_equal(stage.jet_count, 1 if single else 2, title + ": demand")
		check_equal(stage.intake_capacity, float(stage.jet_count), title + ": no surplus or shortfall")
		check_near(stage.thrust_ground, 40000 if single else 72000, 0.1, title + ": dry static thrust")
		check_near(stage.boosted.thrust_ground, 62000 if single else 111600, 0.1, title + ": boosted thrust")
		var old_root := Node3D.new()
		var prior := RocketFacts.new()
		prior.read(old, old.build_parts(old_root))
		check_near(prior.mass - facts.mass, 0 if single else 30, 0.01, title + ": mass change")
		old_root.free()
		var openings := facts.core.get_open_nacelles()
		var ducts: Array[int] = []
		for i in design.parts.size():
			var part := design.parts[i]
			if part.get_info().intake == 0:
				continue
			ducts.append(i)
			check_equal(part.id, &"intake_side" if single else &"intake_adjustable", title + ": intake type")
			check(openings.has(StringName(part.name)), title + ": duct open")
			var parent := design.parts[part.parent]
			if single:
				check(part.parent == 1 and part.mirror_pair, "linked scoop on tank")
				var local := parent.at.affine_inverse() * part.at
				check_near(local.origin.y, 4.70, 0.00001, "original scoop station")
			else:
				check(parent.id == &"turbojet" and openings.has(StringName(parent.name)), title + ": direct motor face")
		check_equal(ducts.size(), 2, title + ": two inlets only")
		var a := design.parts[ducts[0]]
		var b := design.parts[ducts[1]]
		check(a.reflected != b.reflected and b.at.is_equal_approx(VesselDesign.mirror_at(a.at)), title + ": mirrored")
		root.free()
	var skylark := ReadyMade.get_design(&"Skylark")
	check(not skylark.parts.any(func(p: VesselDesign.Part) -> bool: return p.get_info().intake > 0), "no jet intakes on Skylark")


## A11.10: check the actual chin installation, not the bare tank fixture.
func test_peregrine_mk_ii_fit() -> void:
	check(&"Peregrine Mk II" in ReadyMade.get_titles(), "listed beside Peregrine")
	var stock := ReadyMade.get_design(&"Peregrine Mk II")
	var design := VesselDesign.from_dictionary(JSON.parse_string(JSON.stringify(stock.to_dictionary())))
	var original := ReadyMade.get_design(&"Peregrine")
	var root := Node3D.new()
	var nodes := design.build_parts(root)
	var facts := RocketFacts.new()
	facts.read(design, nodes)
	check(facts.is_ready() and facts.get_mistake().is_empty(), "Mk II fits after reload")
	check_equal(design.get_price(), original.get_price(), "unchanged cost")
	check_near(facts.mass, 2443.49, 0.05, "unchanged full mass")
	check(facts.stages[0].air_supply == 1 and facts.stages[0].intake_capacity == 1, "one full unit")
	var ducts := design.parts.filter(func(p: VesselDesign.Part) -> bool: return p.get_info().intake > 0)
	check_equal(ducts.size(), 1, "no side intakes")
	var chin: VesselDesign.Part = ducts[0]
	check(chin.id == &"intake_heavy" and chin.parent == 1 and chin.twins == 0, "one independent SI-4")
	var index := design.parts.find(chin)
	var outline: PackedVector3Array = chin.at * nodes[index].get_node("Model").mesh.get_faces()
	var lip := -INF
	var bottom := INF
	for point in outline:
		lip = maxf(lip, point.y)
		bottom = minf(bottom, point.z)
	check_near(chin.at.origin.x, 0.0, 0.0001, "on centreline")
	var clearance := INF
	var nose_gap := INF
	var main_contact := Vector3.ZERO
	for i in nodes.size():
		var gear := nodes[i]
		if not gear.has_method("align_axle"):
			continue
		var hub: Vector3 = design.parts[i].at * gear.axle
		# A conservative level runway plane at the shortest fully compressed leg.
		clearance = minf(clearance, bottom - hub.z + gear.TYRE - gear.STROKE)
		if gear.nose:
			# Bound the rotating tyre and hub width at every steering angle.
			nose_gap = hub.y - Vector2(gear.TYRE, 0.10).length() - lip
		else:
			main_contact = hub - Vector3.BACK * (gear.TYRE - gear.STROKE)
	# Rotate the actual scoop around fully compressed mains. Positive pitch
	# raises the chin. The level check above also accounts for the nose gear.
	var flare := INF
	for degree in range(6):
		var gap := INF
		for point in outline:
			gap = minf(gap, (point - main_contact).rotated(Vector3.RIGHT, deg_to_rad(degree)).z)
		check(gap >= clearance - 0.001, "chin clears runway at %d degrees" % degree)
		flare = gap
	print("Mk II: %.3f m compressed clearance, %.3f m at 5 degrees, %.3f m nose wheel gap" % [clearance, flare, nose_gap])
	check(clearance > 0.20, "chin above compressed wheel plane")
	check(nose_gap > 0.5 and is_finite(nose_gap), "steered nose wheel ahead of scoop")
	root.free()


func test_stock_airbrake_fit() -> void:
	for title: StringName in [&"Peregrine", &"Peregrine Mk II", &"Raven", &"Raven Mk II"]:
		var design := ReadyMade.get_design(title)
		var root := Node3D.new()
		var parts := design.build_parts(root)
		var center := RocketFacts.new()
		center.read(design, parts)
		var body := StaticBody3D.new()
		var labels: Array[String] = []
		var segment: RocketPart
		var mount: Transform3D
		var ground := Vector3.ZERO
		var outlets: Array[Vector3] = []
		for i in parts.size():
			var part := parts[i]
			var at := design.parts[i].at
			if part.has_method("pose_panels"):
				segment = part
				mount = at
				continue
			if design.parts[i].id == &"main_gear":
				ground = at * part.axle - Vector3.BACK * (part.TYRE - part.STROKE)
			if design.parts[i].id in [&"brake_chute_pod", &"brake_chute_tail"]:
				outlets.append(at * part.get_node("Hatch").position)
			for shape: CollisionShape3D in part.get_own("CollisionShape3D"):
				var copy := CollisionShape3D.new()
				copy.shape = shape.shape
				copy.transform = at * part._relative(shape)
				body.add_child(copy)
				labels.append(part.name)
		tree.root.add_child(body)
		await tree.physics_frame
		var space := body.get_world_3d().direct_space_state
		check(segment.panel_count == (2 if title.begins_with("Peregrine") else 4), title + ": expected panel count")
		var clearance := INF
		var chute_clear := true
		var query := PhysicsShapeQueryParameters3D.new()
		var collisions := {}
		var panel: MeshInstance3D = segment.bays[0].get_node("Panel")
		query.shape = panel.mesh.create_convex_shape()
		var vertices: PackedVector3Array = panel.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		for angle in range(66):
			segment.pose_panels(angle / 65.0)
			for bay: Node3D in segment.bays:
				query.transform = mount * bay.transform * bay.get_node("Panel").transform
				for hit in space.intersect_shape(query):
					collisions[labels[hit.shape]] = angle
				# Full main strut compression at 5 degrees nose up. For the
				# shoulder pods, keep the panel below the entire aft corridor.
				for v: Vector3 in query.transform * vertices:
					clearance = minf(clearance, (v - ground).rotated(Vector3.RIGHT, deg_to_rad(5)).z)
					for outlet in outlets:
						if v.y <= outlet.y and v.z >= outlet.z - 0.12:
							chute_clear = false
		print("%s: %.2f kg, panel ground clearance %.3f m, contacts %s" % [title, center.mass, clearance, collisions])
		check(clearance > 0.0 and chute_clear, title + ": clear of runway and chute outlets")
		check(collisions.is_empty(), title + ": unobstructed sweep")
		check(center.get_mistake().is_empty(), title + ": ready")
		root.free()
		body.free()


func test_brake_chute_fit() -> void:
	for title: StringName in [&"Peregrine", &"Peregrine Mk II", &"Raven", &"Raven Mk II"]:
		var stock := ReadyMade.get_design(title)
		var design := VesselDesign.from_dictionary(JSON.parse_string(JSON.stringify(stock.to_dictionary())))
		var old := ReadyMade.get_design(title, false)
		var pods := title.begins_with("Peregrine")
		var mounts: Array[int] = []
		for index in design.parts.size():
			if design.parts[index].id in [&"brake_chute_pod", &"brake_chute_tail"]:
				mounts.append(index)
		check_equal(mounts.size(), 2 if pods else 1, title + ": stock packs after hangar reload")
		if pods:
			var right := design.parts[mounts[0]]
			var left := design.parts[mounts[1]]
			check_equal(design.get_twins(mounts[0]), mounts, "move or remove both pods together")
			check(right.mirror_pair and left.mirror_pair and not right.reflected and left.reflected, "linked by reflection")
			check(left.at.is_equal_approx(VesselDesign.mirror_at(right.at)), "symmetric about fuselage")
			var jacket := design.parts[right.parent]
			check(jacket.id == &"turbojet" and left.parent == right.parent, "both pods on the fixed jet jacket")
			var fin_index := design.parts.find_custom(func(p: VesselDesign.Part) -> bool:
				return p.get_info().wing.get("role") == 3)
			var fin := design.parts[fin_index]
			check(fin.parent == right.parent, "rudder on the same aft section")
			check_near((jacket.at.affine_inverse() * fin.at).origin.y, 1.35, 0.0001, "aft fin station")
			var at := VesselDesign.on_wall(jacket.at, deg_to_rad(60), 0.65, jacket.get_info().radius + 0.025)
			check(right.at.is_equal_approx(at), "right shoulder including 25 mm standoff")
			if title == &"Peregrine":
				old.put_around(&"brake_chute_pod", 1, 1, PI / 2, 0.25)
				check(not old.find_conflicts().is_empty(), "centreline pod fouls legacy fin")
		else:
			check(old.parts[2].id == &"tail_cone", "plain cone remains available")
			var cone := design.parts[mounts[0]]
			check(design.parts[cone.parent].id == &"airbrake_4" and cone.at.basis.is_equal_approx(old.parts[2].at.basis), title + ": upright tail behind quad")
			check(cone.parent_point == &"Bottom" and cone.point == &"Top", "same axial socket")
		var root := Node3D.new()
		var parts := design.build_parts(root)
		var facts := RocketFacts.new()
		facts.read(design, parts)
		check(facts.is_ready() and facts.get_mistake().is_empty(), "%s: %s" % [title, facts.get_mistake()])
		var plane := design.build()
		tree.root.add_child(plane)
		while not plane.core.is_shape_ready() or not facts.core.is_shape_ready():
			await tree.process_frame
		await tree.physics_frame
		check_near(plane.core.get_mass(), facts.mass, 0.01, title + ": hangar and flight mass")
		var exposed := plane.core.get_exposed_areas(Vector3.UP)
		for part in design.parts:
			if part.id == &"turbojet":
				check(plane.core.get_part_state(part.name).has_reheat, title + ": afterburner still connected")
		# Sweep the whole opening aft past the tail for every fitted hatch.
		var corridor := CylinderShape3D.new()
		corridor.radius = 0.12 if pods else 0.20
		corridor.height = 4.0
		var query := PhysicsShapeQueryParameters3D.new()
		query.shape = corridor
		var space := plane.get_world_3d().direct_space_state
		for index in mounts:
			var housing := design.parts[index]
			var outlet: Vector3 = housing.at * parts[index].get_node("Hatch").position
			check_equal(housing.id, &"brake_chute_pod" if pods else &"brake_chute_tail", title)
			check(housing.stage < 0 and design.parts[housing.parent].id == (&"turbojet" if pods else &"airbrake_4"), title + ": attached and unstaged")
			check(exposed.get(housing.name, 0.0) > 0.01, title + ": housing exposed from aft")
			query.transform = plane.global_transform * Transform3D(housing.at.basis, outlet - housing.at.basis.y * 2.04)
			check(space.intersect_shape(query).is_empty(), title + ": clear path aft of hatch")
			query.transform = plane.global_transform * Transform3D(housing.at.basis, outlet)
			check(not space.intersect_shape(query).is_empty(), title + ": query sees the closed housing")
		root.free()
		plane.free()


func test_modular_intake_feedback() -> void:
	var hall := Hangar.new()
	tree.root.add_child(hall)
	var fleet: Array = JSON.parse_string(FileAccess.get_file_as_string("res://tests/a10_jets.json"))
	var design := VesselDesign.from_dictionary(fleet[0])
	design.parts[1].id = &"jet_fuselage_clean"
	hall.open(design.duplicate())
	var screen := hall.screen
	for count in 3:
		if count > 0:
			design.put_around(&"intake_side" if count == 1 else &"intake_adjustable", 1, 1,
				0.0 if count == 1 else PI / 2, 4.70 if count == 1 else 4.50)
			hall.desk.set_design(design.duplicate())
		await tree.process_frame
		await tree.process_frame
		check_equal(screen._recovery_rows.size(), 1, "visible even without intakes")
		var row: Label = screen._recovery_rows.keys()[0]
		var stage: Dictionary = screen._recovery_rows[row]
		var dry: Label = screen._power_columns.keys()[0]
		check_equal(stage.jet_count, 1, "one running jet")
		check_equal(stage.intake_capacity, [0.0, 0.5, 1.5][count], "installed usable units")
		check_equal(stage.air_supply, count * 0.5, "supply capped at demand")
		check_equal(screen.facts.stages.is_empty(), count == 0, "display does not grant launch readiness")
		if count < 2:
			check(screen.facts.get_advice().contains("SI-1"), "actionable shortage advice")
		var slider: HSlider = screen._stages.find_children("*", "HSlider", true, false)[0]
		slider.value = 2.4
		if count == 0:
			check(dry.text.contains("No power") and not row.text.contains("cutoff"), "missing intake, not cutoff")
		elif count == 1:
			check(dry.text.contains("No power") and row.text.contains("cutoff"), "standard cutoff")
		else:
			check(row.text.contains("1.17×") and dry.text.begins_with("47.0 kN"), "mixed recovery at Mach 2.4")
			slider.value = 0.0
			check(row.text.contains("0.93×"), "static recovery restored")
	hall.close()
	hall.free()
	Actions.activate(Actions.Set.MAP)


func test_recessed_intake_mount() -> void:
	var design := ReadyMade.get_design(&"Peregrine")
	var side := design.parts.find_custom(func(p: VesselDesign.Part) -> bool: return p.id == &"intake_side")
	design.remove(design.get_twins(side))
	var desk := BuildDesk.new()
	tree.root.add_child(desk)
	desk.set_design(design)
	var first := design.parts.size()
	for angle in [30, -30]:
		desk.take_new(&"intake_recessed")
		desk.put_on_wall(1, deg_to_rad(angle), 4.60, 0.6)
		check_equal(desk.get_problem(), "", "SI-3 clears adjacent duct, cockpit and wing")
		if not desk.place():
			check(false, "SI-3 pair can be installed")
			desk.free()
			return
	var copy := VesselDesign.from_dictionary(JSON.parse_string(JSON.stringify(desk.design.to_dictionary())))
	desk.set_design(copy)
	check_equal(copy.parts.size(), first + 4, "two pairs survive blueprint reload")
	check(copy.find_loose().is_empty() and copy.find_conflicts().is_empty(), "valid duct attachments")
	var axis := copy.parts[1].at.affine_inverse()
	for i in range(first, first + 4):
		check_equal(copy.get_twins(i).size(), 2, "two independent mirror groups")
		var at := axis * copy.parts[i].at
		var hull: ConvexPolygonShape3D = desk.nodes[i].get_node("Collision").shape
		var depth := INF
		var rise := -INF
		for p: Vector3 in hull.points:
			var q := at * p
			var gap := Vector2(q.x, q.z).length() - 0.60
			depth = minf(depth, gap)
			rise = maxf(rise, gap)
		check_near(depth, -0.010, 0.001, "curved saddle seats on tank")
		check_near(rise, 0.074, 0.002, "shallow outer lip")
	desk.free()


func test_ramp_intake_preview() -> void:
	var hall := Hangar.new()
	tree.root.add_child(hall)
	var design := ReadyMade.get_design(&"Peregrine")
	var side := design.parts.find_custom(func(p: VesselDesign.Part) -> bool: return p.id == &"intake_side")
	design.remove(design.get_twins(side))
	hall.open(design)
	var desk := hall.desk
	var first := desk.design.parts.size()
	desk.take_new(&"intake_ramp")
	desk.put_on_wall(1, deg_to_rad(30), 4.40, 0.6)
	check_equal(desk.get_problem(), "", "SI-2 shoulders clear the wing roots")
	if not desk.place():
		check(false, "SI-2 pair can be installed")
	else:
		var saved := VesselDesign.from_dictionary(JSON.parse_string(JSON.stringify(desk.design.to_dictionary())))
		desk.set_design(saved)
		await tree.process_frame
		await tree.process_frame
		check_equal(saved.get_twins(first).size(), 2, "mirrored ramps survive reload")
		var screen := hall.screen
		check_equal(screen.facts.get_mistake(), "", "paired SI-2 installation ready")
		var stage: Dictionary = screen.facts.stages[0]
		check_equal(stage.intake_capacity, 1.0, "paired capacity")
		check_equal(stage.air_supply, 1.0, "static penalty is recovery, not starvation")
		check_near(stage.thrust_ground, 37600, 0.01, "ramp dry thrust")
		check_near(stage.boosted.thrust_ground, 58280, 0.01, "ramp boosted thrust")
		var slider: HSlider = screen._stages.find_children("*", "HSlider", true, false)[0]
		var dry: Label = screen._power_columns.keys()[0]
		for mach: float in [0.0, 1.0, 1.6, 2.2, 3.0, 0.0]:
			slider.value = mach
			for i in [first, first + 1]:
				var plate: MeshInstance3D = desk.nodes[i].get_node("Ramp")
				check_near(plate.rotation_degrees.z, 16.0 * smoothstep(1.0, 2.2, mach), 0.01, "ramp travel")
			check_equal(dry.text.contains("No power"), mach >= 3.0, "cutoff and restart")
	hall.close()
	hall.free()
	Actions.activate(Actions.Set.MAP)


func test_jet_intake_preview() -> void:
	var hall := Hangar.new()
	tree.root.add_child(hall)
	var plane := ReadyMade.get_design(&"Peregrine")
	# Replace the SI-1 pair rather than mixing it with the adjustable duct.
	plane.remove(plane.get_twins(plane.parts.find_custom(func(p: VesselDesign.Part) -> bool: return p.id == &"intake_side")))
	var intake := plane.put_around(&"intake_adjustable", 1, 1, PI / 2, 4.5)[0]
	plane.order_stages()
	hall.open(VesselDesign.from_dictionary(JSON.parse_string(JSON.stringify(plane.to_dictionary()))))
	var screen := hall.screen
	var desk := hall.desk
	check(desk.design.find_loose().is_empty(), "independent intake mounted on tank wall survives reload")
	check_equal(screen.facts.get_mistake(), "", "fits above the forward fuselage")
	var stage: Dictionary = screen.facts.stages[0]
	check_near(stage.thrust_ground, 36000, 0.01, "adjustable intake static penalty")
	check_near(stage.adjustable, 1, 0.001, "automatic bypass installed")
	var spike: MeshInstance3D = desk.nodes[intake].get_node("Spike")
	check_near(spike.position.y, 0, 0.001, "extended at rest")
	await tree.process_frame
	await tree.process_frame
	var sliders := screen._stages.find_children("*", "HSlider", true, false)
	check_equal(sliders.size(), 2, "Mach and altitude controls")
	var dry: Label = screen._power_columns.keys()[0]
	sliders[0].value = 2.2
	check_near(spike.position.y, -0.28, 0.001, "spike midway")
	sliders[0].value = 3.2
	check_near(spike.position.y, -0.56, 0.001, "spike fully aft")
	check(dry.text.begins_with("35.2 kN"), "supersonic bypass preview")
	sliders[1].value = 3.0
	check(dry.text.begins_with("12.1 kN"), "thin air reduces available power")
	sliders[0].value = 3.6
	check(dry.text.contains("No power"), "flameout at cutoff")
	check_near(screen.facts.stages[0].thrust_ground, 36000, 0.01, "static launch estimate unchanged")
	var pod := VesselDesign.new()
	pod.add(&"jet_fuselage", -1, Transform3D.IDENTITY)
	var motor := pod.put_around(&"turbojet", 0, 1, 0, 1.0)[0]
	var fixed := pod.attach(&"intake_fixed", &"Bottom", motor, &"Top")
	pod.order_stages()
	desk.set_design(pod)
	check_equal(screen.facts.get_mistake(), "", "direct nacelle mount")
	check_near(screen.facts.stages[0].thrust_ground, 38000, 0.01, "fixed cone supplies direct jet")
	desk.nodes[fixed].call(&"set_intake_mach", 2.8)
	check_near(desk.nodes[fixed].get_node("Spike").position.y, 0, 0.001, "fixed cone does not translate")
	check_near(screen._preview_mach, 0, 0.001, "new design starts at rest")
	hall.close()
	hall.free()
	Actions.activate(Actions.Set.MAP)


func test_hangar_static_power() -> void:
	var hall := Hangar.new()
	tree.root.add_child(hall)
	hall.open(ReadyMade.get_design(&"Peregrine"))
	var screen := hall.screen
	var mass := screen.facts.mass
	var columns := screen._power_columns.keys()
	check_equal(columns.size(), 2, "dry and boosted on the same stage")
	var dry: Label = columns[0]
	var boost: Label = columns[1]
	await tree.process_frame
	await tree.process_frame
	var scroll := screen._stages.get_parent() as ScrollContainer
	check(boost.get_global_rect().end.x <= scroll.get_global_rect().end.x, "boost figures fit the panel width without horizontal scrolling")
	check_equal(dry.text, "40.0 kN\n%.2f\n1.25 kg/s\n8 min 40 s" % (40000.0 / (mass * 9.81)), "dry at full tanks")
	check_equal(boost.text, "62.0 kN\n%.2f\n3.00 kg/s\n3 min 37 s" % (62000.0 / (mass * 9.81)), "boost at full tanks")
	screen._fuel.value = 50
	check_equal(dry.text, "40.0 kN\n%.2f\n1.25 kg/s\n4 min 20 s" % (40000.0 / ((mass - 325.0) * 9.81)), "dry at half tanks")
	check_equal(boost.text, "62.0 kN\n%.2f\n3.00 kg/s\n1 min 48 s" % (62000.0 / ((mass - 325.0) * 9.81)), "boost at half tanks")
	screen._fuel.value = 0
	check_equal(dry.text, "0.0 kN\n0.00\n0.00 kg/s\n0 s", "no thrust with empty tanks")
	check_equal(boost.text, dry.text, "no boost either")
	check_equal(screen.facts.core.get_mass(), mass, "preview does not drain tanks")
	check(not screen.facts.core.afterburner, "preview does not arm boost")
	hall.open(ReadyMade.get_design(&"Skylark"))
	check_equal(screen._power_columns.size(), 1, "single propeller column")
	hall.close()
	hall.free()
	Actions.activate(Actions.Set.MAP)


func test_jet_exhaust_socket() -> void:
	var hall := Hangar.new()
	tree.root.add_child(hall)
	hall.open(ReadyMade.get_design(&"Peregrine"))
	var desk := hall.desk
	var facts := hall.screen.facts
	check(facts.is_ready(), "stock jet ready")
	facts.core.is_shape_ready()
	for fuel in [1.0, 0.1]:
		var test := facts.core.test_aircraft(Vector3.RIGHT, fuel)
		check(test.center.y > test.neutral and test.can_balance, "stable and within elevator range")
	var nozzle := desk.design.parts.find_custom(func(p: VesselDesign.Part) -> bool: return p.id == &"afterburner")
	var motor := desk.design.parts[nozzle].parent
	desk.pick(nozzle)
	check_equal(desk.held.parts[0].id, &"afterburner", "separate extension")
	var points := desk._get_fitting_points()
	check(points.size() == 1 and points[0].parent == motor and points[0].name == &"Bottom", "only the jet exhaust")
	desk.drop()
	check(facts.is_ready() and not facts.core.get_part_state(&"Turbojet").has_reheat, "dry turbojet is usable")
	check_equal(hall.screen._power_columns.size(), 1, "no boost without extension")
	desk.take_new(&"tank_small")
	check(desk._get_fitting_points().is_empty(), "cannot block nozzle with a tank")
	desk.take_new(&"afterburner")
	_aim_somewhere(desk, RandomNumberGenerator.new()) # Only one valid location.
	check_equal(desk.get_problem(), "", "no conflicts behind nozzle")
	check(desk.place(), "refit from catalogue")
	check(facts.core.get_part_state(&"Turbojet").has_reheat and facts.stages.size() == 1, "one engine and one stage")
	check_equal(hall.screen._power_columns.size(), 2, "refitting the extension restores boost comparison")
	hall.close()
	hall.free()
	Actions.activate(Actions.Set.MAP)


func test_a71_planforms_and_profiles() -> void:
	var tested := 0
	for info in PartCatalogue.get_all():
		if info.wing.is_empty():
			continue
		var wing := PartCatalogue.make(info.id) as WingPart
		for profile in 3:
			var dims := {"profile": profile, "role": 4, "start": 5, "end": 97, "incidence": 4.5, "trim": 3}
			wing.configure(dims)
			var data := wing.describe(Transform3D.IDENTITY)
			var label := "%s profile %d" % [info.id, profile]
			var total := 0.0
			var moment := Vector3.ZERO
			for fin: Dictionary in data.fins:
				check(fin.area > 0 and fin.normal.is_normalized(), label + " valid panel")
				total += fin.area
				moment += fin.at * fin.area
			check_near(total, wing.area, 0.0001, label + " area conserved")
			check_near(total, info.area, 0.002, label + " equal developed area")
			check((moment / total).distance_to(data.center) < 0.0001, label + " first moment")
			check_equal(wing.hulls.size(), wing.get_own("CollisionShape3D").size(), label + " piecewise contact")
			check(wing.flap != null and wing.control_area > 0, label + " hinged")
			if profile:
				var sign_z := 1 if profile == 1 else -1
				check(wing.panels.front().normal.x * sign_z < 0 and wing.panels.back().normal.x * sign_z > 0, label + " opposite slopes")
				check(wing.span_point(0.32).z * sign_z > 0, label + " bend direction")
			var original := wing.points.duplicate()
			dims.port = true
			wing.configure(dims)
			var error := 0.0
			for i in original.size():
				error = maxf(error, original[i].distance_to(RocketPart.FLIP * wing.points[i]))
			check_near(error, 0.0, 0.0001, label + " mirrored skin")
			tested += 1
		wing.configure({"dihedral": 16})
		var triangles := 48 * wing.panels.size() + 44
		if wing.section(1.0).y == 0.0:
			triangles -= 46 # A pointed tip needs 24 side faces and no end cap.
		check_equal(wing.wind_faces.size(), triangles * 3, "only external faces on a tilted " + info.title)
		wing.configure({})
		if info.id == &"wing_elliptical":
			check_near(wing.area, PI * wing.settings.chord * wing.settings.span / 4.0, 0.02, "ellipse area")
		if info.id == &"wing_double_delta":
			var elbow := wing.section(0.4)
			var aft := lerpf(-wing.settings.chord * 0.5, wing.section(1).x, 0.4)
			check_near(elbow.x - elbow.y * 0.5, aft, 0.0001, "double delta has straight rear edge")
		if info.id == &"wing_ogival":
			check(wing.section(0.5).y < wing.settings.chord * 0.5, "curved leading edge")
		wing.free()
	check_equal(tested, 27, "nine plans with three vertical profiles")


func test_a71_editor() -> void:
	var hall := Hangar.new()
	tree.root.add_child(hall)
	hall.open(_airframe())
	var desk := hall.desk
	var screen := hall.screen
	desk.toggle_layout()
	screen._show_category(RocketPart.Category.AIR)
	desk.take_new(&"wing_cranked")
	screen._wing_tab(false, true)
	screen._wing_profile.item_selected.emit(2)
	screen._wing_fields.bend.value = 42
	screen._wing_fields.inner_angle.value = 14
	check(screen._wing_fields.bend.get_parent().visible, "bend controls shown")
	screen._wing_tab(false)
	screen._wing_fields.kink.value = 45
	screen._wing_fields.chord.value = 2.6
	screen._wing_tab(true)
	screen._wing_role.item_selected.emit(1)
	screen._wing_fields.start.value = 10
	desk.put_on_wall(1, 0, 3.7, 0.9)
	check(desk.place(), "place mirrored cranked pair")
	var saved := JSON.stringify(desk.design.to_dictionary())
	var copy := VesselDesign.from_dictionary(JSON.parse_string(saved))
	check_equal(JSON.stringify(copy.to_dictionary()), saved, "profiles and control settings round trip")
	var right := desk.nodes[3] as WingPart
	check_equal(right.settings.profile, 2, "inverted gull")
	check_equal(right.hinges.size(), 3, "control follows sweep and profile bends")
	screen.facts.core.is_shape_ready()
	screen._test_stick(1)
	var angles: PackedFloat64Array = screen.aircraft.angles[right.name]
	check_equal(angles.size(), right.hinges.size(), "all local hinge angles returned")
	for i in angles.size():
		var hinge := right.hinges[i]
		check(absf(angles[i]) > 0 and hinge.mesh.basis.is_equal_approx(Basis(hinge.axis, angles[i])), "visible hinge follows simulation")
	hall.camera._process(1.0)
	hall._process(0.0)
	desk._handle_part = 3
	var handles := desk.wing_handles().filter(func(h: Dictionary) -> bool: return h.key == "kink")
	check_equal(handles.size(), 1, "break handle available")
	var handle: Dictionary = handles[0]
	desk._start_drag(handle, handle.pos)
	desk._drag_to(handle.pos + handle.vector * 5)
	desk.finish_drag(true)
	check_near(desk.design.parts[4].get_info().wing.kink, 50.0, 0.01, "opposite break follows handle")
	desk.undo()
	check_equal(JSON.stringify(desk.design.to_dictionary()), saved, "undo mirrored break")
	hall.close()
	hall.free()
	Actions.activate(Actions.Set.MAP)


func test_a73_exposed_area_cache() -> void:
	var core := IgnVessel.new()
	core.set_parts([{"name": "Front"}, {"name": "Back"}, {"name": "Stowed"}])
	var faces := PackedVector3Array()
	for y: float in [-1.0, 1.0]:
		faces.append_array(PackedVector3Array([Vector3(-1, y, -1), Vector3(1, y, -1), Vector3(1, y, 1),
			Vector3(-1, y, -1), Vector3(1, y, 1), Vector3(-1, y, 1)]))
	core.set_shape(faces, false, {&"Front": 6, &"Back": 12})
	var original := core.get_exposed_areas(Vector3.UP)
	check_near(original.Front, 4.0, 0.001, "first surface owns all four square metres")
	check_equal(original.Back, 0.0, "no axial leakage")
	check_equal(original.Stowed, 0.0, "excluded parts have zero area")
	var copy := core.copy()
	core.set_shape(faces, false, {&"Back": 6, &"Front": 12})
	while not core.is_shape_ready():
		await tree.process_frame
	var swapped := core.get_exposed_areas(Vector3.UP)
	check_equal(swapped.Back, original.Front, "same triangles, different owner")
	check_equal(swapped.Front, 0.0, "old shape not reused")
	check_equal(copy.get_exposed_areas(Vector3.UP), original, "prediction copy keeps original owners")
	core.rename(&"Back", &"Shield")
	check_equal(core.get_exposed_areas(Vector3.UP).Shield, original.Front, "rename follows part index")
	core.set_shape(faces)
	check(core.get_exposed_areas(Vector3.UP).is_empty(), "no stale areas on an unlabelled shape")


func test_a73_shield_and_capsule() -> void:
	var design := VesselDesign.new()
	design.add(&"capsule", -1, Transform3D.IDENTITY)
	design.attach(&"heat_shield", &"Top", 0, &"Bottom")
	var hall := Hangar.new()
	tree.root.add_child(hall)
	hall.open(design)
	var core := hall.screen.facts.core
	var shield := design.parts[1].name
	var capsule := design.parts[0].name
	var protected := core.get_exposed_areas(Vector3.UP)
	var reversed := core.get_exposed_areas(Vector3.DOWN)
	var side := core.get_exposed_areas(Vector3.RIGHT)
	check(protected[shield] > 2.4 and protected[capsule] < 0.1, "correctly oriented shield covers the capsule")
	check(reversed[capsule] > 2.4 and reversed[shield] < 0.1, "reversed capsule takes direct flow")
	check(side[capsule] > 1.0 and side[shield] > 0.1, "side exposure reaches both parts")
	var ship := design.build()
	tree.root.add_child(ship)
	check_equal(ship.core.get_exposed_areas(Vector3.UP), protected, "same geometry in flight and hangar")
	ship.free()
	hall.desk.remove_part(1)
	var bare := hall.screen.facts.core.get_exposed_areas(Vector3.UP)
	check(not bare.has(shield) and bare[capsule] > 2.4, "removing shield restores exposure")
	hall.close()
	hall.free()
	Actions.activate(Actions.Set.MAP)


## The case is solid from the side, but the turbine face and exhaust are not plugs.
func test_nacelle_wind_geometry() -> void:
	for id: StringName in [&"turbojet", &"afterburner"]:
		var part := PartCatalogue.make(id)
		var model: MeshInstance3D = part.get_node("Model")
		var hull: CollisionShape3D = part.get_node("Collision")
		var visual := model.mesh.get_faces()
		var wind := part.wind_faces_of(model, true)
		check(part.wind_faces_of(model, false).size() > wind.size(), "unconnected part regains its front face")
		check_equal(part.wind_faces_of(model, true), wind, "closed and open assemblies do not share mutations")
		check(not wind.is_empty() and wind.size() < visual.size(), "%s has a separate jacket" % id)
		var closest := INF
		var plugs := 0
		for k in range(0, wind.size(), 3):
			var a := wind[k]
			var b := wind[k + 1]
			var c := wind[k + 2]
			closest = minf(closest, Vector2(a.x, a.z).length())
			if is_equal_approx(a.y, b.y) and is_equal_approx(b.y, c.y):
				plugs += 1
		check(closest > 0.45, "%s leaves the bore open" % id)
		check_equal(plugs, 0, "no flat end disks or annuli")
		check(model.mesh.get_faces() == visual and hull.shape is ConvexPolygonShape3D, "still drawn and solid")
		part.reflect_part()
		check_equal(part.wind_faces_of(model, true), Transform3D(RocketPart.FLIP, Vector3.ZERO) * wind, "mirrored aerodynamic skin")
		part.free()


func test_nacelle_thermal_geometry() -> void:
	for id: StringName in [&"intake_standard", &"intake_fixed", &"intake_adjustable", &"intake_side", &"intake_heavy", &"intake_ramp", &"intake_recessed"]:
		var part := PartCatalogue.make(id)
		var exterior := part.thermal_faces(true)
		check(not exterior.is_empty() and part.thermal_faces(false).is_empty(), "only open ducts need extra thermal faces")
		for model: MeshInstance3D in part.get_own("MeshInstance3D"):
			check(part.wind_faces_of(model, true).is_empty(), "no duplicate drag on the inlet or spike")
			check(not part.wind_faces_of(model, false).is_empty(), "closed inlet uses actual skin")
		part.call(&"set_intake_mach", 3.2)
		check_equal(part.thermal_faces(true), exterior, "preview Mach cannot alter the cached thermal envelope")
		part.reflect_part()
		check_equal(part.thermal_faces(true), Transform3D(RocketPart.FLIP, Vector3.ZERO) * exterior, "mirrored thermal skin")
		part.free()


func test_nacelle_hangar_matches_flight() -> void:
	var design := ReadyMade.get_design(&"Raven")
	var root := Node3D.new()
	var parts := design.build_parts(root)
	var facts := RocketFacts.new()
	facts.read(design, parts)
	var plane := design.build()
	tree.root.add_child(plane)
	while not facts.core.is_shape_ready() or not plane.core.is_shape_ready():
		await tree.process_frame
	for direction: Vector3 in [Vector3.DOWN, Vector3.UP, Vector3.RIGHT, Vector3.LEFT, Vector3(0.2, -1, 0).normalized()]:
		var expected := facts.core.get_exposed_areas(direction)
		var actual := plane.core.get_exposed_areas(direction)
		var motors := 0.0
		for part in design.parts:
			check_near(actual[part.name], expected[part.name], 0.01, "same exposure in hangar and flight")
			if part.id in [&"turbojet", &"afterburner"]:
				motors += actual[part.name]
			if part.id == &"intake_adjustable" and direction == Vector3.DOWN:
				check(actual[part.name] > 0.5, "the inlet receives frontal heat")
			if part.id == &"intake_adjustable" and direction == Vector3.UP:
				check_near(actual[part.name], 0.0, 0.01, "no backwards heating through the exhaust")
		if direction == Vector3.DOWN:
			check_near(motors, 0.0, 0.01, "duct shields both nacelles head-on")
		elif direction in [Vector3.LEFT, Vector3.RIGHT]:
			check(motors > 0.5, "housing still exposed to crossflow")
	plane.free()
	root.free()


func test_a73_aircraft_exposure() -> void:
	var design := ReadyMade.get_design(&"Raven Mk II")
	var plane := design.build()
	tree.root.add_child(plane)
	var deployed := plane.core.get_exposed_areas(Vector3.BACK)
	check_equal(deployed.size(), design.parts.size(), "one area per part, including exclusions")
	var mains: Array[float] = []
	for part in design.parts:
		if part.id == &"wing_cranked":
			mains.append(deployed[part.name])
		if part.id == &"intake_adjustable":
			check(deployed[part.name] > 0, "intake housing intercepts crossflow for heat only")
	check(mains[0] > 5 and absf(mains[0] - mains[1]) < 0.02, "mirrored wing exposure")
	plane.gear_up = true
	plane._update_shape()
	while not plane.core.is_shape_ready():
		await tree.process_frame
	var stowed := plane.core.get_exposed_areas(Vector3.BACK)
	for part in design.parts:
		if part.id in [&"nose_gear", &"main_gear"]:
			check(deployed[part.name] > 0 and stowed[part.name] == 0, "only deployed gear intercepts wind")
	plane.free()
