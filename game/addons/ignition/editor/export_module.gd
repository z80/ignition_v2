@tool
extends EditorExportPlugin
## Builds the module (C++) for exported games before every export. Otherwise an old one goes along, does not know the
## new classes, and the game crashes at once.


func _get_name() -> String:
	return "IgnitionModule"


func _export_begin(_features: PackedStringArray, is_debug: bool, _path: String, _flags: int) -> void:
	if is_debug:
		return # The editor itself runs with this one.
	var root := ProjectSettings.globalize_path("res://").path_join("..").simplify_path()
	print("Building the module for the exported game ...")
	var output := []
	var result := OS.execute("uv", ["run", "--directory", root, "python", "-m", "SCons",
			"-j%d" % OS.get_processor_count(), "target=template_release"], output, true)
	if result != 0:
		print("".join(output).right(3000))
		get_export_platform().add_message(EditorExportPlatform.EXPORT_MESSAGE_ERROR, "Ignition",
				"The module could not be built, so the exported game may crash. In the project folder, run: uv run scons target=template_release")
