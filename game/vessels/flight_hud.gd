class_name FlightHud
extends Control
## What the pilot sees: attitude ball, height, speed, orbit, stages, and the words of the guide.

const ORANGE := Color(1.0, 0.62, 0.2)
const PALE := Color(0.92, 0.94, 0.97)
const DIM := Color(0.72, 0.77, 0.84)
const PANEL := Color(0.04, 0.06, 0.09, 0.62)

var pilot: Pilot
var message := "" ## Shown instead of the guide's words.

var _ball: ColorRect
var _font: Font
var _stages := []
var _stages_age := 1.0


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
	process_priority = 70


func _process(delta: float) -> void:
	visible = pilot != null and pilot.active and pilot.vessel != null and not pilot.vessel.instruments.is_empty()
	if not visible:
		return
	_stages_age += delta
	if _stages_age > 0.25:
		_stages_age = 0.0
		_stages = pilot.vessel.core.get_stages()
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
	var s := size.y / 900.0
	var i := pilot.vessel.instruments
	var core := pilot.vessel.core
	_draw_ball(s, i)

	# Height, top middle.
	var middle := size.x * 0.5
	_panel(Rect2(middle - 150 * s, 10 * s, 300 * s, 74 * s))
	# Without a sea, only the ground below counts.
	var over_ground: bool = i["ground_height"] < 20000.0 and not pilot.vessel.world.has_sea()
	_text(Vector2(middle - 150 * s, 46 * s), length(i["ground_height"] if over_ground else i["height"]), 32 * s, PALE, HORIZONTAL_ALIGNMENT_CENTER, 300 * s)
	var rises: float = i["vertical_speed"]
	var low := "   above ground" if over_ground else ("   ground %s" % length(i["ground_height"]) if i["ground_height"] < 5000.0 else "")
	_text(Vector2(middle - 150 * s, 72 * s), "%s %s%s" % ["▲" if rises >= 0.0 else "▼", speed(absf(rises)), low], 17 * s, DIM, HORIZONTAL_ALIGNMENT_CENTER, 300 * s)

	# The guide.
	var words := message if message != "" else (pilot.message if pilot.message != "" else pilot.guide.text)
	if words != "":
		var wide := _font.get_string_size(words, HORIZONTAL_ALIGNMENT_LEFT, -1, maxi(int(20 * s), 1)).x + 44 * s
		_panel(Rect2(middle - wide * 0.5, 94 * s, wide, 40 * s))
		_text(Vector2(middle - wide * 0.5, 121 * s), words, 20 * s, ORANGE, HORIZONTAL_ALIGNMENT_CENTER, wide)

	# Orbit, top right.
	var right := size.x - 270 * s
	_panel(Rect2(right, 10 * s, 260 * s, 128 * s))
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

	_draw_plan(s, right)

	# Time, top left.
	_panel(Rect2(10 * s, 10 * s, 210 * s, 58 * s))
	var warp := pilot.vessel.warp
	_text(Vector2(22 * s, 34 * s), "Time  x%s" % String.num(warp, 0), 19 * s, ORANGE if warp > 1.0 else PALE)
	_text(Vector2(22 * s, 57 * s), "%s slower   %s faster" % [Actions.label(&"time_slower"), Actions.label(&"time_faster")], 13 * s, DIM)

	_draw_stages(s, core)


## The next burn, and the next body on the way.
func _draw_plan(s: float, right: float) -> void:
	var vessel := pilot.vessel
	var now := vessel.core.get_time()
	var lines := []
	if vessel.get_burn_count() > 0:
		var left := vessel.core.get_burn_left(vessel.world).length()
		var lasts := vessel.core.get_burn_time(left)
		lines.append(["Next burn", speed(left)])
		if vessel.core.is_burning():
			lines.append(["Goes on", "%s left" % time(lasts)])
		else:
			lines.append(["Begins in", time(maxf(vessel.plan[0] - lasts * 0.5 - now, 0.0))])
			lines.append(["Lasts", time(lasts)])
	if vessel.path.size() > 1:
		var next: Dictionary = vessel.path[1]
		lines.append([FlightGuide._name_of(vessel, next["body"]), "in " + time(maxf(next["begins"] - now, 0.0))])
		if next["lowest"] >= 0.0:
			lines.append(["Lowest there", length(next["lowest"])])
		elif next["hits"]:
			lines.append(["Lowest there", "hits the ground"])
	if lines.is_empty():
		return
	_panel(Rect2(right, 146 * s, 260 * s, (lines.size() * 26 + 14) * s))
	var row := 172 * s
	for line: Array in lines:
		_text(Vector2(right + 12 * s, row), line[0], 15 * s, DIM)
		_text(Vector2(right + 104 * s, row), line[1], 18 * s, Color(0.6, 0.85, 1.0), HORIZONTAL_ALIGNMENT_RIGHT, 144 * s)
		row += 26 * s


func _draw_ball(s: float, i: Dictionary) -> void:
	var radius := 105.0 * s
	var center := Vector2(size.x * 0.5, size.y - radius - 34 * s)
	_ball.position = center - Vector2.ONE * radius
	_ball.size = Vector2.ONE * radius * 2.0
	var turn: Quaternion = i["turn"]
	var up: Vector3 = i["up"]
	var north: Vector3 = i["north"]
	var east: Vector3 = i["east"]
	var horizon := func(v: Vector3) -> Vector3: return Vector3(v.dot(east), v.dot(up), v.dot(north))
	_ball.material.set_shader_parameter("right", horizon.call(turn * Vector3.RIGHT))
	_ball.material.set_shader_parameter("back", horizon.call(turn * Vector3.FORWARD))
	_ball.material.set_shader_parameter("nose", horizon.call(turn * Vector3.UP))
	draw_arc(center, radius + 3 * s, 0.0, TAU, 72, Color(0.12, 0.14, 0.17), 7 * s, true)

	var in_air: bool = i["height"] < pilot.vessel._top_of_air()
	var motion: Vector3 = i["surface_direction"] if in_air else i["orbit_direction"]
	var marks := [[motion, Color(0.65, 1.0, 0.35), 0], [-motion, Color(0.65, 1.0, 0.35), 1], [pilot.guide.direction, ORANGE, 2]]
	for mark: Array in marks:
		var v: Vector3 = mark[0]
		if v == Vector3.ZERO:
			continue
		var local := turn.inverse() * v
		if local.y < 0.05:
			continue
		var at := center + Vector2(local.x, local.z) * radius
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
			2:
				draw_arc(at, r * 1.7, 0.0, TAU, 32, Color(0, 0, 0, 0.5), 6.5 * s, true)
				draw_arc(at, r * 1.7, 0.0, TAU, 32, mark[1], 4.0 * s, true)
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

	var names := {Pilot.Aim.FREE: "free", Pilot.Aim.ATTITUDE: "holds its attitude", Pilot.Aim.FORWARD: "nose forward", Pilot.Aim.BACKWARD: "nose backward", Pilot.Aim.GUIDE: "follows the guide"}
	var state: String = "THE GUIDE IS FLYING" if pilot.autopilot else names[pilot.aim]
	_text(Vector2(center.x - 150 * s, size.y - 8 * s), state, 15 * s, ORANGE if pilot.autopilot else PALE, HORIZONTAL_ALIGNMENT_CENTER, 300 * s)


func _draw_bar(rect: Rect2, part: float, color: Color, s: float) -> void:
	draw_rect(rect.grow(2 * s), PANEL)
	var high := rect.size.y * clampf(part, 0.0, 1.0)
	draw_rect(Rect2(rect.position.x, rect.end.y - high, rect.size.x, high), color)


func _draw_stages(s: float, core: IgnVessel) -> void:
	var y := size.y - 24 * s
	var i := pilot.vessel.instruments
	var rows := []
	var burning := true
	for stage: Dictionary in _stages:
		if stage["speed_change"] > 1.0 or not burning:
			rows.append([stage, burning])
		burning = false
	if rows.is_empty():
		return
	_panel(Rect2(10 * s, y - 30 * s * maxi(rows.size(), 1) - 34 * s, 262 * s, 30 * s * maxi(rows.size(), 1) + 48 * s))
	rows.reverse()
	for row: Array in rows:
		var stage: Dictionary = row[0]
		var now: bool = row[1]
		var name_ := "Burning" if now else ("Stage %d" % (int(stage["stage"]) + 1) if stage["speed_change"] > 1.0 else ("Parachute" if stage["stage"] == 0 else "Separate"))
		_text(Vector2(22 * s, y), name_, 16 * s, ORANGE if now else PALE)
		if stage["speed_change"] > 1.0:
			_text(Vector2(110 * s, y), "+%s" % speed(stage["speed_change"]), 16 * s, PALE, HORIZONTAL_ALIGNMENT_RIGHT, 150 * s)
			if now:
				var part: float = i["fuel"] / maxf(i["fuel_capacity"], 1.0)
				draw_rect(Rect2(22 * s, y + 5 * s, 238 * s, 4 * s), Color(1, 1, 1, 0.15))
				draw_rect(Rect2(22 * s, y + 5 * s, 238 * s * part, 4 * s), ORANGE)
		y -= 30 * s
	_text(Vector2(22 * s, y), "Next stage: %s" % Actions.label(&"stage"), 13 * s, DIM)


func _radius() -> float:
	var def := pilot.vessel.world.get_body_def()
	return def.radius_km * 1000.0 if def else 1.0e6


static func length(metres: float) -> String:
	if absf(metres) < 10000.0:
		return "%d m" % roundi(metres)
	if absf(metres) < 1.0e6:
		return "%.1f km" % (metres / 1000.0)
	return "%s km" % String.num(metres / 1000.0, 0)


static func speed(value: float) -> String:
	return "%.1f m/s" % value if value < 100.0 else "%d m/s" % roundi(value)


static func time(seconds: float) -> String:
	var whole := int(seconds)
	if whole < 60:
		return "%d s" % whole
	if whole < 3600:
		return "%d min %02d s" % [whole / 60, whole % 60]
	return "%d h %02d min" % [whole / 3600, whole / 60 % 60]
