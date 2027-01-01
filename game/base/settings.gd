extends Node
## Settings of the player, stored apart from save games. Autoload [code]Settings[/code].

signal changed(section: String, key: String)

const DEFAULTS := {
	"sound": {"master": 0.8, "music": 0.35, "engines": 0.8, "effects": 0.8, "interface": 0.6, "mute_in_background": true},
	"game": {"autosave_minutes": 5, "assistance": true, "mouse_speed": 1.0, "invert_mouse": false, "show_rate": false,
		"launch_view": 0, "balloons": true},
	"graphics": {"fullscreen": false, "vsync": true, "frame_limit": 0,
		"render_scale": 1.0, "smoothing": 2, "shadows": 2, "clouds": 2, "cloud_shadows": false, "precipitation": -1,
		"landscape": 2, "plants": 2},
	"access": {"lightning": false, "text_size": 1.0, "camera_shake": 1.0, "hold_to_run": true},
	"pad": {"dead_zone": 0.2},
}

var path := "user://settings.cfg"

var _file := ConfigFile.new()


func _ready() -> void:
	load_file()
	Actions.install()


func load_file() -> void:
	_file = ConfigFile.new()
	if FileAccess.file_exists(path):
		var error := _file.load(path)
		if error != OK:
			push_warning("Settings could not be read and start from the beginning: " + error_string(error))
			_file = ConfigFile.new()


## Without [param fallback], the value from [constant DEFAULTS] is used.
func get_value(section: String, key: String, fallback: Variant = null) -> Variant:
	if fallback == null:
		fallback = DEFAULTS.get(section, {}).get(key)
	return _file.get_value(section, key, fallback)


## Takes effect at once and is saved.
func set_value(section: String, key: String, value: Variant) -> void:
	if _file.has_section_key(section, key) and _file.get_value(section, key) == value:
		return
	_file.set_value(section, key, value)
	_save()
	changed.emit(section, key)


func clear_section(section: String) -> void:
	if _file.has_section(section):
		_file.erase_section(section)
		_save()
		changed.emit(section, "")


func _save() -> void:
	var error := _file.save(path)
	if error != OK:
		push_warning("Settings could not be saved: " + error_string(error))
