class_name Placed
extends Node3D
## Stands at a fixed place of a planet, also while the world moves around a flying vessel.

@export var world: IgnWorldView
@export var body: StringName = &"home"
@export var latitude := 0.0
@export var longitude := 0.0
@export var height := 0.0 ## Above the ground, m.
@export var heading := 0.0 ## Where -Z looks: degrees from north to east.
@export var visible_to := 40000.0 ## m


func _ready() -> void:
	process_priority = 60 # After the world was moved for this picture.
	if world:
		world.origin_moved.connect(func(_offset: Vector3) -> void: _place())
	_place.call_deferred()


func _process(_delta: float) -> void:
	_place()


func _place() -> void:
	if world == null:
		return
	if world.get_reference() != body:
		hide()
		return
	var place := world.get_place_transform(latitude, longitude, height, heading)
	if not place.is_equal_approx(global_transform):
		global_transform = place
	visible = place.origin.length() < visible_to
