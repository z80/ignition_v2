@tool
class_name AttachPoint
extends Node3D
## Place where another part can be attached. Its +Y axis points out of the part; two points fit if
## they point at each other. In the editor an arrow shows it.

enum Kind {
	STACK, ## Above or below, middle on middle.
	SKIRT, ## Around an engine: from the plate above the engine down past its nozzle.
	SIDE, ## Beside each other. +Z is up.
	PORT, ## The front of a docking port. Another ship is docked from the start.
}

const COLORS := [Color(0.3, 0.9, 0.4), Color(1.0, 0.7, 0.2), Color(0.35, 0.7, 1.0), Color(1.0, 0.5, 0.85)]

@export var kind := Kind.STACK:
	set(value):
		kind = value
		_show_arrow()
@export var size := 1.8 ## Diameter, m. Points of the same size look best together.

var _arrow: MeshInstance3D


func _ready() -> void:
	_show_arrow()


func _show_arrow() -> void:
	if not Engine.is_editor_hint() or not is_inside_tree():
		return
	if _arrow == null:
		_arrow = MeshInstance3D.new()
		var cone := CylinderMesh.new()
		cone.top_radius = 0.0
		cone.bottom_radius = 0.09
		cone.height = 0.3
		_arrow.mesh = cone
		_arrow.position.y = 0.15
		_arrow.material_override = StandardMaterial3D.new()
		_arrow.material_override.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_arrow.material_override.no_depth_test = true
		add_child(_arrow, false, Node.INTERNAL_MODE_BACK)
	_arrow.material_override.albedo_color = COLORS[kind]
