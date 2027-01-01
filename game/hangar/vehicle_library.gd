extends Window
## Selection is a preview only. The hangar receives an independent copy on an explicit action.

signal chosen(design: VesselDesign, folder: String)
signal file_changed(folder: String, previous: String, replacement: String)

var vehicles := VesselDesign.FOLDER
var assemblies := VesselDesign.ASSEMBLIES
var selected: VesselDesign
var folder := ""
var filename := ""
var rows: VBoxContainer
var tabs: Array[Button] = []
var _tab_group := ButtonGroup.new()
var picture: TextureRect
var preview := HBoxContainer.new()
var read_notes: Button
var notes_title: Label
var notes := RichTextLabel.new()
var figures := RichTextLabel.new()
var heading: Label
var modified: Label
var status: Label
var use: Button
var rename_button: Button
var duplicate_button: Button
var delete_button: Button
var naming := ConfirmationDialog.new()
var new_name := LineEdit.new()
var deletion := ConfirmationDialog.new()
var _rename := false
var _dock := false
var _frame := PanelContainer.new()
var _pictures := Thumbnails.new()
var _group := ButtonGroup.new()


func _init() -> void:
	hide()
	transient = true
	exclusive = true
	title = "Vehicle library"
	close_requested.connect(hide)


func _ready() -> void:
	add_child(_pictures)
	var panel := PanelContainer.new()
	panel.theme = MenuLook.get_theme()
	panel.add_theme_stylebox_override("panel", MenuLook.box(Color("101925"), 16.0))
	add_child(panel)
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var box := VBoxContainer.new()
	panel.add_child(box)
	var categories := HBoxContainer.new()
	categories.add_theme_constant_override("separation", 8)
	box.add_child(categories)
	for category: String in ["Ready-made", "My vehicles", "Subassemblies"]:
		var tab := MenuLook.button(categories, category, _change_tab.bind(tabs.size()))
		tab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tab.toggle_mode = true
		tab.button_group = _tab_group
		tabs.append(tab)
	box.add_child(HSeparator.new())
	var split := HBoxContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_theme_constant_override("separation", 16)
	box.add_child(split)
	rows = MenuLook.list(split, 4)
	rows.get_parent().custom_minimum_size.x = 252
	split.add_child(VSeparator.new())
	var details := VBoxContainer.new()
	details.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.add_child(details)
	var header := HBoxContainer.new()
	details.add_child(header)
	var identity := VBoxContainer.new()
	identity.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(identity)
	heading = MenuLook.label(identity, "Select a design", 24)
	heading.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	modified = MenuLook.label(identity, "", 14, MenuLook.DIM)
	read_notes = MenuLook.button(header, "Read full notes", func() -> void: _expand_notes(preview.visible))
	read_notes.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	preview.size_flags_vertical = Control.SIZE_EXPAND_FILL
	preview.size_flags_stretch_ratio = 1.28
	preview.add_theme_constant_override("separation", 14)
	details.add_child(preview)
	_frame.custom_minimum_size.x = 255
	_frame.add_theme_stylebox_override("panel", MenuLook.box(Color("1c2a3b"), 6))
	preview.add_child(_frame)
	figures.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	figures.add_theme_font_size_override("normal_font_size", 16)
	preview.add_child(figures)
	notes_title = MenuLook.label(details, "Description", 16, MenuLook.ORANGE)
	notes.selection_enabled = true
	notes.size_flags_vertical = Control.SIZE_EXPAND_FILL
	notes.add_theme_font_size_override("normal_font_size", 16)
	notes.add_theme_constant_override("line_separation", 0)
	notes.add_theme_stylebox_override("normal", MenuLook.box(Color("162230"), 10))
	details.add_child(notes)
	status = MenuLook.label(box, "", 14, MenuLook.DIM)
	status.custom_minimum_size.y = 22
	status.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	box.add_child(HSeparator.new())
	var actions := HBoxContainer.new()
	box.add_child(actions)
	rename_button = MenuLook.button(actions, "Rename", _name_item.bind(true))
	duplicate_button = MenuLook.button(actions, "Duplicate", _name_item.bind(false))
	delete_button = MenuLook.button(actions, "Delete", _ask_delete)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	actions.add_child(spacer)
	MenuLook.button(actions, "Close", hide)
	use = MenuLook.button(actions, "Open", _accept)
	use.add_theme_color_override("font_color", MenuLook.ORANGE)
	use.custom_minimum_size.x = 116
	naming.dialog_hide_on_ok = false
	new_name.max_length = 48
	new_name.custom_minimum_size.x = 350
	naming.add_child(new_name)
	add_child(naming)
	naming.confirmed.connect(_write_copy)
	new_name.text_submitted.connect(func(_text: String) -> void: _write_copy())
	deletion.title = "Delete design?"
	deletion.ok_button_text = "Delete"
	deletion.confirmed.connect(_delete_item)
	add_child(deletion)


func _unhandled_input(event: InputEvent) -> void:
	if visible and event.is_action_pressed(&"ui_cancel"):
		get_viewport().set_input_as_handled()
		hide()


func browse(action: String, dock: bool, show_prebuilt := true) -> void:
	_dock = dock
	use.text = action
	title = "Vehicle library  ·  " + action
	tabs[0].visible = show_prebuilt
	var initial := assemblies if action == "Merge" else vehicles
	if show_prebuilt and (dock or VesselDesign.get_saved_titles(initial).is_empty()):
		initial = ""
	_reload(initial)
	popup_centered_clamped(Vector2i(968, 672), 0.95)


func _change_tab(index: int) -> void:
	if tabs[index].visible:
		_reload(["", vehicles, assemblies][index])


func _reload(directory: String, prefer_name := "") -> void:
	_expand_notes(false)
	MenuLook.clear(rows)
	var current := ["", vehicles, assemblies].find(directory)
	tabs[current].button_pressed = true
	var options: Array[Button] = []
	var preferred: Button
	var names := ReadyMade.get_titles() if directory.is_empty() else Array(VesselDesign.get_saved_titles(directory))
	for item in names:
		var label := String(item)
		if _dock:
			var candidate := _read(directory, label)
			if candidate == null or candidate.as_payload() == null:
				continue
		var button := MenuLook.button(rows, label, select.bind(directory, label))
		button.toggle_mode = true
		button.button_group = _group
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.clip_text = true
		button.tooltip_text = label
		options.append(button)
		if label == prefer_name:
			preferred = button
	var scroll := rows.get_parent() as ScrollContainer
	scroll.scroll_vertical = 0
	if options.is_empty():
		var hint := "Use Save assembly in the hangar to add a section here." if directory == assemblies else "Use Save As in the hangar to add a vehicle here."
		_show_empty("No free docking ports" if _dock else "Nothing saved yet", "Try another category or fit a free docking port." if _dock else hint)
		return
	var initial := preferred if preferred else options[0]
	initial.button_pressed = true
	select(directory, initial.text)
	if preferred:
		scroll.ensure_control_visible.call_deferred(preferred)


func _read(directory: String, label: String) -> VesselDesign:
	if directory.is_empty():
		return ReadyMade.get_design(StringName(label))
	return VesselDesign.load_file(VesselDesign.path_of(label, directory))


func _expand_notes(expanded: bool) -> void:
	preview.visible = not expanded
	read_notes.text = "Show preview" if expanded else "Read full notes"
	notes.scroll_to_line(0)


func _show_empty(label: String, message: String) -> void:
	selected = null
	_expand_notes(false)
	read_notes.hide()
	notes_title.text = "Description"
	heading.text = label
	modified.text = ""
	figures.text = ""
	notes.text = ""
	status.text = message
	MenuLook.clear(_frame)
	use.disabled = true
	duplicate_button.disabled = true
	rename_button.disabled = true
	delete_button.disabled = true


func select(directory: String, label: String) -> void:
	folder = directory
	filename = label
	var vehicle := _read(directory, label)
	if not vehicle or vehicle.is_empty():
		_show_empty(label, "Cannot read this design. It may be damaged or require missing parts.")
		return
	selected = vehicle
	var stock := folder.is_empty()
	rename_button.disabled = stock
	delete_button.disabled = stock
	duplicate_button.disabled = false
	use.disabled = false
	heading.text = vehicle.title
	modified.text = "Ready-made  ·  read-only" if stock else "Saved design"
	if not stock:
		var stamp := FileAccess.get_modified_time(VesselDesign.path_of(label, folder))
		if stamp > 0:
			modified.text = "Modified  " + Time.get_datetime_string_from_unix_time(stamp, true) + " UTC"
	status.text = "Ready-made designs stay unchanged. Duplicate to save a personal copy." if stock else "Open a working copy and choose Notes to edit the description."
	if use.text == "Merge":
		status.text = "Merge puts a copy in your hand. The current vehicle stays on the desk."
	elif _dock:
		status.text = "Only designs with a free docking port are shown."
	notes_title.text = "Flight notes" if stock else "Description"
	read_notes.visible = not vehicle.description.is_empty()
	if not read_notes.visible:
		_expand_notes(false)
	notes.text = vehicle.description if not vehicle.description.is_empty() else "No description yet."
	notes.scroll_to_line(0)
	figures.text = performance(vehicle.duplicate())
	figures.scroll_to_line(0)
	# Give each render a fresh target. A late frame from the previous row cannot replace this one.
	MenuLook.clear(_frame)
	picture = TextureRect.new()
	picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_frame.add_child(picture)
	_pictures.photograph(vehicle.duplicate(), picture, 360)


static func performance(vehicle: VesselDesign) -> String:
	var root := Node3D.new()
	var parts := vehicle.build_parts(root, false)
	var facts := RocketFacts.new()
	facts.read(vehicle, parts, false)
	root.free()
	var seats := 0
	for part in vehicle.parts:
		seats += part.get_info().seats
	var lines := PackedStringArray([
		"%d %s   ·   %d %s" % [vehicle.parts.size(), "part" if vehicle.parts.size() == 1 else "parts", seats, "seat" if seats == 1 else "seats"],
		"Mass   %.2f t" % (facts.mass / 1000.0),
		"Price   %d" % roundi(facts.price),
	])
	if facts.stages.is_empty():
		lines.append("No powered stages")
	elif facts.speed_change > 0.0 and not vehicle.has_cockpit():
		lines.append("Δv   %d m/s" % roundi(facts.speed_change))
	for k in facts.stages.size():
		var stage: Dictionary = facts.stages[k]
		var estimate := "%d m/s" % roundi(stage.speed_change)
		if stage.jet_count > 0 or stage.thrust_space == 0.0:
			estimate = "%.1f kN static" % (stage.thrust_ground / 1000.0)
		lines.append("Stage %d   %s   ·   %s" % [k + 1, estimate, FlightHud.time(roundi(stage.duration))])
	return "\n".join(lines)


func _accept() -> void:
	if selected:
		hide()
		chosen.emit(selected.duplicate(), folder)


func _name_item(rename: bool) -> void:
	if not selected or (rename and folder.is_empty()):
		return
	_rename = rename
	naming.title = "Rename design" if rename else "Duplicate design"
	naming.ok_button_text = "Rename" if rename else "Duplicate"
	new_name.text = selected.title if rename else selected.title + " copy"
	naming.popup_centered()
	new_name.grab_focus()
	new_name.select_all()


func _write_copy() -> void:
	var label := new_name.text.strip_edges()
	if not selected or label.is_empty() or not label.is_valid_filename():
		naming.title = "Choose a valid name"
		return
	var directory := vehicles if folder.is_empty() else folder
	var path := VesselDesign.path_of(label, directory)
	if FileAccess.file_exists(path):
		naming.title = "Name already used. Choose another."
		return
	var copy := selected.duplicate()
	copy.title = label
	var error := copy.save(directory)
	if error != OK:
		naming.title = "Could not save: " + error_string(error)
		return
	naming.hide()
	if _rename:
		error = DirAccess.remove_absolute(VesselDesign.path_of(filename, folder))
		if error == OK:
			file_changed.emit(folder, filename, label)
	_reload(directory, label)
	if error != OK:
		status.text = "Saved the copy, but could not remove the original: " + error_string(error)


func _ask_delete() -> void:
	if selected and not folder.is_empty():
		deletion.dialog_text = "Delete “%s” from the library? This cannot be undone." % filename
		deletion.popup_centered()


func _delete_item() -> void:
	if not selected or folder.is_empty():
		return
	var error := DirAccess.remove_absolute(VesselDesign.path_of(filename, folder))
	if error != OK:
		status.text = "Could not delete: " + error_string(error)
		return
	file_changed.emit(folder, filename, "")
	_reload(folder)
