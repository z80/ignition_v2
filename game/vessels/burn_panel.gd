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
var _satellites: VBoxContainer
var _parent: Button
var _satellite_host := &""
var _planet: Button
var _next: Button
var _local: VBoxContainer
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
		box.max_value = 1.0e9
		box.step = 0.001 if row[1] == "m/s" else row[2]
		box.suffix = row[1]
		box.custom_minimum_size.x = 150.0
		box.value_changed.connect(_on_number.bind(_numbers.size()))
		# The keys belong to the vessel again as soon as the number is there.
		box.get_line_edit().text_submitted.connect(func(_text: String) -> void: box.get_line_edit().release_focus.call_deferred())
		line.add_child(box)
		_numbers.append(box)
	_button(_burn_box, "Remove", _remove)
	_next = _button(all, "Plan next manoeuvre", func() -> void: pilot.plan_next())
	_planet = _button(all, "Mission planner", func() -> void: wants_planet.emit(pilot.vessel.destination))
	_local = VBoxContainer.new()
	all.add_child(_local)
	_label(_local, "Local orbit", 15)
	_satellites = VBoxContainer.new()
	_local.add_child(_satellites)
	_parent = _button(_local, "Home", func() -> void: _plan("home"))
	_button(_local, "Round at the highest point", func() -> void: _plan("highest"))
	_button(_local, "Round at the lowest point", func() -> void: _plan("lowest"))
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
	scale = Vector2.ONE * minf(MenuLook.get_scale(get_viewport()), get_viewport_rect().size.y * 0.65 / maxf(size.y, 1.0))
	_note.text = "Click the path to add a burn.\nDouble click: into the middle.\n%s: own ship, or its planet." % Actions.label(&"map_focus_next")
	var vessel := pilot.vessel
	if vessel == null:
		return
	var here := StringName(vessel.instruments.get("body", ""))
	if here != _satellite_host:
		_satellite_host = here
		for child in _satellites.get_children():
			child.free()
		for body in vessel.world.system.bodies:
			if body.parent_id == here and here != &"sun" and body.terrain:
				var button := _button(_satellites, "To " + FlightGuide.call_body(vessel, body.id), _plan.bind("moon", body.id))
				button.tooltip_text = FlightGuide.arrival_hint(body)
		_parent.visible = here != &"sun" and not _is_abroad()
		_parent.text = "Back to Mars" if here in FlightGuide.SMALL_MOONS else ("Deorbit" if here == &"home" else "Home")
	if pilot.guide.goal == FlightGuide.Goal.TRAVEL and pilot.guide.target in FlightGuide.SMALL_MOONS:
		var direct: bool = FlightGuide.SMALL_MOONS[pilot.guide.target].direct
		_note.text = ("Direct descent · legs needed" if direct else "Capture first · then descend") \
			+ "\n%s: autopilot" % Actions.label(&"autopilot")
	if index >= vessel.get_burn_count() or (index >= 0 and vessel.core.is_burning()):
		choose(-1)
	_burn_box.visible = index >= 0
	_local.visible = index < 0 and here != &"sun" and not vessel.core.is_burning()
	_next.disabled = vessel.state != Vessel.State.FLYING or vessel.core.is_burning()
	if index < 0:
		return
	var change := Vector3(vessel.plan[index * 4 + 1], vessel.plan[index * 4 + 2], vessel.plan[index * 4 + 3])
	_title.text = "Burn %d · %.3f m/s" % [index + 1, change.length()]
	_quiet = true
	var values := [vessel.plan[index * 4] - vessel.core.get_time(), change.x, change.y, change.z]
	for k in 4:
		if not _numbers[k].get_line_edit().has_focus():
			_numbers[k].value = values[k]
	_quiet = false


func _on_number(value: float, component: int) -> void:
	if _quiet or index < 0 or index >= pilot.vessel.get_burn_count():
		return
	var vessel := pilot.vessel
	var k := index * 4
	var time := vessel.plan[k]
	var change := Vector3(vessel.plan[k + 1], vessel.plan[k + 2], vessel.plan[k + 3])
	if component == 0:
		var earliest := vessel.core.get_time() + 1.0 if index == 0 else vessel.plan[k - 4] + 1.0
		var latest := INF if index + 1 == vessel.get_burn_count() else vessel.plan[k + 4] - 1.0
		time = clampf(vessel.core.get_time() + value, earliest, latest)
	else:
		change[component - 1] = value
	vessel.set_burn(index, time, change)


func _remove() -> void:
	pilot.discard_burn(index)
	choose(-1)


## Is it another planet, not Earth or its Moon?
func _is_abroad() -> bool:
	var here := StringName(pilot.vessel.instruments.get("body", "home")) if pilot.vessel else &"home"
	return here != &"home" and FlightGuide.is_planet(pilot.vessel, here)


func _plan(what: String, satellite: StringName = &"moon") -> void:
	var vessel := pilot.vessel
	var core := vessel.core
	var here: String = vessel.instruments["body"]
	var burn := PackedFloat64Array()
	if what == "home" and FlightGuide.is_planet(vessel, here) and here != "home":
		wants_planet.emit(&"home")
		return
	if what == "moon" or (what == "home" and StringName(here) in FlightGuide.SMALL_MOONS):
		var error := pilot.guide.fly_to_satellite(vessel, satellite) if what == "moon" else pilot.guide.leave_satellite(vessel)
		if error.is_empty():
			choose(0)
		else:
			pilot.message = error
			pilot._message_left = 5.0
		return
	if vessel.state == Vessel.State.FLYING:
		match what:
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
	vessel.set_plan(burn, "Deorbit" if what == "home" else "Circularise")
	if what == "home" and here != "home":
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
