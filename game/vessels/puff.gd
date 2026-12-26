class_name Puff
## Clouds for smoke and fire. The pictures come from tools/rocket_parts/puffs.py.

static var _meshes := {}


static func mesh(glows: bool) -> QuadMesh:
	if _meshes.has(glows):
		return _meshes[glows]
	var material := StandardMaterial3D.new()
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_texture = preload("res://vessels/puffs.png")
	material.vertex_color_use_as_albedo = true
	material.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	material.billboard_keep_scale = true
	material.particles_anim_h_frames = 2
	material.particles_anim_v_frames = 2
	material.proximity_fade_enabled = true
	material.proximity_fade_distance = 0.6
	if glows:
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		material.albedo_color = Color(1.6, 1.6, 1.6)
	else:
		material.shading_mode = BaseMaterial3D.SHADING_MODE_PER_VERTEX
		material.backlight_enabled = true
		material.backlight = Color(0.5, 0.5, 0.5)
	var quad := QuadMesh.new()
	quad.material = material
	_meshes[glows] = quad
	return quad


## Every particle gets one of the four clouds, turned at random.
static func mix(how: ParticleProcessMaterial) -> void:
	how.anim_offset_min = 0.0
	how.anim_offset_max = 1.0
	how.angle_min = -180.0
	how.angle_max = 180.0
