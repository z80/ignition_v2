class_name Monument
extends StaticBody3D
## The Saturn V in stone, between the hangar and the launch pad. Made by tools/monument/make_monument.py.
## The front looks to +Z.

const BASE := Vector3(4.2, 1.7, 3.3) ## Size of the base, m.
const SMOKE := Vector3(3.3, 0.8, 2.5)
const ROCKET := Vector2(0.62, 9.4) ## Radius and height.


func _ready() -> void:
	var figure: Node3D = preload("res://world/monument/saturn.glb").instantiate()
	add_child(figure)
	var mesh: MeshInstance3D = figure.find_children("*", "MeshInstance3D", true, false)[0]
	mesh.material_override = _make_stone()
	mesh.visibility_range_end = 6000.0
	_add_box(BASE, BASE.y * 0.5)
	_add_box(SMOKE, BASE.y + SMOKE.y * 0.5)
	var round_ := CollisionShape3D.new()
	round_.shape = CylinderShape3D.new()
	round_.shape.radius = ROCKET.x
	round_.shape.height = ROCKET.y
	round_.position.y = BASE.y + ROCKET.y * 0.5
	add_child(round_)


func _add_box(size: Vector3, middle: float) -> void:
	var out := CollisionShape3D.new()
	out.shape = BoxShape3D.new()
	out.shape.size = size
	out.position.y = middle
	add_child(out)


## The large colours are in the mesh. Here comes the grain.
func _make_stone() -> StandardMaterial3D:
	var out := StandardMaterial3D.new()
	out.vertex_color_use_as_albedo = true
	out.roughness = 0.95
	out.metallic_specular = 0.25
	out.uv1_triplanar = true
	out.uv1_scale = Vector3.ONE * 0.9
	out.albedo_texture = _make_noise(0.045, false)
	out.normal_enabled = true
	out.normal_scale = 0.55
	out.normal_texture = _make_noise(0.03, true)
	return out


func _make_noise(frequency: float, bumps: bool) -> NoiseTexture2D:
	var noise := FastNoiseLite.new()
	noise.seed = 4
	noise.frequency = frequency
	noise.fractal_octaves = 5
	var out := NoiseTexture2D.new()
	out.width = 512
	out.height = 512
	out.seamless = true
	out.generate_mipmaps = true
	out.noise = noise
	if bumps:
		out.as_normal_map = true
		out.bump_strength = 5.0
	else:
		var tones := Gradient.new()
		tones.colors = PackedColorArray([Color(0.72, 0.71, 0.69), Color(1.0, 1.0, 1.0)])
		out.color_ramp = tones
	return out
