class_name VesselSound
extends Node
## Engine and wind of the vessel of the player.

var vessel: Vessel

var _engine: AudioStreamPlayer
var _prop: AudioStreamPlayer
var _wind: AudioStreamPlayer
var _separate: AudioStreamPlayer
var _dock: AudioStreamPlayer
var _gas: AudioStreamPlayer


func _ready() -> void:
	_engine = _player(1.0, Sound.ENGINES)
	_prop = _player(1.0, Sound.ENGINES, _propeller_loop())
	_wind = _player(1.0, Sound.EFFECTS, preload("res://vessels/sounds/wind.wav"))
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
	_prop.stop()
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


## One seamless revolution cycle with an engine fundamental and three blade passes.
func _propeller_loop() -> AudioStreamWAV:
	var sample := AudioStreamWAV.new()
	sample.mix_rate = 24000
	sample.format = AudioStreamWAV.FORMAT_16_BITS
	var data := PackedByteArray()
	data.resize(1200)
	for i in 600:
		var a := TAU * i / 600.0
		var motor := 0.22 * sin(a) + 0.23 * sin(2 * a) + 0.08 * sin(4 * a)
		var blades := 0.25 * sin(3 * a) + 0.12 * sin(6 * a) + 0.05 * sin(9 * a)
		data.encode_s16(i * 2, roundi((motor + blades) * 28000))
	sample.data = data
	return sample


func _process(delta: float) -> void:
	var engine := 0.0
	var prop := 0.0
	var wind := 0.0
	if vessel and is_instance_valid(vessel) and vessel.state != Vessel.State.DESTROYED and not vessel.instruments.is_empty():
		var strong: float = vessel.instruments["rocket_thrust"]
		var jet: float = vessel.instruments.jet_thrust
		if vessel.instruments["thrust"] > strong + jet + 0.01:
			prop = 0.05 + vessel.core.throttle * 0.15
			_prop.pitch_scale = lerpf(_prop.pitch_scale, 0.43 + vessel.core.throttle * 0.57, minf(delta * 4, 1))
		engine = clampf(strong / 60000.0, 0.0, 1.0) * 0.6 + (0.25 if strong > 0.0 else 0.0)
		_engine.pitch_scale = 1.0
		if jet > 0.0:
			engine = maxf(engine, 0.14 + 0.4 * vessel.core.throttle + (0.22 if vessel.instruments.reheat else 0.0))
			_engine.pitch_scale = 1.25 + 1.1 * vessel.core.throttle
		wind = clampf(vessel.instruments["air_pressure"] / 9000.0, 0.0, 1.0) * 0.5 + clampf(vessel.air_show.heat, 0.0, 1.2) * 0.35
	var gas := 0.0
	if vessel and is_instance_valid(vessel) and vessel.core.uses_gas and vessel.state != Vessel.State.DESTROYED:
		for part in vessel.get_children():
			if part is RocketPart:
				for open: float in vessel.core.get_part_state(part.name).get("jets", PackedFloat32Array()):
					gas += open
	_adjust(_gas, clampf(gas * 0.12, 0.0, 0.45), delta * 2.0)
	_adjust(_engine, engine, delta)
	_adjust(_prop, prop, delta)
	_adjust(_wind, wind, delta)


func _adjust(player: AudioStreamPlayer, loud: float, delta: float) -> void:
	var now := lerpf(db_to_linear(player.volume_db), loud, minf(delta * 7.0, 1.0))
	player.volume_db = linear_to_db(maxf(now, 0.0001))
	if now > 0.002 and not player.playing:
		player.play()
	elif now <= 0.002 and player.playing:
		player.stop()
