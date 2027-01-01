@tool
extends "res://parts/modules/engine_module.gd"
## The nozzle stays fixed. Only the visible exhaust moves when the extension is fitted.

var _plume: JetPlume


func describe(part: Dictionary, place: Transform3D) -> void:
	super.describe(part, place)
	part["turbojet"] = true


func show_state(state: Dictionary, vessel: Vessel) -> void:
	if Engine.is_editor_hint():
		return
	var throttle: float = vessel.core.throttle if state.get("burns", false) else 0.0
	if throttle > 0.0:
		vessel.running_jets.append(self)
	if _plume == null:
		if throttle <= 0.0:
			return
		_plume = JetPlume.new()
		_plume.radius = flame_radius
		add_child(_plume)
	_plume.world = vessel.world
	_plume.position.y = -0.7 if state.get("has_reheat", false) else 0.0
	_plume.reheat = state.get("reheat", false)
	_plume.strength = throttle
	_plume.visible = throttle > 0.0


# Keep the standard Flame subtree boundary: RocketPart skips it even on a later
# wind rebuild. Reuse its shadowless light and volume box, not its rocket spread.
class JetPlume:
	extends "res://parts/flame.gd"

	var reheat := false
	var world: IgnWorldView
	var _effect: IgnAirEffect

	func _remove() -> void:
		if _effect:
			_effect.remove_jet(get_instance_id())
			_effect = null

	func _exit_tree() -> void:
		_remove()

	func _ready() -> void:
		super._ready()
		_box.material_override.shader = preload("res://parts/models/jet_plume.gdshader")
		process_priority = 65 # After the vessel and flight camera.
		visibility_changed.connect(_remove)
		_light.position.y = -0.18
		_light.omni_range = 3.4

	func _process(_delta: float) -> void:
		if not is_visible_in_tree():
			return
		var reach := radius * (14.0 if reheat else 6.0) * lerpf(0.32, 1.0, strength)
		# Include half a radius inside the lip for the incandescent throat.
		_box.scale = Vector3(radius * 3.2, reach + radius * 0.5, radius * 3.2)
		_box.position.y = (radius * 0.5 - reach) * 0.5
		# The spatial version is also used outside flight and while the
		# compositor starts up. Never draw both versions in one frame.
		var effect := world.air_effect if is_instance_valid(world) else null
		if _effect != effect:
			_remove()
		var pose := _box.get_global_transform_interpolated() if _box.is_physics_interpolated_and_enabled() else _box.global_transform
		if effect and effect.set_jet(get_instance_id(), pose, strength, reheat):
			_effect = effect
			_box.hide()
		else:
			_remove()
			_box.show()
		var material: ShaderMaterial = _box.material_override
		material.set_shader_parameter("strength", strength)
		material.set_shader_parameter("reheat", reheat)
		_light.light_color = Color(0.50, 0.74, 1.0) if reheat else Color(0.28, 0.55, 1.0)
		_light.light_energy = strength * (4.0 if reheat else 1.5) * randf_range(0.93, 1.07)
