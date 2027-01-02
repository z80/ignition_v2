extends Node
## Runs all tests and ends the program: exit code 0 if everything passed.
##
## Only some of them: [code]run_tests.tscn -- burns moon[/code] runs those with these words in their names.


func _ready() -> void:
	await get_tree().process_frame # The tree is still busy with this scene.
	# Nothing here may touch the files of the player.
	Saves.folder = "user://test/saves"
	Settings.path = "user://test/settings.cfg"
	DirAccess.make_dir_recursive_absolute(Saves.folder)
	Settings.load_file()
	Graphics.apply()
	var failed := 0
	var passed := 0
	var checks := 0
	# ResourceLoader resolves .remap records in the standalone release.
	for file in ResourceLoader.list_directory("res://tests"):
		if not (file.begins_with("test_") and file.ends_with(".gd")) or file == "test_case.gd":
			continue
		var script: GDScript = load("res://tests/" + file)
		for method in script.get_script_method_list():
			if not method["name"].begins_with("test_"):
				continue
			var words := OS.get_cmdline_user_args()
			if not words.is_empty() and not Array(words).any(func(word: String) -> bool: return word in method["name"]):
				continue
			var test: TestCase = script.new()
			test.tree = get_tree()
			test.before()
			await test.call(method["name"])
			test.after()
			checks += test.checks
			if test.checks == 0:
				test.failures.append("checked nothing")
			if test.failures.is_empty():
				passed += 1
			else:
				failed += 1
				print("FAILED  %s: %s" % [file, method["name"]])
				for failure in test.failures:
					print("        ", failure)
	print("Godot tests: %d passed, %d failed, %d checks" % [passed, failed, checks])
	Sound.silence()
	await get_tree().create_timer(0.3).timeout # The sound needs a moment to end.
	get_tree().quit(0 if failed == 0 and passed > 0 else 1)
