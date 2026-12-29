extends Control
## The words of the crowd, drawn on the picture above their heads.

const PAPER := Color(1.0, 1.0, 0.97, 0.96)
const INK := Color(0.10, 0.12, 0.16)
const POINTS := 17.0 ## Of the letters, on a screen with 900 lines.
const WIDEST := 250.0

var crowd: Crowd

var _placed: Array[Dictionary] = [] ## What can be seen now, the farthest first.


func _init() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	process_priority = 100 # After the people and the camera.


func _process(_delta: float) -> void:
	_place_all()
	queue_redraw()


func _draw() -> void:
	for one in _placed:
		_draw_balloon(one)


## Every balloon finds its place once, and stays there above the head: if it moved into a place that has just become free,
## it would look as if the other one had changed its words. Where there is no room, nobody sees that something was said.
func _place_all() -> void:
	_placed.clear()
	var camera := get_viewport().get_camera_3d()
	if crowd == null or camera == null or not crowd.is_visible_in_tree() or not Settings.get_value("game", "balloons"):
		return
	var fresh: Array[Dictionary] = []
	for balloon in crowd.balloons:
		var speaker: Spectator = balloon["who"]
		if not speaker.is_visible_in_tree():
			continue
		var head := speaker.to_global(Vector3(0.0, 1.62, 0.0))
		var away := camera.global_position.distance_to(head)
		if away > crowd.balloon_reach or camera.is_position_behind(head):
			continue
		var one := _measure(balloon, camera.unproject_position(head), away)
		if balloon.get("asked", false):
			# A close-up may put the top of the head just outside the picture.
			var box: Rect2 = one["box"]
			box.position.y = maxf(box.position.y, 5.0)
			one["box"] = box
			one["at"].y = maxf(one["at"].y, box.end.y + 6.0)
			_placed.append(one)
		elif balloon.has("lift"):
			_placed.append(one)
		elif not balloon.get("is_unseen", false) and Rect2(Vector2.ZERO, size).has_point(one["at"]):
			fresh.append(one)
	# The nearest ones get their place first, and are drawn last.
	fresh.sort_custom(_is_nearer)
	for one in fresh:
		if _find_room(one):
			_placed.append(one)
		else:
			one["balloon"]["is_unseen"] = true
	_placed.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return _is_nearer(b, a))


func _is_nearer(a: Dictionary, b: Dictionary) -> bool:
	return a["away"] < b["away"]


func _measure(balloon: Dictionary, at: Vector2, away: float) -> Dictionary:
	var s := MenuLook.get_scale(get_viewport()) * clampf(11.0 / away, 0.62, 1.0)
	var font := get_theme_default_font()
	var points := maxi(int(POINTS * s), 8)
	var words: String = balloon["words"]
	var wide := minf(font.get_string_size(words, HORIZONTAL_ALIGNMENT_LEFT, -1, points).x + 2.0, WIDEST * s)
	var room := font.get_multiline_string_size(words, HORIZONTAL_ALIGNMENT_CENTER, wide, points)
	var pad := Vector2(11.0, 7.0) * s
	var extent := Vector2(wide, room.y) + pad * 2.0
	var box := Rect2(at - Vector2(extent.x * 0.5, extent.y + (20.0 + float(balloon.get("lift", 0.0))) * s), extent)
	box.position.x = clampf(box.position.x, 6.0, maxf(size.x - extent.x - 6.0, 6.0))
	return {"balloon": balloon, "at": at, "away": away, "words": words, "age": balloon["age"], "left": balloon["left"],
		"box": box, "points": points, "pad": pad, "s": s, "wide": wide}


## Right above the head, or a little higher if somebody else's words are there.
func _find_room(one: Dictionary) -> bool:
	var box: Rect2 = one["box"]
	var before := box.position.y
	for attempt in 6:
		if box.position.y < 4.0:
			return false
		var other := _placed.find_custom(func(taken: Dictionary) -> bool: return (taken["box"] as Rect2).grow(3.0).intersects(box))
		if other < 0:
			one["box"] = box
			one["balloon"]["lift"] = (before - box.position.y) / float(one["s"])
			return true
		box.position.y = (_placed[other]["box"] as Rect2).position.y - box.size.y - 5.0
	return false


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
