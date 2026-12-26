class_name VesselSound
extends Node
## Engine and wind of the vessel of the player.

var vessel: Vessel

var _engine: AudioStreamPlayer
var _wind: AudioStreamPlayer


func _ready() -> void:
	_engine = _player(1.0)
	_wind = _player(3.4)


func _exit_tree() -> void:
	_engine.stop()
	_wind.stop()


func _player(pitch: float) -> AudioStreamPlayer:
	var out := AudioStreamPlayer.new()
	var stream: AudioStreamWAV = preload("res://vessels/rumble.wav")
	stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
	stream.loop_end = int(stream.get_length() * stream.mix_rate)
	out.stream = stream
	out.pitch_scale = pitch
	out.volume_db = -80.0
	add_child(out)
	return out


func _process(delta: float) -> void:
	var engine := 0.0
	var wind := 0.0
	if vessel and is_instance_valid(vessel) and vessel.state != Vessel.State.DESTROYED and not vessel.instruments.is_empty():
		var strong: float = vessel.instruments["thrust"]
		engine = clampf(strong / 60000.0, 0.0, 1.0) * 0.6 + (0.25 if strong > 0.0 else 0.0)
		wind = clampf(vessel.instruments["air_pressure"] / 9000.0, 0.0, 1.0) * 0.5 + clampf(vessel.air_show.heat, 0.0, 1.2) * 0.35
	_adjust(_engine, engine, delta)
	_adjust(_wind, wind, delta)


func _adjust(player: AudioStreamPlayer, loud: float, delta: float) -> void:
	var now := lerpf(db_to_linear(player.volume_db), loud, minf(delta * 7.0, 1.0))
	player.volume_db = linear_to_db(maxf(now, 0.0001))
	if now > 0.002 and not player.playing:
		player.play()
	elif now <= 0.002 and player.playing:
		player.stop()
