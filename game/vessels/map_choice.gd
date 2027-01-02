extends PanelContainer
## What was clicked on the map: its name, and what can be done with it.

signal centre_wanted
signal journey_wanted(vessel: Vessel)
signal target_wanted(vessel: Vessel)
signal destination_wanted(item: SurfaceNavigation.Destination)
signal body_wanted(body: StringName, transfer: bool)
signal closed

## For another ship: "about" (words), "problem" (why the player cannot go there, or nothing), "can_target".
var describe_ship := func(_vessel: Vessel) -> Dictionary: return {}

var _name := Label.new()
var _about := Label.new()
var _centre := Button.new()
var _go := Button.new()
var _aim := Button.new()
var _navigate := Button.new()
var _body := &""
var _body_target := Button.new()
var _transfer := Button.new()
var _selected := false
var _destination: SurfaceNavigation.Destination
var _ship: Vessel


func _init() -> void:
	var look := StyleBoxFlat.new()
	look.bg_color = FlightHud.PANEL
	look.set_corner_radius_all(8)
	look.set_content_margin_all(9.0)
	add_theme_stylebox_override("panel", look)
	var all := VBoxContainer.new()
	add_child(all)
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", 8)
	all.add_child(line)
	_name.add_theme_font_size_override("font_size", 17)
	_name.add_theme_color_override("font_color", FlightHud.ORANGE)
	line.add_child(_name)
	for entry: Array in [
		[_centre, "Centre here", "A double click does the same", func() -> void: centre_wanted.emit()],
		[_go, "Go there", "", func() -> void: journey_wanted.emit(_ship)],
		[_aim, "Set as target", "The ship to meet and to dock with", func() -> void: target_wanted.emit(_ship)],
		[_navigate, "Set destination", "Surface guidance only. Does not change the flight plan.", func() -> void: destination_wanted.emit(_destination)],
		[_body_target, "Set as target", "Celestial target only", func() -> void: body_wanted.emit(&"" if _selected else _body, false)],
		[_transfer, "Plan transfer", "Plan from the current flight", func() -> void: body_wanted.emit(_body, true)],
		[Button.new(), "×", "", func() -> void: closed.emit()],
	]:
		var button: Button = entry[0]
		button.text = entry[1]
		button.tooltip_text = entry[2]
		button.focus_mode = Control.FOCUS_NONE # Space is for the next stage.
		button.pressed.connect(entry[3])
		line.add_child(button)
	_about.add_theme_font_size_override("font_size", 14)
	_about.add_theme_color_override("font_color", FlightHud.DIM)
	all.add_child(_about)
	hide()


## `ship`: null for a planet, moon or star. `is_own`: the one that the player steers.
func show_choice(title: String, ship: Vessel, is_own: bool, is_centre: bool,
		place: SurfaceNavigation.Destination = null, selected := false, body := &"", current := &"", reference := &"") -> void:
	_body = body
	_selected = current == body
	_body_target.visible = body != &"" and body != &"sun" and (body != reference or _selected)
	_body_target.text = "Clear target" if _selected else "Set as target"
	_transfer.visible = _body_target.visible and body != reference
	_ship = ship
	_navigate.visible = place != null
	_navigate.text = "Clear destination" if selected else "Set destination"
	_destination = null if selected else place
	_name.add_theme_color_override("font_color", SurfaceNavigation.CYAN if place else FlightHud.ORANGE)
	_name.text = title
	_centre.text = "In focus" if is_centre else "Focus"
	_centre.disabled = is_centre
	var about := {}
	if ship and not is_own:
		about = describe_ship.call(ship)
	_go.visible = not about.is_empty()
	_aim.visible = about.get("can_target", false)
	_about.visible = about.get("about", "") != ""
	_about.text = about.get("about", "")
	_go.disabled = about.get("problem", "") != ""
	_go.tooltip_text = about.get("problem", "")
	show()
	size = Vector2.ZERO
