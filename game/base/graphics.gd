extends Node
## Turns the settings of the player into a picture. Autoload [code]Graphics[/code].
##
## What belongs to a planet (clouds, landscape, plants) is applied by the scene that shows it.

signal picture_taken(path: String)

const LEVELS := ["Low", "Medium", "High"]
## Low: clear sky. Medium: one layer. High: layered sky. Volumes are manual only.
## Presets never overwrite explicit precipitation or shadow preferences.
## Auto follows the cloud setting without writing the resolved level to disk.
const AUTO_PRECIPITATION := -1
const PRESETS := [
	{"render_scale": 0.7, "smoothing": 0, "shadows": 0, "clouds": 0, "landscape": 0, "plants": 0},
	{"render_scale": 0.85, "smoothing": 1, "shadows": 1, "clouds": 1, "landscape": 1, "plants": 1},
	{"render_scale": 1.0, "smoothing": 2, "shadows": 2, "clouds": 2, "landscape": 2, "plants": 2},
]
const PIXELS_PER_CELL := [16.0, 11.0, 8.0]
const THINGS_REACH := [0.45, 0.7, 1.0]
const PICTURES := "user://screenshots"

var _rate := Label.new()


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	var front := CanvasLayer.new()
	front.layer = 100
	add_child(front)
	_rate.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	_rate.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_rate.offset_left = 4.0
	_rate.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rate.add_theme_font_size_override("font_size", 13)
	_rate.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	_rate.add_theme_constant_override("outline_size", 4)
	front.add_child(_rate)
	Settings.changed.connect(func(section: String, key: String) -> void:
		if section == "graphics" and key not in ["cloud_shadows", "precipitation"]:
			apply())
	apply()


func _process(_delta: float) -> void:
	_rate.visible = Settings.get_value("game", "show_rate")
	if _rate.visible:
		_rate.text = "%d pictures/s" % Engine.get_frames_per_second()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"screenshot") and DisplayServer.get_name() != "headless":
		DirAccess.make_dir_recursive_absolute(PICTURES)
		var now := Time.get_datetime_string_from_system().replace(":", "-").replace("T", " ")
		var path := "%s/ignition %s.png" % [PICTURES, now]
		if get_viewport().get_texture().get_image().save_png(path) == OK:
			picture_taken.emit(ProjectSettings.globalize_path(path))


## Number of the preset that fits the present settings, -1: the player has chosen by himself.
func get_preset() -> int:
	for level in PRESETS.size():
		if PRESETS[level].keys().all(func(key: String) -> bool: return is_equal_approx(Settings.get_value("graphics", key), PRESETS[level][key])):
			return level
	return -1


func set_preset(level: int) -> void:
	for key: String in PRESETS[level]:
		Settings.set_value("graphics", key, PRESETS[level][key])


func precipitation_level() -> int:
	var choice: int = Settings.get_value("graphics", "precipitation")
	if choice == AUTO_PRECIPITATION:
		return 0 if Settings.get_value("graphics", "clouds") == 0 else 1
	return choice


func apply() -> void:
	var view := get_tree().root
	var render_scale: float = Settings.get_value("graphics", "render_scale")
	view.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR if render_scale < 0.99 else Viewport.SCALING_3D_MODE_BILINEAR
	view.scaling_3d_scale = clampf(render_scale, 0.4, 1.0)
	var smoothing: int = Settings.get_value("graphics", "smoothing")
	view.msaa_3d = [Viewport.MSAA_DISABLED, Viewport.MSAA_2X, Viewport.MSAA_4X][smoothing]
	view.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA if smoothing == 0 else Viewport.SCREEN_SPACE_AA_SMAA
	var shadows: int = Settings.get_value("graphics", "shadows")
	RenderingServer.directional_shadow_atlas_set_size([1024, 2048, 4096][shadows], true)
	RenderingServer.directional_soft_shadow_filter_set_quality([RenderingServer.SHADOW_QUALITY_HARD, RenderingServer.SHADOW_QUALITY_SOFT_LOW, RenderingServer.SHADOW_QUALITY_SOFT_HIGH][shadows])
	Engine.max_fps = Settings.get_value("graphics", "frame_limit")
	if DisplayServer.get_name() == "headless":
		return
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if Settings.get_value("graphics", "vsync") else DisplayServer.VSYNC_DISABLED)
	var wanted := DisplayServer.WINDOW_MODE_FULLSCREEN if Settings.get_value("graphics", "fullscreen") else DisplayServer.WINDOW_MODE_WINDOWED
	var now := DisplayServer.window_get_mode()
	# A maximised window is a window too.
	if (now == DisplayServer.WINDOW_MODE_FULLSCREEN) != (wanted == DisplayServer.WINDOW_MODE_FULLSCREEN):
		DisplayServer.window_set_mode(wanted)


## For the planet of a scene.
func apply_to_world(world: IgnWorldView, key := "") -> void:
	if key == "" or key == "clouds":
		world.cloud_quality = Settings.get_value("graphics", "clouds")
	if key == "" or key == "clouds" or key == "cloud_shadows":
		world.cloud_shadows = world.clouds and Settings.get_value("graphics", "cloud_shadows")
	if key == "" or key == "landscape":
		world.pixels_per_cell = PIXELS_PER_CELL[Settings.get_value("graphics", "landscape")]
	if key == "" or key == "plants":
		world.things_reach = THINGS_REACH[Settings.get_value("graphics", "plants")]
