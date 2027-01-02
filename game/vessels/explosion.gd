class_name Explosion
extends Node3D
## A flash, a ball of fire and smoke.

var size := 2.0
var fragments_only := false
var player_impact := false

var _sound: AudioStreamPlayer3D


func _ready() -> void:
	if fragments_only:
		var sparks := _cloud(48, 0.55, Color(1.0, 0.52, 0.12), 22.0, true)
		var material := sparks.process_material as ParticleProcessMaterial
		material.scale_min = 0.03 * size
		material.scale_max = 0.16 * size
		sparks.emitting = true
		get_tree().create_timer(0.8).timeout.connect(queue_free)
		return
	var fire := _cloud(90, 0.9, Color(1.0, 0.42, 0.08, 0.6), 7.0 * size, true)
	var smoke := _cloud(90, 4.5, Color(0.16, 0.15, 0.14, 0.75), 3.5 * size, false)
	var light := OmniLight3D.new()
	light.light_color = Color(1.0, 0.7, 0.35)
	light.omni_range = 50.0 * size
	light.light_energy = 8.0
	add_child(light)
	create_tween().tween_property(light, "light_energy", 0.0, 0.5)
	_sound = AudioStreamPlayer3D.new()
	if player_impact:
		# Zoom moves the camera, not the pilot. Keep the bearing but not the distance loss.
		_sound.stream = preload("res://vessels/sounds/impact.wav")
		_sound.attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED
	else:
		_sound.stream = preload("res://vessels/sounds/boom.wav")
		_sound.unit_size = 60.0
	_sound.bus = Sound.EFFECTS
	_sound.attenuation_filter_cutoff_hz = 20500.0
	add_child(_sound)
	_sound.play()
	fire.emitting = true
	smoke.emitting = true
	get_tree().create_timer(5.0).timeout.connect(queue_free)


func _exit_tree() -> void:
	if _sound:
		_sound.stop()


func _cloud(amount: int, lifetime: float, color: Color, speed: float, glows: bool) -> GPUParticles3D:
	var out := GPUParticles3D.new()
	out.amount = amount
	out.lifetime = lifetime
	out.one_shot = true
	out.explosiveness = 0.95
	var how := ParticleProcessMaterial.new()
	how.direction = Vector3.UP
	how.spread = 180.0
	how.initial_velocity_min = speed * 0.2
	how.initial_velocity_max = speed
	how.damping_min = speed * 0.5
	how.damping_max = speed * 0.9
	how.gravity = Vector3.ZERO
	how.scale_min = 1.5 * size
	how.scale_max = 3.6 * size
	var grow := CurveTexture.new()
	grow.curve = Curve.new()
	grow.curve.add_point(Vector2(0.0, 0.4))
	grow.curve.add_point(Vector2(1.0, 1.8))
	how.scale_curve = grow
	var fade := GradientTexture1D.new()
	fade.gradient = Gradient.new()
	fade.gradient.colors = PackedColorArray([color, Color(color, 0.0)])
	how.color_ramp = fade
	Puff.mix(how)
	out.process_material = how
	out.draw_pass_1 = Puff.mesh(glows)
	add_child(out)
	return out
