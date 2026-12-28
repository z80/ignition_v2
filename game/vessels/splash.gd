class_name Splash
extends Node3D
## Something has fallen into the sea: a column of white water, a ring of spray around it, and foam that stays for a while.
## Its Y axis is up.

const LASTS := 7.0 ## s

var size := 1.0 ## 0.5: a stone. 7: a rocket at full speed.
var volume := 0.0 ## dB
var high := 1.0 ## Less: the water flies sideways and not up.

var _sound := AudioStreamPlayer3D.new()


func _ready() -> void:
	var fast := 14.0 * sqrt(size) * high # m/s: a column of 10 m for each unit of size.
	_cloud(220, 1.5 + 0.45 * size, 5.0, fast, 0.25, 0.75, 0.5)
	_cloud(260, 1.2 + 0.3 * size, 42.0, fast * 0.55, 0.5, 0.13, 0.55)
	# Foam lies on the water.
	var foam := _cloud(70, LASTS - 0.5, 90.0, 2.0 * size, 0.5, 1.5, 0.22)
	foam.position.y = 0.25
	foam.draw_pass_1 = _get_flat_mesh()
	var how: ParticleProcessMaterial = foam.process_material
	how.flatness = 1.0
	how.gravity = Vector3.ZERO
	how.damping_min = 1.0 * size
	how.damping_max = 2.2 * size
	_sound.stream = preload("res://vessels/sounds/splash.wav")
	_sound.bus = Sound.EFFECTS
	_sound.volume_db = volume
	_sound.unit_size = 14.0 + 7.0 * size
	_sound.pitch_scale = clampf(1.5 - 0.12 * size, 0.7, 1.5)
	_sound.attenuation_filter_cutoff_hz = 20500.0
	add_child(_sound)
	_sound.play()
	get_tree().create_timer(LASTS).timeout.connect(queue_free)


func _exit_tree() -> void:
	_sound.stop()


static var _flat: QuadMesh


static func _get_flat_mesh() -> QuadMesh:
	if _flat == null:
		_flat = QuadMesh.new()
		_flat.orientation = PlaneMesh.FACE_Y
		var material: StandardMaterial3D = (Puff.mesh(false).material as StandardMaterial3D).duplicate()
		material.billboard_mode = BaseMaterial3D.BILLBOARD_DISABLED
		material.proximity_fade_enabled = false
		material.cull_mode = BaseMaterial3D.CULL_DISABLED
		_flat.material = material
	return _flat


func _cloud(amount: int, lifetime: float, spread: float, speed: float, wide: float, thick: float, cover: float) -> GPUParticles3D:
	var out := GPUParticles3D.new()
	out.amount = amount
	out.lifetime = lifetime
	out.one_shot = true
	out.explosiveness = 0.93
	out.visibility_aabb = AABB(Vector3.ONE * -60.0, Vector3.ONE * 120.0)
	var how := ParticleProcessMaterial.new()
	how.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
	how.emission_ring_axis = Vector3.UP
	how.emission_ring_radius = wide * size
	how.emission_ring_height = 0.2
	how.direction = Vector3.UP if spread < 80.0 else Vector3.RIGHT
	how.spread = spread if spread < 80.0 else 180.0
	how.initial_velocity_min = speed * 0.3
	how.initial_velocity_max = speed
	how.gravity = global_basis.y * -9.81
	how.scale_min = thick * size * 0.7
	how.scale_max = thick * size * 1.7
	Puff.mix(how)
	var grow := CurveTexture.new()
	grow.curve = Curve.new()
	grow.curve.add_point(Vector2(0.0, 0.5))
	grow.curve.add_point(Vector2(1.0, 1.7))
	how.scale_curve = grow
	var fade := GradientTexture1D.new()
	fade.gradient = Gradient.new()
	fade.gradient.offsets = PackedFloat32Array([0.0, 0.06, 0.55, 1.0])
	fade.gradient.colors = PackedColorArray([Color(0.92, 0.96, 1.0, 0.0), Color(0.92, 0.96, 1.0, cover), Color(0.88, 0.94, 0.98, cover * 0.7), Color(0.85, 0.92, 0.97, 0.0)])
	how.color_ramp = fade
	out.process_material = how
	out.draw_pass_1 = Puff.mesh(false)
	add_child(out)
	out.emitting = true
	return out
