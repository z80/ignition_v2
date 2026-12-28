class_name Signpost
extends Node3D
## A board on two posts, with the same words on both sides.

@export var words := "":
	set(value):
		words = value
		if is_node_ready():
			_write()

var _labels: Array[Label3D] = []


func _ready() -> void:
	var board := MeshInstance3D.new()
	board.mesh = preload("res://world/villages/models/sign.res")
	board.visibility_range_end = 900.0
	add_child(board)
	for side: float in [-1.0, 1.0]:
		var label := Label3D.new()
		label.font_size = 96
		label.modulate = Color(0.10, 0.11, 0.13)
		label.outline_size = 0
		label.shaded = true
		label.double_sided = false
		label.alpha_cut = Label3D.ALPHA_CUT_OPAQUE_PREPASS
		label.visibility_range_end = 150.0
		label.transform = Transform3D(Basis(Vector3.UP, 0.0 if side > 0.0 else PI), Vector3(0.0, 1.45, side * 0.045))
		add_child(label)
		_labels.append(label)
	_write()


func _write() -> void:
	var wide := maxf(ThemeDB.fallback_font.get_string_size(words, HORIZONTAL_ALIGNMENT_LEFT, -1, 96).x, 1.0)
	for label in _labels:
		label.text = words
		label.pixel_size = minf(0.0042, 2.0 / wide)
