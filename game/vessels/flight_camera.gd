class_name FlightCamera
extends Camera3D
## Circles around a vessel. Drag with the right mouse button, use the wheel to come closer.

@export var distance := 23.0
@export var yaw := 2.5 ## Around the vertical, radians.
@export var pitch := -0.12

var vessel: Vessel
var free_orbit := false

var _up := Vector3.UP
var _orientation := Basis.IDENTITY
var _framing := Vector3.ZERO ## Offset in camera axes, measured in units of zoom distance.
var _shake := 0.0
var _dives := false ## Below the surface of the sea, together with the vessel.
var _glow: OmniLight3D ## In the dark the vessel stays visible.


func _init() -> void:
	near = 0.1
	far = 100000.0
	fov = 60.0
	process_priority = 50 # After the vessel has moved.
	_glow = OmniLight3D.new()
	_glow.light_color = Color(0.75, 0.85, 1.0)
	_glow.omni_attenuation = 0.0
	_glow.position = Vector3(3.0, 4.0, 0.0)
	_glow.hide()
	add_child(_glow)


func _unhandled_input(event: InputEvent) -> void:
	if not current:
		return
	if event is InputEventMouseMotion and event.button_mask & (MOUSE_BUTTON_MASK_RIGHT | MOUSE_BUTTON_MASK_MIDDLE):
		var way := Actions.get_view_change(event) * 0.005
		if not free_orbit:
			yaw -= way.x
			pitch = clampf(pitch - way.y, -1.5, 1.5)
		elif event.button_mask & MOUSE_BUTTON_MASK_MIDDLE:
			var shift: Vector2 = event.relative * (2.0 * tan(deg_to_rad(fov) * 0.5) / get_viewport().get_visible_rect().size.y)
			_framing.x = clampf(_framing.x + shift.x, -0.35, 0.35)
			_framing.y = clampf(_framing.y - shift.y, -0.15, 0.35)
		else:
			# Rotate about the screen axes, not about the planet. No pole or roll reset.
			_orientation = (_orientation * Basis(Vector3.UP, -way.x) * Basis(Vector3.RIGHT, -way.y)).orthonormalized()
	elif event.is_action_pressed(&"zoom_in"):
		distance = maxf(distance * 0.88, 4.0)
	elif event.is_action_pressed(&"zoom_out"):
		distance = minf(distance / 0.88, 2000.0)


func _north(place: Transform3D) -> Vector3:
	var heading := place.basis.y.slide(_up)
	if vessel.aircraft and heading.length_squared() > 0.001:
		return heading.normalized()
	return vessel.instruments.north


func set_free_orbit(enabled: bool) -> void:
	if enabled == free_orbit:
		return
	free_orbit = enabled
	_up = vessel.get_up_vector()
	if enabled:
		_orientation = global_basis.orthonormalized()
		_framing = _orientation.inverse() * _up * 0.11
	else:
		# Keep looking in the same direction as we restore the local horizon.
		var look := -_orientation.z
		var flat := look.slide(_up)
		if flat.length_squared() > 0.000001:
			yaw = _north(vessel.global_transform).signed_angle_to(flat.normalized(), _up)
		pitch = clampf(asin(clampf(look.dot(_up), -1.0, 1.0)), -1.5, 1.5)


func _process(delta: float) -> void:
	if vessel == null or not current or vessel.instruments.is_empty():
		return
	_up = vessel.get_up_vector()
	var place := vessel.get_global_transform_interpolated() if vessel.state == Vessel.State.TOUCHING else vessel.global_transform
	# Above the middle of the picture, because the attitude ball is at the bottom.
	var middle := place * vessel.center_of_mass - _up * distance * 0.11
	if free_orbit:
		middle = place * vessel.center_of_mass - _orientation * _framing * distance
	else:
		var around := _north(place).rotated(_up, yaw)
		var look := around.rotated(around.cross(_up).normalized(), pitch)
		_orientation = Basis.looking_at(look, _up)
	var dark := Night.darkness(vessel.world)
	_glow.visible = dark > 0.02
	_glow.light_energy = 0.16 * dark
	_glow.omni_range = distance * 2.0 + 10.0
	if vessel.state == Vessel.State.DESTROYED:
		# The instruments are frozen at impact. Only the existing motion may linger.
		_shake = move_toward(_shake, 0.0, delta * 2.0)
	else:
		var strong: float = vessel.instruments["rocket_thrust"] / maxf(vessel.mass, 1.0) * 0.02 + float(vessel.instruments["air_pressure"]) * 6.0e-6 + vessel.air_show.heat * 0.12
		_shake = lerpf(_shake, minf(strong, 0.5) if vessel.state != Vessel.State.RESTING else 0.0, minf(delta * 4.0, 1.0))
	# Close to the ground the noise comes back from it.
	var close := 1.0 + 2.5 * exp(-maxf(vessel.instruments["ground_height"], 0.0) / 80.0)
	var rattle := Vector3(randf() - 0.5, randf() - 0.5, randf() - 0.5) * _shake * close * (0.06 + distance * 0.004) * float(Settings.get_value("access", "camera_shake"))
	global_transform = Transform3D(_orientation, middle + _orientation.z * distance + rattle)
	# Not below the ground, and either above or below the surface of the sea, but not in it.
	var world := vessel.world
	var deep: float = -vessel.instruments["height"] if world.has_sea() else 0.0
	_dives = deep > (4.0 if _dives else 8.0)
	if _dives:
		var under := (world.get_ground(global_position) - global_position).dot(_up)
		if under < 1.0:
			global_position -= _up * (1.0 - under)
			_face_vessel(middle)
	elif vessel.instruments["ground_height"] < distance * 2.0 + 50.0:
		var ground := world.get_ground(global_position)
		var above := (global_position - ground).dot(_up)
		if above < 0.6:
			global_position += _up * (0.6 - above)
			_face_vessel(middle)


func _face_vessel(middle: Vector3) -> void:
	var up := _orientation.y if free_orbit else _up
	if (middle - global_position).cross(up).length_squared() > 0.000001:
		look_at(middle, up)
