class_name TransferPanel
extends PanelContainer
## When to fly to another planet: a chart with all dates, and the flight seen from above. On the map for the ship
## that is steered, in the hangar for the rocket on the desk.
##
## Left: every point is one flight. Across: when it leaves; upwards: how long it takes; blue is cheap.
## Right: where ship and planets are on every day of the chosen flight.

const CHART := Vector2(430.0, 300.0)
const SKY := Vector2(340.0, 340.0)
const WIDE := MissionRoutes.WIDTH ## Points of the chart.
const HIGH := MissionRoutes.HEIGHT
const DAY := 86400.0
const EARTH := Color(0.40, 0.72, 1.0)
const MARS := Color(1.0, 0.52, 0.32)

var pilot: Pilot
var build: BuildScreen ## Only in the hangar.
var world: IgnWorldView ## The same.

var _to := &"rust"
var _origin := &"home"
var _observer := false
var _preview := IgnVessel.new()
var _mode := OptionButton.new()
var _context: Label
var _feedback: Label
var _failure := ""
var _craft: Vessel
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
	var head := HBoxContainer.new()
	all.add_child(head)
	_title = MenuLook.label(head, "", 22)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for option in MissionRoutes.LABELS:
		_mode.add_item(option)
	_mode.focus_mode = Control.FOCUS_NONE
	_mode.item_selected.connect(_recommend)
	head.add_child(_mode)
	_context = MenuLook.label(all, "", 15, MenuLook.DIM)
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
	_facts.custom_minimum_size.x = CHART.x + 46.0
	_facts.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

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

	_feedback = MenuLook.label(all, "", 15, MenuLook.ORANGE)
	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 10)
	all.add_child(buttons)
	_go = MenuLook.button(buttons, "Accept plan", _on_go)
	MenuLook.button(buttons, "Cancel", hide)
	for button: Node in [_go, _play] + buttons.get_children():
		(button as Control).focus_mode = Control.FOCUS_NONE # Space is for the next stage.
	_slider.focus_mode = Control.FOCUS_NONE


## Inspection is side-effect free. A stale panel cannot commit to a different ship.
func open(to: StringName) -> bool:
	_failure = ""
	_observer = not build and (not pilot or not pilot.active or not is_instance_valid(pilot.vessel))
	_craft = null if build or _observer else pilot.vessel
	_origin = _get_from()
	if _origin == to or to not in [&"home", &"rust"]:
		to = &"home" if _origin == &"rust" else &"rust"
	_to = to
	var core := _get_core()
	var first := _now() + (600.0 if _origin == &"sun" else 1800.0)
	_chart = MissionRoutes.chart(core, world, _origin, to, first)
	if _chart.is_empty():
		return false
	_best = MissionRoutes.recommend(core, world, _origin, to, _chart, MissionRoutes.Choice.CHEAPEST, INF)
	if _best.is_empty():
		return false
	_make_picture()
	var dates := PackedFloat64Array()
	if build:
		dates = build.desk.design.wish
	elif _craft and _craft.destination == to:
		dates = _craft.wish
	_chosen = {}
	if dates.size() == 2 and dates[0] >= first and dates[1] > dates[0]:
		_mode.select(MissionRoutes.Choice.CUSTOM)
		_choose(core.get_transfer(world, _origin, to, _get_height(), dates[0], dates[1]))
	if _chosen.is_empty():
		_recommend(MissionRoutes.Choice.FIRST)
	_title.text = "Mission planner  ·  %s → %s" % ["Current flight" if _origin == &"sun" else _name_of(_origin), _name_of(to)]
	_go.visible = not _observer
	_plays = true
	_describe()
	show()
	return true


func _budget() -> float:
	if _observer:
		return INF
	if build:
		return maxf(build.facts.speed_change - VesselDesign.ORBIT, 0.0)
	return MissionRoutes.available(_craft.core)


func _recommend(mode: int) -> void:
	_mode.select(mode)
	_failure = ""
	if mode == MissionRoutes.Choice.CUSTOM:
		return
	# If N has solved the departure already, do not replace it with a cheaper
	# two-body approximation that may fail the actual split-burn check.
	if mode == MissionRoutes.Choice.FIRST and _craft and _craft.destination == _to:
		var schedule := _craft.itinerary
		if schedule.get("from", "") == String(_origin) and not schedule.get("explicit", false) and not schedule.has("stale") and schedule.get("departure", 0.0) > _now():
			var live := _get_core().get_transfer(world, _origin, _to, _get_height(), schedule.departure, schedule.arrival)
			if live.get("found", false):
				_choose(live)
				return
	var route := MissionRoutes.recommend(_get_core(), world, _origin, _to, _chart, mode, _budget())
	if route.is_empty():
		route = MissionRoutes.recommend(_get_core(), world, _origin, _to, _chart, mode, INF)
	_choose(route if not route.is_empty() else _best)


func open_for(screen: BuildScreen) -> bool:
	build = screen
	return open(&"rust")


func _get_core() -> IgnVessel:
	if _observer:
		return _preview
	return build.facts.core if build else _craft.core


func _get_world() -> IgnWorldView:
	return world


func _name_of(id: StringName) -> String:
	for def in _get_world().system.bodies:
		if def.id == id:
			return def.display_name
	return String(id)


## The planet around which the ship flies, also if it is near its moon or still on the ground.
func _get_from() -> StringName:
	if build:
		return &"home"
	var here := world.get_reference() if _observer else StringName(_craft.instruments.get("body", "home"))
	if here == &"sun":
		return &"home" if _observer else &"sun"
	for def in world.system.bodies:
		if def.id == here and def.parent_id != &"sun":
			return def.parent_id
	return here


func _get_height() -> float:
	return MissionRoutes.height(world, _to)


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
		_failure = ""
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
	_mode.select(MissionRoutes.Choice.CUSTOM)
	_choose(_get_core().get_transfer(world, _origin, _to, _get_height(), departs, departs + lasts))
	_map.accept_event()


func _on_go() -> void:
	if _observer or _go.disabled or _chosen.is_empty():
		return
	if build:
		build.desk.design.destination = _to
		build.desk.design.wish = PackedFloat64Array([_chosen.departs, _chosen.arrives])
		build.desk.crew_changed.emit()
		build.say("Plan accepted. Use N or G in orbit.")
		hide()
		return
	if not is_instance_valid(_craft) or pilot.vessel != _craft or _get_from() != _origin:
		hide()
		return
	_failure = MissionRoutes.validate(_craft, _to, _chosen)
	if _failure.is_empty():
		_failure = pilot.guide.fly_to_planet(_craft, _to, _chosen.departs, _chosen.arrives, _chosen)
	if _failure.is_empty():
		pilot.cancel_event()
		pilot.message = "Plan accepted · " + _name_of(_to)
		pilot._message_left = 5.0
		hide()


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	size = Vector2.ZERO
	if build:
		position = Vector2((build.size.x - size.x) * 0.5, maxf((build.size.y - size.y) * 0.45, 10.0)) # The screen around it is scaled already.
	else:
		if not _observer and (not is_instance_valid(_craft) or pilot.vessel != _craft or _get_from() != _origin):
			hide()
			return
		var factor := minf(MenuLook.get_scale(get_viewport()), minf((get_viewport_rect().size.x - 20.0) / size.x, (get_viewport_rect().size.y - 20.0) / size.y))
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
	var needs := float(_chosen.leave) + float(_chosen.stay)
	var budget := _budget()
	var keep := MissionRoutes.reserve(_to)
	var lines := PackedStringArray([
		"Wait %.2f d   ·   flight %.2f d   ·   arrive day %.2f" % [maxf(wait / DAY, 0.0), whole, _chosen.arrives / DAY],
		"To leave %.0f m/s   ·   capture %.0f m/s   ·   total %.0f m/s" % [_chosen.leave, _chosen.stay, needs]])
	_context.text = "Estimates from parking orbit · blue costs less · click the chart for a custom date"
	if _observer:
		_context.text = "Preview only · no ship selected · estimates from parking orbit"
	elif build:
		var design := build.desk.design
		for who in design.get_people():
			var dose := Agency.expect(design.parts[design.find_person(who)].get_info().is_sheltered, whole)
			lines.append("Radiation · %s: %d%%" % [who, roundi(dose * 100)])
	else:
		var leg := FlightGuide.encounter(_craft.path, _to)
		var approach := "no encounter"
		if not leg.is_empty():
			var closest := FlightHud.length(leg.lowest) if leg.lowest > 0 else "impact"
			approach = "entry in %s · low %s" % [FlightHud.time(maxf(leg.begins - _now(), 0)), closest]
		_context.text = "Reference: %s   ·   target: %s   ·   %s" % [_name_of(_craft.instruments.body), _name_of(_craft.destination) if _craft.destination != &"" else "none", approach]
		for who in _craft.get_people() if _craft.fleet and _craft.fleet.agency else []:
			var dose := _craft.fleet.agency.forecast(who, _craft, lasts + (wait if _origin == &"sun" else 0.0))
			lines.append("Radiation · %s: %d%%%s" % [who, roundi(dose * 100), " · unsafe" if dose >= 1.0 else ""])
	if not _observer:
		lines.insert(2, "Available %.0f m/s · remaining %.0f m/s · reserve %.0f m/s" % [budget, budget - needs, keep + needs * MissionRoutes.MARGIN])
	_facts.text = "\n".join(lines)
	var reason := ""
	if not MissionRoutes.affordable(needs, budget, keep):
		reason = "Unaffordable · not enough Δv for arrival and reserve."
	elif wait < MissionRoutes.PREPARE:
		reason = "Date expired · choose a later departure."
	elif _craft and (_craft.state != Vessel.State.FLYING or _craft.instruments.body != _origin or (_origin != &"sun" and (not is_finite(_craft.instruments.apoapsis) or _craft.instruments.periapsis < _craft._top_of_air() - 500.0))):
		reason = "Preview only · reach parking orbit first."
	elif _craft and _craft.core.is_burning():
		reason = "Finish the current burn first."
	_go.disabled = not reason.is_empty()
	_feedback.text = _failure if not _failure.is_empty() else reason
	if _feedback.text.is_empty():
		_feedback.text = "Estimates · orange cross: selected route · white circle: lowest Δv"
		if _mode.selected == MissionRoutes.Choice.BALANCED:
			_feedback.text = "Balanced · Δv plus 0.5 m/s per day of wait and flight"
			if _to == &"home" and _origin != &"sun":
				_feedback.text += " · fast Earth entries cost extra"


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
	for one: Array in [[from, from_color, "Coast" if _origin == &"sun" else _name_of(_origin), 6.0], [to, to_color, _name_of(_to), 5.0]]:
		var points: PackedVector2Array = one[0]
		var place := points[low].lerp(points[low + 1], part)
		_sky.draw_circle(place, one[3], one[1])
		_sky.draw_string(font, place + Vector2(9.0, -6.0), one[2], HORIZONTAL_ALIGNMENT_LEFT, -1.0, 13, one[1])
	_sky.draw_circle(ship, 3.5, Color.WHITE)
