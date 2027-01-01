class_name Figure
## Residents as they are seen in the game: with or without space suit, standing and breathing.

const FOLDER := "res://world/residents/"
const Blink := preload("res://world/residents/blink.gd")
const CLIPS: Array[StringName] = [&"idle", &"walk", &"run", &"fall", &"wave", &"cheer", &"look_up", &"brace", &"tumble", &"lie", &"limp", &"limp_idle"]
## Simpler figures for the people who watch a launch, see [Spectators].
const CROWD: Array[String] = ["Nina", "Karl", "Tess", "Omar", "Zoe", "Finn", "Priya", "Theo", "Olga", "Sam", "Ines", "Yuki",
	"Lena", "Hugo", "Amara", "Ben", "Sofia", "Igor", "Mei", "Leo", "Ruth", "Kofi", "Elsa", "Dan", "Aisha", "Paul", "Vera", "Raj", "Judy", "Tom", "Noor", "Max", "Rosa", "Emil"]
## They live in the villages, see [Villagers].
const VILLAGERS: Array[String] = ["Greta", "Jasper", "Lotte", "Gus", "Imani", "Pablo", "Anouk", "Otis", "Wilma", "Samir", "Carmen", "Nils", "Freya", "Toni"]
## So many of the crowd, from the beginning of the list, have a space suit too.
const VOLUNTEERS := 12
## First entry is the original model (no suffix). The others have named alternatives.
const COATS := {
	"Imani": ["buttoned", "fur"], "Lotte": ["fluffy", "short"], "Anouk": ["fluffy", "short"],
}
const FOX_CUTS := ["quilted", "buttoned", "trimmed"]
const HAIR_PREVIEWS := {
	"twins_high": {"who": "Olga", "title": "High twin ponytails"},
	"twins_low": {"who": "Olga", "title": "Low twin ponytails"},
	"rear_braids": {"who": "Ada", "title": "Twin rear braids"},
	"front_braids": {"who": "Ada", "title": "Twin front braids"},
	"front_braids_long": {"who": "Ada", "title": "Long twin front braids"},
	"drape_straight": {"who": "Lin", "title": "Over shoulders · Straight"},
	"drape_waves": {"who": "Lin", "title": "Over shoulders · Waves"},
	"braid_left": {"who": "Ada", "title": "Side braid · Left"},
	"braid_right": {"who": "Ada", "title": "Side braid · Right"},
	"braid_left_long": {"who": "Ada", "title": "Long side braid · Left"},
	"braid_right_long": {"who": "Ada", "title": "Long side braid · Right"},
	"sweep_straight_left": {"who": "Lin", "title": "Side sweep · Straight left"},
	"sweep_straight_right": {"who": "Lin", "title": "Side sweep · Straight right"},
	"sweep_waves_left": {"who": "Lin", "title": "Side sweep · Waves left"},
	"sweep_waves_right": {"who": "Lin", "title": "Side sweep · Waves right"},
	"half_straight": {"who": "Lin", "title": "Half-up · Straight"},
	"half_waves": {"who": "Lin", "title": "Half-up · Waves with ribbon"},
	"half_waves_long": {"who": "Lin", "title": "Half-up · Long ponytail with ribbon"},
	"buns_straight": {"who": "Lin", "title": "Twin buns · Straight"},
	"buns_waves": {"who": "Lin", "title": "Twin buns · Waves"},
}
const FOX_ORIGINAL := {
	"Pippa": "trimmed", "Sakura": "trimmed", "Rin": "trimmed", "Saki": "trimmed",
	"Shiori": "buttoned", "Hana": "buttoned", "Nao": "buttoned", "Sumire": "buttoned",
	"Aoi": "quilted", "Kaede": "quilted", "Hina": "quilted", "Koharu": "quilted",
}
## Animal models. Only foxes can be selected for villages; cats and wolves are preview-only.
const ANIMAL_PREVIEW := {
	"Pippa": "fox", "Shiori": "fox", "Aoi": "fox", "Sakura": "fox",
	"Rowan": "fox", "Haru": "fox",
	"Hana": "fox", "Rin": "fox", "Kaede": "fox", "Hina": "fox",
	"Nao": "fox", "Saki": "fox", "Koharu": "fox", "Sumire": "fox",
	"Mina": "cat", "Kit": "cat",
	"Yara": "wolf", "Bram": "wolf",
}
## Keep existing asset and eye-fit keys stable while using Japanese given names on screen.
const PREVIEW_NAMES := {
	"Pippa": "Akane", "Rowan": "Ren", "Kit": "Kaito", "Yara": "Yuna", "Bram": "Daichi",
}


## `who`: name of a resident, for example "Ada". `is_hurt`: see [Injuries].
## `is_cold`: in a coat, a hat and boots, if he has some.
static func model_path(who: String, needs_suit: bool, is_cold := false, coat := "") -> String:
	var path := FOLDER + who.to_lower() + ("_suit.glb" if needs_suit else ".glb")
	if who in CROWD:
		path = FOLDER + "crowd/" + who.to_lower() + ("_suit.glb" if needs_suit else ".glb")
	elif who in VILLAGERS or who.begins_with("village_f_") or who.begins_with("village_m_"):
		path = get_villager_path(who, is_cold, coat)
	elif who in ANIMAL_PREVIEW:
		path = FOLDER + "%s/%s%s.glb" % [ANIMAL_PREVIEW[who], who.to_lower(), _outfit_suffix(who, is_cold, coat)]
	elif who.begins_with("fox_"):
		path = FOLDER + "fox/" + who + _outfit_suffix(who, is_cold, coat) + ".glb"
	if not needs_suit and not is_cold and coat in HAIR_PREVIEWS and HAIR_PREVIEWS[coat].who == who:
		path = path.get_basename() + "_" + coat + ".glb"
	return path


static func make(who: String, needs_suit: bool, is_hurt := false, is_cold := false, coat := "") -> Node3D:
	var path := model_path(who, needs_suit, is_cold, coat)
	if not ResourceLoader.exists(path):
		who = "Lin"
		path = FOLDER + ("lin_suit.glb" if needs_suit else "lin.glb")
	var out: Node3D = (load(path) as PackedScene).instantiate()
	var player := get_player(out)
	for clip in CLIPS:
		player.get_animation(clip).loop_mode = Animation.LOOP_LINEAR
	player.playback_default_blend_time = 0.18
	var skeleton: Skeleton3D = out.find_child("Skeleton3D")
	if needs_suit:
		_add_helmet(skeleton)
	Blink.fit(skeleton, who)
	_let_hair_swing(skeleton, is_cold)
	if is_cold or who in ANIMAL_PREVIEW or who.begins_with("fox_"):
		Fur.grow_on(out)
	if is_hurt:
		Injuries.put_on(out)
	return out


static func winter_options(who: String) -> Array:
	if who in FOX_ORIGINAL or who.begins_with("fox_f_"):
		return FOX_CUTS
	return COATS.get(who, [""])


static func _outfit_suffix(who: String, cold: bool, coat: String) -> String:
	if not cold:
		return ""
	var original: String = FOX_ORIGINAL.get(who, winter_options(who)[0])
	return "_winter" if coat.is_empty() or coat == original else "_winter_" + coat


static func get_villager_path(who: String, is_cold: bool, coat := "") -> String:
	return FOLDER + "village/" + who.to_lower() + _outfit_suffix(who, is_cold, coat) + ".glb"


# Draw commands use the texture after _draw returns. Keep it alive even when
# seating a volunteer removes the last crew card that held their portrait.
static var _faces: Dictionary[String, Texture2D] = {}


## A portrait, or null if the resident has none.
static func get_face(who: String) -> Texture2D:
	if not _faces.has(who):
		var path := FOLDER + "faces/%s.png" % who.to_lower()
		_faces[who] = load(path) if ResourceLoader.exists(path) else null
	return _faces[who]


static func get_player(figure: Node3D) -> AnimationPlayer:
	return figure.find_child("AnimationPlayer")


## Can nobody breathe on this body? Null: in space.
static func needs_suit(def: IgnBodyDef) -> bool:
	return def == null or def.air == null or not def.air.breathable


## Long hair hangs on bones that follow the head a little late.
static func _let_hair_swing(skeleton: Skeleton3D, is_cold := false) -> void:
	var last := 0
	while skeleton.find_bone("hair%d" % (last + 1)) >= 0:
		last += 1
	if last == 0:
		return
	var springs := SpringBoneSimulator3D.new()
	springs.name = "Hair"
	# Rear hair and shoulder sections move independently on shared body colliders.
	var chains: Array[String] = ["hair"]
	for prefix: String in ["hairR", "lockL", "lockR", "half"]:
		if skeleton.find_bone(prefix + "0") >= 0:
			chains.append(prefix)
	springs.setting_count = chains.size()
	for i in springs.setting_count:
		var prefix := chains[i]
		var front := skeleton.get_bone_parent(skeleton.find_bone(prefix + "0")) == skeleton.find_bone("chest")
		var end_index := 0
		while skeleton.find_bone(prefix + str(end_index + 1)) >= 0:
			end_index += 1
		springs.set_root_bone_name(i, prefix + "0")
		springs.set_end_bone_name(i, prefix + str(end_index))
		springs.set_extend_end_bone(i, true)
		springs.set_end_bone_direction(i, SkeletonModifier3D.BONE_DIRECTION_FROM_PARENT)
		springs.set_end_bone_length(i, 0.12)
		springs.set_stiffness(i, 6.0 if front else 3.6)
		springs.set_drag(i, 0.60 if front else 0.42)
		# The extra links of the full-length upper layer amplify each stride.
		# Keep the ends from curling forward through the loose back.
		if prefix == "half" and end_index > 6:
			springs.set_stiffness(i, 12.0)
			springs.set_drag(i, 0.65)
		springs.set_radius(i, 0.03)
		springs.set_gravity(i, 0.0) # Down is not the same direction everywhere.
		springs.set_enable_all_child_collisions(i, true)
	skeleton.add_child(springs)
	# It stays outside of back, hips and legs, and of a wide skirt, over which it lies.
	var places := [["chest", Vector3(0.0, 0.03, 0.0), 0.10, 0.24], ["hips", Vector3(0.0, 0.03, 0.0), 0.125, 0.30]]
	var over_skirt := false
	var end := 1.0
	for k in last + 1:
		var joint := skeleton.get_bone_global_rest(skeleton.find_bone("hair%d" % k)).origin
		over_skirt = over_skirt or joint.y < 0.55 and absf(joint.z) > 0.23
		end = minf(end, joint.y)
	if over_skirt:
		places.append(["hips", Vector3(0.0, -0.13, 0.0), 0.19, 0.40])
	elif skeleton.find_bone("lockL0") >= 0 or skeleton.find_bone("lockR0") >= 0:
		# Shoulder locks reach past the knees. Centre each capsule down the limb
		# from its joint, allowing for the thickness on either side of the chain.
		for side: String in ["L", "R"]:
			places.append(["thigh" + side, Vector3.DOWN * 0.11, 0.085, 0.36])
			places.append(["shin" + side, Vector3.DOWN * 0.105, 0.075, 0.35])
	elif end < 0.5:
		for side: String in ["L", "R"]:
			places.append(["thigh" + side, Vector3(0.0, 0.10, 0.0), 0.075, 0.26])
	for place: Array in places:
		var body := SpringBoneCollisionCapsule3D.new()
		body.radius = place[2] + (0.06 if is_cold else 0.0) # Over a thick coat.
		body.height = place[3]
		springs.add_child(body)
		body.bone_name = place[0]
		body.position_offset = place[1]


## The hair shall not feel how this node moves: below a flying rocket the whole ground does.
static func ignore_motion_of(figure: Node3D, ground: Node3D) -> void:
	var springs: SpringBoneSimulator3D = figure.find_child("Hair", true, false)
	if springs:
		for i in springs.setting_count:
			springs.set_center_from(i, SpringBoneSimulator3D.CENTER_FROM_NODE)
			springs.set_center_node(i, springs.get_path_to(ground))


## Call it after the figure has been put somewhere else.
static func still_hair(figure: Node3D) -> void:
	var springs: SpringBoneSimulator3D = null if figure == null else figure.find_child("Hair", true, false)
	if springs:
		springs.reset()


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
