class_name FlightMap
extends SubViewportContainer
## The map over the whole screen: the bodies, the path of the vessel, its highest and lowest point.

var vessel: Vessel
var world: IgnWorldView

var _view: IgnSpaceView
var _camera: Camera3D
var _marks: Control
var _distance := 1.2
var _yaw := 0.6
var _pitch := -0.7
var _landing := {} ## See IgnVessel.get_landing().
var _landing_age := 0.0


func _init() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	stretch = true
	hide()


func _ready() -> void:
	var port := SubViewport.new()
	port.own_world_3d = true
	port.msaa_3d = Viewport.MSAA_4X
	port.handle_input_locally = false
	add_child(port)
	var sky := WorldEnvironment.new()
	sky.environment = Environment.new()
	sky.environment.background_mode = Environment.BG_COLOR
	sky.environment.background_color = Color(0.012, 0.016, 0.028)
	port.add_child(sky)
	_view = IgnSpaceView.new()
	_view.system = world.system
	_view.km_per_unit = 1000.0
	_view.orbit_width = 2.2
	port.add_child(_view)
	_camera = Camera3D.new()
	_camera.fov = 50.0
	port.add_child(_camera)
	_marks = Control.new()
	_marks.set_anchors_preset(Control.PRESET_FULL_RECT)
	_marks.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_marks.draw.connect(_draw_marks)
	add_child(_marks)
	process_priority = 65


func toggle() -> void:
	visible = not visible
	if visible and not vessel.instruments.is_empty():
		var far: float = vessel.instruments["apoapsis"]
		_distance = clampf((far if is_finite(far) else 1.0e6) / 1.0e6 * 3.0 + 0.55, 0.6, 60.0)


func _process(delta: float) -> void:
	if not visible or vessel == null:
		return
	_view.focus = world.get_reference()
	_view.time_days = vessel.core.get_time() / 86400.0 if vessel.state == Vessel.State.FLYING else world.time_days
	_view.set_vessel(vessel.core)
	_camera.basis = Basis.from_euler(Vector3(_pitch, _yaw, 0.0))
	_camera.position = _camera.basis.z * _distance
	_camera.v_offset = -_distance * 0.09 # Above the attitude ball.
	_camera.near = _distance * 0.002
	_camera.far = _distance * 4000.0
	_landing_age -= delta
	if _landing_age < 0.0:
		_landing_age = 1.0
		_landing = vessel.core.get_landing(world) if vessel.state == Vessel.State.FLYING else {}
	_marks.queue_redraw()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and event.button_mask != 0:
		_yaw -= event.relative.x * 0.006
		_pitch = clampf(_pitch - event.relative.y * 0.006, -1.55, 1.55)
		accept_event()
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_distance = maxf(_distance * 0.86, 0.25)
			accept_event()
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_distance = minf(_distance / 0.86, 60000.0)
			accept_event()


func _draw_marks() -> void:
	var points := _view.get_vessel_points()
	if points.is_empty():
		return
	var i := vessel.instruments
	_mark(_view.get_place_position(&"home", vessel.home.x, vessel.home.y), "Launch pad", Color(0.55, 1.0, 0.6), 1, true)
	if _landing.get("lands", false):
		var at := _view.get_place_position(StringName(_landing["body"]), _landing["latitude"], _landing["longitude"])
		var light := "in the dark" if _landing["sun"] < -2.0 else "in daylight"
		_mark(at, "Lands here in %s\n%s" % [FlightHud.time(_landing["wait"]), light], Color(1.0, 0.45, 0.35), 2)
	if points.has("apoapsis") and vessel.state == Vessel.State.FLYING:
		_mark(points["apoapsis"], "Highest point\n" + FlightHud.length(i["apoapsis"]), Color(0.5, 0.8, 1.0), 0)
	if i["periapsis"] > 0.0:
		_mark(points["periapsis"], "Lowest point\n" + FlightHud.length(i["periapsis"]), Color(1.0, 0.75, 0.4), 0)
	_mark(points["vessel"], vessel.vessel_name, Color.WHITE, 3)


## Kinds: 0 ring, 1 square, 2 cross, 3 arrow.
func _mark(place: Vector3, words: String, color: Color, kind: int, words_left := false) -> void:
	place = _view.to_global(place)
	if _camera.is_position_behind(place) or _is_hidden(place):
		return
	var font := get_theme_default_font()
	var s := size.y / 900.0
	var at := _camera.unproject_position(place)
	match kind:
		0:
			_marks.draw_arc(at, 6 * s, 0.0, TAU, 20, color, 2.5 * s, true)
		1:
			_marks.draw_rect(Rect2(at - Vector2.ONE * 5 * s, Vector2.ONE * 10 * s), color, false, 2.5 * s, true)
		2:
			for way: Vector2 in [Vector2(1, 1), Vector2(1, -1)]:
				_marks.draw_line(at - way * 7 * s, at + way * 7 * s, color, 3 * s, true)
		3:
			var arrow := PackedVector2Array([Vector2(0, -9), Vector2(7, 7), Vector2(0, 3), Vector2(-7, 7)])
			_marks.draw_colored_polygon(Transform2D(0.0, Vector2(s, s), 0.0, at) * arrow, color)
	var y := 4.0
	for line in words.split("\n"):
		var where := at + Vector2(13, y) * s
		if words_left:
			where.x = at.x - 13 * s - font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, int(15 * s)).x
		_marks.draw_string_outline(font, where, line, HORIZONTAL_ALIGNMENT_LEFT, -1, int(15 * s), 5, Color(0, 0, 0, 0.7))
		_marks.draw_string(font, where, line, HORIZONTAL_ALIGNMENT_LEFT, -1, int(15 * s), color)
		y += 18.0


## Behind the body in the middle of the map?
func _is_hidden(place: Vector3) -> bool:
	var def := world.get_body_def()
	if def == null:
		return false
	var radius: float = def.radius_km / _view.km_per_unit * 0.995
	var nearest := Geometry3D.get_closest_point_to_segment(Vector3.ZERO, _camera.global_position, place)
	return nearest.length() < radius
