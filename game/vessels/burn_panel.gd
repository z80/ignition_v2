class_name BurnPanel
extends PanelContainer
## Numbers and buttons beside the map: the chosen burn, and ready-made plans.

signal chosen(index: int)
signal wants_planet(id: StringName) ## The chart with the dates should open.

var pilot: Pilot
var index := -1 ## The chosen burn, -1: none.

var _title: Label
var _numbers: Array[SpinBox] = []
var _burn_box: VBoxContainer
var _planet: Button
var _note: Label
var _quiet := false ## The numbers are being filled in, not by the player.


func _init() -> void:
	set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	grow_horizontal = Control.GROW_DIRECTION_BEGIN
	grow_vertical = Control.GROW_DIRECTION_BEGIN
	offset_right = -10.0
	offset_bottom = -10.0
	var look := StyleBoxFlat.new()
	look.bg_color = FlightHud.PANEL
	look.set_corner_radius_all(8)
	look.set_content_margin_all(12.0)
	add_theme_stylebox_override("panel", look)


func _ready() -> void:
	var all := VBoxContainer.new()
	all.add_theme_constant_override("separation", 6)
	add_child(all)
	_burn_box = VBoxContainer.new()
	all.add_child(_burn_box)
	_title = _label(_burn_box, "Burn", 18)
	for row: Array in [["In", "s", 1.0], ["Forward", "m/s", 0.1], ["Sideways", "m/s", 0.1], ["Outward", "m/s", 0.1]]:
		var line := HBoxContainer.new()
		_burn_box.add_child(line)
		var name_ := _label(line, row[0], 15)
		name_.custom_minimum_size.x = 80.0
		var box := SpinBox.new()
		box.min_value = -1.0e7
		box.max_value = 1.0e7
		box.step = row[2]
		box.suffix = row[1]
		box.custom_minimum_size.x = 150.0
		box.value_changed.connect(_on_number)
		# The keys belong to the vessel again as soon as the number is there.
		box.get_line_edit().text_submitted.connect(func(_text: String) -> void: box.get_line_edit().release_focus.call_deferred())
		line.add_child(box)
		_numbers.append(box)
	_button(_burn_box, "Remove", _remove)
	_label(all, "Plan for me", 18)
	_button(all, "To the Moon", func() -> void: _plan("moon"))
	_planet = _button(all, "To Mars ...", func() -> void: wants_planet.emit(&"rust" if not _is_abroad() else &"home"))
	_button(all, "Home", func() -> void: _plan("home"))
	_button(all, "Round at the highest point", func() -> void: _plan("highest"))
	_button(all, "Round at the lowest point", func() -> void: _plan("lowest"))
	_note = _label(all, "", 13)
	_note.add_theme_color_override("font_color", FlightHud.DIM)


func _label(parent: Node, text: String, points: int) -> Label:
	var out := Label.new()
	out.text = text
	out.add_theme_font_size_override("font_size", points)
	parent.add_child(out)
	return out


func _button(parent: Node, text: String, action: Callable) -> Button:
	var out := Button.new()
	out.text = text
	out.focus_mode = Control.FOCUS_NONE # Space is for the next stage.
	out.pressed.connect(action)
	parent.add_child(out)
	return out


func choose(new_index: int) -> void:
	index = new_index
	chosen.emit(index)


func _process(_delta: float) -> void:
	pivot_offset = size # It grows out of its corner.
	scale = Vector2.ONE * MenuLook.get_scale(get_viewport())
	_note.text = "Click the path to add a burn.\nDouble click: into the middle.\n%s: own ship, or its planet." % Actions.label(&"map_focus_next")
	var vessel := pilot.vessel
	if vessel == null:
		return
	_planet.text = "To Earth ..." if _is_abroad() else "To Mars ..."
	if index >= vessel.get_burn_count():
		index = -1
	_burn_box.visible = index >= 0
	if index < 0:
		return
	var change := Vector3(vessel.plan[index * 4 + 1], vessel.plan[index * 4 + 2], vessel.plan[index * 4 + 3])
	_title.text = "Burn %d: %s" % [index + 1, FlightHud.speed(change.length())]
	_quiet = true
	var values := [vessel.plan[index * 4] - vessel.core.get_time(), change.x, change.y, change.z]
	for k in 4:
		if not _numbers[k].get_line_edit().has_focus():
			_numbers[k].value = values[k]
	_quiet = false


func _on_number(_value: float) -> void:
	if _quiet or index < 0:
		return
	var vessel := pilot.vessel
	var time := vessel.plan[index * 4]
	if _numbers[0].get_line_edit().has_focus() or absf(_numbers[0].value - (time - vessel.core.get_time())) > 1.5:
		time = vessel.core.get_time() + maxf(_numbers[0].value, 1.0)
	vessel.set_burn(index, time, Vector3(_numbers[1].value, _numbers[2].value, _numbers[3].value))


func _remove() -> void:
	pilot.vessel.remove_burn(index)
	if pilot.vessel.get_burn_count() == 0 and not pilot.autopilot and pilot.guide.goal == FlightGuide.Goal.TRAVEL and not pilot.guide.knows_arrival:
		pilot.guide.set_goal(FlightGuide.Goal.STAY) # The journey is off as well.
	choose(-1)


## Is it another planet, not Earth or its Moon?
func _is_abroad() -> bool:
	var here := StringName(pilot.vessel.instruments.get("body", "home")) if pilot.vessel else &"home"
	return here != &"home" and FlightGuide.is_planet(pilot.vessel, here)


func _plan(what: String) -> void:
	var vessel := pilot.vessel
	var core := vessel.core
	var here: String = vessel.instruments["body"]
	var burn := PackedFloat64Array()
	if what == "home" and FlightGuide.is_planet(vessel, here) and here != "home":
		wants_planet.emit(&"home")
		return
	if vessel.state == Vessel.State.FLYING:
		match what:
			"moon":
				if here == "home":
					burn = core.plan_to_moon(vessel.world, &"moon", FlightGuide.MOON_ORBIT, 60.0)
			"home":
				if here != "home":
					burn = core.plan_home(vessel.world, FlightGuide.BRAKE_TO - 500.0)
				elif is_finite(vessel.instruments["apoapsis"]):
					burn = _lower(vessel)
			"highest":
				burn = core.plan_round(vessel.world, true)
			"lowest":
				burn = core.plan_round(vessel.world, false)
	if burn.is_empty():
		_note.text = "Not possible from here."
		return
	_note.text = "Drag the arrows at the burn, or type numbers."
	vessel.set_plan(burn)
	if what == "moon":
		pilot.guide.travel_to(&"moon", burn)
	elif what == "home" and here != "home":
		pilot.guide.set_goal(FlightGuide.Goal.GO_HOME)
	elif what == "home":
		pilot.guide.return_home()
	choose(0)


## From an orbit around Earth down into the air, close to the launch pad.
func _lower(vessel: Vessel) -> PackedFloat64Array:
	var way := vessel.core.get_way_to(vessel.world, vessel.home.x, vessel.home.y, FlightGuide.BRAKE_TO)
	if not way.get("lands", false):
		return PackedFloat64Array()
	return PackedFloat64Array([vessel.core.get_time() + way["brake_in"], -float(way["brakes"]), 0.0, 0.0])
