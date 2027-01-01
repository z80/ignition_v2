extends Node3D
## Weather audio and the one brief discharge closest to the observer. Lives on
## the world, not the drop mesh: a viewer outside the rain can see the storm.

const WINDOW := float(IgnWorldView.LIGHTNING_WINDOW)
const DURATION := 0.48
const SOUND_SPEED := 343.0 # m/s, constant visual-weather approximation
const BOLT := preload("res://addons/ignition/shaders/lightning.gdshader")

var accelerated := false # The followed vessel can advance a stopped world clock.
var _world: IgnWorldView
var _bolt := MeshInstance3D.new()
var _material := ShaderMaterial.new()
var _pending: Array[Dictionary] = []
var _voices: Array[AudioStreamPlayer3D] = []
var _sources: Array[Vector3] = []
var _next_voice := 0
var _slot := -1
var _strike: Dictionary = {}
var _body := &""
var _previous := 0.0
var _last_eye := Vector3.ZERO
var _flashes := true
var _strength := 0.0


func _ready() -> void:
	_world = get_parent() as IgnWorldView
	_bolt.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_bolt.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_bolt.extra_cull_margin = 100.0
	_bolt.hide()
	_material.shader = BOLT
	_bolt.material_override = _material
	add_child(_bolt)
	Settings.changed.connect(_setting)
	_setting("access", "lightning")


func _setting(section: String, key: String) -> void:
	if section == "access" and key in ["lightning", ""]:
		_flashes = Settings.get_value("access", "lightning")
		if not _flashes:
			_extinguish()


func _extinguish() -> void:
	_bolt.hide()
	if _world.air_effect:
		_world.air_effect.set_storm(_strength, Vector3.ZERO, Vector3.ZERO, 0.0)


func stop() -> void:
	if _body == &"" and _strength == 0.0:
		return
	_body = &""
	_slot = -1
	_strike = {}
	_strength = 0.0
	_pending.clear()
	for player in _voices:
		player.stop()
	_extinguish()


# Recursive midpoint displacement with smaller bends at each scale. The ribbon's
# tangent is shared at joints; its width is projected in the shader, not in pixels here.
func _channel(a: Vector3, b: Vector3, levels: int, rng: RandomNumberGenerator) -> PackedVector3Array:
	var points := PackedVector3Array([a, b])
	for level in levels:
		var split := PackedVector3Array()
		var span := a.distance_to(b) * 0.17 * pow(0.58, level)
		for i in points.size() - 1:
			var bend := Vector3(rng.randf_range(-1.0, 1.0), rng.randf_range(-0.14, 0.14), rng.randf_range(-1.0, 1.0))
			split.append(points[i])
			split.append(points[i].lerp(points[i + 1], 0.5) + bend * span)
		split.append(b)
		points = split
	return points


func _ribbon(mesh: ImmediateMesh, points: PackedVector3Array, start: float, finish: float) -> void:
	# One strip for the whole discharge. Repeat each endpoint so connecting
	# successive branches emits only zero-area triangles, not visible bridges.
	var last := points.size() - 1
	for j in points.size():
		var axis := points[mini(last, j + 1)] - points[maxi(0, j - 1)]
		var power := lerpf(start, finish, float(j) / last)
		mesh.surface_set_normal(axis.normalized())
		mesh.surface_set_uv(Vector2(-1.0, power))
		if j == 0:
			mesh.surface_add_vertex(points[j])
		mesh.surface_add_vertex(points[j])
		mesh.surface_set_uv(Vector2(1.0, power))
		mesh.surface_add_vertex(points[j])
		if j == last:
			mesh.surface_add_vertex(points[j])


func _build(event: Dictionary) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = event.seed
	var height: float = event.height
	var top := Vector3(rng.randf_range(-0.13, 0.13), 1.0, rng.randf_range(-0.13, 0.13)) * height
	var main := _channel(top, Vector3.DOWN * 2.0, 6, rng)
	var mesh := ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	_ribbon(mesh, main, 0.77, 1.0)
	for i in 6:
		var joint := main[rng.randi_range(6, 45)]
		var length := minf(joint.y * 0.72, height * rng.randf_range(0.08, 0.30))
		var offset := Vector3.RIGHT.rotated(Vector3.UP, rng.randf_range(0.0, TAU)) * 0.86 + Vector3.DOWN
		var fork := _channel(joint, joint + offset * length, 4, rng)
		_ribbon(mesh, fork, 0.38, 0.0)
		_ribbon(mesh, _channel(fork[7], fork[7] + offset.rotated(Vector3.UP, 1.4) * length * 0.48, 3, rng), 0.17, 0.0)
	mesh.surface_end()
	_bolt.mesh = mesh


func _flash(planet: Transform3D, eye: Vector3, age: float) -> void:
	var ground: Vector3 = _strike.ground
	var up := ground.normalized()
	var east := Vector3.UP.cross(up).normalized()
	var local := Transform3D(Basis(east, up, east.cross(up)), ground)
	_bolt.global_transform = planet * local
	var distance := eye.distance_to(_bolt.global_position)
	# One bounded rise and decay, never a train of rapid flashes.
	var pulse := smoothstep(0.0, 0.045, age) * (1.0 - smoothstep(0.055, DURATION, age))
	pulse *= (0.55 + 0.45 * float(_strike.strength)) * (1.0 - smoothstep(10000.0, 14000.0, distance))
	pulse *= 1.0 - smoothstep(5000.0, 9000.0, _world.get_height_of(eye))
	var daylight := smoothstep(-6.0, 12.0, _world.get_sun_elevation())
	_material.set_shader_parameter("pulse", pulse * lerpf(0.18, 1.0, daylight))
	_bolt.show()
	if _world.air_effect:
		var source := _bolt.to_global(Vector3.UP * _strike.height * 0.85)
		_world.air_effect.set_storm(_strength, source, _bolt.global_position, pulse * lerpf(0.065, 0.17, daylight))


func _play(event: Dictionary, position: Vector3, distance: float, sheltered: bool) -> void:
	# Reuse at most three voices when different distances make arrivals overlap.
	if _next_voice == _voices.size():
		var voice := AudioStreamPlayer3D.new()
		voice.stream = load("res://world/nature/sounds/thunder.wav")
		voice.bus = Sound.EFFECTS
		voice.attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED
		voice.panning_strength = 0.65
		add_child(voice)
		_voices.append(voice)
		_sources.append(Vector3.ZERO)
	var player := _voices[_next_voice]
	_sources[_next_voice] = event.ground
	_next_voice = (_next_voice + 1) % 3
	var far := smoothstep(500.0, 15500.0, distance)
	player.global_position = position
	player.stream_paused = false
	player.pitch_scale = 0.92 + 0.015 * float(int(event.seed) % 11) - 0.12 * far
	player.volume_db = lerpf(-3.0, -25.0, far) - (6.0 if sheltered else 0.0)
	player.attenuation_filter_cutoff_hz = lerpf(5500.0, 450.0, sqrt(far))
	player.attenuation_filter_db = lerpf(-4.0, -24.0, far)
	player.play()


func _listen(planet: Transform3D, eye: Vector3, now: float, sheltered: bool) -> void:
	for i in _voices.size():
		var player := _voices[i]
		if player.playing or player.stream_paused:
			player.global_position = planet * _sources[i]
			player.stream_paused = now == _previous
	for i in range(_pending.size() - 1, -1, -1):
		var event := _pending[i]
		var position: Vector3 = planet * event.ground
		var distance := eye.distance_to(position)
		# The listener can fly towards or away from a propagating sound front.
		if (now - event.time) * SOUND_SPEED >= distance:
			if distance < 16000.0:
				_play(event, position, distance, sheltered)
			_pending.remove_at(i)
		elif now - event.time > 48.0:
			_pending.remove_at(i)


func update(eye: Vector3, strength: float, sheltered: bool) -> void:
	var now := _world.get_time_seconds()
	var planet := _world.get_planet_transform()
	var at := planet.affine_inverse() * eye
	var body := _world.get_reference()
	# Never replay old thunder on loading, switching worlds, warping or jumping
	# to a distant craft. A stationary clock freezes a live event instead.
	if accelerated or _world.time_warp > 1.0 or _world.get_height_of(eye) >= 10000.0:
		stop()
		return
	if body != _body or now < _previous or now - _previous > 1.0 or at.distance_to(_last_eye) > 1500.0:
		stop()
		_previous = now
		_slot = floori(now / WINDOW) - 1
		_body = body
	_last_eye = at
	var changed := _strength != strength
	_strength = strength
	var slot := floori(now / WINDOW)
	if slot != _slot:
		_slot = slot
		_strike = _world.get_lightning(eye, slot)
	if not _strike.is_empty() and _previous < _strike.time and now >= _strike.time:
		_pending.append(_strike)
		if _flashes and now - _strike.time < DURATION:
			_build(_strike)
			_bolt.show()
	if _bolt.visible and not _strike.is_empty() and now - _strike.time < DURATION:
		_flash(planet, eye, now - _strike.time)
	elif _bolt.visible or changed:
		_extinguish()
	_listen(planet, eye, now, sheltered)
	_previous = now
