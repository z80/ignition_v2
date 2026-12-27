class_name TransferPanel
extends PanelContainer
## When to fly to another planet: a chart with all dates, and the flight seen from above. On the map for the ship
## that is steered, in the hangar for the rocket on the desk.
##
## Left: every point is one flight. Across: when it leaves; upwards: how long it takes; blue is cheap.
## Right: where ship and planets are on every day of the chosen flight.

const CHART := Vector2(430.0, 300.0)
const SKY := Vector2(340.0, 340.0)
const WIDE := 150 ## Points of the chart.
const HIGH := 84
const DAY := 86400.0
const EARTH := Color(0.40, 0.72, 1.0)
const MARS := Color(1.0, 0.52, 0.32)

var pilot: Pilot
var build: BuildScreen ## Only in the hangar.
var world: IgnWorldView ## The same.

var _to := &"rust"
var _chart := {} ## See IgnVessel.get_transfer_chart().
var _best := {} ## See IgnVessel.get_transfer().
var _chosen := {}
var _cheapest := 0.0 ## m/s, of the whole chart.
var _picture: ImageTexture
var _title: Label
var _map: Control
var _sky: Control
var _slider: HSlider
var _day: Label
var _facts: Label
var _go: Button
var _play: Button
var _plays := true


func _init() -> void:
	theme = MenuLook.get_theme()
	hide()


func _ready() -> void:
	var all := VBoxContainer.new()
	all.add_theme_constant_override("separation", 8)
	add_child(all)
	_title = MenuLook.label(all, "", 22)
	var both := HBoxContainer.new()
	both.add_theme_constant_override("separation", 22)
	all.add_child(both)

	var left := VBoxContainer.new()
	both.add_child(left)
	MenuLook.label(left, "Which flight? Blue is cheap, red is expensive. Click to choose.", 14, MenuLook.DIM)
	_map = Control.new()
	_map.custom_minimum_size = CHART + Vector2(46.0, 26.0)
	_map.draw.connect(_draw_chart)
	_map.gui_input.connect(_on_chart_input)
	left.add_child(_map)
	_facts = MenuLook.label(left, "", 15)

	var right := VBoxContainer.new()
	both.add_child(right)
	_day = MenuLook.label(right, "", 14, MenuLook.DIM)
	_sky = Control.new()
	_sky.custom_minimum_size = SKY
	_sky.draw.connect(_draw_sky)
	right.add_child(_sky)
	var line := HBoxContainer.new()
	right.add_child(line)
	_play = MenuLook.button(line, "Pause", func() -> void: _plays = not _plays)
	_play.custom_minimum_size.x = 74.0
	_slider = HSlider.new()
	_slider.max_value = 1.0
	_slider.step = 0.001
	_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_slider.drag_started.connect(func() -> void: _plays = false)
	line.add_child(_slider)

	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 10)
	all.add_child(buttons)
	_go = MenuLook.button(buttons, "Fly this one", _on_go)
	MenuLook.button(buttons, "Show the best one", func() -> void: _choose(_best))
	MenuLook.button(buttons, "Close", hide)
	for button: Node in [_go, _play] + buttons.get_children():
		(button as Control).focus_mode = Control.FOCUS_NONE # Space is for the next stage.
	_slider.focus_mode = Control.FOCUS_NONE


## `to`: another planet. Returns false if no way leads there from here.
func open(to: StringName) -> bool:
	var from := _get_from()
	if from == to or from == &"":
		return false
	_to = to
	var core := _get_core()
	var space := _get_world()
	var first := _now() + FlightGuide.LEAD * 1.1
	var height := _get_height()
	_best = core.find_transfer(space, from, to, height, first)
	if not _best.get("found", false):
		return false
	_chart = core.get_transfer_chart(space, from, to, height, first, 0.0, WIDE, HIGH)
	_make_picture()
	var before := PackedFloat64Array([pilot.guide.departs, pilot.guide.arrives]) if build == null else build.desk.design.wish
	var has_plan := before.size() == 2 and before[0] > first and before[1] > before[0]
	_choose(core.get_transfer(space, from, to, height, before[0], before[1]) if has_plan else _best)
	_title.text = "From %s to %s" % [_name_of(from), _name_of(to)]
	_go.text = "Take this date" if build else "Fly this one"
	_plays = true
	show()
	return true


## In the hangar, for the rocket on the desk.
func open_for(screen: BuildScreen) -> bool:
	build = screen
	return open(screen.desk.design.destination)


func _get_core() -> IgnVessel:
	return build.facts.core if build else pilot.vessel.core


func _get_world() -> IgnWorldView:
	return world if build else pilot.vessel.world


func _name_of(id: StringName) -> String:
	for def in _get_world().system.bodies:
		if def.id == id:
			return def.display_name
	return String(id)


## The planet around which the ship flies, also if it is near its moon or still on the ground.
func _get_from() -> StringName:
	if build:
		return &"home"
	var here := StringName(pilot.vessel.instruments.get("body", "home"))
	for def in pilot.vessel.world.system.bodies:
		if def.id == here and def.parent_id != &"sun" and def.parent_id != &"":
			return def.parent_id
	return here if here != &"sun" else &""


func _get_height() -> float:
	if _to == &"home":
		return 0.0
	for def in _get_world().system.bodies:
		if def.id == _to:
			return FlightGuide.get_height_above(def)
	return 0.0


func _now() -> float:
	return _get_world().get_time_seconds()


func get_time() -> float:
	return world.get_time_seconds()


func _make_picture() -> void:
	var cost: PackedFloat32Array = _chart["cost"]
	_cheapest = INF
	for one in cost:
		if one >= 0.0:
			_cheapest = minf(_cheapest, one)
	var image := Image.create(WIDE, HIGH, false, Image.FORMAT_RGB8)
	for k in HIGH:
		for x in WIDE:
			image.set_pixel(x, HIGH - 1 - k, _color_of(cost[k * WIDE + x]))
	_picture = ImageTexture.create_from_image(image)


## In steps, so that the lines of equal cost can be seen.
func _color_of(cost: float) -> Color:
	if cost < 0.0:
		return Color(0.05, 0.05, 0.06)
	var part := clampf((cost / _cheapest - 1.0) / 2.0, 0.0, 1.0)
	part = pow(floorf(part * 26.0) / 26.0, 0.7)
	const COLORS := [Color(0.16, 0.42, 0.95), Color(0.12, 0.70, 0.72), Color(0.55, 0.78, 0.25), Color(0.95, 0.72, 0.20), Color(0.80, 0.25, 0.16), Color(0.24, 0.07, 0.08)]
	var at := part * (COLORS.size() - 1)
	var low := mini(int(at), COLORS.size() - 2)
	return (COLORS[low] as Color).lerp(COLORS[low + 1], at - low)


func _choose(transfer: Dictionary) -> void:
	if transfer.get("found", false):
		_chosen = transfer
		_map.queue_redraw()


func _to_chart(transfer: Dictionary) -> Vector2:
	var x := inverse_lerp(_chart["first"], _chart["last"], transfer["departs"])
	var y := inverse_lerp(_chart["shortest"], _chart["longest"], transfer["arrives"] - transfer["departs"])
	return Vector2(46.0 + x * CHART.x, (1.0 - y) * CHART.y)


func _on_chart_input(event: InputEvent) -> void:
	var is_click: bool = event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT
	if not is_click and not (event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_LEFT):
		return
	var x := clampf((event.position.x - 46.0) / CHART.x, 0.0, 1.0)
	var y := clampf(1.0 - event.position.y / CHART.y, 0.0, 1.0)
	var departs: float = lerpf(_chart["first"], _chart["last"], x)
	var lasts: float = lerpf(_chart["shortest"], _chart["longest"], y)
	_choose(_get_core().get_transfer(_get_world(), _get_from(), _to, _get_height(), departs, departs + lasts))
	_map.accept_event()


func _on_go() -> void:
	if build:
		build.desk.design.wish = PackedFloat64Array([_chosen["departs"], _chosen["arrives"]])
		build.desk.crew_changed.emit()
		build.say("The date goes along with the rocket: G or N uses it in orbit.")
		hide()
		return
	var problem := pilot.guide.fly_to_planet(pilot.vessel, _to, _chosen["departs"], _chosen["arrives"])
	pilot.message = problem if problem != "" else "The date is set. %s flies it, %s makes the time pass." % [Actions.label(&"autopilot"), Actions.label(&"time_faster")]
	pilot._message_left = 6.0
	if problem == "":
		hide()


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	size = Vector2.ZERO
	if build:
		position = Vector2((build.size.x - size.x) * 0.5, maxf((build.size.y - size.y) * 0.45, 10.0)) # The screen around it is scaled already.
	else:
		var vessel := pilot.vessel
		if vessel == null or not is_instance_valid(vessel) or vessel.instruments.is_empty():
			hide()
			return
		var factor := MenuLook.get_scale(get_viewport())
		scale = Vector2.ONE * factor
		position = Vector2((get_viewport().get_visible_rect().size.x - size.x * factor) * 0.5, maxf((get_viewport().get_visible_rect().size.y - size.y * factor) * 0.45, 10.0))
	if _plays:
		_slider.value = fposmod(_slider.value + delta / 9.0, 1.0)
	_play.text = "Pause" if _plays else "Play"
	_sky.queue_redraw()
	_describe()


func _describe() -> void:
	var lasts: float = _chosen["arrives"] - _chosen["departs"]
	var wait: float = _chosen["departs"] - _now()
	var whole := lasts / DAY
	_day.text = "Day %d of %d, seen from above" % [roundi(_slider.value * whole), roundi(whole)]
	if build:
		_describe_plan(wait, whole)
		return
	var vessel := pilot.vessel
	var has := 0.0
	for stage: Dictionary in vessel.core.get_stages():
		has += stage["speed_change"]
	var needs: float = _chosen["leave"] + _chosen["stay"]
	var lines := [
		"Leaves in %d days, flies for %d days" % [roundi(wait / DAY), roundi(whole)],
		"To leave: %d m/s.  %s" % [roundi(_chosen["leave"]), "To stay there: %d m/s" % roundi(_chosen["stay"]) if _chosen["stay"] > 0.0 else "The air of Earth does the braking"],
		"This ship has %d m/s%s" % [roundi(has), "" if has > needs * 1.05 else ": too little"],
	]
	for who: String in vessel.get_people() if vessel.fleet and vessel.fleet.agency else []:
		var dose := vessel.fleet.agency.forecast(who, vessel, lasts)
		lines.append("Radiation on arrival, %s: %d %%%s" % [who, roundi(dose * 100.0), "" if dose < 1.0 else ". Too much outside of crew quarters"])
	_facts.text = "\n".join(lines)
	var in_orbit: bool = vessel.state == Vessel.State.FLYING and vessel.instruments["body"] == String(_get_from()) and vessel.instruments["periapsis"] > vessel._top_of_air() - 500.0 and is_finite(vessel.instruments["apoapsis"])
	_go.disabled = not in_orbit or wait < FlightGuide.LEAD
	_go.tooltip_text = "" if in_orbit else "First reach an orbit."


## In the hangar: can this rocket do it, and those who sit in it?
func _describe_plan(wait: float, whole: float) -> void:
	var design := build.desk.design
	var left := build.facts.speed_change - VesselDesign.ORBIT
	var needs: float = _chosen["leave"] + _chosen["stay"]
	var home := VesselDesign.MARS - VesselDesign.ORBIT - (float(_best["leave"]) + float(_best["stay"]))
	var lines := [
		"Leaves in %d days, flies for %d days" % [roundi(wait / DAY), roundi(whole)],
		"To leave: %d m/s.  To stay there: %d m/s.  Home again: about %d m/s" % [roundi(_chosen["leave"]), roundi(_chosen["stay"]), roundi(home)],
		"All that takes %d m/s. In orbit this rocket has %d left%s" % [roundi(needs + home), roundi(maxf(left, 0.0)), "" if left > needs + home else ": too little"],
	]
	for who in design.get_people():
		var dose := Agency.expect(design.parts[design.find_person(who)].get_info().is_sheltered, whole)
		lines.append("Radiation on arrival, %s: %d %%%s" % [who, roundi(dose * 100.0), "" if dose < 1.0 else ". Too much outside of crew quarters"])
	_facts.text = "\n".join(lines)
	_go.disabled = wait < FlightGuide.LEAD * 1.1
	_go.tooltip_text = "The autopilot leaves on this day"


# --- Pictures

func _draw_chart() -> void:
	var font := get_theme_default_font()
	var place := Rect2(Vector2(46.0, 0.0), CHART)
	_map.draw_texture_rect(_picture, place, false)
	_map.draw_rect(place, Color(1, 1, 1, 0.25), false, 1.0)
	var first: float = _chart["first"]
	var last: float = _chart["last"]
	var now := _now()
	for days in range(0, 400, 20):
		var x := inverse_lerp(first, last, now + days * DAY)
		if x >= 0.0 and x <= 1.0:
			_map.draw_line(place.position + Vector2(x * CHART.x, CHART.y), place.position + Vector2(x * CHART.x, CHART.y + 5.0), MenuLook.DIM, 1.0)
			_map.draw_string(font, place.position + Vector2(x * CHART.x - 30.0, CHART.y + 20.0), "in %d d" % days if days > 0 else "now", HORIZONTAL_ALIGNMENT_CENTER, 60.0, 12, MenuLook.DIM)
	for days in range(10, 300, 10):
		var y := inverse_lerp(_chart["shortest"], _chart["longest"], days * DAY)
		if y >= 0.0 and y <= 1.0:
			_map.draw_line(Vector2(41.0, (1.0 - y) * CHART.y), Vector2(46.0, (1.0 - y) * CHART.y), MenuLook.DIM, 1.0)
			_map.draw_string(font, Vector2(0.0, (1.0 - y) * CHART.y + 5.0), "%d d" % days, HORIZONTAL_ALIGNMENT_RIGHT, 38.0, 12, MenuLook.DIM)
	var best := _to_chart(_best)
	_map.draw_arc(best, 6.0, 0.0, TAU, 20, Color.WHITE, 2.0, true)
	var at := _to_chart(_chosen)
	for way: Vector2 in [Vector2.RIGHT, Vector2.LEFT, Vector2.UP, Vector2.DOWN]:
		_map.draw_line(at + way * 5.0, at + way * 14.0, Color.BLACK, 4.0)
		_map.draw_line(at + way * 5.0, at + way * 14.0, MenuLook.ORANGE, 2.0)


func _draw_sky() -> void:
	var font := get_theme_default_font()
	var middle := SKY * 0.5
	_sky.draw_circle(middle, SKY.x * 0.5, Color(0.01, 0.015, 0.03, 0.9))
	var largest := 0.0
	for name_: String in ["from_orbit", "to_orbit"]:
		for point: Vector2 in _chosen[name_]:
			largest = maxf(largest, point.length())
	var zoom := SKY.x * 0.46 / largest
	var is_out := _to != &"home"
	var from_color := EARTH if is_out else MARS
	var to_color := MARS if is_out else EARTH
	var turn := Transform2D(0.0, Vector2.ONE * zoom, 0.0, middle)
	_sky.draw_polyline(turn * (_chosen["from_orbit"] as PackedVector2Array), Color(from_color, 0.35), 1.5, true)
	_sky.draw_polyline(turn * (_chosen["to_orbit"] as PackedVector2Array), Color(to_color, 0.35), 1.5, true)
	_sky.draw_circle(middle, 9.0, Color(1.0, 0.86, 0.45))
	var path := turn * (_chosen["path"] as PackedVector2Array)
	var from := turn * (_chosen["from"] as PackedVector2Array)
	var to := turn * (_chosen["to"] as PackedVector2Array)
	var at := _slider.value * (path.size() - 1)
	var low := mini(int(at), path.size() - 2)
	var part := at - low
	_sky.draw_polyline(path, Color(1, 1, 1, 0.28), 1.5, true)
	var ship := path[low].lerp(path[low + 1], part)
	var flown := path.slice(0, low + 1)
	flown.append(ship)
	if flown.size() > 1 and flown[0].distance_to(ship) > 1.0:
		_sky.draw_polyline(flown, Color.WHITE, 2.5, true)
	# Pale: where it will arrive, and where it began.
	_sky.draw_arc(to[-1], 8.0, 0.0, TAU, 24, Color(to_color, 0.7), 1.5, true)
	_sky.draw_arc(from[0], 7.0, 0.0, TAU, 24, Color(from_color, 0.7), 1.5, true)
	for one: Array in [[from, from_color, "Earth" if is_out else "Mars", 6.0], [to, to_color, "Mars" if is_out else "Earth", 5.0]]:
		var points: PackedVector2Array = one[0]
		var place := points[low].lerp(points[low + 1], part)
		_sky.draw_circle(place, one[3], one[1])
		_sky.draw_string(font, place + Vector2(9.0, -6.0), one[2], HORIZONTAL_ALIGNMENT_LEFT, -1.0, 13, one[1])
	_sky.draw_circle(ship, 3.5, Color.WHITE)
