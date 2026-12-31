@tool
class_name BrakeChuteModule
extends PartModule
## Manually deployed, not a staged capsule recovery parachute.
## Matches ign::BrakeChute::State. Opening progress includes bag extraction;
## brake_chute_open is the radius fraction for both drag and the visible skirt.

enum State { READY, OPENING, OPEN, SPENT, REPACKING }
# Initial deployment envelope for the landing game, not a canopy damage model.
const MIN_SPEED := 5.0 # m/s
const MIN_DENSITY := 0.05 # kg/m³
const MAX_PRESSURE := 5000.0 # Pa
const Rig := preload("res://parts/models/brake_canopy.gd")

@export var drag_area := 6.0 ## Effective area in m² when fully inflated.
@export var canopy_radius := 1.6 ## m, inflated
@export var tether_length := 7.0 ## m, hatch to line junction

var _rig: Rig
var _spread := 0.0


func describe(part: Dictionary, place: Transform3D) -> void:
	part["brake_chute_area"] = drag_area
	part["brake_chute_at"] = place.origin


## Physics uses REPACKING for both an extended chute and a pack that was
## already retracted during a go-around. Preserve that visual distinction.
func has_rig() -> bool:
	return _rig != null


func prepare_rig(vessel: Vessel) -> void:
	if not _rig:
		_rig = Rig.new()
		_rig.hide()
		_rig.cloth.hide()
		add_child(_rig)
		_spread = _pair_offset(vessel)


func show_state(state: Dictionary, vessel: Vessel) -> void:
	var mode: int = state.get("brake_chute_state", State.READY)
	if mode == State.READY or mode == State.SPENT:
		if _rig:
			_hatch(0.0)
			_rig.queue_free()
			_rig = null
		return
	var packing := mode == State.REPACKING
	if packing and not _rig:
		return # A cut-away chute must not reappear on parking.
	prepare_rig(vessel)
	var p: float = state.brake_chute_progress
	var lid := 1.0 - smoothstep(0.88, 1.0, p) if packing else smoothstep(0.0, 0.09, p)
	var reach := 1.0 - smoothstep(0.24, 0.88, p) if packing else smoothstep(0.09, 0.24, p)
	_hatch(lid)
	_rig.visible = reach > 0.005
	_rig.cloth.visible = _rig.visible
	if _rig.visible:
		var fill: float = 1.0 - smoothstep(0.0, 0.24, p) if packing else state.brake_chute_open
		_trail(vessel, reach, fill, packing)


func _hatch(fraction: float) -> void:
	var door := get_node("../Hatch") as MeshInstance3D
	var outward := Vector3.RIGHT if get_parent().goes_on_walls else Vector3.BACK
	var radius := door.mesh.get_aabb().size.x * 0.5
	var hinge := outward * radius
	var swing := Basis(outward.cross(Vector3.UP), 1.9 * smoothstep(0.2, 1.0, fraction))
	var lift := Vector3.DOWN * radius * 0.25 * smoothstep(0.0, 0.2, fraction)
	door.transform = Transform3D(swing, position + lift + hinge - swing * hinge)


# Fan a mirrored pair outboard. A single pack still trails straight behind it.
func _pair_offset(vessel: Vessel) -> float:
	if not get_parent().goes_on_walls:
		return 0.0
	var at := vessel._place_of(get_parent()) * position
	var opposite := Vector3(-at.x, at.y, at.z)
	for other: BrakeChuteModule in vessel.find_children("*", "BrakeChuteModule", true, false):
		var mount := vessel._place_of(other.get_parent()) * other.position
		if other != self and mount.distance_to(opposite) < 0.05:
			return signf(at.x) * canopy_radius
	return 0.0


func _trail(vessel: Vessel, reach: float, fill: float, packing: bool) -> void:
	var outlet := get_global_transform_interpolated().origin if vessel.state == Vessel.State.TOUCHING else global_position
	var up := vessel.get_up_vector()
	var air: Vector3 = vessel.global_basis * vessel.instruments.air_velocity
	var speed := 0.0 if packing else air.length()
	var taut := smoothstep(1.0, 14.0, speed)
	var aft := -vessel.global_basis.y
	var flow := aft.slerp(-air.normalized(), smoothstep(2.0, 9.0, speed)) if speed > 2.0 else aft
	var right := up.cross(flow).normalized()
	if absf(up.dot(flow)) > 0.98:
		var reference := Vector3.RIGHT if absf(flow.x) < 0.95 else Vector3.BACK
		right = reference.slide(flow).normalized()
	var vertical := flow.cross(right)
	var time: float = vessel.instruments.time
	var sway := right * sin(3.7 * time) + vertical * sin(4.3 * time)
	var outboard := vessel.global_basis.x.slide(flow).normalized()
	var pull := flow * sqrt(tether_length * tether_length - _spread * _spread) + outboard * _spread
	pull = (pull + sway * (0.12 * fill * taut)).normalized() * tether_length

	# Fold to a long narrow bundle, small enough to pass through the collar.
	var wide := canopy_radius * lerpf(0.035, lerpf(0.38, 1.0, taut), fill)
	var high := canopy_radius * lerpf(0.035, lerpf(0.11, 1.0, taut), fill)
	var deep := canopy_radius * smoothstep(0.0, 0.40, reach)
	var shape := Basis(right * wide, vertical * high, flow * deep)
	var fan := flow * (1.7 * canopy_radius * reach)
	var loose := (1.0 - taut) * smoothstep(0.35, 1.0, reach)
	var yoke := pull * reach - up * (2.4 * loose)
	# Sample beneath the skirt, not beneath the wheels, on sloping ground.
	if vessel.world and vessel.instruments.ground_height < tether_length + 8.0:
		var centre := outlet + yoke + fan
		var height := (centre - vessel.world.get_ground(centre)).dot(up)
		var bottom := high + maxf(0.0, -flow.dot(up)) * deep
		yoke += up * maxf(0.0, bottom + 0.35 - height) # Slab, paint and fabric folds.
	# Let a shoulder tether clear the jet before it droops. A centreline
	# pack between the engines can hang freely from the outlet.
	var bend := -up * (0.14 * loose)
	if get_parent().goes_on_walls:
		bend = up * (0.4 * maxf(0.0, (pull * reach - yoke).dot(up)))
	_rig.stretch(outlet, Transform3D(shape, yoke + fan), yoke, bend, 1.0 - fill * taut)
