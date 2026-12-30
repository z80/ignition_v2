class_name SurfaceNavigation
extends Control
## Guidance to a fixed place on a rotating body. Never steers the vehicle.

const CYAN := Color(0.25, 0.96, 1.0)
const BEYOND_HORIZON := Color(0.16, 0.62, 0.66)
const INK := Color(0.015, 0.07, 0.09, 0.9)

class Destination:
	var id: StringName
	var title: String
	var body: StringName
	var place: Vector2 ## Latitude and longitude in degrees, not floating-origin coordinates.
	var kind: StringName

	func _init(key: StringName, label: String, planet: StringName, coordinates: Vector2, category := &"base") -> void:
		id = key
		title = label
		body = planet
		place = coordinates
		kind = category


## One catalogue for the agency. Vehicles refer to the same objects, so renaming is immediate.
var places: Dictionary[StringName, Destination] = {}
var _next_id := 1
var destination: Destination
var metres := 0.0
var bearing := NAN ## Clockwise from north. Undefined at the destination and its antipode.
var direction := Vector3.ZERO ## Horizontal, in the current world frame.
var _marker_point := Vector3.ZERO
var _body_centre := Vector3.ZERO
var _radius := 0.0


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = MOUSE_FILTER_IGNORE
	hide()


func reset() -> void:
	for key in places.keys():
		if places[key].kind != &"base":
			places.erase(key)
	_next_id = 1
	destination = null
	direction = Vector3.ZERO
	hide()


func valid_name(title: String, body: StringName, except: Destination = null) -> bool:
	var clean := title.strip_edges()
	if clean.is_empty() or clean.length() > 48:
		return false
	for existing in places.values():
		if existing != except and existing.body == body and existing.title.nocasecmp_to(clean) == 0:
			return false
	return true


func mark(title: String, body: StringName, location: Vector2) -> Destination:
	if not valid_name(title, body):
		return null
	var key := StringName("waypoint_%d" % _next_id)
	_next_id += 1
	var item := Destination.new(key, title.strip_edges(), body, location, &"personal")
	places[key] = item
	return item


## Names recur across the planet. Identify a settlement by its terrain seed and body.
func discover(body: StringName, village_seed: int, title: String, location: Vector2) -> Destination:
	var key := StringName("village_%s_%d" % [body, village_seed])
	if places.has(key):
		return null
	var label := title
	var suffix := 2
	while not valid_name(label, body):
		label = "%s (%d)" % [title.left(38), suffix]
		suffix += 1
	var item := Destination.new(key, label, body, location, &"discovered")
	places[key] = item
	return item


func write() -> Dictionary:
	var saved := []
	for item in places.values():
		if item.kind in [&"personal", &"discovered"]:
			saved.append({"id": String(item.id), "kind": String(item.kind), "title": item.title, "body": String(item.body),
				"latitude": item.place.x, "longitude": item.place.y})
	return {"next_id": _next_id, "places": saved}


func read(data: Dictionary) -> void:
	reset()
	_next_id = maxi(1, int(data.get("next_id", 1)))
	for saved: Dictionary in data.get("places", []):
		var key := StringName(saved.get("id", ""))
		var kind := StringName(saved.get("kind", "personal")) # Older saves have personal marks only.
		var body := StringName(saved.get("body", ""))
		var title := String(saved.get("title", "")).strip_edges()
		var location := Vector2(saved.get("latitude", NAN), saved.get("longitude", NAN))
		if kind not in [&"personal", &"discovered"]:
			continue
		var prefix := "waypoint_" if kind == &"personal" else "village_%s_" % body
		if not String(key).begins_with(prefix) or places.has(key) or body == &"" or not valid_name(title, body):
			continue
		if not location.is_finite() or absf(location.x) > 90.0 or absf(location.y) > 180.0:
			continue
		places[key] = Destination.new(key, title, body, location, kind)
		if kind == &"personal":
			_next_id = maxi(_next_id, String(key).trim_prefix(prefix).to_int() + 1)


## Great-circle distance and initial bearing. atan2 stays accurate at short distances
## and the sine and cosine of the longitude difference handle the date line.
static func course(here: Vector2, there: Vector2, radius: float) -> Vector2:
	var lat := deg_to_rad(here.x)
	var goal := deg_to_rad(there.x)
	var delta := deg_to_rad(there.y - here.y)
	var east := cos(goal) * sin(delta)
	var north := cos(lat) * sin(goal) - sin(lat) * cos(goal) * cos(delta)
	var radial := sin(lat) * sin(goal) + cos(lat) * cos(goal) * cos(delta)
	var tangent := sqrt(east * east + north * north)
	var angle := atan2(tangent, radial)
	var heading := fposmod(rad_to_deg(atan2(east, north)), 360.0) if tangent * radius >= 1.0 else NAN
	return Vector2(angle * radius, heading)


func guide(world: IgnWorldView, observer: Vector3, selected: Destination) -> void:
	destination = selected
	direction = Vector3.ZERO
	bearing = NAN
	metres = 0.0
	visible = selected != null and selected.body == world.get_reference()
	if not visible:
		return
	var here := world.get_place(observer)
	_radius = world.get_body_def().radius_km * 1000.0
	var result := course(here, selected.place, _radius)
	metres = result.x
	bearing = result.y
	if is_finite(bearing):
		var frame := world.get_place_transform(here.x, here.y, 0.0, 0.0).basis
		var angle := deg_to_rad(bearing)
		direction = frame.x * sin(angle) - frame.z * cos(angle)
	var ground := world.get_point(selected.place.x, selected.place.y)
	var vertical := world.get_vertical(ground)
	_marker_point = ground + vertical * 1.5
	_body_centre = ground - vertical * (_radius + world.get_height_of(ground))
	queue_redraw()


## The same square on a stem in the view, the readout and the attitude ball.
static func flag(canvas: CanvasItem, at: Vector2, scale_factor: float, tint := CYAN) -> void:
	var square := Rect2(at + Vector2(-6, -11) * scale_factor, Vector2(12, 12) * scale_factor)
	for width in [5.0, 2.5]:
		var colour := INK if width > 3.0 else tint
		canvas.draw_line(at, at + Vector2.DOWN * 12.0 * scale_factor, colour, width * scale_factor, true)
		canvas.draw_rect(square, colour, false, width * scale_factor, true)


func _draw() -> void:
	if not destination:
		return
	var s := MenuLook.get_scale(get_viewport())
	var camera := get_viewport().get_camera_3d()
	if camera and metres >= 1.0:
		_draw_marker(camera, s)
	var rect := Rect2(size - Vector2(270, 80) * s, Vector2(260, 70) * s)
	var panel := StyleBoxFlat.new()
	panel.bg_color = FlightHud.PANEL
	panel.set_corner_radius_all(7)
	draw_style_box(panel, rect)
	flag(self, rect.position + Vector2(23, 34) * s, s)
	var font := get_theme_default_font()
	var readout := FlightHud.length(metres)
	if is_finite(bearing):
		readout += "   ·   %03d°" % (roundi(bearing) % 360)
	else:
		readout += "   ·   —"
	var caption := destination.title
	var points := roundi(19 * s)
	while caption.length() > 1 and font.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, points).x > 202 * s:
		caption = caption.left(caption.length() - 2) + "…"
	draw_string(font, rect.position + Vector2(46, 27) * s, caption, HORIZONTAL_ALIGNMENT_LEFT, 202 * s, points, CYAN)
	draw_string(font, rect.position + Vector2(46, 54) * s, readout, HORIZONTAL_ALIGNMENT_LEFT, 202 * s, roundi(18 * s), Color.WHITE)


func _marker_tint(eye: Vector3) -> Color:
	# Only a segment through the planet obscures the flag. An elevated destination
	# can still be visible above the horizon. Local terrain is not tested here.
	var nearest := Geometry3D.get_closest_point_to_segment(_body_centre, eye, _marker_point)
	return BEYOND_HORIZON if nearest.distance_squared_to(_body_centre) < _radius * _radius else CYAN


func _draw_marker(camera: Camera3D, s: float) -> void:
	# Project the same point on either side of the horizon. Only the navball uses the course.
	var tint := _marker_tint(camera.global_position)
	var local := camera.to_local(_marker_point)
	var centre := size * 0.5
	var margin := Vector2(42, 95) * s
	var limits := (centre - margin).max(Vector2.ONE)
	if local.z < -camera.near:
		var at := camera.unproject_position(_marker_point)
		if Rect2(centre - limits, 2.0 * limits).has_point(at):
			flag(self, at, s, tint)
			return
	var way := Vector2(local.x, -local.y).normalized()
	if way.is_zero_approx():
		way = Vector2.DOWN
	var edge := centre + way / maxf(absf(way.x) / limits.x, absf(way.y) / limits.y)
	var side := way.orthogonal() * 7 * s
	var point_at := edge + way * 14 * s
	draw_colored_polygon(PackedVector2Array([point_at, edge + side, edge - side]), tint)
	flag(self, edge - way * 14 * s, s, tint)
