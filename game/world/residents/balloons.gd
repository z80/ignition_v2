extends Control
## The words of the crowd, drawn on the picture above their heads.

const PAPER := Color(1.0, 1.0, 0.97, 0.96)
const INK := Color(0.10, 0.12, 0.16)
const POINTS := 17.0 ## Of the letters, on a screen with 900 lines.
const WIDEST := 250.0

var crowd: Spectators


func _init() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _process(_delta: float) -> void:
	queue_redraw()


func _draw() -> void:
	var camera := get_viewport().get_camera_3d()
	if crowd == null or camera == null or not crowd.is_visible_in_tree() or not Settings.get_value("game", "balloons"):
		return
	var all: Array[Dictionary] = []
	for balloon in crowd.balloons:
		var head: Vector3 = crowd.global_transform * (balloon["who"].position + Vector3(0.0, 1.62, 0.0))
		var away := camera.global_position.distance_to(head)
		if away < crowd.balloon_reach and not camera.is_position_behind(head):
			all.append({"at": camera.unproject_position(head), "away": away, "words": balloon["words"], "age": balloon["age"], "left": balloon["left"]})
	# The nearest ones get their place first, and are drawn last.
	all.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["away"] < b["away"])
	var used: Array[Rect2] = []
	for one in all:
		_find_room(one, used)
	all.reverse()
	for one in all:
		if one.has("box"):
			_draw_balloon(one)


## Beside each other, or a little higher. If there is no room at all, this one stays silent for the eye.
func _find_room(one: Dictionary, used: Array[Rect2]) -> void:
	var s := MenuLook.get_scale(get_viewport()) * clampf(11.0 / float(one["away"]), 0.62, 1.0)
	var font := get_theme_default_font()
	var points := maxi(int(POINTS * s), 8)
	var words: String = one["words"]
	var wide := minf(font.get_string_size(words, HORIZONTAL_ALIGNMENT_LEFT, -1, points).x + 2.0, WIDEST * s)
	var room := font.get_multiline_string_size(words, HORIZONTAL_ALIGNMENT_CENTER, wide, points)
	var pad := Vector2(11.0, 7.0) * s
	var extent := Vector2(wide, room.y) + pad * 2.0
	var at: Vector2 = one["at"]
	var box := Rect2(at - Vector2(extent.x * 0.5, extent.y + 20.0 * s), extent)
	box.position.x = clampf(box.position.x, 6.0, maxf(size.x - extent.x - 6.0, 6.0))
	for attempt in 6:
		var other := used.find_custom(func(taken: Rect2) -> bool: return taken.grow(3.0).intersects(box))
		if other < 0:
			used.append(box)
			one.merge({"box": box, "points": points, "pad": pad, "s": s, "wide": wide})
			return
		box.position.y = used[other].position.y - extent.y - 5.0


func _draw_balloon(one: Dictionary) -> void:
	var box: Rect2 = one["box"]
	var s: float = one["s"]
	var at: Vector2 = one["at"]
	var grown := smoothstep(0.0, 0.16, float(one["age"]))
	var seen := smoothstep(0.0, 0.35, float(one["left"]))
	draw_set_transform(at * (1.0 - grown), 0.0, Vector2.ONE * grown)
	var paper := StyleBoxFlat.new()
	paper.bg_color = Color(PAPER, PAPER.a * seen)
	paper.set_corner_radius_all(int(11.0 * s))
	paper.set_border_width_all(maxi(int(2.0 * s), 1))
	paper.border_color = Color(INK, seen)
	paper.shadow_color = Color(0.0, 0.0, 0.0, 0.18 * seen)
	paper.shadow_size = int(4.0 * s)
	draw_style_box(paper, box)
	# The tail, over the border.
	var foot := Vector2(clampf(at.x, box.position.x + 22.0 * s, box.end.x - 22.0 * s), box.end.y - 2.0 * s)
	var tail := PackedVector2Array([foot + Vector2(-8.0 * s, 0.0), at, foot + Vector2(8.0 * s, 0.0)])
	draw_colored_polygon(tail, Color(PAPER, seen))
	draw_polyline(tail, Color(INK, seen), maxf(2.0 * s, 1.0), true)
	var font := get_theme_default_font()
	var pad: Vector2 = one["pad"]
	var points: int = one["points"]
	draw_multiline_string(font, box.position + pad + Vector2(0.0, font.get_ascent(points)), one["words"], HORIZONTAL_ALIGNMENT_CENTER, one["wide"], points, -1, Color(INK, seen))
	draw_set_transform(Vector2.ZERO)
