class_name GroundSmoke
extends Node3D
## Dust and smoke that an engine blows over the ground, and the light of a sky without air.

## Thick air: clouds. Thin air: the dust of the ground. None: dust in flat arcs.
enum Kind { CLOUDS, DUST, ARCS }

var world: IgnWorldView
var vessel: Vessel

var _smoke: GPUParticles3D
var _kind := Kind.CLOUDS
var _place := Placed.new() ## The dust stays there, while the world goes along with the vessel.


func _ready() -> void:
	_smoke = GPUParticles3D.new()
	_smoke.amount = 1500
	_smoke.lifetime = 6.0
	_smoke.emitting = false
	_smoke.local_coords = true # They belong to the place, not to the moving world.
	_smoke.visibility_aabb = AABB(Vector3(-150, -30, -150), Vector3(300, 160, 300))
	var how := ParticleProcessMaterial.new()
	how.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
	how.emission_ring_axis = Vector3.UP
	how.emission_ring_radius = 2.5
	how.emission_ring_inner_radius = 0.5
	how.emission_ring_height = 0.4
	# Rolls away over the ground in all directions, and only slowly up.
	how.direction = Vector3.RIGHT
	how.spread = 180.0
	how.flatness = 0.94
	how.initial_velocity_min = 7.0
	how.initial_velocity_max = 24.0
	how.damping_min = 5.0
	how.damping_max = 8.0
	how.gravity = Vector3(0.0, 0.9, 0.0)
	how.scale_min = 7.0
	how.scale_max = 17.0
	how.angular_velocity_min = -12.0
	how.angular_velocity_max = 12.0
	Puff.mix(how)
	var grow := CurveTexture.new()
	grow.curve = Curve.new()
	grow.curve.add_point(Vector2(0.0, 0.3))
	grow.curve.add_point(Vector2(1.0, 1.8))
	how.scale_curve = grow
	var fade := GradientTexture1D.new()
	fade.gradient = Gradient.new()
	fade.gradient.offsets = PackedFloat32Array([0.0, 0.08, 1.0])
	fade.gradient.colors = PackedColorArray([Color(0.9, 0.86, 0.8, 0.0), Color(0.88, 0.85, 0.8, 0.32), Color(0.8, 0.8, 0.8, 0.0)])
	how.color_ramp = fade
	_smoke.process_material = how
	_smoke.draw_pass_1 = Puff.mesh(false)
	_place.world = world
	_place.height = 0.6
	add_child(_place)
	_place.add_child(_smoke)


func _process(_delta: float) -> void:
	var blows := false
	if is_instance_valid(vessel) and vessel.state == Vessel.State.TOUCHING and not vessel.instruments.is_empty():
		var height: float = vessel.instruments["ground_height"]
		blows = vessel.instruments["rocket_thrust"] > 0.0 and height < 45.0 and height > -5.0 # Deeper in the sea nobody sees it.
		if blows:
			var ground := world.get_ground(vessel.global_position)
			if not _smoke.emitting or ground.distance_to(_place.global_position) > 8.0:
				var place := world.get_place(ground)
				_place.body = world.get_reference()
				_place.latitude = place.x
				_place.longitude = place.y
			_smoke.amount_ratio = clampf(1.2 - height / 45.0, 0.1, 1.0)
	_smoke.emitting = blows
	var has_air := world.get_body_def() != null and world.get_body_def().air != null
	var kind := Kind.ARCS if not has_air else (Kind.DUST if world.get_body_def().air.density < 0.4 else Kind.CLOUDS)
	if kind != _kind:
		_kind = kind
		_set_smoke(kind)
	# Without air the sky is black, but the sunlit ground lights everything from below.
	var environment: Environment = world.environment
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY if has_air else Environment.AMBIENT_SOURCE_COLOR
	if not has_air:
		environment.ambient_light_color = Color(0.9, 0.88, 0.85)
		environment.ambient_light_energy = 0.10 * maxf(sin(deg_to_rad(world.get_sun_elevation())), 0.0) + 0.004 if world.get_height_above_ground() < 20000.0 else 0.004
	else:
		environment.ambient_light_energy = 1.0


## Clouds in the air. Without air, dust flies away in flat arcs and falls down again.
func _set_smoke(kind: Kind) -> void:
	var has_air := kind != Kind.ARCS
	var how: ParticleProcessMaterial = _smoke.process_material
	how.flatness = 0.94 if has_air else 0.90
	how.initial_velocity_min = 7.0 if has_air else 14.0
	how.initial_velocity_max = 24.0 if has_air else 46.0
	how.damping_min = 5.0 if has_air else 0.0
	how.damping_max = 8.0 if has_air else 0.0
	how.gravity = Vector3(0.0, 0.9, 0.0) if has_air else Vector3(0.0, -1.6, 0.0)
	how.scale_min = 7.0 if has_air else 1.6
	how.scale_max = 17.0 if has_air else 5.0
	how.color = Color.WHITE if has_air else Color(0.62, 0.61, 0.59, 0.5)
	_smoke.lifetime = 6.0 if has_air else 2.6
	if kind == Kind.DUST:
		var ground: Color = world.get_body_def().terrain.ground_color if world.get_body_def().terrain else Color(0.6, 0.5, 0.4)
		how.color = Color(ground.r * 1.15, ground.g * 1.2, ground.b * 1.3, 0.75)
		how.initial_velocity_min = 10.0
		how.initial_velocity_max = 34.0
		how.gravity = Vector3(0.0, 0.2, 0.0)
		how.scale_min = 6.0
		how.scale_max = 14.0
		_smoke.lifetime = 4.0
