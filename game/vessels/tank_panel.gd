class_name TankPanel
extends PanelContainer
## Fuel of the docked ships, and buttons that pump it from one to another.

const WIDE := 210.0

var pilot: Pilot

var _rows: VBoxContainer
var _shown := "" ## For which groups the rows were made.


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
	var tanks: Array = vessel.core.get_tanks() if pilot.active and is_instance_valid(vessel) and vessel.state != Vessel.State.DESTROYED else []
	visible = tanks.size() > 1
	if not visible:
		return
	var keys := ",".join(tanks.map(func(group: Dictionary) -> String: return "%s %s" % [group["key"], group["member"]]))
	if keys != _shown:
		_shown = keys
		_make_rows(tanks)
	for k in tanks.size():
		var row := _rows.get_child(k + 1)
		var fuel: float = tanks[k]["fuel"]
		var capacity: float = tanks[k]["capacity"]
		(row.get_node("Head/Amount") as Label).text = "%d kg" % roundi(fuel)
		(row.get_node("Line/Bar") as ProgressBar).value = fuel / maxf(capacity, 0.1)
		var fills: bool = vessel.pump_into == tanks[k]["key"]
		var button := row.get_node("Line/Fill") as Button
		button.text = "Stop" if fills else "Fill"
		button.disabled = not fills and fuel > capacity - 1.0


func _make_rows(tanks: Array) -> void:
	for child in _rows.get_children():
		_rows.remove_child(child)
		child.queue_free()
	_label(_rows, "Fuel", 14, FlightHud.DIM)
	var vessel := pilot.vessel
	for group: Dictionary in tanks:
		var row := VBoxContainer.new()
		row.add_theme_constant_override("separation", 1)
		_rows.add_child(row)
		var head := HBoxContainer.new()
		head.name = "Head"
		row.add_child(head)
		var known: Dictionary = vessel.ships.get(group["member"], {})
		var title := _label(head, known.get("name", vessel.vessel_name), 14, FlightHud.PALE)
		title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_label(head, "", 14, FlightHud.PALE).name = "Amount"
		var line := HBoxContainer.new()
		line.name = "Line"
		row.add_child(line)
		var bar := ProgressBar.new()
		bar.name = "Bar"
		bar.max_value = 1.0
		bar.show_percentage = false
		bar.custom_minimum_size.y = 14.0
		bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		line.add_child(bar)
		var key: StringName = group["key"]
		var button := Button.new()
		button.name = "Fill"
		button.focus_mode = Control.FOCUS_NONE # Space is for the next stage.
		button.add_theme_font_size_override("font_size", 12)
		button.custom_minimum_size.x = 44.0
		button.tooltip_text = "Pumps fuel from the other ships into this one, until it is full or they are empty."
		button.pressed.connect(func() -> void: vessel.pump_into = key if vessel.pump_into != key else &"")
		line.add_child(button)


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
