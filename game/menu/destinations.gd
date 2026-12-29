extends Control
## Shared surface locations. Only the active walker or vehicle changes selection.

signal chosen(item: SurfaceNavigation.Destination)
signal show_on_map(item: SurfaceNavigation.Destination)
signal removed(item: SurfaceNavigation.Destination)
signal changed

const GROUPS := {&"base": "Bases", &"discovered": "Discovered", &"personal": "My locations"}

var navigation: SurfaceNavigation
var world: IgnWorldView
var observer: Callable ## Current world position, sampled when Mark is pressed.
var _active: SurfaceNavigation.Destination
var _picked: SurfaceNavigation.Destination
var _previous_set: Actions.Set
var _previous_mouse: Input.MouseMode
var _was_paused := false
var _edit_mode := ""
var _mark_body: StringName
var _mark_place: Vector2
var _planet := OptionButton.new()
var _list := ItemList.new()
var _note: Label
var _select: Button
var _show_map: Button
var _clear: Button
var _mark: Button
var _rename: Button
var _delete: Button
var _buttons := HBoxContainer.new()
var _editor := HBoxContainer.new()
var _name_field := LineEdit.new()
var _confirm: Button


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	theme = MenuLook.get_theme()
	hide()


func _ready() -> void:
	var shade := ColorRect.new()
	shade.color = Color(0.015, 0.035, 0.06, 0.48)
	add_child(shade)
	shade.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var panel := PanelContainer.new()
	add_child(panel)
	panel.set_anchors_and_offsets_preset(PRESET_CENTER)
	panel.offset_left = -354
	panel.offset_right = 354
	panel.offset_top = -284
	panel.offset_bottom = 284
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 12)
	panel.add_child(column)
	var header := HBoxContainer.new()
	column.add_child(header)
	MenuLook.label(header, "Destinations", 26).size_flags_horizontal = SIZE_EXPAND_FILL
	_show_map = MenuLook.button(header, "Show on map", _inspect, "Look at this place without changing guidance")
	MenuLook.button(header, "Close", close, "Return to the game", &"back")
	var filter := HBoxContainer.new()
	column.add_child(filter)
	MenuLook.label(filter, "Planet   ", 17, MenuLook.DIM)
	filter.add_child(_planet)
	_planet.size_flags_horizontal = SIZE_EXPAND_FILL
	_planet.item_selected.connect(func(_index: int): _refresh(_active))
	column.add_child(_list)
	_list.size_flags_vertical = SIZE_EXPAND_FILL
	_list.add_theme_constant_override("v_separation", 6)
	_list.add_theme_stylebox_override("panel", MenuLook.box(Color(0.025, 0.04, 0.06, 0.86)))
	_list.item_selected.connect(_pick)
	_list.item_activated.connect(func(index: int):
		_pick(index)
		if _picked:
			_choose(_picked))
	_note = MenuLook.label(column, "", 16, SurfaceNavigation.CYAN)
	_note.clip_text = true
	column.add_child(_buttons)
	_buttons.add_theme_constant_override("separation", 8)
	_mark = MenuLook.button(_buttons, "Mark current location", _begin_edit.bind("Mark"))
	_rename = MenuLook.button(_buttons, "Rename", _begin_edit.bind("Rename"))
	_delete = MenuLook.button(_buttons, "Delete", _begin_edit.bind("Delete"))
	var spacer := Control.new()
	spacer.size_flags_horizontal = SIZE_EXPAND_FILL
	_buttons.add_child(spacer)
	_clear = MenuLook.button(_buttons, "Clear destination", _choose.bind(null))
	_select = MenuLook.button(_buttons, "Select", func(): _choose(_picked))
	_select.add_theme_color_override("font_color", SurfaceNavigation.CYAN)
	column.add_child(_editor)
	_editor.add_child(_name_field)
	_name_field.size_flags_horizontal = SIZE_EXPAND_FILL
	_name_field.max_length = 48
	_name_field.placeholder_text = "Location name"
	_name_field.text_submitted.connect(func(_text: String): _commit())
	_confirm = MenuLook.button(_editor, "Save", _commit)
	MenuLook.button(_editor, "Cancel", _cancel)
	_editor.hide()


func open(selected: SurfaceNavigation.Destination, pause_simulation: bool) -> void:
	if visible:
		return
	_active = selected
	_previous_set = Actions.active_set
	_previous_mouse = Input.mouse_mode
	_was_paused = get_tree().paused
	if pause_simulation:
		get_tree().paused = true
	# Also block polled movement and throttle keys while typing in live mode.
	Actions.activate(Actions.Set.NAVIGATION)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_planet.clear()
	for body in world.system.bodies:
		if not body.terrain:
			continue
		_planet.add_item(body.display_name)
		_planet.set_item_metadata(_planet.item_count - 1, body.id)
	_select_body(world.get_reference())
	show()
	_fit()
	_refresh(_active)
	_list.grab_focus()


func close() -> void:
	if not visible:
		return
	_cancel()
	hide()
	if Actions.active_set == Actions.Set.NAVIGATION:
		Actions.activate(_previous_set)
	Input.mouse_mode = _previous_mouse
	get_tree().paused = _was_paused


func _exit_tree() -> void:
	close()


func _fit() -> void:
	var screen := get_viewport().get_visible_rect().size
	var factor := maxf(0.01, minf(MenuLook.get_scale(get_viewport()), minf(screen.x / 746.0, screen.y / 610.0)))
	scale = Vector2.ONE * factor
	size = screen / factor


func _process(_delta: float) -> void:
	if visible:
		_fit()


func _select_body(body: StringName) -> void:
	for index in _planet.item_count:
		if _planet.get_item_metadata(index) == body:
			_planet.select(index)
			return


## In live mode discoveries can arrive while the list is open. Editing refreshes on exit.
func refresh_discoveries() -> void:
	if visible and _edit_mode.is_empty():
		_refresh(_picked)


func _refresh(highlight: SurfaceNavigation.Destination) -> void:
	_list.clear()
	_picked = null
	for kind: StringName in GROUPS:
		var heading := _list.add_item(GROUPS[kind], null, false)
		_list.set_item_custom_fg_color(heading, MenuLook.ORANGE)
		var empty := true
		for item in navigation.places.values():
			if item.body != _planet.get_selected_metadata() or item.kind != kind:
				continue
			empty = false
			var index := _list.add_item("    " + item.title)
			_list.set_item_metadata(index, item.id)
			if item == _active:
				_list.set_item_custom_fg_color(index, SurfaceNavigation.CYAN)
			if item == highlight:
				_list.select(index)
				_picked = item
		if empty:
			var blank := _list.add_item("    —", null, false)
			_list.set_item_custom_fg_color(blank, MenuLook.DIM)
	_list.ensure_current_is_visible()
	_note.text = "No destination selected"
	if _active:
		for body in world.system.bodies:
			if body.id == _active.body:
				_note.text = "Selected: %s  ·  %s" % [_active.title, body.display_name]
				break
	_clear.disabled = not _active
	_mark.disabled = not world.get_body_def().terrain
	_buttons_for_selection()


func _pick(index: int) -> void:
	var key = _list.get_item_metadata(index)
	_picked = navigation.places.get(key) if key != null else null
	_buttons_for_selection()


func _buttons_for_selection() -> void:
	_select.disabled = not _picked
	_show_map.disabled = not _picked
	_rename.disabled = not _picked or _picked.kind != &"personal"
	_delete.disabled = _rename.disabled


func _choose(item: SurfaceNavigation.Destination) -> void:
	close()
	chosen.emit(item)


func _inspect() -> void:
	if _picked and _edit_mode.is_empty():
		close()
		show_on_map.emit(_picked)


func _begin_edit(mode: String) -> void:
	if mode != "Mark" and (not _picked or _picked.kind != &"personal"):
		return
	if mode == "Mark":
		if not world.get_body_def().terrain:
			return
		_mark_body = world.get_reference()
		_mark_place = world.get_place(observer.call())
		_select_body(_mark_body)
		_refresh(null)
	_edit_mode = mode
	_show_map.disabled = true
	_planet.disabled = true
	_list.mouse_filter = MOUSE_FILTER_IGNORE
	_list.focus_mode = FOCUS_NONE
	_buttons.hide()
	_editor.show()
	_name_field.visible = mode != "Delete"
	_name_field.text = _picked.title if _picked else ""
	_confirm.text = "Delete" if mode == "Delete" else "Save"
	if mode == "Delete":
		_note.text = "Delete “%s” for all vehicles and crew?" % _picked.title
	else:
		_note.text = "Name this location on " + _planet.text if mode == "Mark" else "Rename this location"
		_name_field.grab_focus()
		_name_field.select_all()


func _cancel() -> void:
	_edit_mode = ""
	_planet.disabled = false
	_list.mouse_filter = MOUSE_FILTER_STOP
	_list.focus_mode = FOCUS_ALL
	_editor.hide()
	_buttons.show()


func _commit() -> void:
	var title := _name_field.text.strip_edges()
	var item := _picked
	match _edit_mode:
		"Mark", "Rename":
			var body := _mark_body if _edit_mode == "Mark" else item.body
			if not navigation.valid_name(title, body, item):
				_note.text = "Enter a name not already used on this planet."
				return
			if _edit_mode == "Mark":
				item = navigation.mark(title, body, _mark_place)
			else:
				item.title = title
		"Delete":
			navigation.places.erase(item.id)
			if _active == item:
				_active = null
			removed.emit(item)
			item = null
		_:
			return
	_cancel()
	_refresh(item)
	_list.grab_focus()
	changed.emit()


func _input(event: InputEvent) -> void:
	if not visible:
		return
	if event.is_action_pressed(&"menu"):
		if _edit_mode.is_empty():
			close()
		else:
			_cancel()
			_refresh(_picked)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed(&"destinations") and _edit_mode.is_empty():
		close()
		get_viewport().set_input_as_handled()


func _unhandled_input(_event: InputEvent) -> void:
	if visible:
		get_viewport().set_input_as_handled()
