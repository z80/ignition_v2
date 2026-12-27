extends Control
## Green balls where the part in the hand can go. On the screen and not in the hall: so they are never too small, never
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
	if desk.held == null or desk.camera == null or not desk.is_active:
		return
	var s := size.y / 900.0
	var time := Time.get_ticks_msec() * 0.001
	var taken := not desk.get_targets().is_empty()
	for at in desk.get_marks():
		var breath := 0.5 + 0.5 * sin(time * 5.0)
		var wide := SIZE * s * (0.9 + 0.14 * breath)
		# A ring that spreads, so that the eye finds it.
		if not taken:
			var spread := fmod(time * 0.8, 1.0)
			draw_arc(at, wide * (1.0 + 1.7 * spread), 0.0, TAU, 40, Color(GREEN, 0.8 * (1.0 - spread)), 2.5 * s, true)
		draw_circle(at, wide + 3.0 * s, Color(0.02, 0.12, 0.04, 0.85), true, -1.0, true)
		draw_circle(at, wide, GREEN, true, -1.0, true)
		draw_circle(at - Vector2(0.32, 0.36) * wide, wide * 0.30, Color(1.0, 1.0, 1.0, 0.75), true, -1.0, true)
