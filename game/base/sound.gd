extends Node
## Volumes, music and the small sounds of the menus. Autoload [code]Sound[/code].
##
## Everything that makes a sound names one of these buses.

const MUSIC := &"Music"
const ENGINES := &"Engines"
const EFFECTS := &"Effects"
const INTERFACE := &"Interface"

const BUSES := {MUSIC: "music", ENGINES: "engines", EFFECTS: "effects", INTERFACE: "interface"}
# Paths, not preloaded: the editor reads this script before it imports the sounds of a fresh copy.
const SHORT := {
	&"click": "res://menu/sounds/click.wav",
	&"back": "res://menu/sounds/back.wav",
}
const PIECES := {
	&"title": "res://menu/sounds/title.wav",
	&"space": "res://menu/sounds/space.wav",
}

var _players: Dictionary[StringName, AudioStreamPlayer] = {}
var _piece := &""
var _fade: Tween


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for bus: StringName in BUSES:
		if AudioServer.get_bus_index(bus) < 0:
			AudioServer.add_bus()
			AudioServer.set_bus_name(AudioServer.bus_count - 1, bus)
			AudioServer.set_bus_send(AudioServer.bus_count - 1, &"Master")


func _ready() -> void:
	for sound: StringName in SHORT:
		_add(sound, load(SHORT[sound]), INTERFACE)
	for piece: StringName in PIECES:
		var stream: AudioStreamWAV = load(PIECES[piece])
		stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
		stream.loop_end = int(stream.get_length() * stream.mix_rate)
		_add(piece, stream, MUSIC)
	Settings.changed.connect(func(section: String, _key: String) -> void:
		if section == "sound":
			apply())
	apply()


func _add(sound: StringName, stream: AudioStream, bus: StringName) -> void:
	var player := AudioStreamPlayer.new()
	player.stream = stream
	player.bus = bus
	add_child(player)
	_players[sound] = player


func apply() -> void:
	AudioServer.set_bus_volume_linear(0, _loud("master"))
	for bus: StringName in BUSES:
		AudioServer.set_bus_volume_linear(AudioServer.get_bus_index(bus), _loud(BUSES[bus]))


## What the player sees grows evenly; what he hears then too.
func _loud(key: String) -> float:
	return pow(float(Settings.get_value("sound", key)), 1.7)


func play(sound: StringName) -> void:
	_players[sound].play()


## Fades from one piece to another. Empty: silence.
func play_music(piece: StringName) -> void:
	if piece == _piece:
		return
	if _fade:
		_fade.kill()
	_fade = create_tween().set_parallel()
	if _piece != &"":
		_fade.tween_property(_players[_piece], "volume_linear", 0.0, 2.5)
		_fade.tween_callback(_players[_piece].stop).set_delay(2.6)
	_piece = piece
	if piece != &"":
		_players[piece].volume_linear = 0.0
		_players[piece].play()
		_fade.tween_property(_players[piece], "volume_linear", 1.0, 4.0)


## Stop the world players as well as the music and menu sounds before quitting.
func silence() -> void:
	if _fade:
		_fade.kill()
		_fade = null
	_piece = &""
	for kind in ["AudioStreamPlayer", "AudioStreamPlayer2D", "AudioStreamPlayer3D"]:
		for player in get_tree().root.find_children("*", kind, true, false):
			player.stop()


func _exit_tree() -> void:
	for player: AudioStreamPlayer in _players.values():
		player.stop()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		AudioServer.set_bus_mute(0, Settings.get_value("sound", "mute_in_background"))
	elif what == NOTIFICATION_APPLICATION_FOCUS_IN:
		AudioServer.set_bus_mute(0, false)
