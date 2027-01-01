extends TestCase
## Menus, settings and save games, in the scene with which the game starts.

var scene: Node
var world: IgnWorldView
var player: Walker
var menu: GameMenu
var vessel: Vessel:
	get:
		return scene.vessel


func before() -> void:
	_clean()
	scene = preload("res://ignition.tscn").instantiate()
	world = scene.get_node("World")
	world.pixels_per_cell = 30.0
	player = scene.get_node("Player")
	tree.root.add_child(scene)
	menu = scene._menu


func after() -> void:
	Engine.time_scale = 1.0
	if player.is_active():
		player.leave()
	scene.free()
	_clean()
	Settings.load_file()
	Progress.start_new(Progress.SANDBOX)
	Actions.activate(Actions.Set.MAP)


func _clean() -> void:
	DirAccess.make_dir_recursive_absolute(Saves.folder)
	for save_name in Saves.get_names():
		Saves.delete(save_name)
	if FileAccess.file_exists(Settings.path):
		DirAccess.remove_absolute(Settings.path)
	Settings.load_file()


func _key(key: Key) -> void:
	for pressed: bool in [true, false]:
		var event := InputEventKey.new()
		event.physical_keycode = key
		event.keycode = key
		event.pressed = pressed
		tree.root.push_input(event)


func _click(text: String) -> void:
	for button: Button in menu.find_children("*", "Button", true, false):
		if button.text == text and button.is_visible_in_tree():
			check(not button.disabled, "'%s' can be clicked" % text)
			button.pressed.emit()
			return
	check(false, "there is a button '%s'" % text)


func _wait_until(condition: Callable, frames: int, what: String) -> void:
	for i in frames:
		if condition.call():
			break
		await tree.physics_frame
	check(condition.call(), what)


func test_from_the_main_menu_into_the_game_and_back() -> void:
	check(menu.visible and menu.is_main and not scene.is_playing, "begins with the main menu")
	check(not tree.paused, "the world lives behind it")
	check(world.get_sun_elevation() > 5.0 and world.get_sun_elevation() < 13.0, "early morning")
	_key(KEY_ESCAPE)
	check(menu.visible, "Escape does not close it")
	_click("New game")
	check(scene.is_playing and not menu.visible and player.is_active(), "on foot")
	check(world.get_sun_elevation() > 14.0, "later in the morning")

	_key(KEY_ESCAPE)
	check(menu.visible and not menu.is_main and tree.paused, "pause")
	_click("Settings")
	check(menu._settings.visible, "a page")
	_key(KEY_ESCAPE)
	check(not menu._settings.visible and menu.visible and tree.paused, "Escape goes back one page")
	_key(KEY_ESCAPE)
	check(not menu.visible and not tree.paused, "and then into the game")

	var place := world.get_place(player.global_position)
	_key(KEY_ESCAPE)
	_click("Main menu")
	check(menu.visible and menu.is_main and not tree.paused, "main menu again")
	check(not scene.is_playing and not player.is_active(), "nobody walks around")
	var infos := Saves.get_infos(&"flight")
	check_equal(infos.size(), 1, "saved by itself")
	check(infos[0]["automatic"] and infos[0]["title"].contains("Sparrow") and infos[0]["place"].contains("On foot"), "described: %s" % infos[0])
	_click("Continue")
	check(scene.is_playing and player.is_active() and not menu.visible, "goes on")
	check(world.get_place(player.global_position).distance_to(place) < 0.0005, "at the same place")


func test_prebuilt_vessels_start_and_reload() -> void:
	var properties := scene.get_property_list()
	check(properties.any(func(p: Dictionary) -> bool:
		return p.name == "prebuilt_vessels_enabled" and p.type == TYPE_BOOL and (p.usage & PROPERTY_USAGE_EDITOR) != 0), "boolean switch in the Inspector")
	check(properties.any(func(p: Dictionary) -> bool:
		return p.name == "Prebuilt Vessels" and p.hint_string == "prebuilt_vessels_"), "Inspector group and prefix")
	check(scene.prebuilt_vessels_enabled, "prebuilt vessels are enabled by default")
	_click("New game")
	scene.enter_hangar()
	var hall: Hangar = scene.hangar
	check_equal(hall.desk.design.title, "Sparrow", "default starting design")
	check_equal(scene._saves.save("original", null), OK, "save before changing the scene option")
	scene.prebuilt_vessels_enabled = false
	scene.show_main_menu()
	check(vessel.design.title == "Sparrow" and scene.fleet.is_on_pad(vessel), "the title still shows Sparrow")
	_click("New game")
	check(scene.design.is_empty() and scene.fleet.get_ships().is_empty(), "the title rocket stays behind")
	scene.enter_hangar()
	check(hall.desk.design.is_empty() and hall.screen._buttons[&"launch"].disabled, "start building from scratch")
	_key(KEY_ESCAPE)
	check(not menu._buttons.get_children().any(func(b: Button) -> bool: return b.text == "To the rocket on the launch pad"), "cannot relaunch an empty design")
	menu.close()
	_save_and_load()
	check(hall.desk.design.is_empty() and scene.design.is_empty(), "empty desk and launch history survive reload")
	scene.load_game("original")
	check_equal(hall.desk.design.title, "Sparrow", "an existing design is not removed")
	check(not scene.prebuilt_vessels_enabled and menu.can_return_to_pad.call(), "the save restores the rocket, not the scene option")


func test_prebuilt_vessels_menus() -> void:
	var hall: Hangar = scene.hangar
	var screen := hall.screen
	var library := screen._files
	var rockets := menu.rockets
	screen.vehicle_folder = "user://test/prebuilt/vehicles"
	screen.assembly_folder = "user://test/prebuilt/assemblies"
	rockets.vehicle_folder = screen.vehicle_folder
	for folder: String in [screen.vehicle_folder, screen.assembly_folder]:
		for label in VesselDesign.get_saved_titles(folder):
			DirAccess.remove_absolute(VesselDesign.path_of(label, folder))
	_click("New game")
	_key(KEY_ESCAPE)
	_click("Another rocket")
	check(rockets._list.get_child(0).text == "Ready-made" and rockets._list.get_child(1) is Button, "stock launch choices by default")
	menu.close()
	scene.enter_hangar()
	screen._open_files()
	check(library.tabs[0].visible and library.selected.title == "Sparrow", "stock fallback by default")
	library.hide()
	scene.prebuilt_vessels_enabled = false
	hall.desk.set_design(ReadyMade.get_design(&"Swift"))
	for populated in [false, true]:
		if populated:
			var copy := ReadyMade.get_design(&"Wren")
			check_equal(copy.save(screen.vehicle_folder), OK, "personal copy with a stock name")
			check_equal(copy.save_assembly("Lander", screen.assembly_folder), OK, "personal assembly")
		for action in [BuildScreen.FileAction.OPEN, BuildScreen.FileAction.MERGE, BuildScreen.FileAction.DOCK]:
			if action == BuildScreen.FileAction.DOCK:
				screen._open_payloads()
			else:
				screen._open_files(action)
			var merge: bool = action == BuildScreen.FileAction.MERGE
			var tab := library.tabs[2 if merge else 1]
			check(library.visible and not library.tabs[0].visible and tab.visible and tab.button_pressed, "visible personal tab for " + library.use.text)
			if populated:
				check_equal(library.selected.title, "Lander" if merge else "Wren", "personal selection for " + library.use.text)
			else:
				check(library.selected == null and library.use.disabled and library.rows.get_child_count() == 0, "no hidden fallback for " + library.use.text)
			library.hide()
		_key(KEY_ESCAPE)
		_click("Another rocket")
		check_equal(rockets._list.get_child(0).text, "Yours", "no stock launch section")
		var choices := rockets._list.find_children("*", "Button", false, false)
		check_equal(choices.size(), 1 if populated else 0, "only personal launch choices")
		menu.close()
	screen._open_files()
	library._accept()
	check_equal(hall.desk.design.title, "Wren", "can open a personal copy of a prebuilt vessel")
	scene.prebuilt_vessels_enabled = true
	screen._open_payloads()
	check(library.tabs[0].visible and library.tabs[0].button_pressed, "dock defaults to ready-made again")
	library.hide()
	DirAccess.remove_absolute(VesselDesign.path_of("Wren", screen.vehicle_folder))
	DirAccess.remove_absolute(VesselDesign.path_of("Lander", screen.assembly_folder))


func test_main_menu_after_a_crash() -> void:
	var camera: MenuView = scene._menu_view
	var site: Placed = scene.tower.get_parent()
	var title_height := camera.tall
	for craft: StringName in [&"Sparrow", &"Peregrine"]:
		_click("New game")
		scene.design = ReadyMade.get_design(craft)
		scene.start_again()
		# Far enough from the pad for the world origin to be at the crash site.
		world.place(&"home", 8.0, -177.0, 0.0)
		vessel.put(world.get_place_transform(8.0, -177.0, 3.0, 0.0))
		site.put_right()
		vessel._change_state(Vessel.State.TOUCHING)
		vessel.wakes.emit()
		vessel.destroy(80.0)
		check(scene._is_wrecked, "%s crashed" % craft)
		_key(KEY_ESCAPE)
		_click("Main menu")
		check(menu.is_main and camera.current, "back at the title screen")
		check_equal(scene.design.title, String(craft), "display rocket does not replace the player's design")
		check(not vessel.aircraft and scene.fleet.is_on_pad(vessel), "the title rocket is on the pad")
		var pad := world.get_place_transform(scene.PAD.x, scene.PAD.y, 0.0, 0.0)
		check(site.global_position.distance_to(pad.origin) < 0.1, "%s: pad is current before the first frame" % craft)
		check_near(camera.tall, title_height, 0.01, "%s: same framing as at startup" % craft)
		for step in 5:
			if step > 0:
				await tree.process_frame
				camera._process(MenuView.PERIOD / 4.0)
			var eye := camera.global_position
			var clearance := world.get_height_of(eye) - world.get_height_of(world.get_ground(eye))
			check(clearance > 0.5, "%s: camera %.2f m above terrain" % [craft, clearance])
			check(eye.distance_to(pad.origin) < 80.0, "%s: menu camera %.1f m from pad" % [craft, eye.distance_to(pad.origin)])
			check(camera.is_position_in_frustum(pad.origin + pad.basis.y * title_height * 0.5), "launch pad in view")


func test_saves_with_a_name() -> void:
	_click("New game")
	scene.start_again()
	_key(KEY_ESCAPE)
	_click("Save")
	check_equal(menu._saves._name.text, "Sparrow 1", "a name is suggested")
	menu._saves._name.text = "Before: the start?"
	_click("Save under this name")
	check(menu.visible and not menu._saves.visible and menu._note.text == "Saved.", "saved: " + menu._note.text)
	_click("Save")
	check_equal(menu._saves._name.text, "Sparrow 1", "still free")
	check_equal(menu._saves._list.get_child_count(), 1, "one line")
	# Only the second click overwrites.
	var card: Button = menu._saves._list.get_child(0).get_child(0)
	card.pressed.emit()
	check(menu._saves.visible, "asks first")
	card.pressed.emit()
	check(not menu._saves.visible, "then overwrites")
	check_equal(Saves.get_infos(&"flight").size(), 1, "the same file")
	_click("Load")
	check_equal(Saves.get_infos(&"flight")[0]["title"], "Before: the start?", "the full name is shown")
	(menu._saves._list.get_child(0).get_child(0) as Button).pressed.emit()
	check(scene.is_playing and scene.pilot.active and not menu.visible, "loaded")
	_key(KEY_ESCAPE)
	_click("Load")
	_click("Delete")
	_click("Really?")
	check_equal(Saves.get_names().size(), 0, "deleted")


func test_damaged_file_leads_back_to_the_menu() -> void:
	FileAccess.open(Saves.path_of("bad"), FileAccess.WRITE).store_string("{ not json")
	menu._leave_with(menu.wants_load.emit.bind("bad"))
	check(menu.visible and menu.is_main and not scene.is_playing, "still in the menu")
	check(menu._note.text.contains("damaged"), "says why: " + menu._note.text)


func test_key_is_captured_and_conflicts_are_shown() -> void:
	_click("Settings")
	var page := menu._settings
	check(page._keys.size() > 60, "all keys: %d" % page._keys.size())
	var key := page._keys["stage.0"]
	key.pressed.emit()
	check(page.is_listening(), "waits for a key")
	_key(KEY_ESCAPE)
	check(not page.is_listening() and page.visible, "Escape only stops that")
	check_equal(Actions.get_binding(&"stage", 0), "key:Space", "unchanged")
	key.pressed.emit()
	_key(KEY_T)
	check_equal(Actions.get_binding(&"stage", 0), "key:T", "changed")
	check_equal(key.text, "T", "and shown")
	check(page._note.text.contains("ATT"), "warns: " + page._note.text)
	check(page._keys["stabilise.0"].tooltip_text != "", "both are marked")
	Actions.bind(&"stage", 0, "")
	check_equal(Actions.get_binding(&"stage", 0), "", "removed")
	_click("Reset")
	check_equal(Actions.get_binding(&"stage", 0), "key:Space", "as at the beginning")


func test_picture_and_sound_follow_the_settings() -> void:
	check_equal(Graphics.get_preset(), 2, "begins with high quality")
	check_equal(world.cloud_quality, 2, "High begins with layered clouds, not volumes")
	check(not world.cloud_shadows, "cloud shadows are opt-in")
	Settings.set_value("graphics", "cloud_shadows", true)
	check(world.clouds and world.cloud_shadows, "enable shade without changing clouds")
	check_equal(world.pixels_per_cell, 30.0, "cloud shadows alone keep terrain detail")
	Graphics.set_preset(0)
	check_equal(Graphics.get_preset(), 0, "low")
	check(not world.clouds, "low skips clouds")
	check(not world.cloud_shadows, "no cloud shadows with clouds off")
	check(tree.root.scaling_3d_scale < 0.75, "fewer pixels")
	check(world.things_reach < 0.5 and world.pixels_per_cell > 15.0, "and a simpler planet")
	Graphics.set_preset(1)
	check_equal(world.cloud_quality, 1, "Medium restores simple clouds")
	check(world.cloud_shadows, "presets keep the cloud shadow preference")
	Settings.set_value("graphics", "cloud_shadows", false)
	check(world.clouds and not world.cloud_shadows, "disable just shadows")
	Settings.set_value("graphics", "shadows", 2)
	check_equal(Graphics.get_preset(), -1, "mixed by the player")
	Graphics.set_preset(2)
	Settings.set_value("sound", "engines", 0.0)
	check_near(AudioServer.get_bus_volume_linear(AudioServer.get_bus_index("Engines")), 0.0, 0.001, "silent engines")
	Settings.set_value("sound", "engines", 0.8)
	menu._settings._tab = 0
	for tab in SettingsPage.TABS.size():
		menu._settings.show_tab(tab)
		check(menu._settings._lines.get_child_count() > 4, "page %d is filled" % tab)


func test_clouds_alone_survive_restart() -> void:
	Settings.set_value("graphics", "clouds", 0)
	check(not world.clouds, "clear sky immediately")
	check_equal(world.pixels_per_cell, 30.0, "changing clouds preserves scene terrain detail")
	check_equal(Graphics.get_preset(), -1, "custom even if only clouds changed")
	check_equal(Settings.get_value("graphics", "landscape"), 2, "landscape unchanged")
	check_equal(Settings.get_value("graphics", "plants"), 2, "plants unchanged")
	Settings.set_value("graphics", "cloud_shadows", true)
	scene.free()
	Settings.load_file()
	scene = preload("res://ignition.tscn").instantiate()
	world = scene.get_node("World")
	player = scene.get_node("Player")
	tree.root.add_child(scene)
	check(not world.clouds, "Off restored on a new world with default landscape and plants")
	Settings.set_value("graphics", "clouds", 1)
	check(world.clouds, "Simple immediately")
	check(world.cloud_shadows, "independent shadow choice restored after restart")
	check_equal(Graphics.get_preset(), -1, "Simple with otherwise High settings is custom")


func test_wet_pavement_restores_dry_materials() -> void:
	var rain = scene.get_node("Rain")
	var skin: MeshInstance3D = scene._strip.skin
	var concrete: MeshInstance3D = scene.get_node("LaunchSite/Pad")
	var original := skin.get_active_material(0)
	var paint := concrete.get_active_material(2)
	var solid: Shape3D = scene._strip.get_child(0).shape
	world.place(&"home", 7.215, -177.36, 2.0)
	world.time_days = 20988.0 / 86400.0
	Settings.set_value("graphics", "precipitation", 2)
	var eye := Vector3.ZERO
	rain.surfaces.update(world, null, eye, world.get_weather(eye), true, rain._material)
	check(skin.get_active_material(0) is ShaderMaterial, "runway wet overlay")
	check(concrete.get_active_material(0) is ShaderMaterial, "pad concrete responds")
	check_equal(concrete.get_active_material(2), paint, "pad markings unchanged")
	check_equal(skin.mesh.surface_get_material(0), original, "shared mesh unchanged")
	check_equal(scene._strip.get_child(0).shape, solid, "no change to wheel contact")
	Settings.set_value("graphics", "precipitation", 0)
	check_equal(skin.get_active_material(0), original, "Off restores the dry runway immediately")
	check_equal(concrete.get_surface_override_material(0), null, "pad override cleared")


func _flash_control(tab: String) -> CheckButton:
	menu._settings.show_tab(SettingsPage.TABS.find(tab))
	for line in menu._settings._lines.get_children():
		if line is HBoxContainer and line.get_child(0).text == "Lightning flashes":
			return line.get_child(1) as CheckButton
	return null


func test_lightning_picture_setting() -> void:
	var storm = scene.get_node("Rain").storms
	world.place(&"home", 7.215, -177.36, 2.0)
	var event := world.get_lightning(Vector3.ZERO, 441)
	check(not event.is_empty(), "known storm")
	if event.is_empty():
		return
	check(_flash_control("Game") == null, "no duplicate lightning setting in Game")
	var flashes := _flash_control("Picture")
	check(flashes != null and flashes.button_pressed, "Picture starts with flashes on")
	if flashes == null:
		return
	Settings.set_value("graphics", "precipitation", 1)
	for t in [-0.06, 0.07]:
		world.time_days = (event.time + t) / 86400.0
		storm.update(Vector3.ZERO, 0.0, false)
	check(storm._bolt.visible, "visible on Simple")
	flashes.button_pressed = false
	check(not storm._bolt.visible and storm._pending.size() == 1, "switch off the flash, not thunder")
	Settings.set_value("graphics", "precipitation", 0)
	check(storm._pending.is_empty(), "Off cancels thunder immediately")
	Graphics.set_preset(2)
	Settings.load_file()
	Settings.set_value("graphics", "precipitation", 2)
	check(not Settings.get_value("access", "lightning"), "flash preference saved independently")
	for t in [-0.06, 0.07]:
		world.time_days = (event.time + t) / 86400.0
		storm.update(Vector3.ZERO, 0.0, false)
	check(not storm._bolt.visible and storm._pending.size() == 1, "no new flash after disabling")
	storm.stop()


func test_rain_settings_survive_restart() -> void:
	var rain = scene.get_node("Rain")
	check_equal(Settings.get_value("graphics", "precipitation"), Graphics.AUTO_PRECIPITATION, "fresh Auto")
	check(rain.is_processing() and rain._quality == 1, "High preset starts with Simple precipitation")
	Graphics.set_preset(0)
	check(not rain.is_processing() and not rain.visible, "Auto with Low skips weather")
	Graphics.set_preset(1)
	check_equal(rain._quality, 1, "Medium restores Simple precipitation")
	Graphics.set_preset(2)
	Settings.set_value("graphics", "clouds", 3)
	check_equal(rain._quality, 1, "volumetric clouds do not silently enable High precipitation")
	Settings.set_value("graphics", "clouds", 2)
	check_equal(Settings.get_value("graphics", "precipitation"), Graphics.AUTO_PRECIPITATION, "Auto remains selected")
	Settings.set_value("graphics", "precipitation", 2)
	check(rain.is_processing() and not world.cloud_shadows, "High rain without cloud shadows")
	check_equal(Graphics.get_preset(), 2, "rain does not change the preset")
	Graphics.set_preset(0)
	check(not world.clouds and rain.is_processing(), "Low disables clouds, not rain")
	check_equal(Settings.get_value("graphics", "precipitation"), 2, "presets keep rain quality")
	scene.free()
	Settings.load_file()
	scene = preload("res://ignition.tscn").instantiate()
	world = scene.get_node("World")
	player = scene.get_node("Player")
	tree.root.add_child(scene)
	rain = scene.get_node("Rain")
	check(rain.is_processing() and not world.clouds, "independent rain selection at restart")
	Settings.set_value("graphics", "precipitation", 0)
	check(not rain.is_processing() and not rain.visible, "Off stops the update and draw")
	Graphics.set_preset(2)
	check_equal(rain._quality, 0, "explicit Off beats the High preset")
	Settings.set_value("graphics", "precipitation", 1)
	Graphics.set_preset(0)
	check_equal(rain._quality, 1, "explicit Simple beats the Low preset")
	Settings.set_value("graphics", "precipitation", Graphics.AUTO_PRECIPITATION)
	check_equal(rain._quality, 0, "back to automatic with clouds Off")
	Settings.load_file()
	check_equal(Graphics.precipitation_level(), 0, "automatic choice survives reload")


func test_simple_clouds_survive_restart() -> void:
	# A saved pre-W5 High configuration keeps its explicit Simple selection.
	_check_cloud_quality(1)


func test_medium_clouds_survive_restart() -> void:
	_check_cloud_quality(2)


func test_high_clouds_survive_restart() -> void:
	_check_cloud_quality(3)


func _check_cloud_quality(quality: int) -> void:
	Settings.set_value("graphics", "clouds", quality)
	check_equal(world.cloud_quality, quality, "select layers immediately")
	check_equal(Graphics.get_preset(), 2 if quality == 2 else -1, "only Medium matches the High preset")
	check(not world.cloud_shadows, "extra layers do not enable shadows")
	check_equal(world.pixels_per_cell, 30.0, "terrain detail unchanged")
	scene.free()
	Settings.load_file()
	scene = preload("res://ignition.tscn").instantiate()
	world = scene.get_node("World")
	player = scene.get_node("Player")
	tree.root.add_child(scene)
	check_equal(world.cloud_quality, quality, "cloud quality restored at startup")
	Settings.set_value("graphics", "cloud_shadows", true)
	check(world.cloud_shadows and world.cloud_quality == quality, "shadow switch keeps cloud quality")
	Settings.set_value("graphics", "clouds", 0)
	check(not world.clouds and not world.cloud_shadows, "Off skips layers and shadows")
	Graphics.set_preset(2)
	check_equal(world.cloud_quality, 2, "High preset returns to Medium clouds")
	check(world.cloud_shadows, "preset restores the independent shadow choice")


func test_shutdown_silences_music_and_effects() -> void:
	var voice: AudioStreamPlayer3D = scene.wildlife._voices[0]
	voice.stream = preload("res://world/nature/sounds/bird.wav")
	voice.play()
	Sound.play(&"click")
	Sound.play_music(&"space")
	check(voice.playing and Sound._players[&"click"].playing, "effects are playing")
	check(Sound._players[&"title"].playing and Sound._players[&"space"].playing, "mid-crossfade")
	Sound.silence()
	check(not voice.playing, "stop spatial effects, including pending playback")
	for player_node: AudioStreamPlayer in Sound._players.values():
		check(not player_node.playing, "stop menu sounds and both music tracks")
	check(Sound._fade == null and Sound._piece == &"", "no pending music transition")


func test_mouse_and_running_follow_the_settings() -> void:
	var event := InputEventMouseMotion.new()
	event.relative = Vector2(10.0, 4.0)
	check_equal(Actions.get_view_change(event), Vector2(10.0, 4.0), "as it comes")
	Settings.set_value("game", "mouse_speed", 2.0)
	Settings.set_value("game", "invert_mouse", true)
	check_equal(Actions.get_view_change(event), Vector2(20.0, -8.0), "faster and upside down")


## Through a real file, like after a new start of the program.
func _save_and_load() -> void:
	check_equal(scene._why_not_save(), "", "may be saved")
	check_equal(scene._saves.save("check", null), OK, "saved")
	scene.new_game()
	scene.load_game("check")


func test_destinations_on_foot() -> void:
	_click("New game")
	var panel = scene._destinations
	var nav: SurfaceNavigation = scene._navigation
	var mouse := Input.mouse_mode
	_key(KEY_K)
	check(panel.visible and tree.paused, "K opens the window and pauses by default")
	check_equal(panel._planet.get_selected_metadata(), &"home", "starts on Earth")
	var bodies := []
	for i in panel._planet.item_count:
		bodies.append(panel._planet.get_item_metadata(i))
	check_equal(bodies, [&"home", &"moon", &"rust", &"phobos", &"deimos"], "all bodies with terrain")
	panel._list.item_selected.emit(1)
	check(panel._picked == scene._home_base and panel._rename.disabled and panel._delete.disabled, "base is protected")
	panel._mark.pressed.emit()
	panel._name_field.text = "  "
	panel._confirm.pressed.emit()
	check(nav.places.size() == 1 and panel._editor.visible, "blank names rejected")
	_key(KEY_K)
	check(panel.visible, "typing K in a name does not close navigation")
	panel._name_field.text = "  Ridge  "
	panel._name_field.text_submitted.emit(panel._name_field.text)
	var item: SurfaceNavigation.Destination = panel._picked
	check(item != null and item.title == "Ridge", "personal place added")
	if not item:
		return
	check(item.place.distance_to(world.get_place(player.global_position)) < 0.0001, "records the player's position")
	panel._select.pressed.emit()
	check(not tree.paused and not panel.visible and nav.destination == item, "selected and back on foot")
	check(Actions.active_set == Actions.Set.ON_FOOT and Input.mouse_mode == mouse, "input restored")
	_key(KEY_K)
	panel._rename.pressed.emit()
	panel._name_field.text = "North ridge"
	panel._confirm.pressed.emit()
	check(nav.destination.title == "North ridge", "renaming updates active guidance")
	panel._mark.pressed.emit()
	panel._name_field.text = "NORTH RIDGE"
	panel._confirm.pressed.emit()
	check_equal(nav.places.size(), 2, "reject duplicate names on the same planet")
	_key(KEY_ESCAPE)
	check(panel.visible and not panel._editor.visible, "escape cancels the edit first")
	_key(KEY_ESCAPE)
	check(not panel.visible and not tree.paused and not menu.visible, "escape closes without opening another menu")
	_save_and_load()
	check(scene._foot_destination != null and scene._foot_destination.title == "North ridge", "saved walker selection")
	_key(KEY_K)
	panel._clear.pressed.emit()
	check(scene._foot_destination == null and nav.places.size() == 2, "clear does not delete")
	scene.new_game()
	check(nav.places.size() == 1 and nav.places[&"base"] == scene._home_base, "new agency, only home known")


func test_destinations_live_and_persistent() -> void:
	_click("New game")
	scene.pause_on_navigation = false
	var nav: SurfaceNavigation = scene._navigation
	var panel = scene._destinations
	var lunar := nav.mark("Outpost", &"moon", Vector2(-3.5, 174.125))
	scene._select_destination(lunar)
	scene.design = ReadyMade.get_design(&"Peregrine")
	scene.start_again()
	_key(KEY_K)
	check(panel.visible and not tree.paused, "live mode leaves the simulation running")
	check(not InputMap.action_has_event(&"pitch_down", Actions.text_to_event("key:S")), "typing does not steer")
	var start: float = scene.played
	panel._mark.pressed.emit()
	var here := world.get_place(vessel.to_global(vessel.center_of_mass))
	await tree.process_frame
	await tree.process_frame
	check(scene.played > start, "simulation continues while entering a name")
	panel._name_field.text = "Outpost"
	panel._confirm.pressed.emit()
	var runway: SurfaceNavigation.Destination = panel._picked
	check(runway != null and runway.body == &"home" and runway.place == here, "same name on Earth and Moon; captured when marked")
	panel._select.pressed.emit()
	check(vessel.surface_destination == runway and scene._foot_destination == lunar, "independent selections")
	check(Actions.active_set == Actions.Set.FLIGHT and not tree.paused, "back in flight")
	_save_and_load()
	check_equal(nav.places.size(), 3, "both places survived a file round trip")
	check(vessel.surface_destination == nav.places.get(runway.id) and vessel.surface_destination != null, "ship reconnected by ID")
	check(scene._foot_destination == nav.places.get(lunar.id) and scene._foot_destination != null, "foot selection kept separately")
	_key(KEY_K)
	panel._select_body(&"moon")
	panel._planet.item_selected.emit(panel._planet.selected)
	panel._list.item_selected.emit(panel._list.item_count - 1)
	panel._select.pressed.emit()
	check(vessel.surface_destination == scene._foot_destination and not nav.visible, "other body retained without false local guidance")
	_key(KEY_K)
	panel._select_body(&"moon")
	panel._planet.item_selected.emit(panel._planet.selected)
	panel._delete.pressed.emit()
	check(nav.places.has(lunar.id), "delete needs confirmation")
	panel._confirm.pressed.emit()
	check(not nav.places.has(lunar.id) and vessel.surface_destination == null and scene._foot_destination == null, "delete clears every reference")
	_key(KEY_K)
	var old_save: Dictionary = scene._write()
	old_save.erase("navigation")
	old_save.erase("foot_destination")
	for saved: Dictionary in old_save.vessels:
		saved.erase("surface_destination")
	scene._read(old_save)
	check(nav.places.size() == 1 and vessel.surface_destination == null, "old saves need no navigation fields")
	tree.paused = true
	panel.open(null, false)
	panel.close()
	check(tree.paused, "closing never unpauses an already paused game")
	tree.paused = false


func test_destinations_shared_by_ships() -> void:
	_click("New game")
	var panel = scene._destinations
	var nav: SurfaceNavigation = scene._navigation
	scene.start_again()
	var other: Vessel = scene._spawn(ReadyMade.get_design(&"Heron"))
	scene.fleet.add(other)
	other.put(world.get_place_transform(7.4, -177.2, 6.0, 0.0))
	var other_id := other.id
	scene.pilot.set_target(other)
	var local := nav.mark("Landing site", &"home", Vector2(8.1, -172.6))
	scene._select_destination(local)
	other.surface_destination = scene._home_base
	_save_and_load()
	other = scene.fleet.find(other_id)
	check(vessel.get_target() == other, "pink vessel target restored separately")
	check(vessel.surface_destination == nav.places[local.id], "first vessel has its own waypoint")
	check(other.surface_destination == scene._home_base, "second vessel has the base")
	other.surface_destination = vessel.surface_destination
	_key(KEY_K)
	panel._delete.pressed.emit()
	panel._confirm.pressed.emit()
	check(vessel.surface_destination == null and other.surface_destination == null, "deletion clears both ships")
	check(vessel.get_target() == other, "deleting a landmark does not clear the vessel target")
	_key(KEY_ESCAPE)


func test_surface_map_from_destinations() -> void:
	_click("New game")
	var nav: SurfaceNavigation = scene._navigation
	var map: FlightMap = scene._map
	var panel = scene._destinations
	var crater := nav.mark("Crater rim", &"moon", Vector2(17.0, 44.0))
	var far_side := nav.mark("Far side", &"moon", Vector2(-17.0, -136.0))
	_key(KEY_H)
	_key(KEY_K)
	panel._select_body(&"moon")
	panel._planet.item_selected.emit(panel._planet.selected)
	for row in panel._list.item_count:
		if panel._list.get_item_metadata(row) == crater.id:
			panel._list.item_selected.emit(row)
	check(not panel._show_map.disabled, "can inspect a known place")
	panel._show_map.pressed.emit()
	await tree.process_frame
	await tree.process_frame
	map._process(0.0)
	check(map.visible and not panel.visible and not tree.paused, "from the paused window to the live map")
	check_equal(map._get_focus(), &"moon", "focused on the destination body")
	check_equal(scene._foot_destination, scene._home_base, "inspecting does not select")
	check(map._pins.has(crater) and not map._pins.has(far_side), "only the facing side has surface flags")
	var before := map._place_position(crater)
	world.time_days += 0.2
	map._process(0.1)
	var after_turn := map._place_position(crater)
	check(before.distance_to(after_turn) > 0.00001, "marker moves with lunar rotation")
	check(map._on_screen(after_turn).distance_to(map._camera.get_viewport().get_visible_rect().size * 0.5) < 1.0, "camera follows the location")
	check(map._choice._navigate.visible and not map._choice._aim.visible, "destination command, not a vessel target")
	map._choice._navigate.pressed.emit()
	check_equal(scene._foot_destination, crater, "selected from the map")
	_key(KEY_M)
	check(not map.visible and not nav.visible, "no bearing to the Moon while on Earth")
	world.place(&"moon", 17.0, 43.0, 0.0)
	player.global_position = Vector3.ZERO
	scene._update_navigation()
	check(nav.visible and nav.destination == crater and nav.metres > 500.0, "guidance resumes at the Moon")
	check_near(nav.bearing, 90, 1.0, "local lunar bearing")


func test_mars_moons_surface_guidance() -> void:
	_click("New game")
	scene.start_again()
	var other: Vessel = scene._spawn(ReadyMade.get_design(&"Heron"))
	scene.fleet.add(other)
	other.put(world.get_place_transform(7.4, -177.2, 6.0, 0.0))
	scene.pilot.set_target(other)
	var nav: SurfaceNavigation = scene._navigation
	var map: FlightMap = scene._map
	var destination := vessel.destination
	var plan := vessel.plan.duplicate()
	for moon: StringName in [&"phobos", &"deimos"]:
		var flag := nav.mark("Equator", moon, Vector2(0, 12))
		scene._show_destination_on_map(flag)
		await tree.process_frame
		await tree.process_frame
		map._process(0.0)
		var before := map._place_position(flag)
		world.time_days += 0.01
		map._process(0.1)
		check(map._pins.has(flag), "visible pin on " + String(moon))
		check(before.distance_to(map._place_position(flag)) > 0.00001, "surface pin rotates")
		map._choice._navigate.pressed.emit()
		check(vessel.surface_destination == flag, "map selects the moon waypoint")
		check(vessel.get_target() == other and vessel.destination == destination and vessel.plan == plan,
			"surface guidance preserves the rendezvous and burns")
		_key(KEY_M)
	# Use a local observer rather than moving either vessel to measure the readout.
	var local := IgnWorldView.new()
	local.system = world.system
	tree.root.add_child(local)
	for flag in nav.places.values():
		if flag.title == "Equator":
			local.place(flag.body, 0, 2, 1.7)
			nav.guide(local, Vector3.ZERO, flag)
			check_near(nav.metres, deg_to_rad(10) * local.get_body_def().radius_km * 1000.0, 0.01, "surface distance")
			check_near(nav.bearing, 90, 0.01, "east on the rotating moon")
	local.free()


func test_surface_map_selection_in_flight() -> void:
	_click("New game")
	scene.start_again()
	var nav: SurfaceNavigation = scene._navigation
	var map: FlightMap = scene._map
	var site := nav.discover(&"rust", 17, "Test settlement", Vector2(-35, 179))
	var other: Vessel = scene._spawn(ReadyMade.get_design(&"Heron"))
	scene.fleet.add(other)
	other.put(world.get_place_transform(7.4, -177.2, 6.0, 0.0))
	scene.pilot.set_target(other)
	var destination := vessel.destination
	var plan := vessel.plan.duplicate()
	var autopilot: bool = scene.pilot.autopilot
	scene._show_destination_on_map(site)
	await tree.process_frame
	await tree.process_frame
	map._process(0.0)
	check(map._pins.has(site), "discovery projected on Mars")
	if not map._pins.has(site):
		return
	var pin := map._pins[site]
	map._chosen = {}
	map._click(pin)
	map._process(0.0)
	check_equal(map._chosen.get("place"), site, "click selects flag for inspection")
	map._choice._navigate.pressed.emit()
	check_equal(vessel.surface_destination, site, "flight selection")
	check(vessel.get_target() == other and vessel.destination == destination and vessel.plan == plan and scene.pilot.autopilot == autopilot, "no effect on ship target, transfer, burns or autopilot")
	map._process(0.0)
	map._choice._navigate.pressed.emit()
	check(vessel.surface_destination == null and vessel.get_target() == other, "clear only the landmark")
	_key(KEY_K)
	check(scene._destinations.visible, "K works while viewing a map")
	_key(KEY_ESCAPE)
	check(map.visible and not scene._destinations.visible, "return to map")
	_key(KEY_M)


func test_saves_on_the_pad_and_while_lifting_off() -> void:
	_click("New game")
	scene.start_again()
	scene.played = 100.0
	await _wait_until(func() -> bool: return world.is_solid_near(vessel) or vessel.state == Vessel.State.RESTING, 600, "solid ground")
	_save_and_load()
	check(scene.pilot.active and vessel.state == Vessel.State.RESTING, "in the resting rocket")
	check_near(scene.played, 100.0, 1.0, "time played")
	await tree.physics_frame
	await tree.physics_frame
	await tree.physics_frame
	scene.pilot._process(0.0)
	vessel.core.throttle = 1.0
	vessel.activate_stage()
	await _wait_until(func() -> bool: return vessel._height() > 25.0, 1200, "climbs")
	check_equal(vessel.state, Vessel.State.TOUCHING, "still near the ground")
	check(vessel.is_in_air(), "but touches nothing")
	var height := vessel._height()
	var speed := vessel.ground_velocity.length()
	check(speed > 3.0, "moves with %.1f m/s" % speed)
	_save_and_load()
	check(vessel.state != Vessel.State.RESTING, "does not stand in the air")
	check_near(vessel._height(), height, 2.0, "same height")
	check_near(vessel.instruments["surface_speed"], speed, 1.0, "same speed")
	await _wait_until(func() -> bool: return vessel._height() > height + 30.0, 1200, "climbs on")


func test_saves_in_orbit_with_a_plan() -> void:
	_click("New game")
	scene.design = ReadyMade.get_design(&"Heron")
	scene.start_again()
	scene.pilot.autopilot = true
	Engine.time_scale = 4.0
	await _wait_until(func() -> bool: return vessel.state == Vessel.State.FLYING, 1200, "leaves the pad")
	Engine.time_scale = 1.0
	vessel.set_process(false)
	scene.pilot.set_process(false)
	for i in 12000:
		if scene.pilot.guide.goal != FlightGuide.Goal.ORBIT:
			break
		scene.pilot._process(0.05)
		vessel._process(0.05)
	vessel.core.throttle = 0.0
	scene.pilot.autopilot = false
	vessel.set_plan(PackedFloat64Array([vessel.core.get_time() + 900.0, 812.25, 3.5, -2.0]))
	vessel._process(0.0)
	var before_: Dictionary = vessel.instruments.duplicate()
	var plan := vessel.plan.duplicate()
	var goal: int = scene.pilot.guide.goal
	var parts := vessel.core.get_part_names()
	check(scene._get_place_text().contains("In orbit around Earth"), "described: " + scene._get_place_text())
	_save_and_load()
	vessel.set_process(false)
	scene.pilot.set_process(false)
	vessel._process(0.0)
	check_equal(vessel.state, Vessel.State.FLYING, "in flight")
	check_equal(vessel.core.get_part_names(), parts, "the same parts")
	check_near(vessel.instruments["height"], before_["height"], 0.01, "same height")
	check_near(vessel.instruments["orbit_speed"], before_["orbit_speed"], 1.0e-4, "same speed")
	check_near(vessel.instruments["fuel"], before_["fuel"], 1.0e-6, "same fuel")
	check_equal(vessel.plan.size(), plan.size(), "same plan")
	for k in plan.size():
		check_near(vessel.plan[k], plan[k], 1.0e-6, "same plan")
	check_equal(scene.pilot.guide.goal, goal, "the guide knows where we are")
	check_near(world.time_warp, 0.0, 0.0, "the vessel moves the time")
	scene.new_game()
	check_near(world.time_warp, 1.0, 0.0, "and on foot the world does")
	Saves.delete("check")


func test_workbench_game_save_and_launch() -> void:
	_click("New game")
	scene.enter_hangar()
	var hall: Hangar = scene.hangar
	var desk := hall.desk
	var old_save: Dictionary = scene._write()
	var count := desk.design.parts.size()
	var complete_mass := hall.screen.facts.mass
	var split := desk.design.parts.find_custom(func(p: VesselDesign.Part) -> bool: return p.id == &"tank_large")
	var part := desk.design.parts[split]
	var parent := part.parent
	desk.pick(split)
	check_equal(scene._write().drawing.parts.size(), count, "save during a pickup keeps the complete design")
	desk.park()
	var upper := desk.design.parts.size()
	hall.screen.leave.emit()
	scene.enter_hangar()
	check_equal(desk.bench.size(), 1, "parked while walking outside")
	desk.take_parked(0)
	_save_and_load()
	check_equal(desk.bench.size(), 1, "a save during retrieval restores the bench")
	check_equal(desk.design.parts.size(), upper, "only the upper stage is active")
	desk.take_parked(0)
	check_equal(desk.held.parts.size(), count - upper, "all the lower parts survived JSON")
	var above := desk.design.parts[parent].get_info()
	var info := desk.held.parts[0].get_info()
	var target := desk._make_target(parent, above.get_point(part.parent_point), info, info.get_point(part.point))
	desk._targets = [target]
	desk._problem = desk._find_problem()
	check(desk.place(), "reattach at the original socket after loading")
	check_near(hall.screen.facts.mass, complete_mass, 0.01, "all the mass is back")
	desk.undo()
	check_equal(desk.bench.size(), 1, "undo after reload puts it back on the bench")
	desk.take_parked(0)
	hall.screen.leave.emit()
	scene.enter_hangar()
	check_equal(desk.bench.size(), 1, "leaving with a section in hand puts it back")
	hall._on_launch()
	check_equal(scene.design.parts.size(), upper, "the parked stage is not launched")
	check_equal(vessel.core.get_part_names().size(), upper, "only the active parts fly")
	check_equal(scene._write().workbench.size(), 1, "bench remains in the game during flight")
	scene._read(old_save)
	check(desk.bench.is_empty(), "an older save starts with a clean workbench")


func test_library_workspace_reload() -> void:
	_click("New game")
	scene.enter_hangar()
	var hall: Hangar = scene.hangar
	var desk := hall.desk
	check(not desk.is_modified(), "no changes on first visit")
	hall.screen._notes.text = "Unfinished mission plan\nLeave room for another stage."
	hall.screen._apply_notes()
	hall.screen.leave.emit()
	scene.enter_hangar()
	check(desk.is_modified(), "leaving does not clear unsaved changes")
	_save_and_load()
	check_equal(desk.design.description, "Unfinished mission plan\nLeave room for another stage.", "game save preserves the memo")
	check(desk.is_modified(), "a game save is not a library save")
	desk.mark_saved()
	_save_and_load()
	check(not desk.is_modified(), "a clean design stays clean after reload")


func test_saves_in_the_hangar() -> void:
	_click("New game")
	scene.enter_hangar()
	var heron := ReadyMade.get_design(&"Heron")
	scene.hangar.desk.set_design(heron)
	_key(KEY_ESCAPE)
	check(menu.visible and tree.paused, "pause in the hangar")
	menu.close()
	_save_and_load()
	check(scene.hangar.is_open() and not player.is_active(), "in the hangar again")
	check_equal(scene.hangar.desk.design.parts.size(), heron.parts.size(), "with the work on the desk")
	check_equal(scene.design.title, "Sparrow", "and the old rocket on the pad")
	_key(KEY_ESCAPE)
	_click("To the rocket on the launch pad")
	check(scene.pilot.active and not scene.hangar.is_open(), "to the pad")
	check_equal(scene.drawing.title, "Heron", "the desk is kept")


func test_saves_by_itself() -> void:
	Settings.set_value("game", "autosave_minutes", 2)
	_click("New game")
	scene._saves._process(60.0)
	check_equal(Saves.get_names().size(), 0, "not yet")
	scene._saves._process(61.0)
	check_equal(Saves.get_names().size(), 1, "after two minutes")
	for i in 5:
		scene._saves.save_soon()
		scene._saves._process(0.2)
		await tree.create_timer(0.02).timeout
	check_equal(Saves.get_names().size(), 3, "never more than three")
	scene.start_again()
	vessel.destroy(50.0)
	check(scene._why_not_save() != "", "not when destroyed")
	var newest: float = Saves.get_infos(&"flight")[0]["saved_unix"]
	scene._saves.save_soon()
	scene._saves._process(0.2)
	check_equal(Saves.get_infos(&"flight")[0]["saved_unix"], newest, "a crash is not saved")
	Settings.set_value("game", "autosave_minutes", 0)
	scene.start_again()
	scene._saves.save_soon()
	scene._saves._process(1.0e6)
	check_equal(Saves.get_infos(&"flight")[0]["saved_unix"], newest, "switched off")
