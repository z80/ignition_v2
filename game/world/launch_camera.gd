class_name LaunchCamera
extends Camera3D
## Stands behind the people who watch a launch, and looks over their shoulders at the pad. It does not follow the
## rocket: soon after the lift-off, the game looks at the rocket itself.
##
## A child of the launch site: Y is up, the pad is the origin.

const LASTS := 3.0 ## s after the lift-off.
const EYES := 1.8 ## m above the ground.
const SHAKES := 0.8 ## Degrees, at a thrust of 1 MN and 60 m away.

var vessel: Vessel
var switches_itself := true

var _at: Transform3D
var _since := 0.0
var _shake := 0.0
var _time := 0.0
var _noise := FastNoiseLite.new()


func _init() -> void:
	name = "LaunchCamera"
	near = 0.1
	far = 100000.0
	fov = 46.0
	process_priority = 66 # After the launch site.
	_noise.frequency = 1.0


## `ground`: height of the ground at a place of the launch site.
func start(what: Vessel, ground: Callable) -> void:
	vessel = what
	switches_itself = vessel.state == Vessel.State.RESTING
	_since = 0.0
	_shake = 0.0
	var way := Vector3(sin(Spectators.FRONT), 0.0, cos(Spectators.FRONT))
	var place := way * maxf(64.0, vessel.radius * 3.2)
	place.y = float(ground.call(place)) + EYES
	# The people below, and above the rocket enough room for its first seconds.
	_at = Transform3D(Basis.looking_at(-way.rotated(way.cross(Vector3.UP), deg_to_rad(-9.5)), Vector3.UP), place)
	transform = _at
	make_current()


func _process(delta: float) -> void:
	if not current or not is_instance_valid(vessel) or vessel.instruments.is_empty():
		return
	_time += delta
	var destroyed := vessel.state == Vessel.State.DESTROYED
	if _since > 0.0 or (not destroyed and vessel.state != Vessel.State.RESTING and vessel.instruments["thrust"] > 0.0):
		_since += delta
	if destroyed:
		_shake = move_toward(_shake, 0.0, delta * SHAKES * 4.0)
	else:
		var away := maxf(vessel.global_position.distance_to(global_position), 20.0)
		var power := SHAKES * pow(maxf(vessel.instruments["thrust"], 0.0) / 1.0e6, 0.4) * 60.0 / away
		_shake = lerpf(_shake, power * float(Settings.get_value("access", "camera_shake")), 1.0 - exp(-7.0 * delta))
	var shift := func(which: float) -> float: return _noise.get_noise_2d(_time * 17.0, which * 31.0) * 2.0 * _shake
	transform = _at.translated(Vector3(shift.call(4.0), shift.call(5.0), 0.0) * 0.05)
	basis = _at.basis * Basis.from_euler(Vector3(deg_to_rad(shift.call(1.0)), deg_to_rad(shift.call(2.0)), deg_to_rad(shift.call(3.0) * 0.6)))


## The rocket is on its way: now it is more interesting than the people.
func has_seen_enough() -> bool:
	return switches_itself and _since > LASTS
