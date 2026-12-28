extends StaticBody3D
## A single smooth contact surface inside the levelled launch site, facing north.
## All markings are visual only so wheels never hit a seam.

const HALF_LENGTH := 250.0
const START := Vector3(0, 0, HALF_LENGTH - 26)
const WHITE := Color("f1f0dc")
const AMBER := Color("ffb442")


func _ready() -> void:
	var slab := BoxShape3D.new()
	slab.size = Vector3(34, 0.55, HALF_LENGTH * 2)
	var collision := CollisionShape3D.new()
	collision.shape = slab
	collision.position.y = -slab.size.y * 0.5
	add_child(collision)
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	_rectangle(surface, 0, 0, 34, HALF_LENGTH * 2, Color("454d56"), 0)
	for side in [-1, 1]:
		_rectangle(surface, side * 15, 0, 0.24, HALF_LENGTH * 2, WHITE)
		for end in [-1, 1]:
			for stripe in 5:
				_rectangle(surface, side * (2.8 + 2.5 * stripe), end * (HALF_LENGTH - 10), 1.25, 14, WHITE)
			_rectangle(surface, side * 8, end * (HALF_LENGTH - 65), 3.0, 14, WHITE)
		for z in range(-240, 241, 20):
			_rectangle(surface, side * 16, z, 0.6, 1.2, AMBER)
	for z in range(-216, 217, 18):
		_rectangle(surface, 0, z, 0.42, 8, WHITE)
	var skin := MeshInstance3D.new()
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.roughness = 0.95
	surface.set_material(material)
	skin.mesh = surface.commit()
	add_child(skin)


func _rectangle(surface: SurfaceTool, x: float, z: float, width: float, length: float, color: Color, y := 0.015) -> void:
	for corner: Vector2 in [Vector2(-1,-1), Vector2(1,-1), Vector2(1,1), Vector2(-1,-1), Vector2(1,1), Vector2(-1,1)]:
		surface.set_color(color)
		surface.set_normal(Vector3.UP)
		surface.add_vertex(Vector3(x + corner.x * width * 0.5, y, z + corner.y * length * 0.5))
