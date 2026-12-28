class_name SmokeTrail
extends MultiMeshInstance3D
## The white line that a rocket leaves in the air. It stays where it is, while the world moves along
## with the vessel.

const COUNT := 1600
const LASTS := 60.0 ## s
const SPACING := 5.0 ## m, at least.

var vessel: Vessel

var _next := 0
var _begin := 0.0 ## Time of the first cloud.
var _body := &""
var _foot := Vector2.ZERO ## Latitude and longitude of the place to which it belongs.
var _last := Vector3.INF


func _init() -> void:
	top_level = true
	process_priority = 61 # After the world has moved.
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_custom_data = true
	var quad := QuadMesh.new()
	var material := ShaderMaterial.new()
	material.shader = preload("res://vessels/effects/trail.gdshader")
	material.set_shader_parameter("clouds", preload("res://vessels/puffs.png"))
	material.set_shader_parameter("lasts", LASTS)
	quad.material = material
	multimesh.mesh = quad
	multimesh.instance_count = COUNT
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	custom_aabb = AABB(Vector3.ONE * -80000.0, Vector3.ONE * 160000.0)
	clear()


func clear() -> void:
	for k in COUNT:
		multimesh.set_instance_custom_data(k, Color(-1.0e6, 1.0, 0.0, 0.0))
	_last = Vector3.INF
	hide()


func _process(_delta: float) -> void:
	if vessel == null or not is_instance_valid(vessel) or vessel.instruments.is_empty():
		return
	var world := vessel.world
	if visible and world.get_reference() != _body:
		clear()
	var time := world.get_time_seconds()
	var density := vessel.air_density / 1.225
	var pushes: bool = vessel.instruments["rocket_thrust"] > 0.0 and vessel.state != Vessel.State.DESTROYED and vessel.state != Vessel.State.RESTING
	# Slowly at first: then the clouds lie close together.
	var speed: float = vessel.instruments["surface_speed"]
	var strength := 0.3 * smoothstep(0.0012, 0.02, density) * smoothstep(20.0, 160.0, speed) if pushes else 0.0
	if strength > 0.0 and not visible:
		_body = world.get_reference()
		_foot = world.get_place(vessel.global_position)
		_begin = time
		show()
	if not visible:
		return
	global_transform = world.get_place_transform(_foot.x, _foot.y, 0.0, 0.0)
	if strength > 0.0:
		_leave(time - _begin, strength)
	else:
		_last = Vector3.INF
	var material: ShaderMaterial = (multimesh.mesh as QuadMesh).material
	var sun := world.get_sunlight()
	var sky := world.get_skylight()
	material.set_shader_parameter("now", time - _begin)
	material.set_shader_parameter("light_color", Vector3(sun.r, sun.g, sun.b) * 0.4 + Vector3(sky.r, sky.g, sky.b) * 0.6)
	material.set_shader_parameter("shade_color", Vector3(sun.r, sun.g, sun.b) * 0.16 + Vector3(sky.r, sky.g, sky.b) * 0.7)
	material.set_shader_parameter("to_sun", world.get_direction(&"sun"))


func _leave(now: float, strength: float) -> void:
	var tail := vessel.global_transform * (vessel.lowest + Vector3.DOWN * 4.0)
	var here := global_transform.affine_inverse() * tail
	if _last == Vector3.INF:
		_last = here
	var way := here - _last
	var spacing := maxf(SPACING, way.length() / 80.0)
	var count := int(way.length() / spacing)
	for k in count:
		_last += way.normalized() * spacing
		multimesh.set_instance_transform(_next, Transform3D(Basis(), _last + Vector3(randf() - 0.5, randf() - 0.5, randf() - 0.5) * 2.0))
		multimesh.set_instance_custom_data(_next, Color(now, 6.5, randf(), strength))
		_next = (_next + 1) % COUNT
