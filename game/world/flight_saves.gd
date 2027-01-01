class_name FlightSaves
extends Node
## Save games: those with a name, the quick one, and those that the game writes by itself.

const QUICK := "quick"
const AUTOMATIC: PackedStringArray = ["auto_1", "auto_2", "auto_3"] ## The oldest one is overwritten.
const RETRY := 5.0 ## s
const PICTURE_HEIGHT := 216

var can_save := func() -> String: return "" ## Why not, or nothing.
var describe := func() -> Dictionary: return {} ## title, place, played

var _wait := INF
var settlement_key := "" ## Empty for the original world.


func _ready() -> void:
	Settings.changed.connect(_on_setting)
	restart_clock()


func _on_setting(section: String, key: String) -> void:
	if section == "game" and key == "autosave_minutes":
		restart_clock()


func restart_clock() -> void:
	var minutes: float = Settings.get_value("game", "autosave_minutes")
	_wait = minutes * 60.0 if minutes > 0.0 else INF


## After the next pictures, when the screen shows the new situation.
func save_soon(seconds := 0.1) -> void:
	if is_finite(_wait):
		_wait = minf(_wait, seconds)


func _process(delta: float) -> void:
	_wait -= delta
	if _wait > 0.0:
		return
	if can_save.call() != "":
		_wait = RETRY
		return
	save_automatically(take_picture(get_viewport()))


## Also when the player leaves, whatever he has chosen for the time between.
func save_automatically(picture: Image) -> Error:
	restart_clock()
	return _save(_get_oldest(), picture, true)


func save(save_name: String, picture: Image) -> Error:
	return _save(save_name, picture, false)


func _save(save_name: String, picture: Image, automatic: bool) -> Error:
	var about: Dictionary = describe.call()
	var rocket: String = about["title"]
	about["automatic"] = automatic
	if automatic:
		about["title"] = "Automatic: " + rocket
	elif save_name == QUICK:
		about["title"] = "Quick save: " + rocket
	else:
		# When it overwrites a file, only the name of that file is known.
		var before: String = Saves.read_file(save_name).get("about", {}).get("title", "")
		about["title"] = before if before.validate_filename() == save_name else save_name
	return Saves.save(save_name, about, picture)


func _get_oldest() -> String:
	var ages := {}
	for info in Saves.get_infos(SavesPage.SECTION):
		ages[info["name"]] = info["saved_unix"]
	var out := AUTOMATIC[0]
	for slot in AUTOMATIC:
		if ages.get(slot, 0.0) < ages.get(out, 0.0):
			out = slot
	return out


## Empty: everything went well.
func load_save(save_name: String) -> String:
	var content := Saves.read_file(save_name)
	if content.is_empty():
		return "Nothing saved yet." if not FileAccess.file_exists(Saves.path_of(save_name)) else "This save game is damaged."
	if not content["sections"].has(String(SavesPage.SECTION)):
		return "This is not a save game of a flight."
	var section = content.sections[String(SavesPage.SECTION)]
	if not section is Dictionary or not section.get("data") is Dictionary:
		return "This save game is damaged."
	var flight: Dictionary = section.data
	if flight.get("settlement_key", "") != settlement_key:
		return "This flight belongs to a different settlement layout. Start a new game or use the matching world."
	restart_clock()
	match Saves.load_save(save_name):
		OK:
			return ""
		ERR_FILE_UNRECOGNIZED:
			return "This save game belongs to a newer version of the game."
	return "This save game cannot be loaded."


## A small copy of what the screen shows.
static func take_picture(view: Viewport) -> Image:
	if DisplayServer.get_name() == "headless":
		return null
	var out := view.get_texture().get_image()
	if out == null or out.is_empty():
		return null
	out.convert(Image.FORMAT_RGB8)
	@warning_ignore("integer_division")
	out.resize(maxi(out.get_width() * PICTURE_HEIGHT / out.get_height(), 1), PICTURE_HEIGHT, Image.INTERPOLATE_TRILINEAR)
	return out
