class_name SettingsPage
extends MenuPage
## Controls, sound, picture and game. Everything takes effect at once and is saved at once.

const TABS := ["Controls", "Sound", "Picture", "Game"]
const CUSTOM := "My own"

var _tabs: Array[Button] = []
var _lines: VBoxContainer
var _tab := 0
var _note: Label
var _hangar_help: Label
var _listens := [] ## [action, slot, button] while the next key is awaited.
var _keys: Dictionary[String, Button] = {}


func _init() -> void:
	super("Settings", 980.0, 700.0)
	var tabs := HBoxContainer.new()
	box.add_child(tabs)
	for k in TABS.size():
		var tab := MenuLook.button(tabs, TABS[k], show_tab.bind(k))
		tab.toggle_mode = true
		tab.custom_minimum_size.x = 150.0
		_tabs.append(tab)
	_lines = MenuLook.list(box, 6)
	_note = MenuLook.label(box, "", 15, MenuLook.DIM)
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART


func refresh() -> void:
	show_tab(_tab)


func show_tab(tab: int) -> void:
	_tab = tab
	_stop_listening()
	for k in _tabs.size():
		_tabs[k].set_pressed_no_signal(k == tab)
	MenuLook.clear(_lines)
	_keys.clear()
	_note.text = ""
	match tab:
		0:
			_show_controls()
		1:
			_show_sound()
		2:
			_show_picture()
		3:
			_show_game()


# --- Kinds of lines

func _line(text: String, hint := "") -> HBoxContainer:
	var out := HBoxContainer.new()
	out.add_theme_constant_override("separation", 14)
	_lines.add_child(out)
	var words := MenuLook.label(out, text, 17)
	words.custom_minimum_size.x = 330.0
	words.tooltip_text = hint
	words.mouse_filter = Control.MOUSE_FILTER_PASS
	return out


func _heading(text: String) -> void:
	if _lines.get_child_count() > 0:
		var gap := Control.new()
		gap.custom_minimum_size.y = 6.0
		_lines.add_child(gap)
	MenuLook.label(_lines, text, 20, MenuLook.ORANGE)


## A slider for a number. `show_`: how the number is written.
func _slider(text: String, section: String, key: String, from: float, to: float, step: float, show_: Callable, hint := "") -> void:
	var line := _line(text, hint)
	var slider := HSlider.new()
	slider.min_value = from
	slider.max_value = to
	slider.step = step
	slider.value = Settings.get_value(section, key)
	slider.custom_minimum_size = Vector2(380, 30)
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	line.add_child(slider)
	var number := MenuLook.label(line, show_.call(slider.value), 17, MenuLook.DIM)
	slider.value_changed.connect(func(value: float) -> void:
		number.text = show_.call(value)
		Settings.set_value(section, key, value))
	slider.drag_ended.connect(func(_changed: bool) -> void: Sound.play(&"click"))


func _switch(text: String, section: String, key: String, hint := "") -> CheckButton:
	var line := _line(text, hint)
	var switch := CheckButton.new()
	switch.button_pressed = Settings.get_value(section, key)
	switch.toggled.connect(func(on: bool) -> void:
		Sound.play(&"click")
		Settings.set_value(section, key, on)
		if section == "graphics":
			refresh())
	line.add_child(switch)
	return switch


## `choices`: [text, value] for each.
func _choice(text: String, section: String, key: String, choices: Array, hint := "") -> void:
	var line := _line(text, hint)
	var now: Variant = Settings.get_value(section, key)
	for choice: Array in choices:
		var button := MenuLook.button(line, choice[0], func() -> void:
			Settings.set_value(section, key, choice[1])
			show_tab(_tab))
		button.toggle_mode = true
		button.set_pressed_no_signal(now == choice[1])
		button.custom_minimum_size.x = 105.0


func _percent(value: float) -> String:
	return "%d %%" % roundi(value * 100.0)


# --- Pages

func _show_sound() -> void:
	_slider("Everything", "sound", "master", 0.0, 1.0, 0.05, _percent)
	_slider("Music", "sound", "music", 0.0, 1.0, 0.05, _percent)
	_slider("Engines", "sound", "engines", 0.0, 1.0, 0.05, _percent)
	_slider("Wind, separation, explosions", "sound", "effects", 0.0, 1.0, 0.05, _percent)
	_slider("Buttons", "sound", "interface", 0.0, 1.0, 0.05, _percent)
	_switch("Silent while another window is in front", "sound", "mute_in_background")


func _show_picture() -> void:
	var line := _line("Quality", "Sets sharpness, edges, shadows, clouds, landscape and plants. Cloud shadows and manual precipitation choices stay as chosen.")
	var preset := Graphics.get_preset()
	for level in Graphics.LEVELS.size():
		var button := MenuLook.button(line, Graphics.LEVELS[level], func() -> void:
			Graphics.set_preset(level)
			refresh())
		button.toggle_mode = true
		button.set_pressed_no_signal(level == preset)
		button.custom_minimum_size.x = 105.0
	if preset < 0:
		MenuLook.label(line, CUSTOM, 17, MenuLook.ORANGE)
	_slider("Sharpness", "graphics", "render_scale", 0.5, 1.0, 0.05, _percent, "Size of the picture that is calculated. Less is much faster and a little softer.")
	_choice("Smooth edges", "graphics", "smoothing", [["Little", 0], ["Medium", 1], ["Much", 2]])
	_choice("Shadows", "graphics", "shadows", [["Simple", 0], ["Medium", 1], ["Fine", 2]])
	_choice("Clouds", "graphics", "clouds", [["Off", 0], ["Simple", 1], ["Medium", 2], ["High", 3]], "Simple: one layer. Medium: banks and cirrus (High preset). High: nearby 3D clouds, extra GPU cost.")
	var cloud_shadows := _switch("Cloud shadows", "graphics", "cloud_shadows", "Moving shade on land and water. Requires clouds; uses extra GPU time.")
	cloud_shadows.disabled = Settings.get_value("graphics", "clouds") == 0
	_choice("Precipitation", "graphics", "precipitation",
		[["Auto", Graphics.AUTO_PRECIPITATION], ["Off", 0], ["Simple", 1], ["High", 2]],
		"Auto: Simple with clouds, Off without. High adds distant showers and splashes. Enable lightning flashes under Game.")
	_choice("Landscape", "graphics", "landscape", [["Coarse", 0], ["Medium", 1], ["Fine", 2]])
	_choice("Plants and stones", "graphics", "plants", [["Near", 0], ["Medium", 1], ["Far", 2]])
	_switch("Full screen", "graphics", "fullscreen")
	_switch("Wait for the monitor", "graphics", "vsync", "Prevents torn pictures. Off: as many pictures as possible.")
	_choice("Pictures per second", "graphics", "frame_limit", [["No limit", 0], ["30", 30], ["60", 60], ["120", 120]])
	_switch("Show pictures per second", "game", "show_rate")


func _show_game() -> void:
	_heading("Help")
	_switch("Sentences of the guide", "game", "assistance", "What to do next, at the top of the screen. The orange ring stays.")
	_choice("Save automatically", "game", "autosave_minutes", [["Never", 0], ["2 min", 2], ["5 min", 5], ["15 min", 15]], "Also before every launch and after every landing.")
	_heading("Mouse")
	_slider("Speed of the view", "game", "mouse_speed", 0.3, 3.0, 0.1, _percent)
	_choice("A launch begins with the view", "game", "launch_view", [["From the crowd", 0], ["Of the rocket", 1]], "The view changes by itself soon after the lift-off, or with a key at any time.")
	_switch("Speech balloons", "game", "balloons", "What the people around the launch pad say when they wave.")
	_switch("Upside down: mouse up looks down", "game", "invert_mouse")
	_heading("Comfort")
	_slider("Size of all texts", "access", "text_size", 0.8, 1.3, 0.05, _percent)
	_slider("Shaking of the camera", "access", "camera_shake", 0.0, 1.5, 0.1, _percent)
	_switch("Lightning flashes", "access", "lightning", "Show lightning and its glow during storms. Turn off to keep thunder without flashes.")
	_switch("Hold the key to run", "access", "hold_to_run", "Off: one press starts running, another one stops.")
	var gap := Control.new()
	gap.custom_minimum_size.y = 10.0
	_lines.add_child(gap)
	var line := _line("Your files", "Save games, rockets, pictures of the screen")
	MenuLook.button(line, "Open the folder", func() -> void: OS.shell_open(ProjectSettings.globalize_path("user://")))


# --- Controls

func _show_controls() -> void:
	_note.text = "Click a key, then press the new one: keyboard, mouse or gamepad. Right click removes it. Red: used twice in the same situation."
	for set_: Actions.Set in Actions.Set.values():
		if set_ in Actions.NOT_YET:
			continue
		var actions := Actions.LIST.keys().filter(func(action: StringName) -> bool: return Actions.LIST[action][0] == set_)
		if actions.is_empty():
			continue
		_heading(Actions.TITLES[set_])
		if set_ == Actions.Set.HANGAR:
			_hangar_help = MenuLook.label(_lines, "", 16, MenuLook.DIM)
			_hangar_help.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		for action: StringName in actions:
			var line := _line(Actions.LIST[action][1])
			for slot in Actions.SLOTS:
				var key := Button.new()
				key.custom_minimum_size.x = 205.0
				key.clip_text = true
				key.pressed.connect(_listen.bind(action, slot, key))
				key.gui_input.connect(_on_key_input.bind(action, slot))
				line.add_child(key)
				_keys["%s.%d" % [action, slot]] = key
	_heading("Gamepad")
	_slider("Dead zone of the sticks", "pad", "dead_zone", 0.05, 0.6, 0.05, _percent)
	var reset := _line("All keys as at the beginning")
	MenuLook.button(reset, "Reset", func() -> void:
		Actions.reset()
		_refresh_keys())
	_refresh_keys()


func _refresh_keys() -> void:
	_hangar_help.text = Actions.hangar_camera_help()
	for id: String in _keys:
		var action := StringName(id.get_slice(".", 0))
		var binding := Actions.get_binding(action, id.get_slice(".", 1).to_int())
		var key := _keys[id]
		var others := Actions.conflicts(action, binding)
		key.text = Actions.label_of(binding) if binding != "" else "–"
		key.add_theme_color_override("font_color", MenuLook.PALE if others.is_empty() else MenuLook.RED)
		key.tooltip_text = "" if others.is_empty() else "Also used for: " + ", ".join(others.map(func(other: StringName) -> String: return Actions.LIST[other][1]))


func _listen(action: StringName, slot: int, key: Button) -> void:
	_stop_listening()
	Sound.play(&"click")
	_listens = [action, slot, key]
	key.text = "Press a key ..."
	key.add_theme_color_override("font_color", MenuLook.ORANGE)
	key.release_focus() # Space and Enter would press the button again.


func _on_key_input(event: InputEvent, action: StringName, slot: int) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT and event.pressed and _listens.is_empty():
		Actions.bind(action, slot, "")
		_refresh_keys()


func takes_escape() -> bool:
	return not _listens.is_empty()


func is_listening() -> bool:
	return not _listens.is_empty()


func _stop_listening() -> void:
	if not _listens.is_empty():
		_listens = []
		_refresh_keys()


func _input(event: InputEvent) -> void:
	if _listens.is_empty() or not is_visible_in_tree():
		return
	if event is InputEventMouseMotion or event is InputEventScreenTouch:
		return
	get_viewport().set_input_as_handled()
	var counts: bool = event.is_pressed() and not event.is_echo()
	if event is InputEventJoypadMotion:
		counts = absf(event.axis_value) > 0.6
	if not counts:
		return
	var action: StringName = _listens[0]
	var slot: int = _listens[1]
	# The menu key always stays reachable: Escape stops listening instead.
	if event is InputEventKey and event.physical_keycode == KEY_ESCAPE and action != &"menu":
		_stop_listening()
		return
	var binding := Actions.event_to_text(event)
	if binding == "" or Actions.text_to_event(binding) == null:
		_note.text = "This key cannot be used."
		return
	_listens = []
	Actions.bind(action, slot, binding)
	_refresh_keys()
	Sound.play(&"click")
	var others := Actions.conflicts(action, binding)
	if not others.is_empty():
		_note.text = "%s is also used for \"%s\"." % [Actions.label_of(binding), Actions.LIST[others[0]][1]]
