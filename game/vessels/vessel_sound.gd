class_name VesselSound
extends Node
## Engine and wind of the vessel of the player.

var vessel: Vessel

var _engine: AudioStreamPlayer
var _wind: AudioStreamPlayer
var _separate: AudioStreamPlayer
var _dock: AudioStreamPlayer
var _gas: AudioStreamPlayer


func _ready() -> void:
	_engine = _player(1.0, Sound.ENGINES)
	_wind = _player(3.4, Sound.EFFECTS)
	_separate = AudioStreamPlayer.new()
	_separate.stream = preload("res://vessels/sounds/separate.wav")
	_separate.bus = Sound.EFFECTS
	add_child(_separate)
	_dock = AudioStreamPlayer.new()
	_dock.stream = preload("res://vessels/sounds/dock.wav")
	_dock.bus = Sound.EFFECTS
	add_child(_dock)
	_gas = _player(1.0, Sound.EFFECTS, preload("res://vessels/sounds/gas.wav"))


func _exit_tree() -> void:
	_engine.stop()
	_wind.stop()
	_separate.stop()
	_dock.stop()
	_gas.stop()


## Two ships have become one.
func dock() -> void:
	_dock.play()


## A part of the vessel falls off.
func separate() -> void:
	_separate.play()


func _player(pitch: float, bus: StringName, stream: AudioStreamWAV = preload("res://vessels/rumble.wav")) -> AudioStreamPlayer:
	var out := AudioStreamPlayer.new()
	stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
	stream.loop_end = int(stream.get_length() * stream.mix_rate)
	out.stream = stream
	out.bus = bus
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
	var gas := 0.0
	if vessel and is_instance_valid(vessel) and vessel.core.uses_gas and vessel.state != Vessel.State.DESTROYED:
		for part in vessel.get_children():
			if part is RocketPart:
				for open: float in vessel.core.get_part_state(part.name).get("jets", PackedFloat32Array()):
					gas += open
	_adjust(_gas, clampf(gas * 0.12, 0.0, 0.45), delta * 2.0)
	_adjust(_engine, engine, delta)
	_adjust(_wind, wind, delta)


func _adjust(player: AudioStreamPlayer, loud: float, delta: float) -> void:
	var now := lerpf(db_to_linear(player.volume_db), loud, minf(delta * 7.0, 1.0))
	player.volume_db = linear_to_db(maxf(now, 0.0001))
	if now > 0.002 and not player.playing:
		player.play()
	elif now <= 0.002 and player.playing:
		player.stop()
