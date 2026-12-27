class_name ShipPanel
extends PanelContainer
## Who and what is on board: each docked ship with its fuel, its seats and the faces of those who sit there, and the
## docking ports of this ship and of its target.
##
## The player is always one of the people. The ship in which this person sits is the one that he steers.

signal person_chosen(who: String)
signal seat_chosen(ship_id: int) ## An empty one: the player walks over.
signal undock_chosen(port: StringName)

const WIDE := 210.0
const FACE := 38.0
const FACES := "res://world/residents/faces/%s.png"

var pilot: Pilot

var _rows: VBoxContainer
var _shown := "" ## For which people, ships and ports the rows were made.
var _bars := {} ## Key of the tanks: [Label, ProgressBar, Button or null]
var _doses: Dictionary[String, ProgressBar] = {} ## Radiation of everybody on board, below his face.


func _init() -> void:
	var look := StyleBoxFlat.new()
	look.bg_color = FlightHud.PANEL
	look.set_corner_radius_all(8)
	look.set_content_margin_all(9.0)
	add_theme_stylebox_override("panel", look)
	custom_minimum_size.x = WIDE
	hide()


func _ready() -> void:
	_rows = VBoxContainer.new()
	_rows.add_theme_constant_override("separation", 5)
	add_child(_rows)


func _process(_delta: float) -> void:
	var vessel := pilot.vessel
	if not pilot.active or not is_instance_valid(vessel) or vessel.state == Vessel.State.DESTROYED:
		hide()
		return
	var target := vessel.get_target()
	var tanks: Array = vessel.core.get_tanks()
	var ports: Array[Dictionary] = []
	var theirs: Array[Dictionary] = []
	if target and target.has_ports and vessel.has_ports and vessel.state == Vessel.State.FLYING:
		ports = vessel.get_ports()
		theirs = target.get_ports()
	visible = vessel.ships.size() > 1 or vessel.crew.size() > 1 or not ports.is_empty() and not theirs.is_empty()
	if not visible:
		return
	var names := pilot.guide.meeting.get_port_names(vessel, target) if not ports.is_empty() and not theirs.is_empty() else {}
	var key := str([vessel.id, vessel.ships, vessel.crew, vessel.captain, vessel.state, tanks.map(func(group: Dictionary) -> String: return str(group["key"])),
		ports.map(_get_title), theirs.map(_get_title), names, vessel.target_id])
	if key != _shown:
		_shown = key
		_make_rows(vessel, tanks)
		if not names.is_empty():
			_make_ports(vessel, target, ports, theirs, names)
	var agency := vessel.fleet.agency if vessel.fleet else null
	for who: String in _doses:
		var dose := agency.get_dose(who) if agency else 0.0
		_doses[who].value = dose
		_doses[who].modulate = Color(Color(1.0, 0.35, 0.25) if dose >= Agency.WARNINGS[0] else Color(0.35, 0.75, 1.0), 1.0 if dose >= 0.005 else 0.0)
		_doses[who].tooltip_text = "Radiation: %d %% of what a person can stand" % floori(dose * 100.0)
	for group: Dictionary in tanks:
		if not _bars.has(group["key"]):
			continue
		var bar: Array = _bars[group["key"]]
		(bar[0] as Label).text = "%d kg" % roundi(group["fuel"])
		(bar[1] as ProgressBar).value = float(group["fuel"]) / maxf(group["capacity"], 0.1)
		if bar[2]:
			var fills: bool = vessel.pump_into == group["key"]
			(bar[2] as Button).text = "Stop" if fills else "Fill"
			(bar[2] as Button).disabled = not fills and group["fuel"] > group["capacity"] - 1.0


func _get_title(port: Dictionary) -> String:
	return port["title"]


func _make_rows(vessel: Vessel, tanks: Array) -> void:
	for child in _rows.get_children():
		_rows.remove_child(child)
		child.queue_free()
	_bars.clear()
	_doses.clear()
	var ships := vessel.ships
	if ships.is_empty():
		ships = {vessel.id: {"name": vessel.vessel_name, "crew": vessel.crew}}
	for number: int in ships:
		var is_steered := number == vessel.id
		var row := VBoxContainer.new()
		row.add_theme_constant_override("separation", 2)
		_rows.add_child(row)
		var head := HBoxContainer.new()
		row.add_child(head)
		var title := _label(head, ("▶ " if is_steered else "") + String(ships[number]["name"]), 15, FlightHud.ORANGE if is_steered else FlightHud.PALE)
		title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		title.tooltip_text = "You sit here, so this ship is the one that you steer." if is_steered else ""
		title.mouse_filter = Control.MOUSE_FILTER_PASS
		if not is_steered:
			var port := vessel.get_port_of(number)
			if port != &"":
				var free := _button(head, "Undock", "The ships part here.", func() -> void: undock_chosen.emit(port))
				free.disabled = vessel.state != Vessel.State.FLYING
		_make_seats(row, vessel, number, ships[number]["crew"])
		for group: Dictionary in tanks:
			if ships.size() == 1 or group["member"] == number:
				_make_tank(row, vessel, group, tanks.size() > 1)


func _make_seats(row: Control, vessel: Vessel, number: int, crew: Array) -> void:
	var seats := HFlowContainer.new()
	seats.add_theme_constant_override("h_separation", 3)
	seats.add_theme_constant_override("v_separation", 3)
	row.add_child(seats)
	for who: String in crew:
		var is_me := who == vessel.captain
		var place := VBoxContainer.new()
		place.add_theme_constant_override("separation", 2)
		seats.add_child(place)
		var face := _seat(place, FlightHud.ORANGE if is_me else Color(0.55, 0.62, 0.7, 0.7), 2 if is_me else 1)
		if ResourceLoader.exists(FACES % who.to_lower()):
			face.icon = load(FACES % who.to_lower())
			face.expand_icon = true
			face.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		else:
			face.text = who.left(1)
		face.tooltip_text = "This is you: %s" % who if is_me else "Continue as %s" % who
		face.pressed.connect(func() -> void: person_chosen.emit(who))
		var dose := ProgressBar.new()
		dose.max_value = 1.0
		dose.step = 0.001
		dose.show_percentage = false
		dose.custom_minimum_size = Vector2(FACE, 5.0)
		dose.modulate.a = 0.0
		for state: String in ["background", "fill"]:
			var look := StyleBoxFlat.new()
			look.bg_color = Color.WHITE if state == "fill" else Color(1.0, 1.0, 1.0, 0.25)
			look.set_corner_radius_all(2)
			dose.add_theme_stylebox_override(state, look)
		place.add_child(dose)
		_doses[who] = dose
	if vessel.ships.size() < 2:
		return
	for k in vessel.get_seats_of(number) - crew.size():
		var seat := _seat(seats, Color(0.55, 0.62, 0.7, 0.35), 1)
		seat.text = "+"
		seat.tooltip_text = "Free: %s takes this seat" % vessel.captain
		seat.disabled = number == vessel.get_ship_of(vessel.captain)
		seat.pressed.connect(func() -> void: seat_chosen.emit(number))


func _seat(parent: Control, border: Color, wide: int) -> Button:
	var out := Button.new()
	out.focus_mode = Control.FOCUS_NONE # Space is for the next stage.
	out.custom_minimum_size = Vector2(FACE, FACE)
	for state: String in ["normal", "hover", "pressed", "disabled"]:
		var look := StyleBoxFlat.new()
		look.bg_color = Color(0.35, 0.45, 0.58, 0.75 if state == "hover" else 0.4) if state != "disabled" else Color(0.2, 0.25, 0.32, 0.25)
		look.set_corner_radius_all(6)
		look.set_border_width_all(wide)
		look.border_color = border
		look.set_content_margin_all(1.0)
		out.add_theme_stylebox_override(state, look)
	parent.add_child(out)
	return out


func _make_tank(row: Control, vessel: Vessel, group: Dictionary, can_fill: bool) -> void:
	var line := HBoxContainer.new()
	row.add_child(line)
	var bar := ProgressBar.new()
	bar.max_value = 1.0
	bar.show_percentage = false
	bar.custom_minimum_size.y = 12.0
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	line.add_child(bar)
	var amount := _label(line, "", 13, FlightHud.DIM)
	var button: Button = null
	if can_fill:
		var key: StringName = group["key"]
		button = _button(line, "Fill", "Pumps fuel from the other ships into this one, until it is full or they are empty.",
			func() -> void: vessel.pump_into = key if vessel.pump_into != key else &"")
		button.custom_minimum_size.x = 40.0
	_bars[group["key"]] = [amount, bar, button]


func _make_ports(vessel: Vessel, target: Vessel, mine: Array[Dictionary], theirs: Array[Dictionary], names: Dictionary) -> void:
	_rows.add_child(HSeparator.new())
	for side: Array in [
		["Own port, %s" % Actions.label(&"own_port"), mine, names["own"], true, vessel.own_port],
		["%s, %s" % [target.vessel_name, Actions.label(&"target_port")], theirs, names["theirs"], false, vessel.target_port],
	]:
		_label(_rows, side[0], 13, FlightHud.DIM)
		var flow := HFlowContainer.new()
		flow.add_theme_constant_override("h_separation", 3)
		flow.add_theme_constant_override("v_separation", 3)
		_rows.add_child(flow)
		for port: Dictionary in side[1]:
			var is_used: bool = port["name"] == side[2]
			var button := _button(flow, port["title"], "Chosen by you. Once more: the best one." if port["name"] == side[4] else "Dock here", func() -> void:
				pilot.choose_port(side[3], &"" if port["name"] == side[4] else port["name"]))
			if is_used:
				for state: String in ["font_color", "font_hover_color"]:
					button.add_theme_color_override(state, FlightHud.PINK)


func _button(parent: Node, text: String, hint: String, action: Callable) -> Button:
	var out := Button.new()
	out.text = text
	out.tooltip_text = hint
	out.focus_mode = Control.FOCUS_NONE
	out.add_theme_font_size_override("font_size", 12)
	out.pressed.connect(action)
	parent.add_child(out)
	return out


func _label(parent: Node, text: String, points: int, color: Color) -> Label:
	var out := Label.new()
	out.text = text
	out.add_theme_font_size_override("font_size", points)
	out.add_theme_color_override("font_color", color)
	parent.add_child(out)
	return out


## Called by the display around it: below everything else on the left.
func place(at: Vector2, scale_: float) -> void:
	position = at
	scale = Vector2.ONE * scale_
	size = Vector2.ZERO
