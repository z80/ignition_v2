class_name ControlLamps
extends Control
## Four lamps that are also switches: ATT, AIM, AP and RCS. Green: on. Amber: on, because the autopilot
## uses it. Grey: off.

enum Light { OFF, ON, USED }

const COLORS := [Color(0.42, 0.45, 0.50), Color(0.35, 0.95, 0.45), Color(1.0, 0.72, 0.2)]
const NAMES := ["ATT", "AIM", "AP", "RCS"]
const KEYS: Array[StringName] = [&"stabilise", &"aim_guide", &"autopilot", &"gas"]
const HIGH := 34.0 ## Of one lamp, for a screen of 900 lines.
const GAP := 6.0

var pilot: Pilot

var _under_mouse := -1


func _init() -> void:
	mouse_exited.connect(_on_mouse_exited)


func _on_mouse_exited() -> void:
	_under_mouse = -1


## Called by the display around it, for every picture.
func place(at: Vector2, scale_: float) -> void:
	position = at
	size = Vector2(138.0, 4.0 * HIGH + 3.0 * GAP) * scale_
	queue_redraw()


func get_light(lamp: int) -> Light:
	match lamp:
		0:
			return Light.USED if pilot.autopilot else (Light.ON if pilot.holds else Light.OFF)
		1:
			return Light.USED if pilot.autopilot else (Light.ON if pilot.aim != Pilot.Aim.NONE else Light.OFF)
		3:
			var works := pilot.vessel != null and pilot.vessel.core.uses_gas
			return (Light.USED if pilot.autopilot else Light.ON) if works else Light.OFF
	if pilot.blinks > 0.0:
		return Light.ON if fmod(pilot.blinks, 0.4) > 0.2 else Light.OFF
	return Light.ON if pilot.autopilot else Light.OFF


## Which target the nose follows.
func get_target() -> String:
	return ["", "FWD", "BACK", "RING", "TGT"][pilot.get_aim()]


func press(lamp: int) -> void:
	match lamp:
		0:
			pilot.toggle_hold()
		1:
			pilot.toggle_any_aim()
		2:
			pilot.toggle_autopilot()
		3:
			pilot.toggle_gas()


func _lamp_at(at: Vector2) -> int:
	var row := at.y / size.y * (4.0 * HIGH + 3.0 * GAP) / (HIGH + GAP)
	return int(row) if at.x >= 0.0 and at.x < size.x and row >= 0.0 and row < 4.0 and fmod(row, 1.0) < HIGH / (HIGH + GAP) else -1


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		_under_mouse = _lamp_at(event.position)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		press(_lamp_at(event.position))
		accept_event()


func _get_tooltip(at: Vector2) -> String:
	match _lamp_at(at):
		0:
			return "Attitude hold: stops turning and keeps the nose where it is. Key %s." % Actions.label(&"stabilise")
		1:
			return "Turns the nose to a target. %s: along the flight, %s: against it, %s: to the orange ring, %s: to the target." % [
				Actions.label(&"aim_forward"), Actions.label(&"aim_backward"), Actions.label(&"aim_guide"), Actions.label(&"aim_target")]
		2:
			return "Autopilot: steers, throttles and drops stages. Key %s." % Actions.label(&"autopilot")
		3:
			return "Cold gas thrusters: push sideways with the arrow keys, and help turning. Key %s." % Actions.label(&"gas")
	return ""


func _draw() -> void:
	var s := size.y / (4.0 * HIGH + 3.0 * GAP)
	var font := get_theme_default_font()
	for lamp in 4:
		var light := get_light(lamp)
		var color: Color = COLORS[light]
		var rect := Rect2(0.0, lamp * (HIGH + GAP) * s, size.x, HIGH * s)
		var box := StyleBoxFlat.new()
		box.bg_color = FlightHud.PANEL.lerp(Color(color, 0.8), 0.0 if light == Light.OFF else 0.22)
		box.border_color = Color(color, 0.95 if light != Light.OFF else (0.8 if lamp == _under_mouse else 0.35))
		box.set_border_width_all(maxi(int((2.0 if lamp == _under_mouse else 1.4) * s), 1))
		box.set_corner_radius_all(int(6.0 * s))
		draw_style_box(box, rect)
		var middle := rect.position.y + rect.size.y * 0.5
		if light != Light.OFF:
			draw_circle(Vector2(16.0 * s, middle), 9.0 * s, Color(color, 0.25))
		draw_circle(Vector2(16.0 * s, middle), 5.5 * s, color)
		var words := FlightHud.PALE if light != Light.OFF else FlightHud.DIM
		var line := middle + 6.0 * s
		draw_string(font, Vector2(31.0 * s, line), NAMES[lamp], HORIZONTAL_ALIGNMENT_LEFT, -1, maxi(int(17.0 * s), 1), words)
		if lamp == 1:
			draw_string(font, Vector2(66.0 * s, line - s), get_target(), HORIZONTAL_ALIGNMENT_LEFT, -1, maxi(int(14.0 * s), 1), color)
		var key := Actions.label(KEYS[lamp])
		if lamp == 1:
			key = "%s-%s" % [Actions.label(&"aim_forward"), Actions.label(&"aim_target")]
		if lamp == 3 and pilot.vessel and pilot.vessel.core.has_jets():
			# How much gas is left.
			var left := pilot.vessel.core.get_gas() / maxf(pilot.vessel.core.get_gas_capacity(), 0.1)
			draw_rect(Rect2(70.0 * s, middle - 3.0 * s, 32.0 * s, 6.0 * s), Color(0, 0, 0, 0.5))
			draw_rect(Rect2(70.0 * s, middle - 3.0 * s, 32.0 * s * left, 6.0 * s), Color(0.6, 0.85, 1.0) if left > 0.2 else Color(1.0, 0.45, 0.3))
		draw_string(font, Vector2(102.0 * s, line - s), key, HORIZONTAL_ALIGNMENT_RIGHT, 28.0 * s, maxi(int(12.0 * s), 1), Color(FlightHud.DIM, 0.75))
