class_name AirShow
extends Node3D
## What the air does around a fast vessel: plasma, glowing surfaces, sparks from the heat shield, and
## clouds near the speed of sound. Skin temperature and incoming heat come from the flight core.

const POINTS := 420
const SLICES := 24

var vessel: Vessel
var heat := 0.0 ## 0: nothing, 1: normal return from orbit. Faster ones get hotter.

var _points := PackedVector3Array()
var _plasma: MeshInstance3D
var _light: OmniLight3D
var _clouds: Array[MeshInstance3D] = []
var incandescence: Gradient

# One overlay per physical part. Hinged submeshes share it, but mirrored partners do not.
class PartSkin:
	var models: Array[Node3D]
	var material: ShaderMaterial
	var sparks: GPUParticles3D
	var hot := false
	var picked := false
	var applied := false

	func refresh() -> void:
		if applied == (hot or picked):
			return
		applied = hot or picked
		if applied and not material:
			material = ShaderMaterial.new()
			material.shader = preload("res://vessels/effects/hot_surface.gdshader")
			material.render_priority = 1
		for model: MeshInstance3D in models:
			model.material_overlay = material if applied else null


var _skins: Dictionary[RocketPart, PartSkin] = {}
var _inspected: RocketPart


func _init() -> void:
	top_level = true


func reset_parts() -> void:
	# Mesh ownership changes during staging and docking. Do not clear an overlay
	# already installed by a fragment's new AirShow.
	for skin in _skins.values():
		if skin.sparks:
			skin.sparks.emitting = false
			skin.sparks.queue_free()
		if skin.applied:
			for model: MeshInstance3D in skin.models:
				if is_instance_valid(model) and model.material_overlay == skin.material:
					model.material_overlay = null
	_inspected = null
	_skins.clear()


func register_part(part: RocketPart, models: Array[Node3D]) -> void:
	var skin := PartSkin.new()
	skin.models = models
	_skins[part] = skin


func inspect(part: RocketPart) -> void:
	if part == _inspected:
		return
	if is_instance_valid(_inspected) and _skins.has(_inspected):
		var old := _skins[_inspected]
		old.picked = false
		old.material.set_shader_parameter(&"inspected", false)
		old.refresh()
	_inspected = part if part and _skins.has(part) else null
	if _inspected:
		var skin := _skins[part]
		skin.picked = true
		skin.refresh()
		skin.material.set_shader_parameter(&"inspected", true)


## Use the visible geometry, not physics colliders (disabled on an isolated flying ship).
## Mesh caches the triangle acceleration structure. Transform the ray for moving flaps and spikes.
func pick(start: Vector3, end: Vector3) -> RocketPart:
	var result: RocketPart
	var closest := end
	for part in _skins:
		for model: MeshInstance3D in _skins[part].models:
			if not model.is_visible_in_tree() or not model.mesh:
				continue
			var pose := model.get_global_transform_interpolated() if vessel.state == Vessel.State.TOUCHING else model.global_transform
			var local := pose.affine_inverse()
			var a := local * start
			var b := local * closest
			if model.get_aabb().intersects_segment(a, b) == null:
				continue
			var triangles := model.mesh.generate_triangle_mesh()
			if not triangles:
				continue
			var hit := triangles.intersect_segment(a, b)
			if not hit.is_empty():
				closest = pose * Vector3(hit.position)
				result = part
	return result


## Use the latest actual heat input, not the vessel-wide plasma approximation.
func show_part(part: RocketPart, state: Dictionary, direction: Vector3) -> void:
	if not _skins.has(part):
		return # Retracted gear.
	var skin := _skins[part]
	var celsius: float = state.temperature - 273.15
	var stored := incandescence.sample(clampf(celsius / 1000.0, 0.0, 1.0)) if incandescence else Color.BLACK
	var scorch: float = state.get("scorch", 0.0)
	var flux: float = state.aero_flux if vessel.state != Vessel.State.RESTING and vessel.air_density > 0.0 else 0.0
	var wind := smoothstep(800.0, 30000.0, flux)
	var ablation := smoothstep(3000.0, 48000.0, flux) if part.ablative else 0.0
	skin.hot = stored.v > 0.001 or wind > 0.001 or scorch > 0.001
	skin.refresh()
	if skin.applied:
		skin.material.set_shader_parameter(&"stored_glow", Vector3(stored.r, stored.g, stored.b))
		skin.material.set_shader_parameter(&"wind_glow", wind)
		skin.material.set_shader_parameter(&"flight", direction)
		skin.material.set_shader_parameter(&"scorch", scorch)
		skin.material.set_shader_parameter(&"ablation", ablation)
		if part.ablative:
			skin.material.set_shader_parameter(&"shield_radius", part.radius)
	if ablation > 0.02 and not direction.is_zero_approx():
		if not skin.sparks:
			skin.sparks = _make_sparks(part.radius)
		# The ring stays on the actual shield, even off-axis or on a docked ship.
		var rim := part.global_transform.translated_local(Vector3.UP * part.height * 0.58)
		skin.sparks.global_transform = rim
		var how := skin.sparks.process_material as ParticleProcessMaterial
		how.direction = rim.basis.inverse() * -direction
		skin.sparks.amount_ratio = ablation
		skin.sparks.emitting = true
	elif skin.sparks:
		skin.sparks.emitting = false


## Corners of all visible surfaces, in the axes of the vessel.
func set_shape(faces: PackedVector3Array) -> void:
	_points.clear()
	@warning_ignore("integer_division")
	var step := maxi(faces.size() / POINTS, 1)
	for i in range(0, faces.size(), step):
		_points.append(faces[i])


func _process(delta: float) -> void:
	if vessel == null or vessel.instruments.is_empty() or _points.is_empty():
		return
	var speed: float = vessel.instruments["surface_speed"]
	var density := vessel.air_density
	var usable := vessel.state == Vessel.State.FLYING and density > 0.0 and speed > 50.0
	var wanted := 0.0
	if usable:
		wanted = clampf((sqrt(density) * pow(speed * 0.001, 4.0) * 100.0 - 2.6) / 4.5, 0.0, 1.7)
	heat = move_toward(heat, wanted, delta * 1.5)
	var mach: float = vessel.instruments["mach"]
	var damp := smoothstep(0.05, 0.16, density) if usable and vessel.world.has_sea() else 0.0
	var cloud := exp(-pow((mach - 0.985) / 0.055, 2.0)) * damp
	if heat < 0.01 and cloud < 0.02:
		_hide_all()
		return
	var flight: Vector3 = vessel.instruments["surface_direction"]
	var middle := vessel.global_transform * vessel.center_of_mass
	var side := flight.cross(vessel.global_basis.x if absf(flight.dot(vessel.global_basis.x)) < 0.9 else vessel.global_basis.z).normalized()
	var axes := Basis(side, flight, side.cross(flight))
	var slices := _slice(vessel.global_basis.inverse() * flight)
	_show_plasma(axes, middle, slices)
	_show_clouds(axes, middle, slices, cloud)


## Largest radius for each distance from the front: [front, length, radii].
func _slice(flight: Vector3) -> Array:
	var front := -INF
	var back := INF
	for p in _points:
		var along := (p - vessel.center_of_mass).dot(flight)
		front = maxf(front, along)
		back = minf(back, along)
	var long := maxf(front - back, 0.1)
	var radii := PackedFloat32Array()
	radii.resize(SLICES)
	for p in _points:
		var from_middle := p - vessel.center_of_mass
		var along := from_middle.dot(flight)
		var index := clampi(int((front - along) / long * SLICES), 0, SLICES - 1)
		radii[index] = maxf(radii[index], (from_middle - flight * along).length())
	return [front, long, radii]


func _volume(shader: Shader, priority: int) -> MeshInstance3D:
	var out := MeshInstance3D.new()
	out.mesh = BoxMesh.new()
	out.material_override = ShaderMaterial.new()
	out.material_override.shader = shader
	out.material_override.render_priority = priority
	out.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(out)
	return out


func _place(volume: MeshInstance3D, low: Vector3, high: Vector3) -> void:
	volume.custom_aabb = AABB(low, high - low)
	volume.material_override.set_shader_parameter("box_low", low)
	volume.material_override.set_shader_parameter("box_high", high)
	volume.material_override.set_shader_parameter("moment", fmod(vessel.core.get_time(), 1000.0))


func _show_plasma(axes: Basis, middle: Vector3, slices: Array) -> void:
	if heat < 0.01:
		if _plasma:
			_plasma.hide()
			_light.hide()
		return
	if _plasma == null:
		_plasma = _volume(preload("res://vessels/effects/plasma.gdshader"), 4)
		_light = OmniLight3D.new()
		_light.light_color = Color(1.0, 0.5, 0.22)
		_light.omni_range = 14.0
		add_child(_light)
	# The front part decides, not a tail far behind.
	var radii: PackedFloat32Array = slices[2]
	var wide := 0.2
	for k in SLICES:
		if k * slices[1] / SLICES < 2.5:
			wide = maxf(wide, radii[k])
	var front: Vector3 = middle + axes.y * float(slices[0])
	_plasma.global_transform = Transform3D(axes, front)
	var wake := wide * (8.0 + 16.0 * minf(heat, 1.4))
	var out := wide * (1.4 + 0.1 * wake / wide) * 1.5
	_place(_plasma, Vector3(-out, -wake, -out), Vector3(out, wide * 0.3, out))
	_plasma.material_override.set_shader_parameter("wide", wide)
	_plasma.material_override.set_shader_parameter("heat", heat)
	_plasma.show()
	_light.global_position = front + axes.y * wide * 0.8
	_light.light_energy = 1.6 * heat * randf_range(0.85, 1.15)
	_light.show()


## Shield-local cosmetic particles, never emitted from a generic plasma bow.
func _make_sparks(radius: float) -> GPUParticles3D:
	var sparks := GPUParticles3D.new()
	sparks.emitting = false
	sparks.amount = 260
	sparks.lifetime = 0.4
	sparks.local_coords = true
	sparks.transform_align = GPUParticles3D.TRANSFORM_ALIGN_Y_TO_VELOCITY
	sparks.visibility_aabb = AABB(Vector3.ONE * -32, Vector3.ONE * 64)
	var how := ParticleProcessMaterial.new()
	how.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
	how.emission_ring_axis = Vector3.UP
	how.emission_ring_height = radius * 0.07
	how.emission_ring_radius = radius * 0.98
	how.emission_ring_inner_radius = radius * 0.82
	how.direction = Vector3.DOWN
	how.spread = 9.0
	how.initial_velocity_min = 25.0
	how.initial_velocity_max = 70.0
	how.gravity = Vector3.ZERO
	how.turbulence_enabled = true
	how.turbulence_noise_strength = 3.0
	how.turbulence_noise_scale = 2.0
	how.scale_min = 0.4
	how.scale_max = 1.6
	var fade := GradientTexture1D.new()
	fade.gradient = Gradient.new()
	fade.gradient.offsets = PackedFloat32Array([0.0, 0.3, 1.0])
	fade.gradient.colors = PackedColorArray([Color(1.0, 0.75, 0.4), Color(1.0, 0.4, 0.1), Color(0.5, 0.06, 0.0, 0.0)])
	how.color_ramp = fade
	sparks.process_material = how
	var streak := BoxMesh.new()
	streak.size = Vector3(0.012, 0.26, 0.012)
	var glow := StandardMaterial3D.new()
	glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	glow.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glow.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	glow.vertex_color_use_as_albedo = true
	glow.albedo_color = Color(1.4, 1.4, 1.4)
	glow.render_priority = 5
	glow.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_ALPHA # No beams in front of the lens.
	glow.distance_fade_min_distance = 2.5
	glow.distance_fade_max_distance = 7.0
	streak.material = glow
	sparks.draw_pass_1 = streak
	add_child(sparks)
	return sparks


func _show_clouds(axes: Basis, middle: Vector3, slices: Array, strength: float) -> void:
	var used := 0
	if strength >= 0.02:
		var light := vessel.world.get_sunlight() * 0.24 + vessel.world.get_skylight() * 0.5
		var radii: PackedFloat32Array = slices[2]
		var widest := 0.0 # Of the shoulder before.
		for k in SLICES - 1:
			# Where the outline stops getting wider.
			if radii[k] < maxf(widest * 1.25, 0.4) or radii[k + 1] > radii[k] * 1.03 or used >= 3:
				continue
			var first := widest == 0.0
			widest = radii[k]
			if used == _clouds.size():
				_clouds.append(_volume(preload("res://vessels/effects/vapour.gdshader"), 3))
			var cloud := _clouds[used]
			used += 1
			var wide := radii[k] if first else radii[k] * 0.7 # Fins fill only a part of the circle.
			var back := wide * 1.7
			var out := wide * 3.0
			cloud.global_transform = Transform3D(axes, middle + axes.y * (slices[0] - (k + 1.0) * slices[1] / SLICES))
			_place(cloud, Vector3(-out, -back, -out), Vector3(out, 0.05, out))
			cloud.material_override.set_shader_parameter("wide", wide)
			cloud.material_override.set_shader_parameter("strength", strength if first else strength * 0.45)
			cloud.material_override.set_shader_parameter("light_color", Vector3(light.r, light.g, light.b))
			cloud.show()
	for k in range(used, _clouds.size()):
		_clouds[k].hide()


func _hide_all() -> void:
	if _plasma and _plasma.visible:
		_plasma.hide()
		_light.hide()
	for cloud in _clouds:
		cloud.hide()
