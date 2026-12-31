@tool
extends RocketPart
## Fixed tricycle gear. The axle is aligned with the fuselage even on a splayed leg.
## The solid wedge is a bump stop; the tyre contacts the ground by ray.

const TYRE := 0.24
const STROKE := 0.155
@export var nose := false
var axle: Vector3
var compression := 0.0
var spin := 0.0
var steering := 0.0
var frame := Basis.IDENTITY
var roller: Node3D
var touching := false
static var _meshes := {}
static var _skid: ConvexPolygonShape3D


func _notification(what: int) -> void:
	if what != NOTIFICATION_SCENE_INSTANTIATED:
		return
	var reach := 0.63 if nose else 1.14
	axle = Vector3(reach, 0.0, 0.0)
	var dark := Color("242b35")
	var alloy := Color("b6c3cf")
	var orange := Color("f58124")
	_cylinder(self, 0.10, 0.16, 0.035, dark)
	_cylinder(self, 0.055, reach - 0.18, reach * 0.5 - 0.06, alloy)
	_cylinder(self, 0.068, 0.065, reach * 0.35, orange)
	_cylinder(self, 0.038, 0.25, reach - 0.125, dark)
	roller = Node3D.new()
	roller.name = "Axle"
	add_child(roller)
	roller.position = axle
	_cylinder(roller, TYRE, 0.155, 0, Color("1a2029"))
	_cylinder(roller, 0.14, 0.165, 0, alloy)
	_cylinder(roller, 0.084, 0.18, 0, dark)
	_cylinder(roller, 0.05, 0.19, 0, orange)
	for side in [-1.0, 1.0]:
		var pin := _cylinder(roller, 0.016, 0.17, 0, dark)
		pin.position.y = side * 0.11
	$Hub.position = axle
	_set_frame(Basis(Vector3.UP, -PI / 2 if nose else -PI / 4))


## A narrow skid at the old hub's lowest point, 5 mm beyond full stroke.
## The lower face climbs small obstructions; the steeper tip meets taller ones.
## Extrude the side profile across the tyre, in aircraft axes (+Y forward, +Z up).
static func _bump_stop() -> ConvexPolygonShape3D:
	var floor_z := STROKE - TYRE + 0.005
	var front := Vector2(0.04, floor_z)
	var knee := front + Vector2(1, tan(deg_to_rad(3.5))) * 0.95
	var tip := knee + Vector2(1, tan(deg_to_rad(7.0))) * 0.36
	var rear := Vector2(-front.x, floor_z)
	var back := rear + Vector2(-1, tan(deg_to_rad(25.0))) * 0.18
	var profile := [back, rear, front, knee, tip, Vector2(back.x, tip.y)]
	var points := PackedVector3Array()
	for side in [-0.08, 0.08]:
		for p: Vector2 in profile:
			points.append(Vector3(side, p.x, p.y))
	var hull := ConvexPolygonShape3D.new()
	hull.points = points
	return hull


func _set_frame(axes: Basis) -> void:
	frame = axes
	roller.basis = frame
	# Mounting a mirrored part may have reflected its convex hull. Both wheels
	# need the same upright, forward-facing profile, independent of leg splay.
	if not _skid:
		_skid = _bump_stop()
	$Hub.shape = _skid
	$Hub.basis = frame


func _cylinder(parent: Node3D, r: float, length: float, x: float, tint: Color) -> MeshInstance3D:
	var key := [r, length, tint]
	if not _meshes.has(key):
		var mesh := CylinderMesh.new()
		mesh.top_radius = r
		mesh.bottom_radius = r
		mesh.height = length
		mesh.radial_segments = 24 if r > 0.1 else 12
		mesh.rings = 0
		var paint := StandardMaterial3D.new()
		paint.albedo_color = tint
		paint.roughness = 0.72
		mesh.material = paint
		_meshes[key] = mesh
	var model := MeshInstance3D.new()
	model.mesh = _meshes[key]
	model.rotation.z = PI / 2
	model.position.x = x
	parent.add_child(model)
	return model


func align_axle(place: Transform3D) -> void:
	_set_frame(place.basis.inverse())


func describe(place: Transform3D) -> Dictionary:
	var data := super.describe(place)
	data.center = place * (axle * 0.65)
	data.height = axle.x
	data.turn = (place.basis * Basis(Vector3.BACK, -PI / 2)).get_rotation_quaternion()
	return data


func roll(body: RigidBody3D, turn: float, brake: bool, dt: float) -> void:
	var up := body.global_basis.z
	var hub := global_transform * axle
	var query := PhysicsRayQueryParameters3D.create(hub + up * 0.32, hub - up * TYRE)
	query.exclude = [body.get_rid()]
	var hit := body.get_world_3d().direct_space_state.intersect_ray(query)
	touching = not hit.is_empty() and up.dot(hit.normal) > 0.45
	compression = 0.0
	steering = 0.0
	if touching:
		var normal: Vector3 = hit.normal
		var offset: Vector3 = hit.position - body.global_position
		var velocity := body.linear_velocity + body.angular_velocity.cross(offset - body.global_basis * body.center_of_mass)
		compression = clampf(TYRE - (hub - (hit.position as Vector3)).dot(up), 0.0, STROKE)
		# Spring and damper, with separate tuning for the lightly loaded nose.
		var spring := 43000.0 if nose else 100000.0
		var damper := 3900.0 if nose else 8500.0
		var load_n := maxf(0.0, spring * compression - damper * velocity.dot(normal))
		if nose:
			steering = turn * deg_to_rad(24.0) / (1.0 + velocity.length_squared() / 70.0)
		var forward := body.global_basis.y.slide(normal).normalized().rotated(normal, steering)
		var right := forward.cross(normal)
		var speed := velocity.dot(forward)
		# A rolling tyre resists lateral slip much more strongly than forward motion.
		var lateral := -velocity.dot(right) * (2300.0 if nose else 6200.0)
		var friction := 0.5 if brake else 0.018
		var rolling := -clampf(speed * 1.8, -1.0, 1.0) * friction * load_n
		var grip := (right * lateral + forward * rolling).limit_length(0.78 * load_n)
		body.apply_force(normal * load_n + grip, offset)
		spin = wrapf(spin - speed * dt / TYRE, -PI, PI)
	roller.position = axle + frame.z * compression
	roller.basis = frame * Basis(Vector3.BACK, steering) * Basis(Vector3.RIGHT, spin)
