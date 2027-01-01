class_name GameMenu
extends Control
## Main menu and pause menu, with all their pages. Escape goes back one page.

signal wants_new_game
signal wants_load(save_name: String)
signal wants_save(save_name: String)
signal wants_rocket(design: VesselDesign) ## Null: the same one again.
signal wants_hangar
signal wants_base ## On foot, beside the door of the hangar.
signal wants_finish ## Of the mission: the ship has landed at home.
signal wants_undo ## Back to the moment before the launch.
signal wants_morning
signal wants_mission(line: Dictionary) ## Of mission control.
signal wants_main_menu
signal wants_quit
signal opened
signal closed

var is_main := false ## The main menu, not a pause in a game.
var can_save := func() -> String: return "" ## Why not, or nothing.
var get_suggestion := func() -> String: return "" ## Name for a new save game.
var can_return_to_pad := func() -> bool: return false
var at_base := func() -> bool: return false ## On foot there already.
var can_finish := func() -> bool: return false
var can_undo := func() -> bool: return false
var can_wait_for_morning := func() -> bool: return false

var _shade: ColorRect
var _title: Label
var _column := VBoxContainer.new()
var _version: Label
var _buttons: VBoxContainer
var _note: Label
var _pages: Array[MenuPage] = []
var _open: Array[MenuPage] = [] ## The last one is visible.
var _settings := SettingsPage.new()
var _saves := SavesPage.new()
var rockets := RocketsPage.new()
var _credits := CreditsPage.new()
var missions := MissionsPage.new()


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	theme = MenuLook.get_theme()
	hide()


func _ready() -> void:
	_shade = ColorRect.new()
	_shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_shade)
	var column := _column
	column.set_anchors_and_offsets_preset(Control.PRESET_LEFT_WIDE)
	column.offset_left = 90.0
	column.offset_right = 470.0
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	column.add_theme_constant_override("separation", 26)
	add_child(column)
	_title = MenuLook.label(column, "IGNITION", 74)
	_title.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.5))
	_title.add_theme_constant_override("shadow_offset_y", 3)
	_buttons = VBoxContainer.new()
	_buttons.add_theme_constant_override("separation", 10)
	column.add_child(_buttons)
	_note = MenuLook.label(column, "", 16, MenuLook.ORANGE)
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_version = MenuLook.label(self, "Version %s" % ProjectSettings.get_setting("application/config/version", "in development"), 14, MenuLook.DIM)
	_version.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT, Control.PRESET_MODE_MINSIZE, 16)
	for page: MenuPage in [_settings, _saves, rockets, _credits, missions]:
		page.left.connect(back)
		add_child(page)
		_pages.append(page)
	_saves.chosen.connect(_on_save_chosen)
	missions.chosen.connect(func(line: Dictionary) -> void: _leave_with(wants_mission.emit.bind(line)))
	rockets.chosen.connect(func(design: VesselDesign) -> void: _leave_with(wants_rocket.emit.bind(design)))


func _process(_delta: float) -> void:
	if visible:
		MenuLook.fit(self)


# --- Opening and closing

func open_main() -> void:
	is_main = true
	_open_with_buttons()


func open_pause() -> void:
	is_main = false
	_open_with_buttons()
	get_tree().paused = true


func _open_with_buttons() -> void:
	_close_pages()
	_shade.color = Color(0.0, 0.01, 0.03, 0.12 if is_main else 0.6)
	_note.text = ""
	_version.visible = is_main
	_make_buttons()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	show()
	MenuLook.fit(self)
	_focus_first()
	opened.emit()


func close() -> void:
	_close_pages()
	hide()
	get_tree().paused = false
	closed.emit()


## Closes everything first, so that the game runs when it gets the wish.
func _leave_with(wish: Callable) -> void:
	close()
	wish.call()


func _make_buttons() -> void:
	MenuLook.clear(_buttons)
	if is_main:
		var infos := Saves.get_infos(SavesPage.SECTION)
		if not infos.is_empty():
			var newest: Dictionary = infos[0]
			_add("Continue", func() -> void: _leave_with(wants_load.emit.bind(newest["name"])), "%s, %s" % [newest.get("title", newest["name"]), newest["saved_at"]])
		_add("New game", func() -> void: _leave_with(wants_new_game.emit))
		_add("Load", _show_saves.bind(false)).disabled = infos.is_empty()
	else:
		_add("Continue", close)
		if can_finish.call():
			_add("Finish the mission", func() -> void: _leave_with(wants_finish.emit), "Everybody who has landed here goes home.")
		var problem: String = can_save.call()
		var save_button := _add("Save", _show_saves.bind(true), problem)
		save_button.disabled = problem != ""
		_add("Load", _show_saves.bind(false))
		_add("Mission control", show_page.bind(missions), "All vessels, and what they do")
		if can_undo.call():
			_add("Back to before the launch", func() -> void: _leave_with(wants_undo.emit), "Nothing of this flight has ever happened.")
		if can_return_to_pad.call():
			_add("To the rocket on the launch pad", func() -> void: _leave_with(wants_rocket.emit.bind(null)), "What lies on the desk stays there.")
		if at_base.call():
			_add("To the hangar", func() -> void: _leave_with(wants_hangar.emit))
		else:
			_add("To the base", func() -> void: _leave_with(wants_base.emit), "On foot, at the door of the hangar. Everything else goes on.")
		_add("Another rocket", show_page.bind(rockets), "Everything else goes on.")
		if can_wait_for_morning.call():
			_add("Wait for morning", func() -> void: _leave_with(wants_morning.emit))
	_add("Settings", show_page.bind(_settings))
	if is_main:
		_add("Credits", show_page.bind(_credits))
		_add("Quit", func() -> void: wants_quit.emit())
	else:
		var trouble: String = can_save.call()
		_add("Main menu", func() -> void: _leave_with(wants_main_menu.emit),
			"The game is saved automatically." if trouble == "" else "This moment is not saved. %s" % trouble)


func _add(text: String, action: Callable, hint := "") -> Button:
	var out := MenuLook.button(_buttons, text, action, hint)
	out.custom_minimum_size = Vector2(360, 50 if is_main else 46)
	out.alignment = HORIZONTAL_ALIGNMENT_LEFT
	out.add_theme_font_size_override("font_size", 21)
	return out


func _focus_first() -> void:
	# Only for keyboard and gamepad; with the mouse the frame would disturb.
	for button in _buttons.get_children():
		if not (button as Button).disabled:
			(button as Button).grab_focus(true)
			return


## A sentence below the buttons.
func say(text: String) -> void:
	_note.text = text


# --- Pages

func show_page(page: MenuPage) -> void:
	if not _open.is_empty():
		_open[-1].hide()
	_open.append(page)
	page.refresh()
	page.show()
	_column.hide()
	_shade.color.a = 0.4 if is_main else 0.6


func back() -> void:
	if _open.is_empty():
		if not is_main:
			close()
		return
	_open.pop_back().hide()
	if not _open.is_empty():
		_open[-1].refresh()
		_open[-1].show()
	else:
		_column.show()
		_shade.color.a = 0.12 if is_main else 0.6
		_make_buttons()
		_focus_first()


func _close_pages() -> void:
	for page in _open:
		page.hide()
	_open.clear()
	_column.show()


func _show_saves(for_saving: bool) -> void:
	_saves.saves = for_saving
	_saves.suggestion = get_suggestion.call()
	show_page(_saves)


func _on_save_chosen(save_name: String) -> void:
	if _saves.saves:
		wants_save.emit(save_name) # It answers with say().
		back()
	else:
		_leave_with(wants_load.emit.bind(save_name))


func _input(event: InputEvent) -> void:
	if not event.is_action_pressed(&"menu"):
		return
	if not visible:
		return # The game opens it, because it wants to take a picture before.
	if not _open.is_empty() and _open[-1].takes_escape():
		return
	get_viewport().set_input_as_handled()
	Sound.play(&"back")
	back()
