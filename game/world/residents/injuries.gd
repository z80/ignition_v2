class_name Injuries
## What somebody looks like after a crash: a stiff collar, plasters, a black eye, one arm in a cast and a crutch
## for the other one. Fits everybody, because all have the same skeleton. See [method Agency.hurt].

const GROUP := &"injury"
const WHITE := Color(0.93, 0.92, 0.88)
const SKIN := Color(0.86, 0.66, 0.47) ## Of a plaster.

# Joints of the skeleton at rest, m.
const HEAD := Vector3(0.0, 0.97, 0.0)
const CHEST := Vector3(0.0, 0.8, 0.0)
const FOREARM := Vector3(0.265, 0.755, 0.0) ## The left one.


static func put_on(figure: Node3D) -> void:
	var skeleton: Skeleton3D = figure.find_child("Skeleton3D")
	var head := _hold(skeleton, "head")
	# A black eye: around the right one, behind the glasses.
	var bruise := SphereMesh.new()
	bruise.radius = 0.5
	bruise.height = 1.0
	_add(head, bruise, Color(0.22, 0.06, 0.28, 0.85), Vector3(-0.086, 1.205, 0.150) - HEAD, Basis.from_scale(Vector3(0.196, 0.200, 0.084)).rotated(Vector3.UP, -0.38))
	# Plasters: a cross on the cheek, and one on the nose.
	for turn: float in [0.75, -0.75]:
		var out := Vector3(0.50, -0.14, 0.85).normalized()
		_add(head, _strip(0.088, 0.026), SKIN, Vector3(0.120, 1.122, 0.176) - HEAD + out * (0.004 + 0.002 * signf(turn)), Basis.looking_at(-out, Vector3.UP).rotated(out, turn))
	_add(head, _strip(0.074, 0.022), SKIN, Vector3(0.0, 1.176, 0.243) - HEAD, Basis.from_euler(Vector3(-0.1, 0.0, 0.12)))
	# The collar.
	var chest := _hold(skeleton, "chest")
	var collar := CylinderMesh.new()
	collar.top_radius = 0.098
	collar.bottom_radius = 0.106
	collar.height = 0.082
	_add(chest, collar, WHITE, Vector3(0.0, 0.985, 0.0) - CHEST, Basis.from_euler(Vector3(-0.06, 0.0, 0.0)))
	for up: float in [0.036, -0.036]:
		var edge := TorusMesh.new()
		edge.inner_radius = 0.090
		edge.outer_radius = 0.111 if up < 0.0 else 0.104
		_add(chest, edge, Color(0.35, 0.55, 0.78), Vector3(0.0, 0.985 + up, 0.0) - CHEST, Basis.IDENTITY)
	# The arm in plaster.
	var arm := _hold(skeleton, "forearmL")
	var along := Vector3(0.36, 0.625, 0.01) - FOREARM
	var cast := CapsuleMesh.new()
	cast.radius = 0.060
	cast.height = along.length() + 0.10
	_add(arm, cast, WHITE, along * 0.52, Basis(Quaternion(Vector3.UP, along.normalized())))
	# The crutch hangs in the right hand. It stands upright when he stands.
	var hand := _hold(skeleton, "handR")
	var there := _get_pose(skeleton, Figure.get_player(figure).get_animation(&"limp_idle"), "handR")
	var crutch := Node3D.new()
	hand.add_child(crutch)
	crutch.transform = there.affine_inverse() * Transform3D(Basis.from_euler(Vector3(0.0, 0.0, -0.05)), Vector3(there.origin.x - 0.035, 0.0, there.origin.z + 0.02))
	var wood := Color(0.62, 0.43, 0.25)
	for side: float in [-1.0, 1.0]:
		_rod(crutch, Vector3(0.0, 0.26, 0.0), Vector3(0.0, 0.88, side * 0.045), 0.011, wood)
	_rod(crutch, Vector3(0.0, 0.03, 0.0), Vector3(0.0, 0.28, 0.0), 0.014, wood)
	_rod(crutch, Vector3(0.0, 0.0, 0.0), Vector3(0.0, 0.04, 0.0), 0.022, Color(0.12, 0.12, 0.13))
	_rod(crutch, Vector3(0.0, there.origin.y - 0.03, -0.035), Vector3(0.0, there.origin.y - 0.03, 0.035), 0.013, wood)
	_rod(crutch, Vector3(0.0, 0.885, -0.075), Vector3(0.0, 0.885, 0.075), 0.026, Color(0.30, 0.32, 0.36))


static func take_off(figure: Node3D) -> void:
	for thing in figure.find_children("*", "BoneAttachment3D", true, false):
		if thing.is_in_group(GROUP):
			thing.free()


static func _hold(skeleton: Skeleton3D, bone: String) -> BoneAttachment3D:
	var out := BoneAttachment3D.new()
	out.bone_name = bone
	out.add_to_group(GROUP)
	skeleton.add_child(out)
	return out


static func _add(parent: Node3D, mesh: PrimitiveMesh, color: Color, at: Vector3, turn: Basis) -> void:
	var look := StandardMaterial3D.new()
	look.albedo_color = color
	look.roughness = 0.9
	if color.a < 1.0:
		look.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mesh.material = look
	if mesh is SphereMesh or mesh is TorusMesh or mesh is CapsuleMesh or mesh is CylinderMesh:
		mesh.set("radial_segments", 20)
	var part := MeshInstance3D.new()
	part.mesh = mesh
	part.transform = Transform3D(turn, at)
	part.visibility_range_end = 150.0
	part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if color.a >= 1.0 else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(part)


static func _strip(long: float, wide: float) -> BoxMesh:
	var out := BoxMesh.new()
	out.size = Vector3(long, wide, 0.012)
	return out


static func _rod(parent: Node3D, from: Vector3, to: Vector3, radius: float, color: Color) -> void:
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = from.distance_to(to)
	_add(parent, mesh, color, (from + to) * 0.5, Basis(Quaternion(Vector3.UP, (to - from).normalized())))


## Where a bone is at the beginning of a clip, without playing it.
static func _get_pose(skeleton: Skeleton3D, clip: Animation, bone: String) -> Transform3D:
	var out := Transform3D.IDENTITY
	var index := skeleton.find_bone(bone)
	while index >= 0:
		var local := skeleton.get_bone_rest(index)
		for track in clip.get_track_count():
			if String(clip.track_get_path(track).get_concatenated_subnames()) == skeleton.get_bone_name(index):
				match clip.track_get_type(track):
					Animation.TYPE_ROTATION_3D:
						local.basis = Basis(clip.rotation_track_interpolate(track, 0.0))
					Animation.TYPE_POSITION_3D:
						local.origin = clip.position_track_interpolate(track, 0.0)
		out = local * out
		index = skeleton.get_bone_parent(index)
	return out
