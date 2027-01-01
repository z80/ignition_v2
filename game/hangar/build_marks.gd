extends Control
## Green balls where the part in the hand can go, and beside the rocket the faces of those who sit in it. On the screen and not in the hall: so they are never too small, never
## hidden, and never washed out by the light.

const GREEN := Color(0.25, 0.95, 0.35)
const SIZE := 13.0 ## Pixels of a screen with 900 lines.

var desk: BuildDesk


func _init() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _process(_delta: float) -> void:
	queue_redraw()


func _draw() -> void:
	if desk.camera == null or not desk.is_active:
		return
	var s := size.y / 900.0
	_draw_people(s)
	for handle in desk.wing_handles():
		var point: Vector2 = handle.pos
		var direction: Vector2 = handle.vector.normalized()
		var active: bool = desk._drag.get("key", "") == handle.key or point.distance_to(desk.get_mouse.call()) < 12.0
		var color := FlightHud.ORANGE if active else Color(0.38, 0.89, 1.0)
		draw_line(handle.pixel, point, color, 1.5, true)
		draw_circle(point, 10, Color(0.03, 0.09, 0.15, 0.95), true, -1, true)
		draw_circle(point, 9, color, false, 1.7, true)
		draw_line(point - direction * 5.0, point + direction * 5.0, color, 2.0, true)
		if active:
			var unit := " m" if handle.key in ["span", "chord", "tip"] else ("%" if handle.key == "clip" else "°")
			_draw_name(point - Vector2(0, 22), "%s  %.2f%s" % [handle.label, handle.value, unit], s)
	if desk.held == null:
		return
	var time := Time.get_ticks_msec() * 0.001
	var taken := not desk.get_targets().is_empty()
	for at in desk.get_marks():
		var breath := 0.5 + 0.5 * sin(time * 5.0)
		var wide := SIZE * s * (0.9 + 0.14 * breath)
		# A ring that spreads, so that the eye finds it.
		if not taken:
			var spread := fmod(time * 0.8, 1.0)
			draw_arc(at, wide * (1.0 + 1.7 * spread), 0.0, TAU, 40, Color(GREEN, 0.8 * (1.0 - spread)), 2.5 * s, true)
		_draw_ball(at, wide, s)
	var incoming := desk.mount_pixel()
	if incoming.is_finite():
		draw_circle(incoming, SIZE * s * 1.5, Color(0.05, 0.08, 0.12), false, 6.0 * s, true)
		draw_circle(incoming, SIZE * s * 1.5, FlightHud.ORANGE, false, 3.0 * s, true)


## Free places are green while somebody is in the hand, otherwise only a faint ring.
func _draw_people(s: float) -> void:
	var wide := BuildDesk.FACE * 0.5 * s
	var mouse: Vector2 = desk.get_mouse.call()
	var near := desk.find_seat(mouse) if desk.person != "" else {}
	for seat in desk.get_seats():
		var at: Vector2 = seat["at"]
		if seat["who"] != "":
			_draw_face(at, seat["who"], wide, FlightHud.ORANGE if seat["who"] == desk.player else Color(0.75, 0.82, 0.9))
			if desk.person == "" and desk.held == null and at.distance_to(mouse) < wide:
				_draw_name(at + Vector2(0.0, -wide - 8.0 * s), seat["who"], s)
		elif desk.person != "":
			_draw_ball(at, wide * (0.72 + 0.08 * sin(Time.get_ticks_msec() * 0.005)), s)
		else:
			draw_circle(at, wide * 0.72, Color(0.05, 0.08, 0.12, 0.35), true, -1.0, true)
			draw_arc(at, wide * 0.72, 0.0, TAU, 32, Color(0.75, 0.82, 0.9, 0.45), 1.5 * s, true)
		if not near.is_empty() and near["at"] == at:
			draw_arc(at, wide * 1.15, 0.0, TAU, 40, GREEN, 3.0 * s, true)
	if desk.person != "":
		_draw_face(mouse, desk.person, wide * 1.15, FlightHud.ORANGE if desk.person == desk.player else Color.WHITE)
		_draw_name(mouse + Vector2(0.0, -wide - 12.0 * s), desk.person, s)


func _draw_face(at: Vector2, who: String, wide: float, border: Color) -> void:
	draw_circle(at, wide + 2.0, border, true, -1.0, true)
	draw_circle(at, wide, Color(0.30, 0.40, 0.52), true, -1.0, true)
	var picture := Figure.get_face(who)
	if picture:
		draw_texture_rect(picture, Rect2(at - Vector2.ONE * wide * 0.92, Vector2.ONE * wide * 1.84), false)
	else:
		_draw_name(at + Vector2(0.0, wide * 0.4), who.left(1), wide / 13.0)


func _draw_name(at: Vector2, words: String, s: float) -> void:
	var font := get_theme_default_font()
	var points := int(15.0 * s)
	var long := font.get_string_size(words, HORIZONTAL_ALIGNMENT_LEFT, -1, points).x
	draw_string_outline(font, at - Vector2(long * 0.5, 0.0), words, HORIZONTAL_ALIGNMENT_LEFT, -1, points, int(5.0 * s), Color(0.0, 0.0, 0.0, 0.8))
	draw_string(font, at - Vector2(long * 0.5, 0.0), words, HORIZONTAL_ALIGNMENT_LEFT, -1, points, FlightHud.PALE)


func _draw_ball(at: Vector2, wide: float, s: float) -> void:
	draw_circle(at, wide + 3.0 * s, Color(0.02, 0.12, 0.04, 0.85), true, -1.0, true)
	draw_circle(at, wide, GREEN, true, -1.0, true)
	draw_circle(at - Vector2(0.32, 0.36) * wide, wide * 0.30, Color(1.0, 1.0, 1.0, 0.75), true, -1.0, true)
