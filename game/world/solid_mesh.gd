extends MeshInstance3D
## Makes a fixed thing solid, with exactly its visible shape.


func _ready() -> void:
	create_trimesh_collision()
