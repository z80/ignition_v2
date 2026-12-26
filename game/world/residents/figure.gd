class_name Figure
## Residents as they are seen in the game: with or without space suit, standing and breathing.

const FOLDER := "res://world/residents/"
const CLIPS: Array[StringName] = [&"idle", &"walk", &"run", &"fall"]


## `who`: name of a resident, for example "Ada".
static func make(who: String, needs_suit: bool) -> Node3D:
	var path := FOLDER + who.to_lower() + ("_suit.glb" if needs_suit else ".glb")
	if not ResourceLoader.exists(path):
		path = FOLDER + ("lin_suit.glb" if needs_suit else "lin.glb")
	var out: Node3D = (load(path) as PackedScene).instantiate()
	var player := get_player(out)
	for clip in CLIPS:
		player.get_animation(clip).loop_mode = Animation.LOOP_LINEAR
	player.playback_default_blend_time = 0.18
	if needs_suit:
		_add_helmet(out.find_child("Skeleton3D"))
	return out


static func get_player(figure: Node3D) -> AnimationPlayer:
	return figure.find_child("AnimationPlayer")


## Can nobody breathe on this body? Null: in space.
static func needs_suit(def: IgnBodyDef) -> bool:
	return def == null or def.air == null or not def.air.breathable


## A glass bubble, so the face stays visible.
static func _add_helmet(skeleton: Skeleton3D) -> void:
	var glass := StandardMaterial3D.new()
	glass.albedo_color = Color(0.75, 0.88, 1.0, 0.05)
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glass.roughness = 0.03
	glass.metallic_specular = 0.8
	glass.rim_enabled = true
	glass.rim = 0.6
	var bubble := SphereMesh.new()
	bubble.radius = 0.33
	bubble.height = 0.66
	bubble.material = glass
	var ring := TorusMesh.new()
	ring.inner_radius = 0.135
	ring.outer_radius = 0.19
	ring.material = StandardMaterial3D.new()
	ring.material.albedo_color = Color(0.85, 0.87, 0.9)
	ring.material.metallic = 0.6
	ring.material.roughness = 0.35
	var head := BoneAttachment3D.new()
	head.bone_name = "head"
	skeleton.add_child(head)
	var parts := {bubble: Vector3(0.0, 0.27, 0.01), ring: Vector3(0.0, -0.005, 0.0)}
	for mesh: Mesh in parts:
		var part := MeshInstance3D.new()
		part.mesh = mesh
		part.position = parts[mesh]
		part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		head.add_child(part)
