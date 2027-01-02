class_name BuildScreen
extends Control
## Everything around the rocket in the hall: catalogue, stages, what it can do, files.

signal launch
signal leave

enum FileAction { OPEN, MERGE, DOCK }

const PALE := FlightHud.PALE
const DIM := FlightHud.DIM
const ORANGE := FlightHud.ORANGE
const GREEN := Color(0.45, 0.95, 0.5)
const RED := Color(1.0, 0.45, 0.35)
const TITLES := ["Cabins", "Tanks", "Engines", "Connect", "Air", "Landing", "People"]
const PEOPLE := 6 ## Not a category of parts: those who can fly.
const LISTED := 6 ## So many faces are always in the list.

var desk: BuildDesk
var facts := RocketFacts.new()
var get_candidates := func(_count: int, _besides: Array) -> Array[String]: return [] ## Asks the agency.
var show_prebuilt := func() -> bool: return true
var planner: TransferPanel ## For the flight to another planet.
var thumbnails := Thumbnails.new()

var _category := 0
var _tabs: Array[Button] = []
var _shelf: GridContainer
var _bench: ScrollContainer
var _bench_rows: VBoxContainer
var _bench_dirty := true
var _cards: Dictionary[StringName, TextureRect] = {}
var _about: RichTextLabel
var _wing: VBoxContainer
var _wing_fields: Dictionary[String, SpinBox] = {}
var _wing_role: OptionButton
var _shape_tab: Button
var _profile_tab: Button
var _wing_profile: OptionButton
var _surface_tab: Button
var _wing_hint: Label
var _wing_stats: Label
var _wing_preview: Control
var _name: LineEdit
var _goal: OptionButton
var _goals: VBoxContainer
var _plan: Button
var _stages: VBoxContainer
var _power_columns: Dictionary[Label, Dictionary] = {}
var _recovery_rows: Dictionary[Label, Dictionary] = {}
var _preview_mach := 0.0
var _preview_km := 0.0
var _tunnel: VBoxContainer
var _fuel: HSlider
var _fuel_label: Label
var _stability: Label
var _authority: Label
var _stick := Vector3.ZERO
var aircraft := {}
var _totals: Label
var _view_hint: Label
var _advice: Label
var _said := 0.0
var _buttons: Dictionary[StringName, Button] = {}
var _shows_balance := true
var _files := preload("res://hangar/vehicle_library.gd").new()
var vehicle_folder := VesselDesign.FOLDER
var _notes_dialog := ConfirmationDialog.new()
var _notes := TextEdit.new()
var _save_as_dialog := ConfirmationDialog.new()
var _save_name := LineEdit.new()
var _warning := ConfirmationDialog.new()
var _pending := Callable()
var _section_notes := TextEdit.new()
var _file_action := FileAction.OPEN
var assembly_folder := VesselDesign.ASSEMBLIES
var _save_section := ConfirmationDialog.new()
var _section_name := LineEdit.new()
var _section: VesselDesign
var _overwrite := false
var _review := ConfirmationDialog.new()
var _stage_text := RichTextLabel.new()
var _quiet := false


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _ready() -> void:
	add_child(thumbnails)
	thumbnails.ready_for.connect(_on_picture)
	_make_shelf()
	_make_rocket_panel()
	_make_bar()
	_make_files()
	_make_assembly_dialogs()
	desk.review_stages.connect(_review_merge)
	desk.changed.connect(refresh)
	desk.design_opened.connect(func() -> void:
		_refresh_save_status()
		_fuel.value = 100.0
		_preview_mach = 0.0
		_preview_km = 0.0
		_refresh_stages())
	desk.over_bench = _over_bench
	desk.bench_changed.connect(_bench_changed)
	desk.hand_changed.connect(_refresh_bar)
	desk.hand_changed.connect(_show_wing)
	desk.crew_changed.connect(_refresh_crew)
	desk.said.connect(say)
	_refresh_camera_help()
	Settings.changed.connect(_on_setting_changed)


# --- Building blocks

static func _box(color := FlightHud.PANEL, margin := 10.0) -> StyleBoxFlat:
	var out := StyleBoxFlat.new()
	out.bg_color = Color(color, maxf(color.a, 0.78))
	out.set_corner_radius_all(8)
	out.set_content_margin_all(margin)
	return out


static func _label(parent: Node, text: String, points := 15, color := PALE) -> Label:
	var out := Label.new()
	out.text = text
	out.add_theme_font_size_override("font_size", points)
	out.add_theme_color_override("font_color", color)
	parent.add_child(out)
	return out


static func _button(parent: Node, text: String, action: Callable, hint := "") -> Button:
	var out := Button.new()
	out.text = text
	out.tooltip_text = hint
	out.focus_mode = Control.FOCUS_NONE
	out.pressed.connect(action)
	parent.add_child(out)
	return out


func _panel(preset: Control.LayoutPreset, wide: float) -> VBoxContainer:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", _box())
	panel.custom_minimum_size.x = wide
	add_child(panel)
	panel.set_anchors_and_offsets_preset(preset, Control.PRESET_MODE_MINSIZE, 10)
	var out := VBoxContainer.new()
	out.add_theme_constant_override("separation", 6)
	panel.add_child(out)
	return out


# --- Catalogue

func _make_shelf() -> void:
	var box := _panel(Control.PRESET_LEFT_WIDE, 300.0)
	var tabs := GridContainer.new()
	tabs.columns = 3
	box.add_child(tabs)
	for k in TITLES.size():
		var tab := _button(tabs, TITLES[k], _show_category.bind(k))
		tab.toggle_mode = true
		tab.custom_minimum_size = Vector2(90, 30)
		_tabs.append(tab)
	var toggle := _button(tabs, "Bench (0)", _toggle_bench, "Workbench: click to expand or collapse. Drop a section here to put it aside.")
	toggle.toggle_mode = true
	toggle.add_theme_font_size_override("font_size", 14)
	_buttons[&"bench"] = toggle
	_buttons[&"park"] = _button(tabs, "Park", desk.park, "Store the held assembly on the workbench, out of sight of the camera.")
	_buttons[&"park"].disabled = true
	_buttons[&"assembly"] = _button(box, "Save assembly…", _save_assembly, "Save the section in hand, or the entire vehicle if your hand is empty. Crew and flight plans stay here.")
	var mount := _button(box, "", desk.cycle_mount)
	mount.clip_text = true
	mount.add_theme_font_size_override("font_size", 14)
	mount.add_theme_color_override("font_color", ORANGE)
	mount.hide()
	_buttons[&"mount"] = mount
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	_shelf = GridContainer.new()
	_shelf.columns = 2
	_shelf.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_shelf.add_theme_constant_override("h_separation", 8)
	_shelf.add_theme_constant_override("v_separation", 8)
	scroll.add_child(_shelf)
	_bench = ScrollContainer.new()
	_bench.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_bench.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(_bench)
	_bench_rows = VBoxContainer.new()
	_bench_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_bench.add_child(_bench_rows)
	_bench.hide()
	_about = RichTextLabel.new()
	_about.bbcode_enabled = true
	_about.fit_content = false
	_about.custom_minimum_size.y = 190.0
	_about.add_theme_font_size_override("normal_font_size", 14)
	_about.add_theme_font_size_override("bold_font_size", 16)
	_about.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(_about)
	_wing = VBoxContainer.new()
	_wing.hide()
	box.add_child(_wing)
	_show_category(0)


# --- Workbench

func _over_bench(at: Vector2) -> bool:
	if not is_visible_in_tree() or _files.visible:
		return false
	for control: Control in [_bench, _buttons[&"bench"], _buttons[&"park"]]:
		if control.visible and Rect2(Vector2.ZERO, control.size).has_point(control.get_global_transform_with_canvas().affine_inverse() * at):
			return true
	return false


func _toggle_bench() -> void:
	_bench.visible = not _bench.visible
	_shelf.get_parent().visible = not _bench.visible
	_buttons[&"bench"].set_pressed_no_signal(_bench.visible)
	for k in _tabs.size():
		_tabs[k].set_pressed_no_signal(not _bench.visible and k == _category)
	if _bench.visible:
		_refresh_bench()
		_refresh_bar()
		_about.text = "[b]Workbench[/b]\nParked sections stay here when you leave. They do not fly.\n\nPick one up to move or attach it. Right-click in the hall to put it back."
	else:
		_show_category(_category)


func _bench_changed() -> void:
	_bench_dirty = true
	_buttons[&"bench"].text = "Bench (%d)" % desk.bench.size()
	_refresh_bench()
	_refresh_bar()


func _refresh_bench() -> void:
	if not _bench.visible or not _bench_dirty:
		return
	_bench_dirty = false
	for old in _bench_rows.get_children():
		_bench_rows.remove_child(old)
		old.queue_free()
	_label(_bench_rows, "Workbench", 18, ORANGE)
	var help := _label(_bench_rows, "Click clear space to park in the hall. Drop here or press Park to keep the view clear.", 14, DIM)
	help.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	for slot in desk.bench.size():
		var entry := desk.bench[slot]
		var assembly := VesselDesign.from_dictionary(entry.assembly)
		var row := HBoxContainer.new()
		_bench_rows.add_child(row)
		var take := _button(row, "", desk.take_parked.bind(slot), "Pick up this assembly")
		take.custom_minimum_size = Vector2(80, 82)
		var picture := TextureRect.new()
		picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
		picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		take.add_child(picture)
		picture.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 4)
		thumbnails.photograph(assembly, picture)
		var details := VBoxContainer.new()
		details.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(details)
		var title := _label(details, assembly.parts[0].get_info().title, 15)
		title.tooltip_text = title.text
		title.mouse_filter = Control.MOUSE_FILTER_PASS
		title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		var count := assembly.parts.size()
		var location := "In hall" if entry.in_hall else "Stored"
		_label(details, "%d %s · %s" % [count, "part" if count == 1 else "parts", location], 13, DIM)
		var actions := HBoxContainer.new()
		details.add_child(actions)
		var save := _button(details, "Save assembly…", _save_assembly.bind(slot))
		for button: Button in [take, save, _button(actions, "Take", desk.take_parked.bind(slot)),
				_button(actions, "Copy", desk.take_parked.bind(slot, true)), _button(actions, "Delete", desk.delete_parked.bind(slot))]:
			button.add_theme_font_size_override("font_size", 13)
			button.disabled = desk.held != null or desk.person != ""


func _show_category(category: int) -> void:
	_bench.hide()
	_shelf.get_parent().show()
	_buttons[&"bench"].set_pressed_no_signal(false)
	_category = category
	for k in _tabs.size():
		_tabs[k].set_pressed_no_signal(k == category)
	for child in _shelf.get_children():
		child.queue_free()
	_cards.clear()
	if category == PEOPLE:
		_show_people()
		return
	for info in PartCatalogue.get_all():
		if info.category == category and Progress.can_use(info):
			_shelf.add_child(_make_card(info))
	_describe(null)


## Whoever sits in the rocket is not in the list, and somebody else moves up.
func _show_people() -> void:
	for who: String in get_candidates.call(LISTED, desk.design.get_people() + ([desk.person] if desk.person != "" else [])):
		var card := _make_empty_card(who, Figure.get_face(who), func() -> void: desk.take_person(who))
		card.tooltip_text = "This is you" if who == desk.player else ""
		_shelf.add_child(card)
	_about.text = "[b]People[/b]\n[color=#b8c4d6]Drag a face onto a green ball beside the rocket. Drag it away from there to free the place again.\n\nWithout crew quarters the radiation far from Earth is too much after twenty days. In parts that are dropped on the way, people stay on board.[/color]"


## After somebody has moved. Not while he hangs on the mouse: his card still has to notice when the button goes up.
func _refresh_crew() -> void:
	if desk.person != "":
		return
	if _category == PEOPLE and not _bench.visible:
		_show_category(PEOPLE)
	_refresh_goals()
	_refresh_bar()


func _make_card(info: PartInfo) -> Button:
	var card := _make_empty_card(info.title, thumbnails.get_picture(info.id), func() -> void: desk.take_new(info.id))
	card.mouse_entered.connect(_describe.bind(info))
	_cards[info.id] = card.get_child(0)
	return card


func _make_empty_card(words: String, look: Texture2D, take: Callable) -> Button:
	var card := Button.new()
	card.custom_minimum_size = Vector2(134, 138)
	card.focus_mode = Control.FOCUS_NONE
	card.add_theme_stylebox_override("normal", _box(Color(0.16, 0.20, 0.26, 0.85), 4.0))
	card.add_theme_stylebox_override("hover", _box(Color(0.26, 0.33, 0.42, 0.95), 4.0))
	card.add_theme_stylebox_override("pressed", _box(Color(0.35, 0.28, 0.16, 0.95), 4.0))
	# Click and click again, or drag it into the hall.
	card.button_down.connect(func() -> void:
		take.call()
		desk.press_at(desk.get_mouse.call()))
	card.button_up.connect(func() -> void: desk.release(desk.get_mouse.call()))
	var picture := TextureRect.new()
	picture.texture = look
	picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	picture.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 6)
	picture.offset_bottom = -26.0
	card.add_child(picture)
	var title := _label(card, words, 13)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	title.offset_top = -24.0
	title.offset_left = 4.0
	title.offset_right = -4.0
	return card


func _on_picture(id: StringName, picture: Texture2D) -> void:
	if _cards.has(id):
		_cards[id].texture = picture


func _describe(info: PartInfo) -> void:
	if info == null:
		_about.text = "[color=#b8c4d6]Click a part, then click where it belongs. Green balls show where it fits.\n\nClick a part to take off its whole section. Click clear space to park it in the hall, or use Park to store it on the workbench.[/color]"
		return
	var lines := ["[b]%s[/b]" % info.title, "[color=#b8c4d6]%s[/color]" % info.description, ""]
	var mass := "%d kg" % roundi(info.dry_mass)
	if info.fuel > 0.0:
		mass += " + %d kg fuel" % roundi(info.fuel)
	if info.gas > 0.0:
		mass += " + %d kg cold gas" % roundi(info.gas)
	lines.append("Mass: " + mass)
	if not info.wing.is_empty():
		lines.append("Half-span: %.2f m    Area: %.2f m²" % [info.wing.span, info.area])
		var role: int = info.wing.get("role", 0)
		lines.append("Fixed surface · no steering" if not role else "%s · ±%.0f° · trim %.1f°" % [WingPart.ROLES[role], info.wing.travel, info.wing.trim])
	if info.seats > 0:
		lines.append("Places: %d%s" % [info.seats, ", behind thick walls" if info.is_sheltered else ""])
	if info.id in [&"propeller", &"turbojet"]:
		lines.append("Static thrust: %.1f kN · needs air" % (info.thrust / 1000.0))
		lines.append("Full power: %.3f kg/s at sea level" % (info.thrust / info.exhaust_speed))
		if info.id == &"turbojet":
			lines.append("Boost: %.1f kN · %.2f kg/s" % [1.55 * info.thrust / 1000.0, 2.4 * info.thrust / info.exhaust_speed])
	elif info.thrust > 0.0:
		lines.append("Thrust: %d kN, on the ground %d" % [roundi(info.thrust / 1000.0), roundi(info.thrust_ground / 1000.0)])
		lines.append("Exhaust: %d m/s" % roundi(info.exhaust_speed))
	lines.append("Price: %d" % roundi(info.price))
	_about.text = "\n".join(lines)


# --- Wing in the hand

func _show_wing() -> void:
	var info := desk.held.parts[0].get_info() if desk.held else null
	var was_editing := _wing.visible
	_wing.visible = info != null and not info.wing.is_empty()
	if was_editing or _wing.visible:
		_said = 0.0
		_advice.text = _building_advice()
	_about.visible = not _wing.visible
	if not _wing.visible:
		return
	for child in _wing.get_children():
		_wing.remove_child(child)
		child.queue_free()
	_wing_fields.clear()
	_label(_wing, info.title, 17, ORANGE)
	var tabs := HBoxContainer.new()
	_wing.add_child(tabs)
	_shape_tab = _button(tabs, "Shape", _wing_tab.bind(false))
	_profile_tab = _button(tabs, "Profile", _wing_tab.bind(false, true))
	_surface_tab = _button(tabs, "Controls", _wing_tab.bind(true))
	for tab: Button in [_shape_tab, _profile_tab, _surface_tab]:
		tab.toggle_mode = true
		tab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tab.add_theme_color_override("font_pressed_color", ORANGE)
	_wing_preview = Control.new()
	_wing_preview.custom_minimum_size.y = 92.0
	_wing_preview.draw.connect(_draw_wing)
	_wing.add_child(_wing_preview)
	_wing_profile = OptionButton.new()
	_wing_profile.focus_mode = Control.FOCUS_NONE
	_wing.add_child(_wing_profile)
	for profile in WingPart.PROFILES:
		_wing_profile.add_item(profile)
	_wing_profile.item_selected.connect(_adjust_wing.bind("profile"))
	_wing_role = OptionButton.new()
	_wing_role.focus_mode = Control.FOCUS_NONE
	_wing.add_child(_wing_role)
	for role in WingPart.ROLES.size():
		_wing_role.add_item(WingPart.ROLES[role] + [" · no steering", " · roll", " · pitch", " · yaw", " · pitch + roll"][role])
	_wing_role.item_selected.connect(_select_role)
	for field: Array in WingPart.controls(info.pattern) + WingPart.BEND_FIELDS + WingPart.SURFACE:
		var key: String = field[0]
		var row := HBoxContainer.new()
		_wing.add_child(row)
		_label(row, field[1], 14).custom_minimum_size.x = 88.0
		var slider := HSlider.new()
		slider.focus_mode = Control.FOCUS_NONE
		slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(slider)
		var value := SpinBox.new()
		value.custom_minimum_size.x = 92.0
		value.get_line_edit().add_theme_font_size_override("font_size", 14)
		value.min_value = field[3]
		value.max_value = field[4]
		value.step = field[5]
		value.suffix = field[2]
		value.value = info.wing.get(key, field[6])
		row.add_child(value)
		value.share(slider)
		if field in WingPart.BEND_FIELDS:
			value.set_meta(&"bend", true)
		if field in WingPart.SURFACE:
			value.set_meta(&"control", true)
		_wing_fields[key] = value
		value.value_changed.connect(_adjust_wing.bind(key))
	_wing_stats = _label(_wing, "", 14, PALE)
	var buttons := HBoxContainer.new()
	_wing.add_child(buttons)
	_button(buttons, "Reset", func() -> void:
		desk.resize_wing({})
		_sync_wing())
	if desk.picked_wing >= 0:
		_button(buttons, "Apply in place", desk.apply_wing).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_button(buttons, "Cancel", desk.put_back)
	_wing_hint = _label(_wing, "", 13, DIM)
	_wing_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_wing_tab(info.wing.has("role"))


func _wing_tab(surface: bool, profile := false) -> void:
	_shape_tab.set_pressed_no_signal(not surface and not profile)
	_profile_tab.set_pressed_no_signal(profile)
	_wing_profile.visible = profile
	_surface_tab.set_pressed_no_signal(surface)
	_wing_role.visible = surface
	_sync_wing()


func _select_role(role: int) -> void:
	var dimensions := desk.held.parts[0].get_info().wing.duplicate()
	if not dimensions.has("role") and role > 0:
		dimensions.start = [0.0, 50.0, 8.0, 8.0, 20.0][role]
	dimensions.role = role
	desk.resize_wing(dimensions)
	_sync_wing()


func _adjust_wing(value: float, key: String) -> void:
	if not desk.held or not _wing.visible:
		return
	var dimensions := desk.held.parts[0].get_info().wing.duplicate()
	dimensions[key] = value
	desk.resize_wing(dimensions)
	_sync_wing()


func _sync_wing() -> void:
	var info := desk.held.parts[0].get_info()
	var role: int = info.wing.get("role", 0)
	_wing_role.select(role)
	var profile: int = info.wing.get("profile", 0)
	_wing_profile.select(profile)
	for key in _wing_fields:
		var show_field := _shape_tab.button_pressed
		if _wing_fields[key].has_meta(&"control"):
			show_field = _wing_role.visible and role != 0
		elif _wing_fields[key].has_meta(&"bend"):
			show_field = _wing_profile.visible and profile != 0
		elif key == "dihedral":
			show_field = profile == 0 and not _wing_role.visible
		_wing_fields[key].get_parent().visible = show_field
		if info.wing.has(key):
			_wing_fields[key].set_value_no_signal(info.wing[key])
	_wing_hint.text = "Use Mirror for a left/right pair. Pick up a wing to edit it again."
	if _wing_profile.visible:
		_wing_hint.text = ["Positive dihedral raises the tips. Negative dihedral lowers them.",
			"Rise to the bend, then slope down. Set the outer angle to zero for flat tips.",
			"Drop to the bend, then slope up. Check ground clearance before launch."][profile]
	if _wing_role.visible:
		_wing_hint.text = ["Choose a role above to hinge the trailing edge. Fixed wings still generate lift.",
			"Fit a mirrored pair near the tips. They move in opposite directions.",
			"Fit on a horizontal tail. Positive trim lowers both trailing edges.",
			"Fit on a vertical tail, away from the mass centre. Check yaw in the wind tunnel.",
			"Mirror for pitch and roll. Combined commands stop at the travel limit."][role]
	_wing_stats.text = "Each: %.2f m²   ·   %.1f kg   ·   %d credits" % [info.area, info.dry_mass, roundi(info.price)]
	_wing_preview.queue_redraw()


func _draw_wing() -> void:
	if not desk.held or not _wing.visible:
		return
	var info := desk.held.parts[0].get_info()
	_draw_profile(info, Rect2(0, 0, 156, 90), true)
	_draw_profile(info, Rect2(160, 0, 116, 90), false)


## Project each panel separately. One convex outline would fill in bends and concave edges.
func _draw_profile(info: PartInfo, rect: Rect2, top: bool) -> void:
	var bounds := Rect2(Vector2.ZERO, Vector2.ZERO)
	var outlines: Array[PackedVector2Array] = []
	for vertices: PackedVector3Array in info.wing_hulls + info.control_hulls:
		var points := PackedVector2Array()
		for p in vertices:
			var position_2d := Vector2(p.x, -p.y if top else (p.z if info.wing.port else -p.z))
			points.append(position_2d)
			bounds = bounds.expand(position_2d)
		outlines.append(Geometry2D.convex_hull(points))
	var fit := minf((rect.size.x - 18.0) / bounds.size.x, 58.0 / bounds.size.y)
	_wing_preview.draw_style_box(_box(Color(0.065, 0.095, 0.14)), rect)
	_wing_preview.draw_string(get_theme_default_font(), rect.position + Vector2(7, 15), "TOP" if top else "FRONT", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, DIM)
	for i in outlines.size():
		var hull := outlines[i]
		var moving := i >= info.wing_hulls.size()
		if hull.size() < 4:
			continue
		for k in hull.size():
			hull[k] = rect.get_center() + Vector2(0, 7) + (hull[k] - bounds.get_center()) * fit
		_wing_preview.draw_colored_polygon(hull.slice(0, -1), ORANGE if moving else Color(0.28, 0.55, 0.72))
		if not moving:
			for k in hull.size() - 1:
				var outer := is_equal_approx(hull[k].x, hull[k + 1].x)
				if not outer or i == 0 and hull[k].x < rect.get_center().x or i == info.wing_hulls.size() - 1 and hull[k].x > rect.get_center().x:
					_wing_preview.draw_line(hull[k], hull[k + 1], PALE, 1.25, true)


# --- The rocket

func _make_rocket_panel() -> void:
	var box := _panel(Control.PRESET_RIGHT_WIDE, 310.0)
	box.get_parent().grow_horizontal = Control.GROW_DIRECTION_BEGIN
	var modes := HBoxContainer.new()
	box.add_child(modes)
	_buttons[&"horizontal"] = _button(modes, "Horizontal", desk.toggle_layout, "Turn the build view. A cockpit with wheels uses the runway; rockets use the pad.")
	_buttons[&"mirror"] = _button(modes, "Mirror", desk.toggle_mirror, "Reflect wall parts across the centre plane. Centreline parts stay single.")
	for mode: StringName in [&"horizontal", &"mirror"]:
		var button := _buttons[mode]
		button.toggle_mode = true
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.add_theme_color_override("font_pressed_color", ORANGE)
		button.add_theme_stylebox_override("pressed", _box(Color(0.24, 0.30, 0.38), 6.0))
	_name = LineEdit.new()
	_name.placeholder_text = "Vehicle name"
	_name.max_length = 48
	_name.add_theme_font_size_override("font_size", 18)
	_name.text_changed.connect(func(text: String) -> void:
		desk.design.title = text
		_refresh_save_status())
	_name.text_submitted.connect(func(_text: String) -> void: _name.release_focus())
	box.add_child(_name)
	var documents := HBoxContainer.new()
	box.add_child(documents)
	_buttons[&"notes"] = _button(documents, "Notes…", _edit_notes, "Read or edit the description of this design")
	_buttons[&"save_as"] = _button(documents, "Save As…", _save_as, "Save this design under another name, keeping the original")
	for control: StringName in [&"notes", &"save_as"]:
		_buttons[control].size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_goal = OptionButton.new()
	_goal.focus_mode = Control.FOCUS_NONE
	for goal: String in VesselDesign.DESTINATIONS.values():
		_goal.add_item(goal)
	_goal.item_selected.connect(func(item: int) -> void:
		if desk.design.destination != VesselDesign.DESTINATIONS.keys()[item]:
			desk.design.wish.clear()
		desk.design.destination = VesselDesign.DESTINATIONS.keys()[item]
		refresh())
	box.add_child(_goal)
	_plan = _button(box, "Plan the flight ...", open_planner, "When to leave, how much speed that needs, and the radiation on the way")
	_goals = VBoxContainer.new()
	box.add_child(_goals)
	box.add_child(HSeparator.new())
	var head := HBoxContainer.new()
	box.add_child(head)
	var title := _label(head, "Stages", 17)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_buttons[&"usual"] = _button(head, "Usual order", func() -> void:
		desk.remember()
		desk.design.order_stages()
		refresh(), "Arranges the stages automatically again.")
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	_stages = VBoxContainer.new()
	_stages.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_stages.add_theme_constant_override("separation", 8)
	scroll.add_child(_stages)
	_make_tunnel(box)
	_totals = _label(box, "", 15, DIM)
	box.add_child(HSeparator.new())
	_view_hint = _label(box, "", 14, DIM)
	_view_hint.mouse_filter = Control.MOUSE_FILTER_PASS
	_view_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART


func _make_tunnel(box: VBoxContainer) -> void:
	_tunnel = VBoxContainer.new()
	box.add_child(_tunnel)
	_tunnel.hide()
	_tunnel.add_child(HSeparator.new())
	var title := _label(_tunnel, "Wind tunnel   ·   40 m/s   ·   5°", 16, ORANGE)
	title.mouse_filter = Control.MOUSE_FILTER_PASS
	title.tooltip_text = "Sea-level air, 5° angle of attack. No engine, reaction wheels, jets or rocket steering.\nFuel scales all tanks for balance and the separate static estimates. Not a takeoff test."
	var load_row := HBoxContainer.new()
	_tunnel.add_child(load_row)
	_fuel_label = _label(load_row, "Fuel 100%", 14)
	_fuel_label.custom_minimum_size.x = 85
	_fuel = HSlider.new()
	_fuel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_fuel.focus_mode = Control.FOCUS_NONE
	_fuel.max_value = 100
	_fuel.step = 5
	_fuel.value = 100
	_fuel.tooltip_text = "Preview fuel for balance, thrust / weight and endurance. Does not change the saved design or launch mass."
	load_row.add_child(_fuel)
	_fuel.value_changed.connect(func(_value: float) -> void:
		_refresh_power()
		_run_tunnel())
	_stability = _label(_tunnel, "", 14)
	_stability.mouse_filter = Control.MOUSE_FILTER_PASS
	_stability.tooltip_text = "Pitch: yellow mass centre ahead of blue neutral point is restoring.\nYaw and roll: restoring response to ±3° sideslip.\nPitch balance checks whether full up/down straddle zero moment at 5°."
	var buttons := HBoxContainer.new()
	_tunnel.add_child(buttons)
	for k in 3:
		var button := Button.new()
		button.text = ["Pitch", "Roll", "Yaw"][k]
		button.tooltip_text = "Hold to test " + ["nose up", "right wing down", "nose left"][k] + ". Shift reverses."
		button.focus_mode = Control.FOCUS_NONE
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.button_down.connect(_test_stick.bind(k))
		button.button_up.connect(_test_stick.bind(-1))
		buttons.add_child(button)
	_authority = _label(_tunnel, "", 14, DIM)
	_tunnel.add_child(HSeparator.new())


func _show_tunnel() -> bool:
	return desk.held == null and desk.design.horizontal and desk.nodes.any(func(part: RocketPart) -> bool: return part is WingPart)


func _reset_tunnel() -> void:
	_stick = Vector3.ZERO
	aircraft = {}
	_tunnel.visible = _show_tunnel()
	_refresh_power()
	_buttons[&"balance"].tooltip_text = "Yellow: mass centre. Blue: pitch neutral point (wind tunnel)." if _tunnel.visible else "Yellow: centre of mass. Blue: rocket air-force estimate. For rockets, blue belongs aft of yellow."
	if _tunnel.visible:
		_run_tunnel()
	else:
		for node in desk.nodes:
			if node is WingPart and node.flap != null:
				node.set_deflection(deg_to_rad(node.settings.trim))


func _test_stick(index: int) -> void:
	_stick = Vector3.ZERO
	if index >= 0:
		_stick[index] = -1.0 if Input.is_key_pressed(KEY_SHIFT) else 1.0
	_run_tunnel()


static func _response(moment: float) -> String:
	if absf(moment) < 0.1:
		return "neutral"
	return "restoring" if moment < 0.0 else "adverse"


func _run_tunnel() -> void:
	if not _tunnel.visible:
		return
	_fuel_label.text = "Fuel %d%%" % roundi(_fuel.value)
	aircraft = facts.core.test_aircraft(_stick, _fuel.value * 0.01)
	if aircraft.is_empty():
		_stability.text = "Calculating airflow…"
		_authority.text = ""
		return
	for node in desk.nodes:
		if node is WingPart and aircraft.angles.has(node.name):
			node.set_deflection(aircraft.angles[node.name])
	var pitch := "Pitch  ·  no neutral point"
	if aircraft.has("neutral"):
		var margin: float = aircraft.center.y - aircraft.neutral
		var status := "neutral" if absf(margin) < 0.005 else ("stable" if margin > 0.0 else "unstable")
		pitch = "Pitch  ·  %s  (%+.2f m)" % [status, margin]
	_stability.text = pitch + "\nYaw %s   ·   Roll %s" % [_response(aircraft.sideslip.z), _response(aircraft.sideslip.y)]
	var balance := "can balance" if aircraft.can_balance else "out of range"
	_stability.text += "\nPitch %+.0f N·m   ·   %s" % [aircraft.pitch, "balanced" if absf(aircraft.pitch) < 0.5 else balance]
	if _stick == Vector3.ZERO:
		_authority.text = "Hold to test  ·  Shift to reverse"
	else:
		var moment: float = _stick.dot(aircraft.response)
		var axis: String = ["Pitch", "Roll", "Yaw"][_stick.abs().max_axis_index()]
		_authority.text = "%s  %+.0f N·m  ·  %s" % [axis, moment, "no effect" if absf(moment) < 0.1 else ("correct" if moment > 0 else "reversed")]


## After every change of the design.
func refresh() -> void:
	facts.read(desk.design, desk.nodes)
	_reset_tunnel()
	if not _name.has_focus():
		_name.text = desk.design.title
	_goal.visible = not desk.design.has_cockpit()
	_goal.select(maxi(VesselDesign.DESTINATIONS.keys().find(desk.design.destination), 0))
	_refresh_goals()
	_refresh_stages()
	_totals.text = "%d parts    %.1f t    price %d" % [desk.design.parts.size(), facts.mass / 1000.0, roundi(facts.price)]
	if facts.core.has_jets():
		_totals.text += "\nCold gas for %.0f m/s" % facts.core.get_gas_speed()
	if _category == PEOPLE and desk.person == "" and not _bench.visible:
		_show_category(PEOPLE)
	_refresh_bar()


func _refresh_goals() -> void:
	_plan.visible = not desk.design.is_empty()
	if not desk.design.wish.is_empty() and planner and planner.world:
		_plan.text = "Leaves in %d days ..." % maxi(roundi((desk.design.wish[0] - planner.get_time()) / 86400.0), 0)
	else:
		_plan.text = "Mission planner"
	for child in _goals.get_children():
		child.queue_free()
	for goal: Array in facts.get_goals():
		var line := _label(_goals, "%s  %s" % ["✔" if goal[1] else "✖", goal[0]], 14, GREEN if goal[1] else RED)
		line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	if _said <= 0.0:
		_advice.text = _building_advice()


func open_planner() -> void:
	if planner and not planner.open_for(self):
		say("No flight found.")


func _refresh_stages() -> void:
	_power_columns.clear()
	_recovery_rows.clear()
	for child in _stages.get_children():
		child.queue_free()
	var ships := desk.design.get_ships()
	var names := desk.design.get_ship_names()
	var is_empty := true
	for ship in names.size():
		var by_stage := {}
		for k in desk.design.parts.size():
			var stage := desk.design.parts[k].stage
			if stage >= 0 and ships[k] == ship:
				if not by_stage.has(stage):
					by_stage[stage] = []
				by_stage[stage].append(k)
		var numbers := by_stage.keys()
		numbers.sort()
		numbers.reverse()
		is_empty = is_empty and numbers.is_empty()
		if ship > 0:
			var title := _label(_stages, "Docked: %s" % names[ship], 16, ORANGE)
			title.tooltip_text = "Its stages and engines sleep until it is steered."
			title.mouse_filter = Control.MOUSE_FILTER_PASS
		for order in numbers.size():
			_make_stage(order, numbers[order], by_stage[numbers[order]], ship)
	if not _recovery_rows.is_empty():
		_make_jet_preview()
	if is_empty:
		_label(_stages, "Engines, decouplers and parachutes appear here.", 13, DIM).autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_refresh_power()


func _make_jet_preview() -> void:
	var box := VBoxContainer.new()
	_stages.add_child(box)
	var title := _label(box, "Jet preview  ·  full throttle", 14, ORANGE)
	title.tooltip_text = "Home atmosphere, level airflow. Does not change the wind tunnel or launch conditions."
	title.mouse_filter = Control.MOUSE_FILTER_PASS
	for speed in [true, false]:
		var row := HBoxContainer.new()
		box.add_child(row)
		var caption := _label(row, "", 14)
		caption.custom_minimum_size.x = 94
		var slider := HSlider.new()
		row.add_child(slider)
		slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		slider.focus_mode = Control.FOCUS_NONE
		slider.max_value = 3.8 if speed else 15.0
		slider.step = 0.1 if speed else 0.5
		slider.value = _preview_mach if speed else _preview_km
		caption.text = "Mach %.1f" % slider.value if speed else "%.1f km" % slider.value
		slider.value_changed.connect(func(value: float) -> void:
			if speed:
				_preview_mach = value
				caption.text = "Mach %.1f" % value
			else:
				_preview_km = value
				caption.text = "%.1f km" % value
			_refresh_power())


func _preview_stages(boost: bool) -> Dictionary:
	var core := facts.core.copy()
	core.afterburner = boost
	var result := {}
	for estimate: Dictionary in core.get_stages(_preview_mach, _preview_km * 1000.0):
		result[estimate.stage] = estimate
	return result


func _make_power(box: VBoxContainer, stage: Dictionary) -> void:
	var row := HBoxContainer.new()
	box.add_child(row)
	var captions := VBoxContainer.new()
	captions.add_theme_constant_override("separation", 0)
	row.add_child(captions)
	_label(captions, "Mode", 14, DIM)
	_label(captions, "Thrust\nThrust / weight\nFuel flow\nEndurance", 14, DIM)
	for mode in ["Dry", "Boost"] if stage.has("boosted") else ["Full power"]:
		var column := VBoxContainer.new()
		column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		column.add_theme_constant_override("separation", 0)
		row.add_child(column)
		var title := _label(column, mode, 14, ORANGE if mode == "Boost" else PALE)
		title.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		var values := _label(column, "", 14)
		values.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		_power_columns[values] = stage.boosted if mode == "Boost" else stage


func _refresh_power() -> void:
	# All tanks scale together, so at fixed static flow every burn lasts the same fraction of its full time.
	var fuel := _fuel.value * 0.01 if _tunnel.visible else 1.0
	var preview := {}
	for part in desk.nodes:
		if part.has_meta(&"inlet_drag"):
			part.call(&"set_intake_mach", _preview_mach)
	if not _recovery_rows.is_empty() and (_preview_mach > 0.0 or _preview_km > 0.0):
		preview[false] = _preview_stages(false)
	for row: Label in _recovery_rows:
		var base := _recovery_rows[row]
		var sample: Dictionary = preview[false].get(base.stage, {}) if preview.has(false) else base
		var factor: float = sample.get("intake_recovery", 0.0)
		var cutoff: bool = factor <= 0 and base.air_supply > 0 and not sample.is_empty()
		row.text = "Recovery   %.2f×   ·   Mach %.1f" % [factor, _preview_mach]
		if cutoff:
			row.text = "Intake cutoff   ·   Mach %.1f" % _preview_mach
		row.add_theme_color_override("font_color", ORANGE if cutoff else DIM)
	for column: Label in _power_columns:
		var stage := _power_columns[column]
		if stage.jet_count > 0 and (_preview_mach > 0.0 or _preview_km > 0.0):
			var boost: bool = stage.get("boost", false)
			if not preview.has(boost):
				preview[boost] = _preview_stages(boost)
			stage = preview[boost].get(stage.stage, {})
		if stage.is_empty() or stage.duration <= 0.0:
			column.text = "0.0 kN\n0.00\n0.00 kg/s\nNo power"
			continue
		var mass: float = stage.ground_mass - (1.0 - fuel) * stage.ground_fuel
		var thrust: float = stage.thrust_ground if fuel > 0.0 else 0.0
		var flow: float = stage.ground_flow if fuel > 0.0 else 0.0
		column.text = "%.1f kN\n%.2f\n%.2f kg/s\n%s" % [thrust / 1000.0, thrust / (mass * 9.81), flow, FlightHud.time(roundi(stage.duration * fuel))]


func _make_stage(order: int, number: int, members: Array, ship: int) -> void:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", _box(Color(0.16, 0.20, 0.26, 0.85), 7.0))
	_stages.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 1)
	panel.add_child(box)
	var about := facts.get_stage(number, ship) if ship <= facts.landers.size() else {}
	var head := HBoxContainer.new()
	box.add_child(head)
	_label(head, "%d." % (order + 1), 15, ORANGE).custom_minimum_size.x = 26.0
	if ship == 0 and facts.jet_stages.has(number):
		about = facts.jet_stages[number]
		var fraction: float = about.air_supply
		var color := RED if fraction <= 0.0 else (ORANGE if fraction < 1.0 else GREEN)
		var source := "Integral" if about.integral_intakes else "Intake"
		var supply := _label(head, "%s supply  %d%%" % [source, roundi(100 * fraction)], 14, color)
		supply.tooltip_text = "One unit per jet. A nose intake serves only its own jet. SI-1 and SI-2: ½ unit each. SI-3: ¼ unit. SI-4: one unit."
		supply.mouse_filter = Control.MOUSE_FILTER_PASS
		if about.adjustable > 0.0:
			_label(head, " · Bypass", 14, DIM)
		_label(box, "Capacity %.1f   /   Demand %d" % [about.intake_capacity, about.jet_count], 14)
		if fraction < 1.0:
			_label(box, "No intake air" if fraction <= 0.0 else "Low supply · reduced thrust", 14, color)
		var recovery := _label(box, "", 14, DIM)
		recovery.tooltip_text = "Average jet power factor at the selected Mach, including supply and ram effect, before air density and boost."
		recovery.mouse_filter = Control.MOUSE_FILTER_PASS
		_recovery_rows[recovery] = about
	if ship == 0 and not about.is_empty() and about.thrust_space == 0.0 and (about.thrust_ground > 0.0 or about.jet_count > 0):
		if about.jet_count == 0:
			_label(head, "Static  ·  Sea level  ·  Full throttle", 14, DIM)
		_make_power(box, about)
	elif not about.is_empty():
		var strong: float = (about["thrust_ground"] if order == 0 and ship == 0 else about["thrust_space"]) / (about["mass"] * 9.81)
		var text := _label(head, "+%d m/s   %.1f x weight   %s" % [roundi(about["speed_change"]), strong, FlightHud.time(about["duration"])], 14)
		text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		if about.thrust_space == 0.0 and about.thrust_ground > 0.0:
			text.text = "%.1f kN static   ·   %s" % [about.thrust_ground / 1000.0, FlightHud.time(about.duration)]
		elif order == 0 and ship == 0 and strong < 1.15:
			text.add_theme_color_override("font_color", RED)
	# Twins are one line.
	var counts := {}
	for k: int in members:
		var part := desk.design.parts[k]
		var key := part.twins if part.twins > 0 else -k - 1
		if not counts.has(key):
			counts[key] = [k, 0]
		counts[key][1] += 1
	for entry: Array in counts.values():
		var line := HBoxContainer.new()
		box.add_child(line)
		var part := desk.design.parts[entry[0]]
		var what := "%s%s" % ["%d x " % entry[1] if entry[1] > 1 else "", part.get_info().title]
		var text := _label(line, what, 14, DIM)
		text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		text.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_small_button(line, "▲", _move.bind(entry[0], 1), "One stage earlier")
		_small_button(line, "▼", _move.bind(entry[0], -1), "One stage later")


func _small_button(parent: Node, text: String, action: Callable, hint: String) -> void:
	var out := _button(parent, text, action, hint)
	out.add_theme_font_size_override("font_size", 11)
	out.custom_minimum_size = Vector2(26, 20)


func _move(index: int, step: int) -> void:
	desk.remember()
	desk.design.move_stage(index, step)
	refresh()


# --- Buttons and words

func _make_bar() -> void:
	var top := PanelContainer.new()
	top.add_theme_stylebox_override("panel", _box())
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(top)
	_advice = _label(top, "", 18, ORANGE)
	_advice.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_advice.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_advice.custom_minimum_size.x = 620.0
	top.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP, Control.PRESET_MODE_MINSIZE, 10)
	top.grow_horizontal = Control.GROW_DIRECTION_BOTH

	var bottom := PanelContainer.new()
	bottom.add_theme_stylebox_override("panel", _box())
	add_child(bottom)
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 6)
	bottom.add_child(bar)
	_buttons[&"new"] = _button(bar, "New", _new, "An empty hall")
	_buttons[&"open"] = _button(bar, "Open", _open_files, "Preview the vehicle library")
	_buttons[&"merge"] = _button(bar, "Merge", _open_files.bind(FileAction.MERGE), "Bring a copy of a vehicle or subassembly into your hand. The current vehicle stays on the desk.")
	_buttons[&"save"] = _button(bar, "Save", _save, "Under the name at the top right")
	_buttons[&"payload"] = _button(bar, "Dock a ship", _open_payloads, "Another rocket hangs on a free docking port of this one, for example a lander")
	bar.add_child(VSeparator.new())
	_buttons[&"undo"] = _button(bar, "Undo", desk.undo, "Ctrl+Z")
	_buttons[&"redo"] = _button(bar, "Redo", desk.redo, "Ctrl+Y or Ctrl+Shift+Z")
	_buttons[&"symmetry"] = _button(bar, "1x", desk.change_symmetry, "")
	_buttons[&"balance"] = _button(bar, "Balance", func() -> void: _shows_balance = not _shows_balance,
		"Yellow: centre of mass. Blue: rocket air-force estimate. For rockets, blue belongs aft of yellow.")
	_buttons[&"balance"].toggle_mode = true
	_buttons[&"balance"].button_pressed = true
	bar.add_child(VSeparator.new())
	_button(bar, "Leave", func() -> void: leave.emit(), "Back on foot. What you have built stays on the desk.")
	_buttons[&"launch"] = _button(bar, "  To the launch pad  ", func() -> void: launch.emit())
	_buttons[&"launch"].add_theme_color_override("font_color", ORANGE)
	bottom.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE, 10)
	bottom.grow_horizontal = Control.GROW_DIRECTION_BOTH
	bottom.grow_vertical = Control.GROW_DIRECTION_BEGIN


func _on_setting_changed(section: String, _key: String) -> void:
	if section == Actions.SECTION:
		_refresh_bar()


func _refresh_camera_help() -> void:
	_view_hint.text = "Camera: right-drag to orbit, wheel to zoom\n"
	var direction := "Nose / tail" if desk.design.horizontal else "Up / down"
	_view_hint.text += "%s: %s / %s, Shift + wheel\nor drag the middle mouse button\n" % [direction, Actions.label(&"view_up"), Actions.label(&"view_down")]
	_view_hint.text += "%s: focus part under pointer\n%s: fit rocket and resume auto framing" % [Actions.label(&"focus_part"), Actions.label(&"frame_rocket")]
	if desk.design.horizontal:
		_view_hint.text += "\nDrag wing handles · Shift at tip: dihedral"
	_view_hint.tooltip_text = Actions.hangar_camera_help()


func _refresh_bar() -> void:
	_buttons[&"assembly"].disabled = (desk.held == null and desk.design.is_empty()) or desk.person != ""
	_buttons[&"merge"].disabled = desk.held != null or desk.person != ""
	var mount := _buttons[&"mount"]
	if mount.visible and not desk.merging():
		_said = 0.0
		_advice.text = _building_advice()
	mount.visible = desk.merging()
	if mount.visible:
		var key := Actions.label(&"cycle_mount")
		mount.text = desk.mount_label()
		mount.disabled = desk.mount_count() < 2
		if not mount.disabled:
			mount.text = "%s ›  %s" % [key, mount.text]
		mount.tooltip_text = desk.mount_label() + "\nClick or press %s for the next mount. The orange ring marks the incoming attachment." % key
	_buttons[&"park"].disabled = desk.held == null
	if _bench.visible:
		for button: Button in _bench_rows.find_children("*", "Button", true, false):
			button.disabled = desk.held != null or desk.person != ""
	_name.editable = desk.held == null
	_goal.disabled = desk.held != null
	_plan.disabled = desk.held != null
	_buttons[&"usual"].disabled = desk.held != null
	for button: Button in _stages.find_children("*", "Button", true, false):
		button.disabled = desk.held != null
	if _tunnel.visible != _show_tunnel():
		_reset_tunnel()
	_buttons[&"undo"].disabled = not desk.can_undo()
	_buttons[&"redo"].disabled = not desk.can_redo()
	_refresh_camera_help()
	_buttons[&"horizontal"].text = "Horizontal (%s)" % Actions.label(&"build_horizontal")
	_buttons[&"mirror"].text = "Mirror (%s)" % Actions.label(&"build_mirror")
	_buttons[&"horizontal"].set_pressed_no_signal(desk.design.horizontal)
	_buttons[&"mirror"].set_pressed_no_signal(desk.mirror)
	_buttons[&"symmetry"].text = ("Radial" if desk.mirror else "%dx" % desk.symmetry) + "  (%s)" % Actions.label(&"symmetry")
	_buttons[&"symmetry"].tooltip_text = "How many parts go around a wall at once"
	_buttons[&"usual"].visible = desk.design.own_stages
	_buttons[&"launch"].text = "  To the runway  " if desk.design.uses_runway() else "  To the launch pad  "
	_buttons[&"launch"].disabled = desk.design.is_empty() or not desk.design.has(&"is_command") or desk.held != null
	_refresh_save_status()
	_buttons[&"save"].disabled = desk.design.is_empty() or desk.held != null
	_buttons[&"save_as"].disabled = _buttons[&"save"].disabled
	_buttons[&"notes"].disabled = desk.held != null
	_buttons[&"new"].disabled = desk.held != null or desk.person != ""
	_buttons[&"open"].disabled = _buttons[&"new"].disabled
	_buttons[&"payload"].disabled = desk.design.is_empty() or desk.held != null


func say(text: String) -> void:
	_advice.text = text
	_said = 3.5


func shows_balance() -> bool:
	return _shows_balance


func _building_advice() -> String:
	if desk.merging():
		return desk.mount_label() + ("   ·   %s: next mount" % Actions.label(&"cycle_mount") if desk.mount_count() > 1 else "")
	if desk.held and not desk.held.parts[0].get_info().wing.is_empty():
		if desk.picked_wing >= 0:
			return "Apply in place to keep the mount, or click a wall to move the wing."
		if desk.mirror:
			return "Click the side of a tank to place a mirrored pair. Centreline mounts stay single."
		return "Adjust the wing on the left. Press %s for Mirror, then click a tank wall." % Actions.label(&"build_mirror")
	return facts.get_advice()


func _process(delta: float) -> void:
	if _said > 0.0:
		_said -= delta
		if _said <= 0.0:
			_advice.text = _building_advice()
	if not visible:
		return
	if _tunnel.visible and aircraft.is_empty():
		_run_tunnel()
	if desk.merging() and _said <= 0.0:
		_advice.text = _building_advice()
	if desk.held and desk.get_problem() != "":
		_advice.text = desk.get_problem()
		_said = 0.3
	if desk.hovered >= 0 and not desk.held and not _bench.visible:
		_describe(desk.design.parts[desk.hovered].get_info())


# --- Subassemblies

func _make_assembly_dialogs() -> void:
	_save_section.title = "Save assembly"
	_save_section.dialog_hide_on_ok = false
	_save_section.ok_button_text = "Save"
	_section_name.placeholder_text = "Assembly name"
	_section_name.max_length = 48
	_section_name.custom_minimum_size.x = 360
	var fields := VBoxContainer.new()
	_save_section.add_child(fields)
	fields.add_child(_section_name)
	_add_notes_field(fields, _section_notes, Vector2(400, 154))
	add_child(_save_section)
	_section_name.text_submitted.connect(func(_value: String) -> void: _confirm_assembly())
	_section_name.text_changed.connect(func(value: String) -> void:
		_overwrite = false
		_save_section.ok_button_text = "Save"
		_save_section.get_ok_button().disabled = value.strip_edges().is_empty())
	_section_notes.text_changed.connect(func() -> void:
		_overwrite = false
		_save_section.ok_button_text = "Save")
	_save_section.confirmed.connect(_confirm_assembly)
	_save_section.canceled.connect(func() -> void: _section = null)
	_review.title = "Replace manual staging?"
	_review.ok_button_text = "Merge with automatic staging"
	_stage_text.custom_minimum_size = Vector2(500, 300)
	_review.add_child(_stage_text)
	add_child(_review)
	_review.confirmed.connect(desk.finish_review.bind(true))
	_review.canceled.connect(desk.finish_review.bind(false))


func _save_assembly(slot := -1) -> void:
	var source := desk.held if desk.held else desk.design
	if slot >= 0:
		source = VesselDesign.from_dictionary(desk.bench[slot].assembly)
	if not source or source.is_empty():
		return
	_section = source.duplicate()
	_section_notes.text = _section.description
	_save_section.title = "Save assembly"
	_overwrite = false
	_save_section.ok_button_text = "Save"
	_section_name.text = source.title if source == desk.design else source.parts[0].get_info().title
	_save_section.get_ok_button().disabled = _section_name.text.strip_edges().is_empty()
	_save_section.popup_centered()
	_section_name.grab_focus()
	_section_name.select_all()


func _confirm_assembly() -> void:
	var label := _section_name.text.strip_edges()
	if not _section or label.is_empty():
		return
	if not _overwrite and FileAccess.file_exists(VesselDesign.path_of(label, assembly_folder)):
		_overwrite = true
		_save_section.ok_button_text = "Replace existing assembly?"
		return
	_section.description = _section_notes.text
	var error := _section.save_assembly(label, assembly_folder)
	if error != OK:
		_save_section.title = "Could not save: " + error_string(error)
		return
	_section = null
	_save_section.hide()
	say("Saved %s. Use Merge to attach a copy." % label)


func _stage_summary(vehicle: VesselDesign) -> String:
	var ships := vehicle.get_ships()
	var names := vehicle.get_ship_names()
	var lines := PackedStringArray()
	for ship in names.size():
		if names.size() > 1:
			lines.append(names[ship])
		var stages := {}
		for k in vehicle.parts.size():
			var part := vehicle.parts[k]
			if ships[k] != ship or part.stage < 0:
				continue
			if not stages.has(part.stage):
				stages[part.stage] = []
			stages[part.stage].append(part.name)
		var order := stages.keys()
		order.sort()
		order.reverse()
		if order.is_empty():
			lines.append("No active stages")
		for k in order.size():
			lines.append("%d. %s" % [k + 1, ", ".join(stages[order[k]])])
	return "\n".join(lines)


func _review_merge(proposal: VesselDesign) -> void:
	_stage_text.text = "Merging will replace your manual order. Cancel to keep the original vehicle.\n\nCurrent vehicle · first to last\n%s\n\nProposed vehicle · first to last\n%s" % [_stage_summary(desk.design), _stage_summary(proposal)]
	_stage_text.scroll_to_line(0)
	_review.popup_centered()


# --- Files

func _make_files() -> void:
	add_child(_files)
	_files.chosen.connect(_open)
	_files.file_changed.connect(_library_changed)
	_notes_dialog.title = "Design notes"
	_notes_dialog.ok_button_text = "Apply"
	_add_notes_field(_notes_dialog, _notes, Vector2(490, 260))
	_notes_dialog.confirmed.connect(_apply_notes)
	add_child(_notes_dialog)
	_save_as_dialog.title = "Save As"
	_save_as_dialog.ok_button_text = "Save"
	_save_name.max_length = 48
	_save_name.custom_minimum_size.x = 350
	_save_as_dialog.add_child(_save_name)
	_save_as_dialog.confirmed.connect(_save_as_confirmed)
	_save_name.text_submitted.connect(func(_value: String) -> void:
		_save_as_dialog.hide()
		_save_as_confirmed())
	add_child(_save_as_dialog)
	_warning.confirmed.connect(func() -> void:
		var operation := _pending
		_pending = Callable()
		if operation.is_valid():
			operation.call())
	_warning.canceled.connect(func() -> void: _pending = Callable())
	add_child(_warning)


static func _add_notes_field(parent: Node, field: TextEdit, minimum: Vector2) -> void:
	field.placeholder_text = "Describe the mission, payload, flight instructions or limitations…"
	field.custom_minimum_size = minimum
	field.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	field.add_theme_font_size_override("font_size", 17)
	parent.add_child(field)


func _edit_notes() -> void:
	_notes.text = desk.design.description
	_notes.clear_undo_history()
	_notes_dialog.popup_centered()
	_notes.grab_focus()


func _apply_notes() -> void:
	if _notes.text == desk.design.description:
		return
	desk.remember()
	desk.design.description = _notes.text
	_refresh_bar()


func _refresh_save_status() -> void:
	var dirty := desk.is_modified()
	_buttons[&"save"].text = "Save *" if dirty else "Save"
	var category := "Subassemblies" if desk.library_state.get("assembly", false) else "My vehicles"
	_buttons[&"save"].tooltip_text = ("Unsaved changes. " if dirty else "") + "Save to " + category
	_buttons[&"notes"].text = "Notes…" if desk.design.description.is_empty() else "Notes •"


func _confirm(title: String, message: String, action: String, operation: Callable) -> void:
	_pending = operation
	_warning.title = title
	_warning.dialog_text = message
	_warning.ok_button_text = action
	_warning.popup_centered()


func _before_replacing(operation: Callable) -> void:
	if desk.is_modified():
		_confirm("Unsaved changes", "Discard unsaved changes to “%s”?" % desk.design.title, "Discard changes", operation)
	else:
		operation.call()


func _open_payloads() -> void:
	if desk.design.as_payload() == null:
		say("First this rocket needs a free docking port, on top or at its side.")
		return
	_open_files(FileAction.DOCK)


func _open_files(action := FileAction.OPEN) -> void:
	_file_action = action
	_files.vehicles = vehicle_folder
	_files.assemblies = assembly_folder
	_files.browse(["Open", "Merge", "Dock a ship"][action], action == FileAction.DOCK, show_prebuilt.call())


func _open(design: VesselDesign, folder := "") -> void:
	match _file_action:
		FileAction.MERGE:
			if desk.take_merge(design):
				_said = 0.0
				_advice.text = _building_advice()
		FileAction.DOCK:
			if not desk.take_payload(design):
				say("%s has no free docking port." % design.title)
		FileAction.OPEN:
			_before_replacing(_replace_design.bind(design, folder))


func _replace_design(design: VesselDesign, folder: String) -> void:
	desk.set_design(design)
	desk.mark_saved(folder == assembly_folder, design.title if folder != "" else "")
	_refresh_save_status()


func _library_changed(folder: String, previous: String, replacement: String) -> void:
	var state := desk.library_state
	if state.get("source", "") != previous or state.get("assembly", false) != (folder == assembly_folder):
		return
	var dirty := desk.is_modified()
	state.source = replacement
	if replacement.is_empty():
		state.baseline = "" # Keep a recoverable unsaved copy on the desk.
	elif desk.design.title == previous:
		desk.design.title = replacement
		_name.text = replacement
		if not dirty:
			desk.mark_saved(folder == assembly_folder, replacement)
	_refresh_save_status()


func _new() -> void:
	_before_replacing(desk.remember_all_and_clear)


func _save_as() -> void:
	_save_as_dialog.title = "Save assembly as" if desk.library_state.get("assembly", false) else "Save vehicle as"
	_save_name.text = desk.design.title
	_save_as_dialog.popup_centered()
	_save_name.grab_focus()
	_save_name.select_all()


func _save_as_confirmed() -> void:
	_request_save(_save_name.text.strip_edges())


func _save() -> void:
	_request_save(desk.design.title.strip_edges())


func _request_save(label: String) -> void:
	if label.is_empty() or not label.is_valid_filename():
		say("Choose a valid name without file separators or reserved characters.")
		return
	var assembly: bool = desk.library_state.get("assembly", false)
	var folder := assembly_folder if assembly else vehicle_folder
	var operation := _write_design.bind(label, folder)
	if FileAccess.file_exists(VesselDesign.path_of(label, folder)):
		_confirm("Replace saved design?", "Replace “%s” in %s?" % [label, "Subassemblies" if assembly else "My vehicles"], "Replace", operation)
	else:
		operation.call()


func _write_design(label: String, folder: String) -> void:
	var copy := desk.design.duplicate()
	copy.title = label
	var error := copy.save_assembly(label, folder) if folder == assembly_folder else copy.save(folder)
	if error != OK:
		say("Could not save: " + error_string(error))
		return
	desk.design.title = label
	_name.text = label
	desk.mark_saved(folder == assembly_folder, label)
	_refresh_save_status()
	say("Saved as %s." % label)
