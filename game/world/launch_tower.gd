class_name LaunchTower
extends Node3D
## Grows and shrinks with the rocket, so that its bridge always ends at the hatch. At the launch the
## bridge swings aside.

const STEP := 2.05 ## Height of one floor, m.

var _floors: Array[MeshInstance3D] = []
var _arm: MeshInstance3D
var _swing: Tween
var _lamps: Array[SpotLight3D] = []
var _inside: CollisionShape3D ## Nobody belongs there, see [method Walker._find_room]. Stops nothing.


## At night two lamps show the rocket.
func shine(dark: float) -> void:
	if _lamps.is_empty():
		for side: float in [-1.0, 1.0]:
			var lamp := SpotLight3D.new()
			lamp.light_color = Color(1.0, 0.95, 0.86)
			lamp.spot_range = 60.0
			lamp.spot_angle = 34.0
			lamp.spot_attenuation = 0.6
			lamp.shadow_enabled = true
			lamp.position = Vector3(side * 15.0, 0.6, 7.0)
			add_child(lamp)
			_lamps.append(lamp)
	for lamp in _lamps:
		lamp.visible = dark > 0.02
		lamp.light_energy = 0.55 * dark
		lamp.look_at(to_global(Vector3(0.0, 9.0, -position.z)), global_basis.y)


## `bridge`: height of the hatch above this node, or 0 without a crew: then there is only a low tower.
func set_height(bridge: float) -> void:
	var count := clampi(ceili((bridge + 3.2) / STEP), 3, 20)
	while _floors.size() < count:
		var floor_ := _add(preload("res://parts/models/tower_segment.res"))
		floor_.position.y = _floors.size() * STEP
		_floors.append(floor_)
	for k in _floors.size():
		_switch(_floors[k], k < count)
	if _inside == null:
		var body := StaticBody3D.new()
		body.collision_layer = Walker.NO_PLACE
		body.collision_mask = 0
		_inside = CollisionShape3D.new()
		_inside.shape = BoxShape3D.new()
		body.add_child(_inside)
		add_child(body)
	var wide := _floors[0].mesh.get_aabb()
	(_inside.shape as BoxShape3D).size = Vector3(wide.size.x + 0.4, count * STEP, wide.size.z + 0.4)
	_inside.position = Vector3(wide.get_center().x, count * STEP * 0.5, wide.get_center().z)
	if _arm == null:
		_arm = _add(preload("res://parts/models/tower_arm.res"))
	_arm.position.y = bridge
	if _swing:
		_swing.kill()
	_arm.rotation.y = 0.0
	_switch(_arm, bridge > 1.0)


## Out of the way, at once for everything that could touch it, and visibly within a second.
func release() -> void:
	if _arm == null or _arm.process_mode == Node.PROCESS_MODE_DISABLED:
		return
	_arm.process_mode = Node.PROCESS_MODE_DISABLED
	_swing = create_tween()
	_swing.tween_property(_arm, "rotation:y", PI * 0.75, 1.0).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)


func _add(mesh: Mesh) -> MeshInstance3D:
	var out := MeshInstance3D.new()
	out.mesh = mesh
	add_child(out)
	out.create_trimesh_collision()
	return out


func _switch(node: MeshInstance3D, on: bool) -> void:
	node.visible = on
	node.process_mode = Node.PROCESS_MODE_INHERIT if on else Node.PROCESS_MODE_DISABLED # Also not solid.
