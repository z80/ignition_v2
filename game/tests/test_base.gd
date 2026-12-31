extends TestCase
## Controls, settings, progress and saves. Uses its own files, never those of the player.

const TEST_FOLDER := "user://test"

var _settings_path: String
var _saves_folder: String


func before() -> void:
	DirAccess.make_dir_recursive_absolute(TEST_FOLDER + "/saves")
	_settings_path = Settings.path
	_saves_folder = Saves.folder
	Settings.path = TEST_FOLDER + "/settings.cfg"
	Saves.folder = TEST_FOLDER + "/saves"
	_clean()
	Settings.load_file()
	Actions.activate(Actions.Set.FLIGHT)


func after() -> void:
	_clean()
	Settings.path = _settings_path
	Saves.folder = _saves_folder
	Settings.load_file()
	Progress.start_new(Progress.SANDBOX)
	Actions.activate(Actions.Set.MAP)


func _clean() -> void:
	for folder: String in [TEST_FOLDER, TEST_FOLDER + "/saves"]:
		for file in DirAccess.get_files_at(folder):
			DirAccess.remove_absolute(folder.path_join(file))


func _press(key: Key) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = key
	event.pressed = true
	return event


func test_default_controls_have_no_conflicts() -> void:
	check_equal(PermanentName.check_all(Actions.LIST.keys()), PackedStringArray(), "names")
	for action: StringName in Actions.LIST:
		for slot in Actions.SLOTS:
			var binding := Actions.get_binding(action, slot)
			if binding == "":
				continue
			var event := Actions.text_to_event(binding)
			check(event != null, "'%s' of %s is understood" % [binding, action])
			if event:
				check_equal(Actions.event_to_text(event), binding, "there and back")
			check_equal(Actions.conflicts(action, binding), [] as Array[StringName], "%s %s" % [action, binding])


func test_same_key_in_different_situations() -> void:
	check(_press(KEY_SPACE).is_action(&"stage"), "space fires the next stage in flight")
	check(not _press(KEY_SPACE).is_action(&"jump"), "and does not jump")
	Actions.activate(Actions.Set.ON_FOOT)
	check(_press(KEY_SPACE).is_action(&"jump"), "space jumps on foot")
	check(not _press(KEY_SPACE).is_action(&"stage"), "and fires no stage")
	check(_press(KEY_ESCAPE).is_action(&"menu"), "the menu always works")


func test_airbrake_binding() -> void:
	check(_press(KEY_B).is_action_pressed(&"wheel_brake"), "B controls both brake systems")
	Actions.bind(&"wheel_brake", 0, "key:I")
	check(_press(KEY_I).is_action_pressed(&"wheel_brake") and not _press(KEY_B).is_action(&"wheel_brake"), "shared remap")
	check(_press(KEY_C).is_action_pressed(&"brake_chute"), "chute binding independent")
	Actions.activate(Actions.Set.ON_FOOT)
	check(not _press(KEY_I).is_action(&"wheel_brake"), "flight only")
	Actions.reset()


func test_brake_chute_binding() -> void:
	check(_press(KEY_C).is_action_pressed(&"brake_chute"), "C deploys in flight")
	check(not _press(KEY_B).is_action(&"brake_chute"), "wheel brakes are independent")
	Actions.bind(&"brake_chute", 0, "key:I")
	check(_press(KEY_I).is_action(&"brake_chute") and not _press(KEY_C).is_action(&"brake_chute"), "remappable")
	check_equal(Actions.label(&"brake_chute"), "I", "hint follows binding")
	Actions.activate(Actions.Set.ON_FOOT)
	check(not _press(KEY_I).is_action(&"brake_chute"), "flight only")
	Actions.reset()


func test_home_base_binding() -> void:
	check(_press(KEY_H).is_action(&"home_base"), "H in flight")
	check(_press(KEY_N).is_action(&"next_step") and _press(KEY_Y).is_action(&"target"), "pilot controls unchanged")
	check(&"talk" in Actions.conflicts(&"home_base", "key:T"), "checks walking controls")
	check(&"stabilise" in Actions.conflicts(&"home_base", "key:T"), "checks pilot controls")
	Actions.activate(Actions.Set.HANGAR)
	check(_press(KEY_H).is_action(&"build_horizontal") and not _press(KEY_H).is_action(&"home_base"), "H still rotates the editor view")
	Actions.activate(Actions.Set.ON_FOOT)
	check(_press(KEY_H).is_action(&"home_base"), "H on foot")
	check(_press(KEY_K).is_action(&"destinations"), "K opens destinations on foot")
	Actions.bind(&"home_base", 0, "key:I")
	check(_press(KEY_I).is_action(&"home_base"), "remapped on foot")
	Actions.activate(Actions.Set.FLIGHT)
	check(_press(KEY_I).is_action(&"home_base"), "one binding in both modes")
	check(_press(KEY_K).is_action(&"destinations"), "K opens destinations in flight")
	Actions.bind(&"destinations", 0, "key:U")
	check(_press(KEY_U).is_action(&"destinations") and not _press(KEY_K).is_action(&"destinations"), "window key is remappable")
	Actions.reset()


func test_controls_can_be_changed_and_stay_changed() -> void:
	Actions.bind(&"stage", 0, "key:G")
	check(_press(KEY_G).is_action(&"stage"), "new key works at once")
	check(not _press(KEY_SPACE).is_action(&"stage"), "old key is free")
	Settings.load_file() # Like a new start of the game.
	Actions.activate(Actions.Set.FLIGHT)
	check(_press(KEY_G).is_action(&"stage"), "still there after a restart")
	check_equal(Actions.conflicts(&"stage", "key:T"), [&"stabilise"] as Array[StringName], "conflict found")
	check_equal(Actions.conflicts(&"stage", "key:Escape"), [&"menu"] as Array[StringName], "conflict with a general key")
	Actions.bind(&"stage", 0, "")
	check(not _press(KEY_G).is_action(&"stage"), "a key can be removed")
	Actions.reset()
	check(_press(KEY_SPACE).is_action(&"stage"), "reset")


func test_settings() -> void:
	check_equal(Settings.get_value("sound", "music"), 0.35, "default")
	var heard: Array[String] = []
	var listener := func(section: String, key: String) -> void: heard.append(section + "/" + key)
	Settings.changed.connect(listener)
	Settings.set_value("sound", "music", 0.1)
	Settings.set_value("sound", "music", 0.1)
	Settings.changed.disconnect(listener)
	check_equal(heard, ["sound/music"] as Array[String], "one message for one change")
	Settings.load_file()
	check_equal(Settings.get_value("sound", "music"), 0.1, "stored")


class Part:
	var required_technology := &"docking"


func test_progress_answers_depend_on_the_mode() -> void:
	var part := Part.new()
	var price := {&"money": 100.0}
	check(Progress.can_use(part) and Progress.can_pay(price), "sandbox allows everything")
	Progress.start_new(Progress.CAREER)
	check(not Progress.can_use(part) and not Progress.can_pay(price), "career starts with nothing")
	Progress.unlock(&"docking")
	Progress.account.book(&"money", 150.0, "First flight", 10.0)
	check(Progress.can_use(part), "after unlocking")
	check(Progress.pay(price, "Docking port", 20.0), "after earning")
	check(not Progress.pay(price, "Second one", 30.0), "not enough left")
	check_equal(Progress.account.get_amount(&"money"), 50.0, "rest")
	check_equal(Progress.account.bookings.size(), 2, "list of bookings")


func test_save_and_load() -> void:
	Progress.start_new(Progress.CAREER)
	Progress.unlock(&"docking")
	Progress.account.book(&"money", 0.1 + 0.2, "Rounding", 1.0e9 + 0.123456)
	check_equal(Saves.save("My save: 1"), OK, "save")
	Progress.start_new(Progress.SANDBOX)
	check_equal(Saves.load_save("My save: 1"), OK, "load")
	check_equal(Progress.mode, Progress.CAREER, "mode")
	check(Progress.is_unlocked(&"docking"), "technology")
	check_equal(Progress.account.get_amount(&"money"), 0.1 + 0.2, "every digit survives")
	check_equal(Progress.account.bookings[0]["time"], 1.0e9 + 0.123456, "time")
	check_equal(Saves.get_names().size(), 1, "list")
	check_equal(Saves.load_save("missing"), ERR_FILE_NOT_FOUND, "missing file")


func test_old_saves_are_upgraded_and_unknown_parts_kept() -> void:
	var state := {"speed": 5.0}
	var write := func() -> Dictionary: return state.duplicate()
	var read := func(data: Dictionary) -> void: state.assign(data)
	Saves.register(&"test_part", 1, write, read)
	Saves.save("old")
	# Version 2 stores the speed in km/h, version 3 renames it.
	var upgrades := {
		1: func(data: Dictionary) -> Dictionary: return {"speed": data["speed"] * 3.6},
		2: func(data: Dictionary) -> Dictionary: return {"velocity": data["speed"]},
	}
	Saves.register(&"test_part", 3, write, read, upgrades)
	check_equal(Saves.load_save("old"), OK, "load")
	check_equal(state, {"velocity": 18.0}, "upgraded in two steps")
	# Without the part, its data survives loading and saving.
	Saves.save("new")
	Saves.unregister(&"test_part")
	Saves.load_save("new")
	Saves.save("again")
	check_equal(Saves.read_file("again")["sections"]["test_part"]["data"], {"velocity": 18.0}, "kept")
	Saves.register(&"progress_check", 1, write, read)
	Saves.unregister(&"progress_check")


func test_broken_and_newer_saves_change_nothing() -> void:
	Progress.start_new(Progress.CAREER)
	Saves.save("good")
	var text := FileAccess.get_file_as_string(Saves.path_of("good"))
	FileAccess.open(Saves.path_of("broken"), FileAccess.WRITE).store_string(text.left(text.length() / 2))
	FileAccess.open(Saves.path_of("future"), FileAccess.WRITE).store_string(text.replace('"format": 1', '"format": 99'))
	Progress.start_new(Progress.DISCOVERY)
	check_equal(Saves.load_save("broken"), ERR_FILE_CORRUPT, "broken file")
	check_equal(Saves.load_save("future"), ERR_FILE_UNRECOGNIZED, "newer file")
	check_equal(Progress.mode, Progress.DISCOVERY, "the running game is untouched")


func test_events() -> void:
	var seen: Array[Dictionary] = []
	var listener := func(event: StringName, details: Dictionary) -> void: seen.append({"event": event, "details": details})
	Events.happened.connect(listener)
	Events.report(&"reached_orbit", {"vessel": "test", "body": &"home"})
	Events.happened.disconnect(listener)
	check_equal(seen.size(), 1, "reported once")
	check_equal(seen[0]["details"]["body"], &"home", "details")
	check_equal(PermanentName.check_all(Events.LIST.keys()), PackedStringArray(), "names")
