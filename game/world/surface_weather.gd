extends RefCounted
## Local visual response only. Terrain and water own their world materials;
## the launch site gets temporary overrides, never edits to shared resources.

const PAVEMENT := preload("res://addons/ignition/shaders/pavement.gdshader")
const SIDE := 33
const MID := 16
const CLEAR := -128.0

var response := Vector4.ZERO
var sheltered := false
var _pavement: Array[Dictionary] = []
var _map: ImageTexture
var _heights: Image
var _frame := Transform3D.IDENTITY
var _anchor := Vector3.ZERO
var _anchor_far := Vector3.ZERO
var _axes := Basis.IDENTITY
var _body := &""
var _next := 0
var _age := 0.0
var _overhangs := false
var _need_map := false
var _spray := false
var _above := false
var _empty := false
var _probe := PhysicsShapeQueryParameters3D.new()
var _history_body := &""
var _history_time := 0.0
var _history_position := Vector3.ZERO
var _history := Vector2.ZERO


func _init() -> void:
	# Conservative bounds for the ray grid, including its scrolling margin.
	var box := BoxShape3D.new()
	box.size = Vector3(40.0, 124.0, 40.0)
	_probe.shape = box
	_probe.collision_mask = 1


func bind_pavement(skin: MeshInstance3D) -> void:
	for i in skin.mesh.get_surface_count():
		var original := skin.get_active_material(i) as StandardMaterial3D
		if not original or (not original.vertex_color_use_as_albedo and not original.resource_path.ends_with("paint_concrete.tres")):
			continue # Do not wet glass, signs, exposed steel or glowing lamps.
		var wet := ShaderMaterial.new()
		wet.shader = PAVEMENT
		wet.set_shader_parameter("paint", original.albedo_color)
		wet.set_shader_parameter("markings", original.vertex_color_use_as_albedo)
		wet.set_shader_parameter("dry_roughness", original.roughness)
		_pavement.append({"skin": skin, "index": i, "dry": skin.get_surface_override_material(i), "wet": wet})


func _has_cover() -> bool:
	return _need_map and not _empty and _map != null


func _cover_uniforms(material: ShaderMaterial) -> void:
	material.set_shader_parameter("has_roof_map", _has_cover())
	if _has_cover():
		material.set_shader_parameter("roof_map", _map)
		material.set_shader_parameter("to_roof", _frame.affine_inverse())


func _apply(world: IgnWorldView, villages: Villages, eye: Vector3) -> void:
	var enabled := response.x > 0.0
	world.set_surface_weather(response, _map if _has_cover() else null, _frame.affine_inverse())
	for entry in _pavement:
		if not is_instance_valid(entry.skin):
			continue
		var skin: MeshInstance3D = entry.skin
		var wet: ShaderMaterial = entry.wet
		var target: Material = wet if enabled else entry.dry
		if skin.get_surface_override_material(entry.index) != target:
			skin.set_surface_override_material(entry.index, target)
		if enabled:
			wet.set_shader_parameter("rain_surface", response)
			_cover_uniforms(wet)
	if is_instance_valid(villages):
		for site: Settlement in villages.near.values() + villages.near_works.values():
			# During scene teardown a settlement can already be outside the tree.
			if not is_instance_valid(site) or not site.is_inside_tree():
				continue
			var distance := eye.distance_to(site.global_position)
			site.set_rain_film(response.x * (1.0 - smoothstep(180.0, 650.0, distance)))
			if site is Village:
				for satellite in site.satellites:
					var local_distance := eye.distance_to(satellite.global_position)
					satellite.set_rain_film(response.x * (1.0 - smoothstep(180.0, 650.0, local_distance)))


func clear(world: IgnWorldView, villages: Villages, particles: ShaderMaterial) -> void:
	if not _need_map and response == Vector4.ZERO:
		return
	var had_cover := _has_cover()
	_need_map = false
	_spray = false
	sheltered = false
	_body = &""
	if particles.shader and had_cover:
		particles.set_shader_parameter("has_roof_map", false)
	if response != Vector4.ZERO:
		response = Vector4.ZERO
		_apply(world, villages, Vector3.ZERO)


# Only the slow surface response is cached. The camera's precipitation, particle
# phase, roofs and sound are still evaluated at their original cadence.
func _film(world: IgnWorldView, ground: Vector3, now: float) -> Vector2:
	var at := world.get_planet_transform().affine_inverse() * ground
	if _history_body != world.get_reference() or now < _history_time or now - _history_time >= 0.1 \
			or at.distance_squared_to(_history_position) > 4.0:
		_history = world.get_surface_weather(ground)
		_history_body = world.get_reference()
		_history_time = now
		_history_position = at
	return _history


func update(world: IgnWorldView, villages: Villages, eye: Vector3, state: Dictionary, high: bool, particles: ShaderMaterial) -> void:
	# Ground is the top of the landscape or the sea. It can be above an eye in a cave.
	var ground := world.get_ground(eye)
	var up := world.get_vertical(eye)
	var clearance := (eye - ground).dot(up)
	var now := world.get_time_seconds()
	var weather := _film(world, ground, now) if clearance < 650.0 else Vector2.ZERO
	var wet := weather.x > 0.003
	if not wet and state.get("precipitation", 0.0) < 0.003:
		clear(world, villages, particles)
		return
	var spray := high and weather.y > 0.003 and absf(clearance) < 18.0
	if spray and not _spray:
		_next = 0 # Fill in the unmeshed terrain and water heights immediately on High.
	_spray = spray
	if _above and clearance <= 24.0:
		_empty = false
		_next = 0
	_above = clearance > 24.0
	_need_map = clearance < 90.0
	if _need_map:
		_follow(world, eye, up, state.cell_position)
	else:
		_body = &""
	sheltered = clearance < -0.35
	if _has_cover():
		var local := _frame.affine_inverse() * eye
		var x := clampi(MID + roundi(local.x), 0, SIDE - 1)
		var z := clampi(MID + roundi(local.z), 0, SIDE - 1)
		sheltered = sheltered or _heights.get_pixel(x, z).r > local.y + 0.15
	if particles.shader:
		_cover_uniforms(particles)
	var next := Vector4.ZERO
	if wet:
		next = Vector4(weather.x, weather.y, fposmod(now, 32.0), 1.0 if high else 0.0)
	if wet or response != next:
		response = next
		_apply(world, villages, eye)


func _follow(world: IgnWorldView, eye: Vector3, up: Vector3, cell: Vector3) -> void:
	# Keep grid samples fixed to the planet across a floating-origin shift. The
	# coarse absolute coordinate detects teleports; the wrapped one is precise.
	var planet := world.get_planet_transform()
	var far := planet.affine_inverse() * eye
	var shift := (cell - _anchor + Vector3.ONE * 16.0).posmod(32.0) - Vector3.ONE * 16.0
	var jump := _body != world.get_reference() or far.distance_squared_to(_anchor_far) > 144.0
	var move := _axes.transposed() * shift
	if jump or absf(move.y) > 8.0 or absf(move.x) > 2.0 or absf(move.z) > 2.0:
		var previous := _heights
		if jump or not _above:
			_empty = false
		if not _empty:
			_heights = Image.create(SIDE, SIDE, false, Image.FORMAT_RF)
			_heights.fill(Color(CLEAR, 0, 0))
		if not jump and absf(move.y) <= 8.0:
			# Scroll by whole metres so walking across a cell boundary does not
			# briefly erase all the roof samples. Only the new edges are empty.
			var slide := Vector2i(roundi(move.x), roundi(move.z))
			if not _empty:
				_heights.blit_rect(previous, Rect2i(0, 0, SIDE, SIDE), -slide)
			shift -= _axes * Vector3(slide.x, 0, slide.y)
		else:
			shift = Vector3.ZERO
			var axis := Vector3.RIGHT if absf(up.x) < 0.9 else Vector3.FORWARD
			var back := axis.cross(up).normalized()
			_axes = planet.basis.transposed() * Basis(up.cross(back), up, back)
		_body = world.get_reference()
		_anchor = cell - shift
		_anchor_far = far - shift
		_overhangs = world.has_overhangs_near(eye, 50.0)
		_next = 0
		_age = 0.0
		if _map and not _empty:
			_map.update(_heights)
	_frame = Transform3D(planet.basis * _axes, eye - planet.basis * shift)


func has_impacts() -> bool:
	return _spray and _has_cover()


func physics(world: IgnWorldView, delta: float) -> void:
	if not _need_map or _body != world.get_reference():
		return
	# Sample from overhead, not from the eye (which might be below a roof).
	# Work outwards from the centre; cap physics work even over complex caves.
	_age += delta
	if _next == SIDE * SIDE:
		if _age < 1.0:
			return
		_next = 0
		_age = 0.0
	var space := world.get_world_3d().direct_space_state
	var up := _frame.basis.y
	if _next == 0 and _above:
		# In low flight the grid can move several metres every tick. A single
		# empty box query rules out all 1089 rays. Never skip natural arches.
		_probe.transform = Transform3D(_frame.basis, _frame.origin + up * 39.0)
		if not _overhangs and space.intersect_shape(_probe, 1).is_empty():
			_empty = true
			_next = SIDE * SIDE
			return
		if _empty:
			_heights.fill(Color(CLEAR, 0, 0))
			_empty = false
	var ray := PhysicsRayQueryParameters3D.create(Vector3.ZERO, Vector3.UP, 1)
	var until := Time.get_ticks_usec() + 650
	while _next < SIDE * SIDE:
		var row := _next / SIDE
		var x := (_next + MID) % SIDE
		var z := MID + ((row + 1) / 2) * (1 if row % 2 == 0 else -1)
		var spot := _frame * Vector3(x - MID, 0.0, z - MID)
		ray.from = spot + up * 100.0
		ray.to = spot - up * 22.0
		var hit := space.intersect_ray(ray)
		var height := CLEAR
		if not hit.is_empty() and (hit.collider is StaticBody3D or hit.collider == world):
			height = (hit.position - spot).dot(up)
		elif _overhangs or (_spray and abs(x - MID) <= 10 and abs(z - MID) <= 10):
			# Explorer views need not have physical terrain cubes loaded.
			height = (world.get_ground(spot) - spot).dot(up)
		_heights.set_pixel(x, z, Color(height, 0, 0))
		_next += 1
		if Time.get_ticks_usec() >= until:
			break
	if not _map:
		_map = ImageTexture.create_from_image(_heights)
	else:
		_map.update(_heights)
