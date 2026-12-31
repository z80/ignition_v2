@tool
extends MultiMeshInstance3D
## One reusable line rig per pack. A shared unit canopy has its skirt in XY
## and its vent downwind (+Z). All strand coordinates are relative to the hatch.

const FABRIC := preload("res://parts/models/brake_canopy.gdshader")
const PANELS := 16
const ACROSS := 8
const RINGS := 12
const TETHER_STEPS := 6
static var _fabric: ArrayMesh
static var _cord: CylinderMesh
var cloth := MeshInstance3D.new()


func _init() -> void:
	if not _fabric:
		_fabric = _make_fabric()
		_cord = CylinderMesh.new()
		_cord.top_radius = 1.0
		_cord.bottom_radius = 1.0
		_cord.height = 1.0
		_cord.radial_segments = 6
		_cord.rings = 0
		var material := StandardMaterial3D.new()
		material.albedo_color = Color("394254")
		_cord.material = material
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = _cord
	multimesh.instance_count = PANELS + TETHER_STEPS + 1
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	top_level = true
	cloth.mesh = _fabric
	cloth.top_level = true # Not part of the housing's wind or thermal mesh.
	cloth.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_DOUBLE_SIDED
	add_child(cloth)


static func _make_fabric() -> ArrayMesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var paint := ShaderMaterial.new()
	paint.shader = FABRIC
	surface.set_material(paint)
	var stride := PANELS * ACROSS + 1
	for j in range(RINGS + 1):
		var v := float(j) / RINGS
		var angle := acos(0.14) * v
		for i in stride:
			var u := float(i) / ACROSS
			var theta := TAU * u / PANELS
			# Each gore billows between two reinforced seams.
			var puff := absf(sin(PI * u)) * (1.0 - v)
			var radius := cos(angle) * (1.0 + 0.048 * puff * sin(PI * v))
			var depth := 0.72 * sin(angle) + 0.055 * puff
			surface.set_uv(Vector2(u, v))
			surface.add_vertex(Vector3(radius * cos(theta), radius * sin(theta), depth))
			if i and j:
				var k := j * stride + i
				for index in [k - stride - 1, k - 1, k, k - stride - 1, k, k - stride]:
					surface.add_index(index)
	surface.generate_normals()
	return surface.commit()


func stretch(outlet: Vector3, skirt: Transform3D, yoke: Vector3, bend: Vector3, gather: float) -> void:
	global_position = outlet
	cloth.global_transform = Transform3D(skirt.basis, outlet + skirt.origin)
	cloth.set_instance_shader_parameter(&"gathered", gather)
	for i in PANELS:
		var angle := TAU * i / PANELS
		var seam := skirt * Vector3(cos(angle), sin(angle), 0.0)
		_strand(i, yoke, seam, 0.008)
	var previous := Vector3.ZERO
	for i in TETHER_STEPS:
		var t := float(i + 1) / TETHER_STEPS
		var end := yoke * t + bend * (4.0 * t * (1.0 - t))
		_strand(PANELS + i, previous, end, 0.018)
		previous = end
	_strand(PANELS + TETHER_STEPS, yoke, yoke - yoke.normalized() * minf(0.10, yoke.length() * 0.3), 0.035)


func _strand(index: int, start: Vector3, end: Vector3, radius: float) -> void:
	var along := end - start
	var direction := along.normalized()
	var side := direction.cross(Vector3.UP if absf(direction.y) < 0.95 else Vector3.RIGHT).normalized()
	var frame := Basis(side * radius, along, side.cross(direction) * radius)
	multimesh.set_instance_transform(index, Transform3D(frame, (start + end) * 0.5))
