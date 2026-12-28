class_name Works
extends Settlement
## Industry beside a village: factory halls, a solar tower with its mirrors, a nuclear power plant, or wind turbines.
## Where they stand, and that the ground is level there, comes from the terrain, see core/src/village.cpp.
##
## X points to the entrance, where the road arrives.

enum Kind {FACTORY, SOLAR, NUCLEAR, WIND}

const HUB := 62.0 ## m, height of the axis of a wind turbine.
const TOP := 65.5 ## Where the sunlight of all mirrors meets.
const MIRRORS := Vector2(38.0, 154.0) ## m from the tower: the first and the last ring.
const PUFFS := 70 ## Clouds above each cooling tower.
const COOLING: Array[Vector2] = [Vector2(-50.0, -80.0), Vector2(30.0, -84.0)] ## x, z.
const PYLONS := 4

var kind := Kind.FACTORY

var _entry := {}
var _chance := RandomNumberGenerator.new()
var _rotors: Array[Node3D] = []
var _speed: Array[float] = []
var _mirrors: ShaderMaterial
var _glow: MeshInstance3D
var _steam: Array[GPUParticles3D] = []
var _spots: Array[OmniLight3D] = []
var _red: Array[Vector3] = [] ## Lights that can be seen from far away.
var _top := 0.0 ## Height of the concrete.


## `entry`: from [method IgnTerrainDef.get_works].
func setup(new_world: IgnWorldView, new_body: StringName, entry: Dictionary) -> void:
	_begin(new_world, new_body, entry)
	_entry = entry
	kind = entry["kind"]
	visible_to = 26000.0
	_chance.seed = entry["seed"]


func _ready() -> void:
	super()
	_build_slabs()
	match kind:
		Kind.FACTORY:
			_steps = [_build_factory]
		Kind.SOLAR:
			_steps = [_build_solar, _build_mirrors, _build_wires]
		Kind.NUCLEAR:
			_steps = [_build_nuclear, _build_cooling, _build_fence, _build_wires]
		Kind.WIND:
			_steps = [_build_turbines]
	_steps.append(func() -> void: _add_lights(_red, RED_LIGHT))


func _process(delta: float) -> void:
	super(delta)
	if not visible:
		return
	for k in _rotors.size():
		_rotors[k].rotate_object_local(Vector3.BACK, -delta * _speed[k])
	if _mirrors:
		var to_sun := world.get_direction(&"sun")
		var up := global_basis.y
		var day := smoothstep(0.02, 0.10, to_sun.dot(up))
		_mirrors.set_shader_parameter(&"to_sun", to_sun)
		_mirrors.set_shader_parameter(&"up", up)
		_mirrors.set_shader_parameter(&"target", to_global(Vector3(0.0, TOP, 0.0)))
		_mirrors.set_shader_parameter(&"works", day)
		LOOK.set_shader_parameter(&"sunshine", day)
		_glow.visible = day > 0.01
		(_glow.material_override as StandardMaterial3D).albedo_color = Color(1.0, 0.82, 0.55) * day * 0.9


func shine(dark: float, light: float) -> void:
	for spot in _spots:
		spot.visible = dark > 0.12
		spot.light_energy = 7.0 * smoothstep(0.1, 0.5, dark) * light


# --- Parts

## Level ground: every place has the same height, but the planet is round.
func _at(x: float, z: float, turn := 0.0, y := 0.0) -> Transform3D:
	return Transform3D(Basis(Vector3.UP, deg_to_rad(turn)), Vector3(x, _top + y, z))


func _build_slabs() -> void:
	var slabs: Array = _entry["slabs"]
	for k in slabs.size():
		var room: Rect2 = slabs[k]
		var middle := room.get_center()
		if k == 0:
			_top = get_ground(middle.x, middle.y) + 0.14
		# The road is a little lower than the yard, so that the two do not flicker.
		var y := _top - 0.02 * k
		var box := BoxMesh.new()
		box.size = Vector3(room.size.x, 1.4, room.size.y)
		var mesh := ArrayMesh.new()
		var arrays := box.get_mesh_arrays()
		var places: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var uv := PackedVector2Array()
		var paint := PackedVector2Array()
		var colors := PackedColorArray()
		for p in places:
			uv.append(Vector2(p.x, p.z))
			paint.append(Vector2(11.0, 0.0))
			colors.append(Color(0.50, 0.50, 0.49) if k == 0 else Color(0.30, 0.30, 0.31))
		arrays[Mesh.ARRAY_TEX_UV] = uv
		arrays[Mesh.ARRAY_TEX_UV2] = paint
		arrays[Mesh.ARRAY_COLOR] = colors
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var place := Transform3D(Basis(), Vector3(middle.x, y - 0.7, middle.y))
		# Cleared of snow, as good as it goes.
		_add_group(mesh, [[place, get_colors(_chance)]], LOOK).set_instance_shader_parameter(&"snow", 0.0)
		_add_box(box.size, place)


func _build_factory() -> void:
	_add_one(&"hall", _at(-34.0, -22.0), _chance)
	_add_one(&"office", _at(33.0, -25.0), _chance)
	_add_one(&"silos", _at(-58.0, 32.0), _chance)
	var boxes := []
	for row in 3:
		for k in 5:
			for level in _chance.randi_range(0, 3 if row == 1 else 2):
				boxes.append([_at(-36.0 + k * 7.0 + _chance.randf_range(-0.2, 0.2), 22.0 + row * 5.0, 0.0, level * 2.62), get_colors(_chance)])
	_add_many(&"container", boxes)
	var trucks := []
	for place: Vector3 in [Vector3(-42.0, 0.5, 90.0), Vector3(-31.0, 0.5, 90.0), Vector3(12.0, 5.0, 0.0), Vector3(24.0, 28.0, 60.0), Vector3(30.0, 28.0, 60.0), Vector3(95.0, 1.6, 0.0)]:
		if _chance.randf() < 0.8:
			trucks.append([_at(place.x, place.y, place.z), get_colors(_chance)])
	_add_many(&"truck", trucks)
	_add_lamps([Vector2(8.0, 42.0), Vector2(-20.0, 42.0), Vector2(52.0, 8.0), Vector2(52.0, -8.0), Vector2(-4.0, 4.0)])


func _build_solar() -> void:
	_add_one(&"solar_tower", _at(0.0, 0.0), _chance)
	_add_one(&"generator", _at(-13.0, -12.5), _chance)
	_add_one(&"tank", _at(-17.5, 11.0), _chance)
	_add_one(&"tank", _at(-2.5, 14.0), _chance)
	_add_one(&"cooler", _at(15.0, -13.5), _chance)
	_add_one(&"transformer", _at(20.0, 14.0), _chance)
	_add_lamps([Vector2(25.0, 6.0), Vector2(-25.0, 0.0)])
	_red.append(Vector3(0.0, _top + 74.5, 0.0))
	# The top is so bright that the air around it seems to shine.
	_glow = MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(46.0, 46.0)
	_glow.mesh = quad
	var look := StandardMaterial3D.new()
	look.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	look.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	look.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	look.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	look.no_depth_test = false
	look.proximity_fade_enabled = true
	look.proximity_fade_distance = 9.0
	var soft := GradientTexture2D.new()
	soft.fill = GradientTexture2D.FILL_RADIAL
	soft.fill_from = Vector2(0.5, 0.5)
	soft.fill_to = Vector2(1.0, 0.5)
	soft.gradient = Gradient.new()
	soft.gradient.offsets = PackedFloat32Array([0.0, 0.18, 0.45, 1.0])
	soft.gradient.colors = PackedColorArray([Color(1.0, 1.0, 1.0, 0.85), Color(1.0, 0.95, 0.85, 0.34), Color(1.0, 0.9, 0.75, 0.09), Color(1.0, 0.9, 0.7, 0.0)])
	look.albedo_texture = soft
	_glow.material_override = look
	_glow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_glow.position = Vector3(0.0, _top + TOP, 0.0)
	add_child(_glow)


func _build_mirrors() -> void:
	_mirrors = ShaderMaterial.new()
	_mirrors.shader = preload("res://addons/ignition/shaders/heliostat.gdshader")
	var entries := []
	var far := MIRRORS.x
	var ring := 0
	while far < MIRRORS.y:
		var step := 13.0 + far * 0.022
		var count := int(TAU * far / step)
		for k in count:
			var angle := TAU * (k + 0.5 * (ring % 2)) / count
			var at := Vector2(cos(angle), sin(angle)) * far
			if at.x > 0.0 and absf(at.y) < 10.0:
				continue # Here is the road.
			entries.append([_at(at.x, at.y), get_colors(_chance)])
		far += 12.5 + far * 0.030
		ring += 1
	_add_group(_model(&"mirror"), entries, _mirrors)
	for k in range(0, entries.size(), 90):
		_steps.push_front(_make_solid.bind(entries.slice(k, k + 90)))


## The posts of some mirrors. In a body of their own, which is complete before it enters the world: that is much quicker.
func _make_solid(entries: Array) -> void:
	var post := CylinderShape3D.new()
	post.radius = 0.6
	post.height = 6.6
	var posts := StaticBody3D.new()
	for entry: Array in entries:
		var number := posts.create_shape_owner(posts)
		posts.shape_owner_set_transform(number, (entry[0] as Transform3D).translated_local(Vector3.UP * 3.3))
		posts.shape_owner_add_shape(number, post)
	add_child(posts)


func _build_nuclear() -> void:
	_add_one(&"reactor", _at(-48.0, 14.0), _chance)
	_add_one(&"turbine_hall", _at(22.0, 17.0), _chance)
	_add_one(&"annex", _at(-46.0, 48.0), _chance)
	_add_one(&"office", _at(12.0, 50.0), _chance)
	_add_one(&"stack", _at(-74.0, 34.0), _chance)
	for k in 3:
		_add_one(&"transformer", _at(66.0 + k * 9.0, 52.0, 90.0), _chance)
	_add_many(&"truck", [[_at(45.0, 40.0, 30.0), get_colors(_chance)], [_at(110.0, 1.6), get_colors(_chance)]])
	_add_lamps([Vector2(80.0, 8.0), Vector2(80.0, -8.0), Vector2(40.0, 36.0), Vector2(-24.0, 36.0), Vector2(-24.0, -8.0), Vector2(20.0, -8.0)])
	_red.append(Vector3(-48.0, _top + 37.4, 14.0))
	_red.append(Vector3(-74.0, _top + 48.0, 34.0))


func _build_cooling() -> void:
	for at in COOLING:
		_add_one(&"cooling_tower", _at(at.x, at.y), _chance)
		for k in 4:
			var angle := TAU * (k + 0.5) / 4.0
			_red.append(Vector3(at.x + sin(angle) * 17.0, _top + 62.6, at.y + cos(angle) * 17.0))
		_steam.append(_make_steam(Vector3(at.x, _top + 54.0, at.y)))


func _make_steam(at: Vector3) -> GPUParticles3D:
	var out := GPUParticles3D.new()
	out.amount = PUFFS
	out.lifetime = 34.0
	out.preprocess = 34.0
	out.local_coords = true # It belongs to the place, not to the moving world.
	out.visibility_aabb = AABB(Vector3(-320.0, -10.0, -320.0), Vector3(640.0, 330.0, 640.0))
	var how := ParticleProcessMaterial.new()
	how.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	how.emission_sphere_radius = 10.0
	how.direction = Vector3.UP
	how.spread = 5.0
	how.initial_velocity_min = 4.2
	how.initial_velocity_max = 6.2
	how.damping_min = 0.10
	how.damping_max = 0.14
	how.gravity = get_wind() * 0.24
	how.scale_min = 17.0
	how.scale_max = 26.0
	how.angular_velocity_min = -4.0
	how.angular_velocity_max = 4.0
	Puff.mix(how)
	var grow := CurveTexture.new()
	grow.curve = Curve.new()
	grow.curve.max_value = 4.0
	grow.curve.add_point(Vector2(0.0, 0.9))
	grow.curve.add_point(Vector2(1.0, 3.2))
	how.scale_curve = grow
	var fade := GradientTexture1D.new()
	fade.gradient = Gradient.new()
	fade.gradient.offsets = PackedFloat32Array([0.0, 0.05, 0.35, 1.0])
	fade.gradient.colors = PackedColorArray([Color(0.62, 0.64, 0.67, 0.0), Color(0.62, 0.64, 0.67, 0.55), Color(0.60, 0.62, 0.66, 0.26), Color(0.58, 0.61, 0.66, 0.0)])
	how.color_ramp = fade
	out.process_material = how
	out.draw_pass_1 = Puff.mesh(false)
	out.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	out.position = at
	add_child(out)
	return out


func _build_fence() -> void:
	var room: Rect2 = (_entry["slabs"][0] as Rect2).grow(-1.0)
	var entries := []
	for k in int(room.size.x / 5.0) + 1:
		for z: float in [room.position.y, room.end.y]:
			entries.append([_at(minf(room.position.x + 2.5 + k * 5.0, room.end.x - 2.5), z), Color()])
	for k in int(room.size.y / 5.0) + 1:
		for x: float in [room.position.x, room.end.x]:
			var z := minf(room.position.y + 2.5 + k * 5.0, room.end.y - 2.5)
			if x < 0.0 or absf(z) > 7.5: # The gate.
				entries.append([_at(x, z, 90.0), Color()])
	_add_group(_model(&"barrier"), entries, LOOK)
	for z: float in [room.position.y, room.end.y]:
		_add_box(Vector3(room.size.x, 2.6, 0.12), _at(room.get_center().x, z, 0.0, 1.3))
	_add_box(Vector3(0.12, 2.6, room.size.y), _at(room.position.x, room.get_center().y, 0.0, 1.3))
	for side: Array in [[room.position.y, -7.5], [7.5, room.end.y]]:
		_add_box(Vector3(0.12, 2.6, side[1] - side[0]), _at(room.end.x, (side[0] + side[1]) * 0.5, 0.0, 1.3))


## A power line beside the road, towards the village.
func _build_wires() -> void:
	var from := Vector2(84.0, 44.0)
	var begin := Vector2(float(_entry["size"]) * 0.90, 26.0)
	var stops: Array[Vector2] = []
	if kind == Kind.NUCLEAR:
		stops.append(from)
	for k in PYLONS:
		stops.append(begin + Vector2(62.0 * k, 4.0 * k))
	var places := []
	for k in stops.size():
		var way := stops[mini(k + 1, stops.size() - 1)] - stops[maxi(k - 1, 0)]
		var y := get_ground(stops[k].x, stops[k].y)
		if y < -40.0 or world.get_height_of(to_global(Vector3(stops[k].x, y, stops[k].y))) < 0.5:
			break # Not into the sea.
		places.append([Transform3D(Basis(Vector3.UP, atan2(way.x, way.y)), Vector3(stops[k].x, y, stops[k].y)), Color()])
	if places.size() < 2:
		return
	_add_many(&"pylon", places)
	# The wires hang through.
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in places.size() - 1:
		for hook: Vector3 in [Vector3(-4.4, 14.9, 0.0), Vector3(4.4, 14.9, 0.0), Vector3(-3.2, 19.3, 0.0), Vector3(3.2, 19.3, 0.0)]:
			var a: Vector3 = places[k][0] * hook
			var b: Vector3 = places[k + 1][0] * hook
			var before := a
			for i in range(1, 13):
				var t := i / 12.0
				var next := a.lerp(b, t) + Vector3.DOWN * 2.6 * 4.0 * t * (1.0 - t)
				for side: Vector3 in [Vector3.UP * 0.035, (b - a).cross(Vector3.UP).normalized() * 0.035]:
					for p: Vector3 in [before - side, next - side, next + side, before - side, next + side, before + side]:
						tool.set_normal(Vector3.UP)
						tool.add_vertex(p)
				before = next
	var wires := MeshInstance3D.new()
	wires.mesh = tool.commit()
	var look := StandardMaterial3D.new()
	look.albedo_color = Color(0.08, 0.08, 0.09)
	look.cull_mode = BaseMaterial3D.CULL_DISABLED
	wires.material_override = look
	wires.visibility_range_end = 700.0
	wires.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(wires)


func _build_turbines() -> void:
	var wind := get_wind()
	var masts := []
	var cabins := []
	for at: Vector2 in _entry["masts"]:
		var foot := Vector3(at.x, get_ground(at.x, at.y), at.y)
		if world.get_height_of(to_global(foot)) < 1.0:
			continue
		var colors := get_colors(_chance)
		masts.append([Transform3D(Basis(), foot), colors])
		_add_shape(_solid(_model(&"mast")), Transform3D(Basis(), foot))
		# The rotor looks into the wind.
		var turn := Basis.looking_at(wind, Vector3.UP).rotated(Vector3.UP, _chance.randf_range(-0.06, 0.06))
		var axis := Transform3D(turn, foot + Vector3.UP * HUB)
		cabins.append([axis, colors])
		_add_box(Vector3(3.0, 3.0, 8.4), axis.translated_local(Vector3(0.0, 0.2, -1.6)))
		_red.append(axis * Vector3(0.0, 2.6, -1.5))
		var rotor := MeshInstance3D.new()
		rotor.mesh = _model(&"rotor")
		rotor.material_override = LOOK
		rotor.transform = axis
		rotor.rotate_object_local(Vector3.BACK, _chance.randf() * TAU)
		add_child(rotor)
		_rotors.append(rotor)
		_speed.append(_chance.randf_range(0.95, 1.2))
	if not masts.is_empty():
		_add_group(_model(&"mast"), masts, LOOK)
		_add_group(_model(&"nacelle"), cabins, LOOK)


func _add_many(what: StringName, entries: Array) -> void:
	if entries.is_empty():
		return
	_add_group(_model(what), entries, LOOK)
	var room := _model(what).get_aabb()
	for entry: Array in entries:
		_add_box(room.size, (entry[0] as Transform3D).translated_local(room.get_center()))


func _add_lamps(at: Array[Vector2]) -> void:
	var entries := []
	var places: Array[Vector3] = []
	for one in at:
		entries.append([_at(one.x, one.y), get_colors(_chance)])
		places.append(Vector3(one.x, _top + 8.7, one.y))
		_add_box(Vector3(0.4, 9.0, 0.4), _at(one.x, one.y, 0.0, 4.5))
		if _spots.size() < 3:
			var spot := OmniLight3D.new()
			spot.position = places[-1]
			spot.light_color = Color(1.0, 0.95, 0.85)
			spot.omni_range = 26.0
			spot.omni_attenuation = 1.1
			spot.distance_fade_enabled = true
			spot.distance_fade_begin = 350.0
			spot.distance_fade_length = 100.0
			spot.hide()
			add_child(spot)
			_spots.append(spot)
	_add_group(_model(&"floodlight"), entries, LOOK)
	_add_lights(places)


## How far it is from a place (x, z) to what stands here, m.
static func get_free_radius(entry: Dictionary, here: Vector2) -> float:
	var out := INF
	for room: Rect2 in entry["slabs"]:
		out = minf(out, (here - here.clamp(room.position, room.end)).length() - 1.0)
	for mast: Vector2 in entry["masts"]:
		out = minf(out, here.distance_to(mast) - 6.0)
	match int(entry["kind"]):
		Kind.SOLAR:
			out = minf(out, here.length() - MIRRORS.y - 8.0)
		Kind.NUCLEAR:
			for at in COOLING:
				out = minf(out, here.distance_to(at) - 30.0)
	return out
