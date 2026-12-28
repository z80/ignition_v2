extends MultiMeshInstance3D
## Propeller wash lifts dust and pushes people, but never digs or triggers rocket effects.

@export_group("Wash cone")
@export_range(1.0, 40.0, 0.5, "degrees") var half_angle := 12.0
@export_range(2.0, 100.0, 1.0, "suffix:m") var reach := 35.0
@export_range(2, 24) var stations := 8
## Wind felt by people at the disk of a full-power Skylark, before the cone expands.
@export_range(0.0, 80.0, 1.0, "suffix:m/s") var wind_speed := 36.0
@export_group("Dust")
@export_range(0.0, 1.0, 0.01) var turbulence := 0.25
@export_range(0.2, 8.0, 0.1, "suffix:s") var lifetime := 2.5
@export_range(0.0, 100.0, 0.5, "suffix:m/s") var drift_speed := 55.0
## Rate at which the dust loses speed. Lower values carry the plume farther.
@export_range(0.1, 3.0, 0.05, "suffix:1/s") var drag := 0.7
@export_range(0.0, 4.0, 0.05, "suffix:m/s") var lift_speed := 0.65
@export_range(0.2, 8.0, 0.1, "suffix:m") var puff_size := 2.4
@export_range(0.0, 1.0, 0.01) var opacity := 0.24
@export var tint := Color(0.76, 0.67, 0.53)
@export_range(16, 2400, 1) var particle_limit := 600
@export_range(0.0, 600.0, 1.0, "suffix:/s") var emission_rate := 220.0

const Runway = preload("res://world/runway.gd")
var runway: Runway
var world: IgnWorldView
var fleet: Fleet

# One snapshot per running disk, shared by the surface and character queries.
class Stream:
	var origin: Vector3
	var axis: Vector3
	var radius: float
	var power: float

	func _init(engine: EngineModule, thrust: float, exit_offset := 0.0) -> void:
		origin = engine.global_position
		axis = -engine.global_basis.y.normalized()
		if engine.has_node("Sweep"):
			var disk: CylinderShape3D = engine.get_node("Sweep").shape
			radius = disk.radius
		else:
			radius = engine.flame_radius
			origin += axis * exit_offset
		power = sqrt(thrust / 8200.0) * 1.08 / radius # Relative to the Skylark at rest.


var _streams: Array[Stream] = []
var _material := ShaderMaterial.new()
var _body := &""
var _foot := Vector2.ZERO
var _next := 0
var _credit := 0.0
var _age := 0.0
var _last := 0.0
var _random := RandomNumberGenerator.new()


func _ready() -> void:
	top_level = true
	process_priority = 61 # After the vessel and the moving world.
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_material.shader = preload("res://vessels/effects/propeller_wash.gdshader")
	_material.set_shader_parameter("clouds", preload("res://vessels/puffs.png"))
	var puff := QuadMesh.new()
	puff.material = _material
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_custom_data = true
	multimesh.mesh = puff
	_clear()


func _clear() -> void:
	hide()
	_next = 0
	_credit = 0.0
	_age = 0.0
	if multimesh:
		multimesh.instance_count = particle_limit
		multimesh.visible_instance_count = 0


# Test the point against the finite cone in disk coordinates, not an altitude
# cutoff. Velocity falls as the disk radius divided by the expanded radius.
func strength(offset: Vector3, axis: Vector3, radius: float) -> float:
	var along := offset.dot(axis)
	if along < 0.0 or along > reach:
		return 0.0
	var width := radius + along * tan(deg_to_rad(half_angle))
	var radial := (offset - axis * along).length() / width
	return (1.0 - smoothstep(0.6, 1.0, radial)) * radius / width


func _ground(at: Vector3, up: Vector3) -> Vector3:
	var ground := world.get_ground(at)
	# The slab lies slightly above the terrain. Its local Y=0 is the top.
	if is_instance_valid(runway) and runway.is_visible_in_tree():
		var local := runway.to_local(ground)
		if absf(local.x) <= 17.0 and absf(local.z) <= Runway.HALF_LENGTH and local.y < 0.0:
			ground += up * (-local.y / maxf(0.5, up.dot(runway.global_basis.y)))
	return ground


func get_wind(point: Vector3) -> Vector3:
	var wind := Vector3.ZERO
	for stream in _streams:
		var fraction := strength(point - stream.origin, stream.axis, stream.radius)
		wind += stream.axis * (wind_speed * stream.power * fraction)
	return wind


func _collect_streams() -> void:
	_streams.clear()
	for vessel in fleet.vessels:
		if not is_instance_valid(vessel) or not vessel._is_near or vessel.state != Vessel.State.TOUCHING:
			continue
		if vessel.instruments.is_empty() or vessel.air_density <= 0.0:
			continue
		for jet in vessel.running_jets:
			if is_instance_valid(jet):
				var state := vessel.core.get_part_state(jet.get_parent().name)
				var power: float = vessel.instruments.jet_thrust / vessel.running_jets.size()
				_streams.append(Stream.new(jet, power, 0.70 if state.has_reheat else 0.0))
		var thrust: float = vessel.instruments.thrust - vessel.instruments.rocket_thrust - vessel.instruments.jet_thrust
		if thrust <= 0.0:
			continue
		var rated := 0.0
		for engine in vessel.running_propellers:
			if is_instance_valid(engine):
				rated += engine.thrust
		for engine in vessel.running_propellers:
			if is_instance_valid(engine) and rated > 0.0:
				_streams.append(Stream.new(engine, thrust * engine.thrust / rated))


func _process(delta: float) -> void:
	_collect_streams()
	if multimesh.instance_count != particle_limit or (visible and world.get_reference() != _body):
		_clear()
	_age += delta
	if visible and _age - _last >= lifetime:
		_clear()
	if visible:
		global_transform = world.get_place_transform(_foot.x, _foot.y, 0.0, 0.0)
	if emission_rate > 0.0 and opacity > 0.0:
		for stream in _streams:
			_sample(stream, minf(delta, 0.1))
	if visible:
		_material.set_shader_parameter("now", _age)
		_material.set_shader_parameter("lifetime", lifetime)
		_material.set_shader_parameter("turbulence", turbulence)
		_material.set_shader_parameter("drag", drag)
		# The renderer only sees the birth positions, not the drift in the shader.
		extra_cull_margin = drift_speed * (1.0 - exp(-drag * lifetime)) / drag + lifetime * lift_speed * 1.5 + puff_size * 2.0
		_material.set_shader_parameter("lift_speed", lift_speed)
		_material.set_shader_parameter("puff_size", puff_size)
		_material.set_shader_parameter("tint", Color(tint, opacity))


func _sample(stream: Stream, delta: float) -> void:
	var origin := stream.origin
	var axis := stream.axis
	var up := world.get_vertical(origin)
	var down := -axis.dot(up)
	var forward := axis.slide(up)
	var side := forward.cross(up).normalized()
	if side.is_zero_approx():
		side = up.cross(Vector3.RIGHT if absf(up.x) < 0.9 else Vector3.FORWARD).normalized()
	var radius := stream.radius
	var spread := tan(deg_to_rad(half_angle))
	var power := stream.power
	var height := (origin - _ground(origin, up)).dot(up)
	# Concentrate samples near the axis impact for steeply descending wash.
	var distance := reach
	if down > spread:
		distance = clampf((height + radius) / (down - spread), 0.0, reach)
	var budget := minf(emission_rate, particle_limit / lifetime) * delta / stations
	for i in stations:
		var along := distance * (i + 0.5) / stations
		var width := radius + along * spread
		var center := origin + forward * along
		var ground := _ground(center, up)
		var drift := forward.normalized()
		if drift.is_zero_approx():
			drift = side.cross(up)
		for column: float in [-1.0, 0.0, 1.0]:
			var at := ground
			if column != 0.0:
				at = _ground(center + side * width * column * 0.55, up)
			var flow := strength(at - origin, axis, radius) * power
			if flow <= 0.0:
				continue
			var weight := clampf(flow * 3.0, 0.0, 1.0)
			_credit += budget * weight / 3.0
			while _credit >= 1.0:
				_credit -= 1.0
				var direction := drift + side * (column * 0.35 + _random.randf_range(-0.18, 0.18))
				_emit(at, direction.normalized(), up, flow)


func _emit(at: Vector3, direction: Vector3, up: Vector3, flow: float) -> void:
	if not visible:
		_body = world.get_reference()
		_foot = world.get_place(at)
		global_transform = world.get_place_transform(_foot.x, _foot.y, 0.0, 0.0)
		_age = 0.0
		show()
	var frame := Basis(direction, up, direction.cross(up))
	var local := global_transform.affine_inverse() * Transform3D(frame, at + up * 0.13)
	multimesh.set_instance_transform(_next, local)
	var speed := drift_speed * clampf(flow * 2.2, 0.0, 1.0) * _random.randf_range(0.7, 1.0)
	multimesh.set_instance_custom_data(_next, Color(_age, speed, _random.randf(), minf(1.0, flow * 2.5)))
	_next = (_next + 1) % particle_limit
	multimesh.visible_instance_count = mini(particle_limit, multimesh.visible_instance_count + 1)
	_last = _age
