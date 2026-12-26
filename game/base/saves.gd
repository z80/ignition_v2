extends Node
## Save games. Autoload [code]Saves[/code].
##
## Each part of the game registers one section with a version number and writes only that. Old
## versions are upgraded step by step. Sections that nobody knows, for example from an extension
## that is not installed, are kept and written again.

const FORMAT := 1

var folder := "user://saves"

var _sections: Dictionary[StringName, Dictionary] = {}
var _unknown := {}


## [param write] returns a Dictionary, [param read] receives one. [param upgrades] maps an old
## version to a Callable that receives its data and returns the data of the next version.
func register(section: StringName, version: int, write: Callable, read: Callable, upgrades: Dictionary = {}) -> void:
	assert(PermanentName.is_valid(section), "Section names are permanent names.")
	_sections[section] = {"version": version, "write": write, "read": read, "upgrades": upgrades}


func unregister(section: StringName) -> void:
	_sections.erase(section)


## [param about]: what a list of save games shows, for example title and place. [param picture]: a small
## view of the game.
func save(save_name: String, about := {}, picture: Image = null) -> Error:
	var sections := _unknown.duplicate()
	for id in _sections:
		var data: Dictionary = _sections[id]["write"].call()
		sections[id] = {"version": _sections[id]["version"], "data": data}
	var content := {
		"format": FORMAT,
		"name": save_name,
		"game_version": ProjectSettings.get_setting("application/config/version", "development"),
		"saved_at": Time.get_datetime_string_from_system(false, true),
		"saved_unix": Time.get_unix_time_from_system(),
		"about": about,
		"sections": sections,
	}
	DirAccess.make_dir_recursive_absolute(folder)
	# Write a second file first: a crash while saving never destroys the old save.
	var path := path_of(save_name)
	var file := FileAccess.open(path + ".new", FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(JSON.stringify(content, "\t", false, true))
	file.close()
	if file.get_error() != OK:
		return file.get_error()
	if picture:
		picture.save_jpg(path.get_basename() + ".jpg", 0.85)
	elif FileAccess.file_exists(path.get_basename() + ".jpg"):
		DirAccess.remove_absolute(path.get_basename() + ".jpg")
	return DirAccess.rename_absolute(path + ".new", path)


## Nothing in the game changes unless the whole file can be read.
func load_save(save_name: String) -> Error:
	var content := read_file(save_name)
	if content.is_empty():
		return ERR_FILE_CORRUPT if FileAccess.file_exists(path_of(save_name)) else ERR_FILE_NOT_FOUND
	if content.get("format", 0) > FORMAT:
		return ERR_FILE_UNRECOGNIZED
	var ready := {}
	var unknown := {}
	for id: String in content["sections"]:
		var stored: Dictionary = content["sections"][id]
		if not _sections.has(StringName(id)):
			unknown[id] = stored
			continue
		var section := _sections[StringName(id)]
		var version := int(stored["version"])
		var data: Dictionary = stored["data"]
		if version > section["version"]:
			push_warning("The save '%s' was made with a newer version of the game." % save_name)
			return ERR_FILE_UNRECOGNIZED
		while version < section["version"]:
			if not section["upgrades"].has(version):
				push_warning("Section '%s' of version %d cannot be upgraded." % [id, version])
				return ERR_FILE_UNRECOGNIZED
			data = section["upgrades"][version].call(data)
			version += 1
		ready[StringName(id)] = data
	_unknown = unknown
	for id: StringName in _sections:
		_sections[id]["read"].call(ready.get(id, {}))
	return OK


## The raw content, for lists of save games. Empty if it cannot be read.
func read_file(save_name: String) -> Dictionary:
	var path := path_of(save_name)
	if not FileAccess.file_exists(path):
		return {}
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(path)) != OK or not json.data is Dictionary:
		return {}
	return json.data if json.data.get("sections") is Dictionary else {}


func get_names() -> PackedStringArray:
	var names := PackedStringArray()
	for file in DirAccess.get_files_at(folder):
		if file.ends_with(".json"):
			names.append(file.get_basename())
	return names


## For lists: name, title, place, date and so on of all save games that contain [param section]. The
## newest one comes first.
func get_infos(section: StringName) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for save_name in get_names():
		var content := read_file(save_name)
		if content.is_empty() or not content["sections"].has(String(section)):
			continue
		var info: Dictionary = content.get("about", {})
		info["name"] = save_name
		info["saved_at"] = content.get("saved_at", "")
		info["saved_unix"] = content.get("saved_unix", 0.0)
		out.append(info)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["saved_unix"] > b["saved_unix"])
	return out


func get_picture(save_name: String) -> Texture2D:
	var path := path_of(save_name).get_basename() + ".jpg"
	if not FileAccess.file_exists(path):
		return null
	var picture := Image.load_from_file(path)
	return ImageTexture.create_from_image(picture) if picture else null


func delete(save_name: String) -> void:
	for ending: String in [".json", ".jpg"]:
		var path := path_of(save_name).get_basename() + ending
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)


func path_of(save_name: String) -> String:
	return folder.path_join(save_name.validate_filename() + ".json")
