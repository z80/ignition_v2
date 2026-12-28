class_name BuildCamera
extends Camera3D
## Circles around the rocket in the hall. Right mouse button: turn; wheel: closer; middle or W and S:
## up and down. It never goes through a wall, but may look in through the door.

const HALF := 12.0 ## Of the hall, m.
const DOOR := 7.5
const HIGH := 26.5
const FOV := 62.0 ## Degrees, as long as there is room behind the camera.

var center := Vector3.ZERO ## Horizontal position of the pivot in the hall.
var automatic := true
var horizontal := false
var is_active := false
var yaw := 0.35 ## 0: from the back wall, looking out of the door.
var pitch := -0.06
var distance := 10.0
var height := 7.5

var _wanted_center := Vector3.ZERO
var _wanted_height := 7.5
var _wanted_distance := 10.0
var _moved := 0.0


func _init() -> void:
	near = 0.05
	far = 100000.0
	fov = FOV


## Puts everything into the picture.
func frame(middle: float, high: float) -> void:
	automatic = true
	_wanted_center = Vector3.ZERO
	_wanted_height = clampf(middle, 0.5, HIGH)
	_wanted_distance = clampf(high * 0.78 + 4.5, 6.0, 34.0)


## Keep the same section in view as the rocket lifts to make room for another stage.
func follow(change: float) -> void:
	if not automatic and not horizontal:
		_wanted_height = clampf(_wanted_height + change, 0.5, HIGH)
		height = clampf(height + change, 0.5, HIGH)


func pan(change: float) -> void:
	automatic = false
	if horizontal:
		_wanted_center.z = clampf(_wanted_center.z - change, -HALF + 0.5, HALF - 0.5)
	else:
		_wanted_height = clampf(_wanted_height + change, 0.5, HIGH)


func focus_part(point: Vector3, size: float) -> void:
	automatic = false
	_wanted_center = Vector3(point.x, 0.0, point.z)
	_wanted_height = clampf(point.y, 0.5, HIGH)
	_wanted_distance = clampf(size * 1.5 + 1.0, 2.5, 40.0)


func _unhandled_input(event: InputEvent) -> void:
	if not is_active:
		return
	if event is InputEventMouseMotion:
		if event.button_mask & MOUSE_BUTTON_MASK_RIGHT:
			var way := Actions.get_view_change(event) * 0.0055
			yaw -= way.x
			pitch = clampf(pitch - way.y, -1.3, 0.9)
			_moved += event.relative.length()
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			var closer: bool = event.button_index == MOUSE_BUTTON_WHEEL_UP
			if event.shift_pressed:
				pan((1.0 if closer else -1.0) * (event.factor if event.factor > 0.0 else 1.0))
			else:
				automatic = false
				if closer:
					_wanted_distance = maxf(minf(_wanted_distance, _get_room() * 1.45) * 0.88, 2.5)
				else:
					_wanted_distance = minf(_wanted_distance / 0.88, 40.0)
		elif event.button_index == MOUSE_BUTTON_RIGHT:
			_moved = 0.0


## The right button was only clicked, not used for turning.
func was_click() -> bool:
	return _moved < 6.0


func _process(delta: float) -> void:
	if not is_active:
		return
	var typing := get_viewport().gui_get_focus_owner() is LineEdit
	if not typing:
		var way := Input.get_axis(&"view_down", &"view_up")
		if way != 0.0:
			pan(way * delta * 8.0)
	var soft := 1.0 - exp(-delta * 8.0)
	center = center.lerp(_wanted_center, soft)
	height = lerpf(height, _wanted_height, soft)
	distance = lerpf(distance, minf(_wanted_distance, _get_room()), soft)
	# With the back to the wall, a wider view shows what is left of a tall rocket.
	var wide := clampf(_wanted_distance / _get_room(), 1.0, 1.45)
	fov = lerpf(fov, rad_to_deg(2.0 * atan(tan(deg_to_rad(FOV * 0.5)) * wide)), soft)
	var look := Vector3(-sin(yaw), 0.0, -cos(yaw)).rotated(Vector3(cos(yaw), 0.0, -sin(yaw)), pitch)
	var place := center + Vector3.UP * height - look * distance
	place.y = clampf(place.y, center.y + 0.4, center.y + HIGH)
	transform = Transform3D(Basis.looking_at(look, Vector3.UP), place) # In the axes of the hall.


## Distance to the wall behind the camera.
func _get_room() -> float:
	var away := Vector2(sin(yaw), cos(yaw)) * cos(pitch)
	if away.y < -1.0e-4 and absf(center.x + away.x * (-HALF - 1.5 - center.z) / away.y) <= DOOR:
		return 40.0 # Out through the door.
	var side := (HALF - signf(away.x) * center.x) / maxf(absf(away.x), 1.0e-4)
	var back := (HALF - signf(away.y) * center.z) / maxf(absf(away.y), 1.0e-4)
	return maxf(minf(side, back), 0.1)
