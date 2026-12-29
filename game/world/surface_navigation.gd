class_name SurfaceNavigation
extends Control
## Guidance to a fixed place on a rotating body. Never steers the vehicle.

const CYAN := Color(0.25, 0.96, 1.0)
const INK := Color(0.015, 0.07, 0.09, 0.9)

class Destination:
	var id: StringName
	var title: String
	var body: StringName
	var place: Vector2 ## Latitude and longitude in degrees, not floating-origin coordinates.

	func _init(key: StringName, label: String, planet: StringName, coordinates: Vector2) -> void:
		id = key
		title = label
		body = planet
		place = coordinates


var destination: Destination
var metres := 0.0
var bearing := NAN ## Clockwise from north. Undefined at the destination and its antipode.
var direction := Vector3.ZERO ## Horizontal, in the current world frame.
var _ground := Vector3.ZERO
var _vertical := Vector3.UP


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = MOUSE_FILTER_IGNORE
	hide()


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
	var result := course(here, selected.place, world.get_body_def().radius_km * 1000.0)
	metres = result.x
	bearing = result.y
	if is_finite(bearing):
		var frame := world.get_place_transform(here.x, here.y, 0.0, 0.0).basis
		var angle := deg_to_rad(bearing)
		direction = frame.x * sin(angle) - frame.z * cos(angle)
		_ground = world.get_point(selected.place.x, selected.place.y)
		_vertical = world.get_vertical(_ground)
	queue_redraw()


## The same square on a stem in the view, the readout and the attitude ball.
static func flag(canvas: CanvasItem, at: Vector2, scale_factor: float) -> void:
	var square := Rect2(at + Vector2(-6, -11) * scale_factor, Vector2(12, 12) * scale_factor)
	for width in [5.0, 2.5]:
		var colour := INK if width > 3.0 else CYAN
		canvas.draw_line(at, at + Vector2.DOWN * 12.0 * scale_factor, colour, width * scale_factor, true)
		canvas.draw_rect(square, colour, false, width * scale_factor, true)


func _draw() -> void:
	if not destination:
		return
	var s := MenuLook.get_scale(get_viewport())
	var camera := get_viewport().get_camera_3d()
	if camera and direction != Vector3.ZERO:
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
	draw_string(font, rect.position + Vector2(46, 27) * s, destination.title, HORIZONTAL_ALIGNMENT_LEFT, 202 * s, roundi(19 * s), CYAN)
	draw_string(font, rect.position + Vector2(46, 54) * s, readout, HORIZONTAL_ALIGNMENT_LEFT, 202 * s, roundi(18 * s), Color.WHITE)


func _draw_marker(camera: Camera3D, s: float) -> void:
	# Over the horizon mark the course, not a point below the ground.
	var eye := camera.global_position
	var beyond := (eye - _ground).dot(_vertical) < 0.0
	var point := eye + direction * 100.0 if beyond else _ground + _vertical * 1.5
	var local := camera.to_local(point)
	var centre := size * 0.5
	var margin := Vector2(42, 95) * s
	var limits := (centre - margin).max(Vector2.ONE)
	if local.z < -camera.near:
		var at := camera.unproject_position(point)
		if Rect2(centre - limits, 2.0 * limits).has_point(at):
			flag(self, at, s)
			return
	var way := Vector2(local.x, -local.y).normalized()
	if way.is_zero_approx():
		way = Vector2.DOWN
	var edge := centre + way / maxf(absf(way.x) / limits.x, absf(way.y) / limits.y)
	var side := way.orthogonal() * 7 * s
	var point_at := edge + way * 14 * s
	draw_colored_polygon(PackedVector2Array([point_at, edge + side, edge - side]), CYAN)
	flag(self, edge - way * 14 * s, s)
