class_name ShipPanel
extends PanelContainer
## Who and what is on board: each docked ship with its fuel, its seats and the faces of those who sit there, and the
## docking ports of this ship and of its target.
##
## The player is always one of the people. The ship in which this person sits is the one that he steers.

signal person_chosen(who: String)
signal place_chosen(who: String, part: StringName) ## A free one: he walks over.
signal undock_chosen(port: StringName)

const WIDE := 210.0
const PersonRow := preload("res://vessels/person_row.gd")

var pilot: Pilot

var _rows: VBoxContainer
var _shown := "" ## For which people, ships and ports the rows were made.
var _bars := {} ## Key of the tanks: [Label, ProgressBar, Button or null]
var _people: Dictionary[String, PersonRow] = {}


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
	visible = true
	var places := vessel.get_places()
	var names := pilot.guide.meeting.get_port_names(vessel, target) if not ports.is_empty() and not theirs.is_empty() else {}
	var key := str([vessel.id, vessel.vessel_name, vessel.ships, places, vessel.captain, vessel.state, tanks.map(func(group: Dictionary) -> String: return str(group["key"])),
		ports.map(_get_title), theirs.map(_get_title), names, vessel.target_id])
	if key != _shown:
		_shown = key
		_make_rows(vessel, tanks, places)
		if not names.is_empty():
			_make_ports(vessel, target, ports, theirs, names)
	var agency := vessel.fleet.agency if vessel.fleet else null
	for who in _people:
		_people[who].show_dose(agency.get_dose(who) if agency else 0.0)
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


func _make_rows(vessel: Vessel, tanks: Array, places: Array[Dictionary]) -> void:
	for child in _rows.get_children():
		_rows.remove_child(child)
		child.queue_free()
	_bars.clear()
	_people.clear()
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
		var own := places.filter(func(place_: Dictionary) -> bool: return place_["ship"] == number)
		for place_: Dictionary in own:
			_make_places(row, vessel, place_, own.size() > 1)
		for group: Dictionary in tanks:
			if ships.size() == 1 or group["member"] == number:
				_make_tank(row, vessel, group, tanks.size() > 1)


func _make_places(row: Control, vessel: Vessel, about: Dictionary, has_title: bool) -> void:
	if has_title:
		_label(row, about["title"], 12, FlightHud.DIM)
	for who: String in about["people"]:
		var line := PersonRow.new(who, who == vessel.captain, true)
		line.chosen.connect(func(one: String) -> void: person_chosen.emit(one))
		row.add_child(line)
		_people[who] = line
	var free: int = about["seats"] - about["people"].size()
	if free < 1 or vessel.get_seats() < 2:
		return
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", 3)
	row.add_child(flow)
	for k in free:
		var place_ := Button.new()
		place_.text = "+"
		place_.focus_mode = Control.FOCUS_NONE
		place_.custom_minimum_size = Vector2(PersonRow.FACE, 24.0)
		place_.tooltip_text = "Free: click to go there yourself, or drag another face here"
		PersonRow.frame(place_, Color(0.55, 0.62, 0.7, 0.35), 1)
		place_.pressed.connect(func() -> void: place_chosen.emit(vessel.captain, about["part"]))
		place_.set_drag_forwarding(Callable(),
			func(_at: Vector2, data: Variant) -> bool: return data is Dictionary and data.has("person"),
			func(_at: Vector2, data: Variant) -> void: place_chosen.emit(data["person"], about["part"]))
		flow.add_child(place_)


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
