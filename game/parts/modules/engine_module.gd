@tool
class_name EngineModule
extends PartModule
## Pushes towards +Y. The node is where the exhaust leaves the nozzle.

@export var thrust := 100000.0 ## N, in space.
@export var exhaust_speed_space := 3000.0 ## m/s. Higher: more thrust from the same fuel.
@export var exhaust_speed_ground := 2600.0
@export_range(0.0, 15.0, 0.1, "degrees") var swing := 5.0 ## For steering.
@export var is_solid := false ## Once lit, it burns at full thrust until it is empty.
@export var flame_radius := 0.6 ## m
@export var exit_pressure := 0.65 ## Of the exhaust, in atmospheres. Where the air is thinner, the flame spreads.


func describe(part: Dictionary, place: Transform3D) -> void:
	part["thrust"] = thrust
	part["exhaust_space"] = exhaust_speed_space
	part["exhaust_ground"] = exhaust_speed_ground
	part["gimbal"] = deg_to_rad(swing)
	part["nozzle"] = place.origin
	part["solid"] = is_solid


var _flame: Flame


func show_state(state: Dictionary, vessel: Vessel) -> void:
	var strength: float = (1.0 if is_solid else vessel.core.throttle) if state.get("burns", false) else 0.0
	if _flame == null:
		if strength <= 0.0:
			return
		_flame = Flame.new()
		_flame.radius = flame_radius
		_flame.exit_pressure = exit_pressure
		add_child(_flame)
	_flame.strength = strength
	_flame.air = vessel.air_density
