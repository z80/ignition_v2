class_name FlightHud
extends Control
## What the pilot sees: attitude ball, height, speed, orbit, stages, and the words of the guide.

const ORANGE := Color(1.0, 0.62, 0.2)
const PALE := Color(0.92, 0.94, 0.97)
const DIM := Color(0.72, 0.77, 0.84)
const PINK := Color(1.0, 0.5, 0.85) ## Everything about the target.
const PANEL := Color(0.04, 0.06, 0.09, 0.62)

var pilot: Pilot
var message := "" ## Shown instead of the guide's words.

var _ball: ColorRect
var _lamps := ControlLamps.new()
var ships := ShipPanel.new()
var _countdown := BurnCountdown.new()
var _font: Font
var _stages := []
var _stages_age := 1.0
var _crew := ""
var _falling := {} ## See Vessel.get_people_of_stages().
var hides_target := false ## While the map lies on the picture.
var surface_direction := Vector3.ZERO ## Tangent to the surface, never an AIM command.
var is_covered := false ## By a window that needs the whole place.
var only_words := false ## Height and guide, and nothing in front of the people below.
const SOON := 5.0 * 86400.0 ## s. What a path does later than this, nobody knows exactly.
var _closest := {} ## See IgnVessel.get_closest().
var _closest_at := -10000 ## ms
var _port_marks: Array[Dictionary] = [] ## In the picture: "at", "wide", "own", "name".
const HOVER_DELAY := 0.25
var _inspection_ship: Vessel
var _hovered: RocketPart
var _hover_time := 0.0
var _part_info := {}


func _init() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	hide()


func _ready() -> void:
	_font = get_theme_default_font()
	_ball = ColorRect.new()
	_ball.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ball.material = ShaderMaterial.new()
	_ball.material.shader = preload("res://vessels/attitude_ball.gdshader")
	_ball.material.set_shader_parameter("picture", preload("res://vessels/attitude_ball.png"))
	_ball.show_behind_parent = true
	add_child(_ball)
	_lamps.pilot = pilot
	add_child(_lamps)
	ships.pilot = pilot
	add_child(ships)
	_countdown.pilot = pilot
	add_child(_countdown)
	process_priority = 70


func _process(delta: float) -> void:
	visible = not is_covered and pilot != null and pilot.active and pilot.vessel != null and not pilot.vessel.instruments.is_empty()
	_update_inspection(delta, get_viewport().get_mouse_position())
	if not visible:
		return
	_ball.visible = not only_words
	_lamps.visible = not only_words
	ships.modulate.a = 0.0 if only_words else 1.0
	_stages_age += delta
	if _stages_age > 0.25:
		_stages_age = 0.0
		_stages = pilot.vessel.core.get_stages()
		_falling = pilot.vessel.get_people_of_stages()
	var s := MenuLook.get_scale(get_viewport())
	_lamps.place(Vector2(size.x * 0.5 - 338.0 * s, size.y - 212.0 * s), s)
	_crew = _describe_crew()
	ships.place(Vector2(10.0 * s, (226.0 if pilot.vessel.get_target() else 80.0) * s + _get_crew_height() * s), s)
	queue_redraw()


func _text(at: Vector2, text: String, size_: float, color := PALE, align := HORIZONTAL_ALIGNMENT_LEFT, wide := -1.0) -> void:
	var points := maxi(int(size_), 1)
	draw_string_outline(_font, at, text, align, wide, points, maxi(points / 6, 2), Color(0, 0, 0, 0.8))
	draw_string(_font, at, text, align, wide, points, color)


func _panel(rect: Rect2) -> void:
	var box := StyleBoxFlat.new()
	box.bg_color = PANEL
	box.set_corner_radius_all(int(rect.size.y * 0.08) + 4)
	draw_style_box(box, rect)


func _draw() -> void:
	if pilot.vessel == null or pilot.vessel.instruments.is_empty():
		return # The player has left it since the last picture.
	var s := MenuLook.get_scale(get_viewport())
	var i := pilot.vessel.instruments
	var core := pilot.vessel.core
	if not only_words:
		_draw_ball(s, i)

	# Height, top middle.
	var middle := size.x * 0.5
	_panel(Rect2(middle - 150 * s, 10 * s, 300 * s, 74 * s))
	# Without a sea, only the ground below counts.
	var over_ground: bool = i["ground_height"] < 20000.0 and not pilot.vessel.world.has_sea()
	_text(Vector2(middle - 150 * s, 46 * s), length(i["ground_height"] if over_ground else i["height"]), 32 * s, PALE, HORIZONTAL_ALIGNMENT_CENTER, 300 * s)
	var rises: float = i["vertical_speed"]
	var low := "   under water" if i["height"] < -3.0 and pilot.vessel.world.has_sea() else "   above ground" if over_ground else ("   ground %s" % length(i["ground_height"]) if i["ground_height"] < 5000.0 else "")
	_text(Vector2(middle - 150 * s, 72 * s), "%s %s%s" % ["▲" if rises >= 0.0 else "▼", speed(absf(rises)), low], 17 * s, DIM, HORIZONTAL_ALIGNMENT_CENTER, 300 * s)

	# The guide.
	var words := message if message != "" else (pilot.message if pilot.message != "" else (pilot.guide.text if Settings.get_value("game", "assistance") else ""))
	if words != "":
		var wide := _font.get_string_size(words, HORIZONTAL_ALIGNMENT_LEFT, -1, maxi(int(20 * s), 1)).x + 44 * s
		_panel(Rect2(middle - wide * 0.5, 94 * s, wide, 40 * s))
		_text(Vector2(middle - wide * 0.5, 121 * s), words, 20 * s, ORANGE, HORIZONTAL_ALIGNMENT_CENTER, wide)

	if only_words:
		return

	var warning := pilot.vessel.heat_warning
	if not warning.is_empty():
		var load_fraction := pilot.vessel.heat_load
		var color := Color(1.0, 0.87, 0.36) if load_fraction < 0.85 else ORANGE
		if load_fraction >= 0.95:
			color = Color(1.0, 0.28, 0.19).lerp(PALE, 0.35 + 0.35 * sin(Time.get_ticks_msec() * 0.012))
		var label := "HEAT   ·   " + warning
		var width := _font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, maxi(int(17 * s), 1)).x + 36 * s
		_panel(Rect2(middle - width * 0.5, 142 * s, width, 38 * s))
		_text(Vector2(middle - width * 0.5, 167 * s), label, 17 * s, color, HORIZONTAL_ALIGNMENT_CENTER, width)

	var right := size.x - 270 * s
	var rows: Array[Dictionary] = []
	for line: Dictionary in [intake_line(i), airbrake_line(pilot.vessel), brake_chute_line(pilot.vessel)]:
		if not line.is_empty():
			rows.append(line)
	if pilot.vessel.aircraft:
		_draw_aircraft(s, right, i, rows)
	else:
		var extra := 29 * rows.size()
		_panel(Rect2(right, 10 * s, 260 * s, (128 + extra) * s))
		var row := 34 * s
		for line: Array in [
			["Highest point", length(i["apoapsis"]) if is_finite(i["apoapsis"]) else "leaves", i["time_to_apoapsis"]],
			["Lowest point", length(i["periapsis"]) if i["periapsis"] > -0.9 * _radius() else "–", i["time_to_periapsis"]],
		]:
			_text(Vector2(right + 12 * s, row), line[0], 15 * s, DIM)
			_text(Vector2(right + 104 * s, row), line[1], 19 * s, PALE, HORIZONTAL_ALIGNMENT_RIGHT, 144 * s)
			if is_finite(line[2]) and line[2] > 0.0 and i["ground_height"] > 100.0:
				_text(Vector2(right + 104 * s, row + 18 * s), "in " + time(line[2]), 13 * s, DIM, HORIZONTAL_ALIGNMENT_RIGHT, 144 * s)
			row += 42 * s
		_text(Vector2(right + 12 * s, row), "Orbit speed", 15 * s, DIM)
		_text(Vector2(right + 104 * s, row), speed(i["orbit_speed"]), 19 * s, PALE, HORIZONTAL_ALIGNMENT_RIGHT, 144 * s)

		_draw_status_rows(s, right, 152, rows)
		_draw_plan(s, right, 146 + extra)

	# Time, top left.
	_panel(Rect2(10 * s, 10 * s, 210 * s, (58 + _get_crew_height()) * s))
	var warp := pilot.vessel.warp
	_text(Vector2(22 * s, 34 * s), "Time  x%s" % String.num(warp, 0), 19 * s, ORANGE if warp > 1.0 else PALE)
	_text(Vector2(22 * s, 57 * s), "%s slower   %s faster" % [Actions.label(&"time_slower"), Actions.label(&"time_faster")], 13 * s, DIM)

	if _crew != "":
		_text(Vector2(22 * s, 78 * s), _crew, 13 * s, ORANGE if pilot.vessel.fleet.agency.get_worst(pilot.vessel) >= Agency.WARNINGS[0] else DIM)

	if not hides_target:
		_draw_stages(s, core)
	_draw_target(s)
	if not _part_info.is_empty() and is_instance_valid(_hovered):
		_draw_inspection(s)


## Flight already has a free pointer. The same remappable key focuses the ship on the map.
func _can_inspect() -> bool:
	return is_visible_in_tree() and not hides_target and not only_words and not is_covered \
		and pilot and pilot.active and is_instance_valid(pilot.vessel) and pilot.vessel.state != Vessel.State.DESTROYED \
		and Actions.active_set == Actions.Set.FLIGHT and not get_tree().paused


func _input(event: InputEvent) -> void:
	if event.is_action_pressed(&"map_focus_next") and _can_inspect():
		get_viewport().set_input_as_handled() # Do not tab between flight controls while inspecting.


func _update_inspection(delta: float, mouse: Vector2) -> void:
	var ship: Vessel
	var part: RocketPart
	if Input.is_action_pressed(&"map_focus_next") and _can_inspect() and not get_viewport().gui_get_hovered_control():
		var camera := get_viewport().get_camera_3d()
		if camera and get_viewport_rect().has_point(mouse):
			ship = pilot.vessel
			var ray := camera.project_ray_normal(mouse)
			var start := camera.project_ray_origin(mouse)
			var limit := start.distance_to(ship.to_global(ship.center_of_mass)) + ship.radius + 5.0
			part = ship.air_show.pick(start + ray * camera.near, start + ray * limit)
	_set_hover(ship, part, delta)


func _set_hover(ship: Vessel, part: RocketPart, delta: float) -> void:
	if not ship and _inspection_ship == null and _part_info.is_empty():
		return
	if ship != _inspection_ship or part != _hovered or not is_instance_valid(_hovered):
		if is_instance_valid(_inspection_ship):
			_inspection_ship.air_show.inspect(null)
		_inspection_ship = ship
		_hovered = part
		_hover_time = 0.0
		_part_info.clear()
	if not part:
		return
	_hover_time += delta
	if _hover_time >= HOVER_DELAY:
		ship.air_show.inspect(part)
		_part_info = ship.core.get_part_state(part.name)


static func _thermal_colour(load_fraction: float) -> Color:
	var green := Color(0.37, 0.95, 0.54)
	var yellow := Color(1.0, 0.89, 0.28)
	if load_fraction < 0.7:
		return green.lerp(yellow, smoothstep(0.5, 0.7, load_fraction))
	if load_fraction < 0.85:
		return yellow.lerp(ORANGE, smoothstep(0.7, 0.85, load_fraction))
	return ORANGE.lerp(Color(1.0, 0.27, 0.22), smoothstep(0.85, 0.95, load_fraction))


func _draw_inspection(s: float) -> void:
	var title := _hovered.title if not _hovered.title.is_empty() else String(_hovered.name).capitalize()
	var fraction := clampf(_part_info.heat_load, 0.0, 1.0)
	var colour := _thermal_colour(fraction)
	var rate: float = _part_info.heating_rate
	var trend := "↑" if rate > 0.05 else ("↓" if rate < -0.05 else "→")
	var current := "%s %.0f" % [trend, _part_info.temperature - 273.15]
	var limit := " / %.0f °C" % (_part_info.failure_temperature - 273.15)
	var font_size := maxi(1, int(16 * s))
	var suffix := _font.get_string_size(limit, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	var wide := maxf(302.0 * s, _font.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, int(18 * s)).x + 32 * s)
	var box := Vector2(wide, 114 * s)
	var mouse := get_local_mouse_position()
	var at := mouse + Vector2(18, 20) * s
	if at.x + box.x > size.x:
		at.x = mouse.x - box.x - 16 * s
	if at.y + box.y > size.y:
		at.y = mouse.y - box.y - 16 * s
	at = at.clamp(Vector2.ZERO, (size - box).max(Vector2.ZERO))
	_panel(Rect2(at, box))
	var left := at + Vector2(14, 0) * s
	var row_width := wide - 28 * s
	_text(left + Vector2.DOWN * 25 * s, title, 18 * s, ORANGE)
	var row := left + Vector2.DOWN * 53 * s
	_text(row, "Mass", font_size, DIM)
	_text(row, "%.1f kg" % _part_info.mass, font_size, PALE, HORIZONTAL_ALIGNMENT_RIGHT, row_width)
	row.y += 25 * s
	_text(row, "Temperature", font_size, DIM)
	_text(row, current, font_size, colour, HORIZONTAL_ALIGNMENT_RIGHT, row_width - suffix)
	_text(row, limit, font_size, PALE, HORIZONTAL_ALIGNMENT_RIGHT, row_width)
	var bar := Rect2(left + Vector2.DOWN * 93 * s, Vector2(row_width, 6 * s))
	draw_rect(bar, PANEL)
	bar.size.x *= fraction
	draw_rect(bar, colour)


## Who has to leave this place first because of the radiation. Nothing near Earth.
func _describe_crew() -> String:
	var vessel := pilot.vessel
	var agency := vessel.fleet.agency if vessel.fleet else null
	if agency == null or vessel.crew.is_empty():
		return ""
	var next := agency.get_next_victim(vessel)
	return "Radiation: %s left for %s" % [time(next[1]), next[0]] if not next.is_empty() else ""


func _get_crew_height() -> float:
	return 20.0 if _crew != "" else 0.0


## Where the other ship is, and how both move. In the picture, on the ball, and in numbers.
func _draw_target(s: float) -> void:
	var vessel := pilot.vessel
	var target := vessel.get_target()
	if target == null:
		_port_marks.clear()
		return
	var seen := vessel.core.get_relative(vessel.world, target.core)
	var place: Vector3 = seen["place"]
	var away: float = seen["distance"]
	var velocity: Vector3 = seen["velocity"]
	var closing := -velocity.dot(place.normalized())
	var lines := [[target.vessel_name, length(away)], ["Closing", "%.1f m/s" % (closing if absf(closing) >= 0.05 else 0.0) if absf(closing) < 100.0 else speed(closing)]]
	var close := pilot.guide.close
	if not close.is_empty() and away < 400.0:
		lines.append(["Before the port", "%.1f m" % close["ahead"]])
		lines.append(["Beside it", "%.2f m" % close["beside"]])
		lines.append(["Crooked", "%d°" % roundi(rad_to_deg(close["lean"]))])
	elif away > 3000.0 and seen["same_body"]:
		if Time.get_ticks_msec() - _closest_at > 1500:
			_closest_at = Time.get_ticks_msec()
			var lasts := minf(vessel.instruments["period"], 40000.0) * 1.2 if is_finite(vessel.instruments["period"]) else 20000.0
			if vessel.get_burn_count() > 0:
				lasts = maxf(vessel.plan[-4] - vessel.core.get_time() + 200.0, lasts)
			_closest = vessel.core.get_closest(vessel.world, target.core, lasts) if vessel.state == Vessel.State.FLYING else {}
		if _closest.get("found", false):
			lines.append(["Closest", length(_closest["distance"])])
			lines.append(["in", time(maxf(_closest["time"] - vessel.core.get_time(), 0.0))])
	var top := (76.0 + _get_crew_height()) * s
	_panel(Rect2(10 * s, top, 210 * s, (lines.size() * 23 + 12) * s))
	var row := top + 22 * s
	for line: Array in lines:
		_text(Vector2(22 * s, row), line[0], 14 * s, PINK if line == lines[0] else DIM)
		_text(Vector2(90 * s, row), line[1], 16 * s, PALE, HORIZONTAL_ALIGNMENT_RIGHT, 120 * s)
		row += 23 * s

	var camera := get_viewport().get_camera_3d()
	if camera and not hides_target:
		var from := vessel.global_transform * vessel.center_of_mass
		var at := camera.unproject_position(from + place)
		var behind := camera.is_position_behind(from + place)
		var inside := Rect2(Vector2.ZERO, size).grow(-60.0 * s)
		if behind or not inside.has_point(at):
			# Shows the way at the edge.
			var way := (at - size * 0.5) * (-1.0 if behind else 1.0)
			at = size * 0.5 + way.normalized() * minf(size.y * 0.42, way.length() if not behind else INF)
			var tip := way.normalized() * 13.0 * s
			var side := tip.orthogonal() * 0.6
			draw_colored_polygon(PackedVector2Array([at + tip, at + side - tip * 0.4, at - side - tip * 0.4]), PINK)
		else:
			var wide := clampf(size.y * target.radius / maxf(away, 1.0) * 1.1, 14.0 * s, size.y * 0.4)
			if away > 60.0:
				for corner: Vector2 in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
					var c := at + corner * wide
					draw_line(c, c - Vector2(corner.x * 8.0 * s, 0.0), PINK, 2.0 * s, true)
					draw_line(c, c - Vector2(0.0, corner.y * 8.0 * s), PINK, 2.0 * s, true)
				_text(at + Vector2(-100.0 * s, wide + 18.0 * s), "%s  %s" % [target.vessel_name, length(away)], 14 * s, PINK, HORIZONTAL_ALIGNMENT_CENTER, 200.0 * s)


	if not hides_target:
		_draw_ports(s, target, away)


const SEEN := 400.0 ## m. Farther away nobody can tell the ports apart.

## Square corners around the ports: pink the two that will meet, pale the others.
func _draw_ports(s: float, target: Vessel, away: float) -> void:
	_port_marks.clear()
	var vessel := pilot.vessel
	var camera := get_viewport().get_camera_3d()
	if camera == null or away > SEEN or not vessel.has_ports or not target.has_ports or vessel.state != Vessel.State.FLYING:
		return
	var names := pilot.guide.meeting.get_port_names(vessel, target)
	if names.is_empty():
		return
	for own: bool in [true, false]:
		for port in (vessel if own else target).get_ports():
			var place: Vector3 = port["at"]
			if camera.is_position_behind(place):
				continue
			var at := camera.unproject_position(place)
			var far := camera.global_position.distance_to(place)
			var is_used: bool = port["name"] == names["own" if own else "theirs"]
			var wide := clampf(size.y * 0.75 / maxf(far, 1.0), 9.0 * s, 46.0 * s) * (1.0 if is_used else 0.7)
			var color := PINK if is_used else Color(0.8, 0.86, 0.95, 0.5)
			for corner: Vector2 in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
				var c := at + corner * wide
				draw_line(c, c - Vector2(corner.x * wide * 0.45, 0.0), color, (2.5 if is_used else 1.5) * s, true)
				draw_line(c, c - Vector2(0.0, corner.y * wide * 0.45), color, (2.5 if is_used else 1.5) * s, true)
			if is_used or far < 60.0:
				_text(at + Vector2(-90.0 * s, wide + 14.0 * s), port["title"], 12 * s, color, HORIZONTAL_ALIGNMENT_CENTER, 180.0 * s)
			_port_marks.append({"at": at, "wide": maxf(wide, 16.0 * s), "own": own, "name": port["name"]})


## A click on a port chooses it, one on another ship makes that the target.
func _unhandled_input(event: InputEvent) -> void:
	if not visible or hides_target or not event is InputEventMouseButton or not event.pressed or event.button_index != MOUSE_BUTTON_LEFT:
		return
	var best := {}
	for mark: Dictionary in _port_marks:
		var beside: float = (event.position as Vector2).distance_to(mark["at"])
		if beside < float(mark["wide"]) * 1.5 and (best.is_empty() or beside < (event.position as Vector2).distance_to(best["at"])):
			best = mark
	if not best.is_empty():
		pilot.choose_port(best["own"], best["name"])
		get_viewport().set_input_as_handled()
		return
	var camera := get_viewport().get_camera_3d()
	var vessel := pilot.vessel
	if camera == null or vessel == null or vessel.fleet == null:
		return
	for other in vessel.fleet.get_ships():
		if other == vessel or other == vessel.get_target() or not other._is_near:
			continue
		var place := other.to_global(other.center_of_mass)
		var wide := clampf(size.y * other.radius / maxf(camera.global_position.distance_to(place), 1.0), 18.0, size.y * 0.4)
		if not camera.is_position_behind(place) and camera.unproject_position(place).distance_to(event.position) < wide:
			pilot.set_target(other)
			get_viewport().set_input_as_handled()
			return


## The next burn, and the next body on the way.
func _draw_plan(s: float, right: float, top: float) -> void:
	var vessel := pilot.vessel
	var now := vessel.core.get_time()
	var lines := []
	if vessel.get_burn_count() > 0:
		var left := vessel.core.get_burn_left(vessel.world).length()
		var lasts := vessel.core.get_burn_time(left)
		lines.append(["Next burn", burn_speed(left)])
		if vessel.core.is_burning():
			lines.append(["Goes on", "%s left" % time(lasts)])
		else:
			lines.append(["Begins in", time(maxf(vessel.plan[0] - lasts * 0.5 - now, 0.0))])
			lines.append(["Lasts", time(lasts)])
	if pilot.guide.departs > 0.0 and vessel.get_burn_count() == 0:
		lines.append(["Leaves in", time(maxf(pilot.guide.departs - now, 0.0))])
		lines.append(["Flies for", time(pilot.guide.arrives - pilot.guide.departs)])
	if vessel.path.size() > 1:
		# On the way to another planet, the empty space between them is not worth a word.
		var next: Dictionary = vessel.path[2] if vessel.path.size() > 2 and vessel.path[1]["body"] == "sun" else vessel.path[1]
		lines.append([FlightGuide._name_of(vessel, next["body"]), "in " + time(maxf(next["begins"] - now, 0.0))])
		if next["body"] == "sun":
			lines.pop_back() # It only leaves the planet; where to, the next burns will say.
		elif next["begins"] - now > SOON:
			pass
		elif next["lowest"] >= 0.0:
			lines.append(["Lowest there", length(next["lowest"])])
		elif next["hits"]:
			lines.append(["Lowest there", "hits the ground"])
	if lines.is_empty():
		return
	_panel(Rect2(right, top * s, 260 * s, (lines.size() * 26 + 14) * s))
	var row := (top + 26) * s
	for line: Array in lines:
		_text(Vector2(right + 12 * s, row), line[0], 15 * s, DIM)
		_text(Vector2(right + 104 * s, row), line[1], 18 * s, Color(0.6, 0.85, 1.0), HORIZONTAL_ALIGNMENT_RIGHT, 144 * s)
		row += 26 * s


## World directions at the right, top and centre of the ball. Aircraft have +Z
## above the cabin, rockets use -Z. This is a display frame, not a steering rotation.
static func ball_frame(turn: Quaternion, aircraft: bool) -> Basis:
	var axes := Basis(turn)
	return Basis(axes.x, axes.z if aircraft else -axes.z, axes.y)


## X and Y on the screen (down is positive), Z towards the nose.
static func ball_marker(frame: Basis, direction: Vector3) -> Vector3:
	var local := frame.transposed() * direction
	return Vector3(local.x, -local.y, local.z)


func _draw_ball(s: float, i: Dictionary) -> void:
	var radius := 105.0 * s
	var center := Vector2(size.x * 0.5, size.y - radius - 34 * s)
	_ball.position = center - Vector2.ONE * radius
	_ball.size = Vector2.ONE * radius * 2.0
	var frame := ball_frame(i["turn"], pilot.vessel.aircraft)
	var up: Vector3 = i["up"]
	var north: Vector3 = i["north"]
	var east: Vector3 = i["east"]
	var horizon := func(v: Vector3) -> Vector3: return Vector3(v.dot(east), v.dot(up), v.dot(north))
	_ball.material.set_shader_parameter("right", horizon.call(frame.x))
	_ball.material.set_shader_parameter("ball_up", horizon.call(frame.y))
	_ball.material.set_shader_parameter("nose", horizon.call(frame.z))
	draw_arc(center, radius + 3 * s, 0.0, TAU, 72, Color(0.12, 0.14, 0.17), 7 * s, true)

	var in_air: bool = i["height"] < pilot.vessel._top_of_air()
	var motion: Vector3 = i["surface_direction"] if in_air else i["orbit_direction"]
	var marks := [[motion, Color(0.65, 1.0, 0.35), 0], [-motion, Color(0.65, 1.0, 0.35), 1], [pilot.guide.direction, ORANGE, 2]]
	var target := pilot.vessel.get_target()
	if target:
		marks.append([Vector3(pilot.vessel.core.get_relative(pilot.vessel.world, target.core)["place"]).normalized(), PINK, 3])
	for mark: Array in marks:
		var v: Vector3 = mark[0]
		if v == Vector3.ZERO:
			continue
		var local := ball_marker(frame, v)
		if local.z < 0.05:
			continue
		var at := center + Vector2(local.x, local.y) * radius
		var r := 11.0 * s
		match mark[2]:
			0:
				draw_arc(at, r, 0.0, TAU, 28, mark[1], 2.5 * s, true)
				draw_circle(at, 2.0 * s, mark[1])
				for a: float in [-PI / 2.0, 0.0, PI]:
					draw_line(at + Vector2.from_angle(a) * r, at + Vector2.from_angle(a) * (r + 7 * s), mark[1], 2.5 * s, true)
			1:
				draw_arc(at, r, 0.0, TAU, 28, mark[1], 2.5 * s, true)
				for a: float in [PI / 4.0, 3.0 * PI / 4.0, 5.0 * PI / 4.0, 7.0 * PI / 4.0]:
					draw_line(at, at + Vector2.from_angle(a) * (r + 5 * s), mark[1], 2.5 * s, true)
			3:
				draw_arc(at, r * 0.55, 0.0, TAU, 20, mark[1], 2.5 * s, true)
				for a: float in [0.0, PI / 2.0, PI, 3.0 * PI / 2.0]:
					draw_line(at + Vector2.from_angle(a) * r * 0.55, at + Vector2.from_angle(a) * r * 1.2, mark[1], 2.5 * s, true)
			2:
				draw_arc(at, r * 1.7, 0.0, TAU, 32, Color(0, 0, 0, 0.5), 6.5 * s, true)
				draw_arc(at, r * 1.7, 0.0, TAU, 32, mark[1], 4.0 * s, true)
	if surface_direction != Vector3.ZERO:
		var course := ball_marker(frame, surface_direction)
		var offset := Vector2(course.x, course.y)
		# An aft course stays at the rim rather than vanishing when flying away.
		if course.z < 0.0:
			offset = Vector2.DOWN if offset.is_zero_approx() else offset.normalized()
		SurfaceNavigation.flag(self, center + offset * (radius - 10 * s), s * 0.84)
	# Where the nose points.
	for side: float in [-1.0, 1.0]:
		draw_line(center + Vector2(side * 12 * s, 0), center + Vector2(side * 34 * s, 0), Color(1, 0.85, 0.2), 4 * s, true)
		draw_line(center + Vector2(side * 12 * s, 0), center + Vector2(0, 9 * s), Color(1, 0.85, 0.2), 4 * s, true)
	draw_circle(center, 2.5 * s, Color(1, 0.85, 0.2))

	# Speed above the ball.
	_panel(Rect2(center.x - 88 * s, center.y - radius - 48 * s, 176 * s, 38 * s))
	_text(Vector2(center.x - 88 * s, center.y - radius - 21 * s), speed(i["surface_speed"] if in_air else i["orbit_speed"]), 24 * s, PALE, HORIZONTAL_ALIGNMENT_CENTER, 176 * s)

	# Thrust to the left, load to the right.
	var bar := Rect2(center.x - radius - 44 * s, center.y - radius * 0.8, 20 * s, radius * 1.6)
	_draw_bar(bar, pilot.vessel.core.throttle, ORANGE, s)
	_text(bar.position + Vector2(-45 * s, bar.size.y + 20 * s), "Thrust %d %%" % roundi(pilot.vessel.core.throttle * 100.0), 15 * s, PALE, HORIZONTAL_ALIGNMENT_CENTER, 110 * s)
	bar.position.x = center.x + radius + 24 * s
	_draw_bar(bar, minf(i["load"] / 8.0, 1.0), Color(1.0, 0.35, 0.25) if i["load"] > 6.0 else Color(0.5, 0.75, 1.0), s)
	_text(bar.position + Vector2(-45 * s, bar.size.y + 20 * s), "%.1f g" % i["load"], 15 * s, PALE, HORIZONTAL_ALIGNMENT_CENTER, 110 * s)


func _draw_bar(rect: Rect2, part: float, color: Color, s: float) -> void:
	draw_rect(rect.grow(2 * s), PANEL)
	var high := rect.size.y * clampf(part, 0.0, 1.0)
	draw_rect(Rect2(rect.position.x, rect.end.y - high, rect.size.x, high), color)


## A11.4: the core reports a shortage only under power on a fuelled jet.
static func intake_line(instruments: Dictionary) -> Dictionary:
	var supply: float = instruments.get("air_supply", 1.0)
	if supply >= 1.0:
		return {}
	if supply <= 0.0:
		return {"label": "Intake air", "status": "NO SUPPLY", "color": Color(1.0, 0.4, 0.3)}
	return {"label": "Intake air", "status": "LOW  %d%%" % clampi(roundi(supply * 100), 1, 99), "color": ORANGE}


static func airbrake_line(ship: Vessel) -> Dictionary:
	var travel := ship.airbrake_extension()
	if travel < 0.0:
		return {}
	var status := "CLOSED"
	if travel >= 1.0:
		status = "FULL"
	elif travel > 0.0:
		status = "%d%%" % clampi(roundi(travel * 100.0), 1, 99)
	return {"label": "%s   Airbrakes" % Actions.label(&"wheel_brake"), "status": status,
		"color": ORANGE if travel > 0.0 else PALE}


## One row for all fitted packs. The left side names the next action; the
## right side always describes the current state, even without assistance.
static func brake_chute_line(ship: Vessel) -> Dictionary:
	var pack := ship.brake_chute_status()
	if pack.is_empty():
		return {}
	var key := Actions.label(&"brake_chute")
	var label := "%s   Brake chute" % key
	var status := "READY"
	var color := PALE
	var percent := clampi(floori(pack.brake_chute_progress * 100.0), 0, 99)
	match pack.brake_chute_state:
		BrakeChuteModule.State.OPENING, BrakeChuteModule.State.OPEN:
			label = "%s   Retract chute" % key
			status = "OPEN" if pack.brake_chute_state == BrakeChuteModule.State.OPEN else "OPENING %d%%" % percent
			color = ORANGE
		BrakeChuteModule.State.SPENT:
			status = "SPENT"
			color = DIM
		BrakeChuteModule.State.REPACKING:
			status = "REPACK %d%%" % percent
			color = DIM
		BrakeChuteModule.State.READY:
			var limit := ship.brake_chute_limit()
			if limit != "" and limit != "PARKED":
				status = limit
				color = DIM
	return {"label": label, "status": status, "color": color}


func _draw_status_rows(s: float, right: float, row: float, rows: Array[Dictionary]) -> void:
	var width := 236 * s
	for line in rows:
		var status_width := _font.get_string_size(line.status, HORIZONTAL_ALIGNMENT_LEFT, -1, maxi(int(15 * s), 1)).x
		var at := Vector2(right + 12 * s, row * s)
		_text(at, line.label, 15 * s, PALE, HORIZONTAL_ALIGNMENT_LEFT, width - status_width - 6 * s)
		_text(at, line.status, 15 * s, line.color, HORIZONTAL_ALIGNMENT_RIGHT, width)
		row += 29


func _draw_aircraft(s: float, right: float, i: Dictionary, rows: Array[Dictionary]) -> void:
	var ship := pilot.vessel
	var nose: Vector3 = i.nose
	var heading := fposmod(rad_to_deg(atan2(nose.dot(i.east), nose.dot(i.north))), 360.0)
	var flight: Vector3 = i.air_velocity
	var alpha := "–" if flight.y < 2.0 else "%+.1f°" % rad_to_deg(atan2(-flight.z, flight.y))
	var roll := atan2(-ship.global_basis.x.dot(i.up), ship.global_basis.z.dot(i.up))
	var jet: bool = ship.jet_cockpit or i.has_reheat or i.jet_thrust > 0
	var extra := 29 * rows.size()
	_panel(Rect2(right, 10 * s, 260 * s, (128 if jet else 128 + extra) * s))
	if jet:
		_panel(Rect2(right, 145 * s, 260 * s, (100 + extra) * s))
		_text(Vector2(right + 12 * s, 171 * s), "MACH  %.2f" % i.mach, 20 * s, ORANGE if i.mach >= 1.0 else PALE)
		var heat := "ACTIVE" if i.reheat else ("ARMED" if ship.core.afterburner else "OFF")
		var reheat := "%s   Afterburner   %s" % [Actions.label(&"afterburner"), heat] if i.has_reheat else "Dry jet  ·  no afterburner"
		_text(Vector2(right + 12 * s, 201 * s), reheat, 15 * s, ORANGE if i.reheat else DIM)
		if ship.jet_cockpit:
			var warn: bool = ship.gear_up and i.ground_height < 100 and i.vertical_speed < -1
			var gear := "LOWER GEAR" if warn else ("UP" if ship.gear_up else "DOWN")
			_text(Vector2(right + 12 * s, 230 * s), "%s   Wheels   %s" % [Actions.label(&"legs"), gear], 15 * s, ORANGE if warn else PALE)
	_draw_status_rows(s, right, 259 if jet else 152, rows)
	var row := 36 * s
	for pair: Array in [["Heading", "%03d°" % (roundi(heading) % 360)], ["Bank", "%+.1f°" % rad_to_deg(roll)],
			["Angle of attack", alpha], ["Above ground", "%.1f m" % i.ground_height]]:
		_text(Vector2(right + 12 * s, row), pair[0], 15 * s, DIM)
		_text(Vector2(right + 128 * s, row), pair[1], 18 * s, PALE, HORIZONTAL_ALIGNMENT_RIGHT, 118 * s)
		row += 29 * s


func _draw_stages(s: float, core: IgnVessel) -> void:
	var y := size.y - 24 * s
	var i := pilot.vessel.instruments
	if pilot.vessel.aircraft:
		var ship := pilot.vessel
		var wheels := "Parked" if ship.is_resting else ("Rolling" if ship.wheels_down > 0 else "Airborne")
		var hint := "brakes" if ship.has_airbrakes() else "wheel brakes"
		var brakes := "BRAKING" if ship.brakes else "%s: %s" % [Actions.label(&"wheel_brake"), hint]
		_panel(Rect2(10 * s, y - 55 * s, 270 * s, 69 * s))
		_text(Vector2(22 * s, y - 30 * s), "%s   ·   %s" % [wheels, brakes], 16 * s, ORANGE if ship.brakes else PALE)
		_text(Vector2(22 * s, y - 6 * s), "Fuel %.1f kg   ·   %.1f kN" % [i.total_fuel, i.thrust / 1000.0], 16 * s, PALE)
		var fraction: float = i.total_fuel / maxf(i.total_capacity, 1.0)
		draw_rect(Rect2(22 * s, y + 2 * s, 238 * s, 4 * s), Color(1, 1, 1, 0.15))
		draw_rect(Rect2(22 * s, y + 2 * s, 238 * s * fraction, 4 * s), ORANGE)
		return
	var rows := []
	var burning := true
	for stage: Dictionary in _stages:
		if stage["speed_change"] > 1.0 or not burning:
			rows.append([stage, burning])
		burning = false
	if rows.is_empty():
		return
	_panel(Rect2(10 * s, y - 30 * s * rows.size() + 2 * s, 262 * s, 30 * s * rows.size() + 12 * s))
	rows.reverse()
	var next := get_next_stage(_stages)
	for row: Array in rows:
		var stage: Dictionary = row[0]
		var now: bool = row[1]
		var name_ := "Burning" if now else ("Stage %d" % (int(stage["stage"]) + 1) if stage["speed_change"] > 1.0 else ("Parachute" if stage["stage"] == 0 else "Separate"))
		_text(Vector2(22 * s, y), name_, 16 * s, ORANGE if now else PALE)
		var after := 112.0 * s
		if not now and int(stage["stage"]) == next:
			var beside := 22 * s + _font.get_string_size(name_, HORIZONTAL_ALIGNMENT_LEFT, -1, maxi(int(16 * s), 1)).x + 10 * s
			after = maxf(after, beside + _draw_key(Vector2(beside, y - 6 * s), Actions.label(&"stage"), s) + 8 * s)
		# Whoever sits in what falls off then. Perhaps on purpose, so nobody is asked.
		var at := 268.0 * s if stage["speed_change"] > 1.0 else after
		for who: String in _falling.get(int(stage["stage"]), []) if not now else []:
			var picture := Figure.get_face(who)
			if picture:
				draw_circle(Vector2(at + 11 * s, y - 6 * s), 13 * s, Color(ORANGE, 0.9), true, -1.0, true)
				draw_circle(Vector2(at + 11 * s, y - 6 * s), 11.5 * s, Color(0.30, 0.40, 0.52), true, -1.0, true)
				draw_texture_rect(picture, Rect2(at + 1 * s, y - 16 * s, 20 * s, 20 * s), false)
				at += 29 * s
		if stage["speed_change"] > 1.0:
			_text(Vector2(110 * s, y), "+%s" % speed(stage["speed_change"]), 16 * s, PALE, HORIZONTAL_ALIGNMENT_RIGHT, 150 * s)
			if now:
				var part: float = i["fuel"] / maxf(i["fuel_capacity"], 1.0)
				draw_rect(Rect2(22 * s, y + 5 * s, 238 * s, 4 * s), Color(1, 1, 1, 0.15))
				draw_rect(Rect2(22 * s, y + 5 * s, 238 * s * part, 4 * s), ORANGE)
		y -= 30 * s


## The number of the stage that the next press fires, or -1. `stages`: see IgnVessel.get_stages(), the first one burns already.
static func get_next_stage(stages: Array) -> int:
	return int(stages[1]["stage"]) if stages.size() > 1 else -1


## A small key with its name on it, `at` the middle of its left side. Returns how wide it is.
func _draw_key(at: Vector2, label: String, s: float) -> float:
	const WIDEST := 74.0
	var points := maxi(int(12 * s), 1)
	var letters := _font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, points).x
	if letters > WIDEST * s:
		points = maxi(int(points * WIDEST * s / letters), 1)
		letters = _font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, points).x
	var cap := Rect2(at.x, at.y - 9 * s, maxf(letters + 12 * s, 18 * s), 18 * s)
	var box := StyleBoxFlat.new()
	box.bg_color = Color(0.16, 0.19, 0.24, 0.95)
	box.border_color = DIM
	box.set_border_width_all(maxi(int(s), 1))
	box.border_width_bottom = maxi(int(3 * s), 2) # Like a real one, seen from above.
	box.set_corner_radius_all(int(4 * s))
	draw_style_box(box, cap)
	draw_string(_font, Vector2(cap.position.x, at.y + 3.5 * s), label, HORIZONTAL_ALIGNMENT_CENTER, cap.size.x, points, PALE)
	return cap.size.x


func _radius() -> float:
	var def := pilot.vessel.get_body_def()
	return def.radius_km * 1000.0 if def else 1.0e6


static func length(metres: float) -> String:
	if absf(metres) < 10000.0:
		return "%d m" % roundi(metres)
	if absf(metres) < 1.0e6:
		return "%.1f km" % (metres / 1000.0)
	return "%s km" % String.num(metres / 1000.0, 0)


static func burn_speed(value: float) -> String:
	return "%.3f m/s" % value if value < 1.0 else speed(value)


static func speed(value: float) -> String:
	return "%.1f m/s" % value if value < 100.0 else "%d m/s" % roundi(value)


static func time(seconds: float) -> String:
	var whole := int(seconds)
	if whole < 60:
		return "%d s" % whole
	if whole < 3600:
		return "%d min %02d s" % [whole / 60, whole % 60]
	if whole < 172800:
		return "%d h %02d min" % [whole / 3600, whole / 60 % 60]
	return "%d d %d h" % [whole / 86400, whole / 3600 % 24]
