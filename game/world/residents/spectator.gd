class_name Spectator
extends Node3D
## One of the people of a [Crowd]: walks about, watches rockets, and is blown away if he stands too close.
## Lives in the coordinates of that place: Y is up, the launch pad or the middle of the village is the origin.

const WALK := 1.15 ## m/s
const RUN := 3.4
const SOOT_LASTS := 90.0 ## s
const Glow := preload("res://world/residents/glow.gd")

var who := ""
var resident_id := "" ## Stable village catalogue ID, independent of local names.
var home_cluster := -1 ## Index within a clustered settlement. Not changed by ship gatherings.
var given_name := "" ## Set by Villagers only. Never used to look up a model or crew member.
var crowd: Crowd
var stand: Vector3 ## Where he likes to watch from.
var group: Vector3 ## The middle of those with whom he came.
var haunt := Vector3.INF ## Something around which he always walks, if he has nothing else to do.
var tumble: Tumble
var soot := 0.0 ## 0 to 1
var is_hurt := false:
	set(value):
		if value != is_hurt:
			is_hurt = value
			if value:
				Injuries.put_on(_figure)
			else:
				Injuries.take_off(_figure)

var glows := false: ## After too much radiation: everybody else keeps away from him.
	set(value):
		if value != glows:
			glows = value
			if value:
				Glow.put_on(_figure)
			else:
				Glow.take_off(_figure)

var _figure: Node3D
var _appearance := "" ## A different model does not change who speaks, walks or reacts.
var _wears_winter := false
var _coat := ""
var _clips: AnimationPlayer
var _skin: MeshInstance3D
var _dirt: StandardMaterial3D
var _route: Array[Vector3] = [] ## The corners of his way that are still ahead.
var _is_going := false
var _blocked := 0.0 ## s for which he has walked without getting anywhere.
var _rest := 0.0 ## s until he tries again.
var _wait := 0.0 ## s until he thinks of something new.
var _mood := &"idle"
var _facing := Vector3.BACK
var _steady := 1.0 ## How much wind he can stand, compared to others.
var _pushed := Vector3.ZERO
var _joy := 0.0 ## s of cheering left.
var _dizzy := 0.0
var _greeted := 0.0
var _reply_left := 0.0
var _listener: Walker
var _is_shy := false
var greets := false ## Waves at the player, not at a rocket.
var _waves := false ## Or cheers.
var _wave_is_new := false ## Also when the arm is still up from the last one.
var _applause := 0 ## Counts the rounds of it during a launch.
var _own := RandomNumberGenerator.new()


func setup(new_who: String, new_crowd: Crowd, number: int, suited := false, winter := false, coat := "") -> void:
	who = new_who
	name = who
	crowd = new_crowd
	_own.seed = 77 + number * 13
	_steady = _own.randf_range(0.85, 1.2)
	_put_on(winter, suited, coat)
	position = _find_way()
	_facing = _to_sight()
	_wait = _own.randf_range(0.0, 6.0)
	_play(&"idle")
	_clips.advance(_own.randf() * 3.0)


func _put_on(is_cold: bool, suited := false, coat := "", appearance := "") -> void:
	_wears_winter = is_cold
	_coat = coat
	_appearance = appearance
	_figure = Figure.make(who if appearance.is_empty() else appearance, suited, false, is_cold, coat)
	add_child(_figure)
	Figure.ignore_motion_of(_figure, crowd)
	_clips = Figure.get_player(_figure)
	_skin = _figure.find_children("*", "MeshInstance3D", true, false)[0]
	_skin.visibility_range_end = 900.0
	_dirt = null


## Other clothes, for another climate.
func dress(is_cold: bool, coat := "", appearance := "") -> void:
	if is_cold == _wears_winter and coat == _coat and appearance == _appearance:
		return
	var clip := _clips.current_animation
	var progress := _clips.current_animation_position / _clips.current_animation_length if _clips.is_playing() else 0.0
	var tempo := _clips.speed_scale
	_figure.free()
	_put_on(is_cold, false, coat, appearance)
	if is_hurt:
		Injuries.put_on(_figure)
	if glows:
		Glow.put_on(_figure)
	_play(clip if not clip.is_empty() else &"idle", tempo)
	_clips.advance(progress * _clips.current_animation_length)


func go_to_stand() -> void:
	end_reply()
	position = stand
	position.y = crowd.get_ground(position)
	_is_going = false
	_wait = _own.randf_range(0.0, 3.0)
	_facing = _to_sight()
	basis = Basis.looking_at(-_facing, Vector3.UP)
	Figure.still_hair(_figure)


## Whom the player has just been.
func take_place(place: Vector3) -> void:
	end_reply()
	position = place
	tumble = null
	_is_going = false
	_wait = 5.0
	Figure.still_hair(_figure)


func can_talk() -> bool:
	return is_visible_in_tree() and tumble == null and _dizzy <= 0.0 and _clips.current_animation != &"brace"


## An explicit greeting interrupts the walk without discarding its route or current goal.
func talk_to(listener: Walker) -> void:
	if not can_talk():
		return
	_listener = listener
	_reply_left = crowd.balloon_seconds
	_greeted = _own.randf_range(crowd.wave_pause.x, crowd.wave_pause.y)
	crowd.somebody_waves(self, true)
	_play(&"wave")


func end_reply() -> void:
	if _listener != null:
		crowd.stop_speaking(self)
	_listener = null
	_reply_left = 0.0


func update_reply(delta: float) -> bool:
	if _listener == null:
		return false
	_reply_left -= delta
	if _reply_left <= 0.0 or not _listener.is_active() or not is_visible_in_tree():
		end_reply()
		return false
	var direction := to_local(_listener.global_position)
	direction.y = 0.0
	if direction.length_squared() > 0.0001:
		var turn := Basis.looking_at(-direction.normalized(), Vector3.UP)
		basis = basis.orthonormalized().slerp(basis * turn, 1.0 - exp(-9.0 * delta))
	_play(&"wave")
	return true


## Coarse route progress for a distant villager. No animation, speech or crowd physics.
func travel_distant(delta: float) -> void:
	if tumble != null or crowd.event == Crowd.Event.LAUNCH:
		return
	_wait -= delta
	var gathering := crowd.event == Crowd.Event.WAITS or crowd.event == Crowd.Event.READY
	if gathering and (not _is_going or _route.is_empty() or _route[-1] != stand):
		if Vector2(position.x - stand.x, position.z - stand.z).length() < 2.5:
			return
		_route = crowd.find_route(position, stand)
		_is_going = not _route.is_empty()
	elif not _is_going and _wait <= 0.0:
		_route = crowd.find_route(position, _find_way())
		_is_going = not _route.is_empty()
		_wait = _own.randf_range(4.0, 14.0)
	if _is_going:
		var ahead := _follow_route()
		if ahead.is_zero_approx():
			_is_going = false
			_wait = _own.randf_range(4.0, 14.0)
		else:
			position = crowd.keep_out(position + ahead * delta * (RUN if gathering else WALK))
			position.y = crowd.get_ground(position)


func live(delta: float) -> void:
	_fade(delta)
	var here := to_parent_place(position)
	var wind := crowd.get_wind(here)
	if tumble:
		_roll(delta, wind)
		return
	var strength := wind.length() / _steady
	if strength > Tumble.LIFTS_OFF:
		blow_away(wind * 0.25 + Vector3.UP * 2.0)
		return
	if strength > 4.5:
		end_reply()
	elif update_reply(delta):
		return
	_dizzy -= delta
	_joy -= delta
	_greeted -= delta
	var step := Vector3.ZERO
	var clip := &"idle"
	var tempo := 1.0
	if strength > 4.5:
		# Leans against it, and is pushed back.
		_facing = -wind.normalized()
		clip = &"brace"
		tempo = 0.5 + strength * 0.08
		if strength > 10.0:
			_pushed = _pushed.lerp(wind.normalized() * (strength - 9.0) * 0.45, 1.0 - exp(-3.0 * delta))
		_joy = 3.0
	else:
		_pushed = _pushed.lerp(Vector3.ZERO, 1.0 - exp(-4.0 * delta))
		step = _think(delta)
		if step.length() > 0.1:
			_facing = step.normalized()
			clip = &"run" if step.length() > 2.2 else &"walk"
			tempo = step.length() / (3.2 if clip == &"run" else 1.05)
			if is_hurt:
				clip = &"limp"
				tempo = 1.0
				step = step.limit_length(0.75)
		else:
			clip = &"limp_idle" if is_hurt and _mood == &"idle" else _mood
	var wanted_speed := step.length()
	step += _pushed + crowd.keep_apart(self)
	if step != Vector3.ZERO:
		var before := position
		position = crowd.keep_out(before + step * delta)
		if position != before + step * delta and not crowd.keep_out(position).is_equal_approx(position):
			position = before # Between two things there is no room: he stays where he is instead of trembling.
		var moved := Vector2(position.x - before.x, position.z - before.z).length()
		position.y = crowd.get_ground(position)
		if wanted_speed > 0.1 and _is_going:
			_blocked = _blocked + delta if moved < wanted_speed * delta * 0.4 else maxf(_blocked - 2.0 * delta, 0.0)
			if _blocked > 0.7:
				_give_up()
	_play(clip, tempo)
	var waves := clip == &"wave" or clip == &"cheer"
	if clip != &"wave":
		greets = false
	if waves and (_wave_is_new or not _waves):
		crowd.somebody_waves(self)
	_wave_is_new = false
	_waves = waves
	# Whoever leans has his feet in the wind and the head behind them.
	var lean := deg_to_rad(clampf((strength - 4.0) * 3.0, 0.0, 34.0))
	if _facing.length() < 0.5:
		_facing = Vector3(basis.z.x, 0.0, basis.z.z).normalized() # Exactly above the one at whom he looks.
	var wanted := Basis.looking_at(-_facing, Vector3.UP) * Basis(Vector3.RIGHT, lean)
	basis = basis.orthonormalized().slerp(wanted, 1.0 - exp(-7.0 * delta))


## Something is in the way. He stands there for a moment, and then goes somewhere else.
func _give_up() -> void:
	_blocked = 0.0
	_is_going = false
	_route.clear()
	_rest = _own.randf_range(2.5, 5.0)
	_wait = _rest
	_mood = &"idle"


## Towards the next corner of his way. ZERO: he has arrived.
func _follow_route() -> Vector3:
	while not _route.is_empty():
		var way := _route[0] - position
		way.y = 0.0
		if way.length() > (0.6 if _route.size() == 1 else 1.0):
			return way.normalized()
		_route.pop_front()
	return Vector3.ZERO


func _find_way() -> Vector3:
	if home_cluster >= 0 and crowd is Villagers:
		return (crowd as Villagers).neighbourhood_goal(home_cluster, position, _own)
	return crowd.find_place_around(haunt, position, _own) if haunt.is_finite() else crowd.find_free_place(_own, position)


## Towards the pad, a ship, or the middle of the village.
func _to_sight() -> Vector3:
	var way := crowd.get_sight() - position
	way.y = 0.0
	return way.normalized() if way.length() > 0.1 else Vector3.BACK


func to_parent_place(place: Vector3) -> Vector3:
	return place + Vector3.UP * 0.8


## What to do next. Returns where he walks, m/s.
func _think(delta: float) -> Vector3:
	_wait -= delta
	_rest -= delta
	if _dizzy > 0.0:
		_mood = &"idle"
		return Vector3.ZERO
	# Politely a few steps back from somebody who glows, and then a careful look.
	var shy := crowd.get_way_from_glow(self, Crowd.RESPECT + (0.9 if _is_shy else 0.0))
	_is_shy = shy != Vector3.ZERO
	if _is_shy:
		_is_going = false
		_wait = 2.5
		_mood = &"idle"
		return crowd.around(position, shy) * WALK * 1.5
	match crowd.event:
		Crowd.Event.LAUNCH:
			var way := crowd.watched - position
			_facing = Vector3(way.x, 0.0, way.z).normalized()
			if way.y > Vector2(way.x, way.z).length() * 0.6 and _joy < 0.0:
				_mood = &"look_up"
				if _wait < 0.0:
					_wait = _own.randf_range(3.0, 9.0)
					_joy = _own.randf_range(1.5, 4.0)
			elif _joy > 0.0:
				_mood = &"cheer"
			else:
				var rounds := _own.seed * 0.37 + crowd.time * 0.12
				_mood = &"cheer" if fmod(rounds, 1.0) < 0.5 else &"wave"
				_wave_is_new = int(rounds) != _applause
				_applause = int(rounds)
			greets = false
			_is_going = false
			return Vector3.ZERO
		Crowd.Event.WAITS, Crowd.Event.READY:
			var way := stand - position
			way.y = 0.0
			if way.length() > (0.6 if _is_going else 2.5) and _rest < 0.0 and not crowd.is_near_glow(stand, self):
				if not _is_going or _route.is_empty() or _route[-1] != stand:
					_route = crowd.find_route(position, stand)
				var ahead := _follow_route()
				if ahead != Vector3.ZERO:
					_is_going = true
					return crowd.around(position, ahead) * (RUN if way.length() > 14.0 else WALK * 1.3)
				_rest = 4.0
			_is_going = false
			if _greet():
				return Vector3.ZERO
			if _wait < 0.0:
				_wait = _own.randf_range(2.0, 6.0)
				_facing = _to_sight()
				greets = false
				if crowd.event == Crowd.Event.READY:
					_mood = [&"cheer", &"wave", &"wave", &"idle", &"look_up"][_own.randi() % 5]
				else:
					_mood = [&"idle", &"idle", &"idle", &"look_up", &"wave"][_own.randi() % 5]
					var friends := Vector3(group.x - position.x, 0.0, group.z - position.z)
					if _own.randf() < 0.25 and friends.length() > 0.5:
						_mood = &"idle"
						_facing = friends.normalized() # A few words with the others.
				_wave_is_new = _mood == &"wave" or _mood == &"cheer"
			return Vector3.ZERO
	if _joy > 0.0:
		_mood = &"cheer"
		return Vector3.ZERO
	# Nothing special: a walk around the place.
	if not _is_going:
		_greet()
	if _is_going:
		var ahead := _follow_route()
		# Inter-cluster walks can take several minutes. The blocked-motion guard still applies.
		if ahead == Vector3.ZERO or (home_cluster < 0 and _wait < -60.0):
			_is_going = false
			_wait = _own.randf_range(4.0, 14.0)
			_mood = [&"idle", &"idle", &"idle", &"look_up"][_own.randi() % 4]
			if haunt.is_finite():
				# Proud, or with a critical eye.
				_mood = &"look_up" if _own.randf() < 0.55 else &"idle"
				_facing = Vector3(haunt.x - position.x, 0.0, haunt.z - position.z).normalized()
				return Vector3.ZERO
			_facing = _to_sight() if _own.randf() < 0.6 else _facing.rotated(Vector3.UP, _own.randf_range(-1.5, 1.5))
			return Vector3.ZERO
		return crowd.around(position, ahead) * WALK
	if _wait < 0.0:
		_wait = 0.0
		_route = crowd.find_route(position, _find_way())
		_is_going = not _route.is_empty()
		if not _is_going:
			_wait = 3.0
	return Vector3.ZERO


## Waves at the player, if he is near. Not again before `wave_pause` is over.
func _greet() -> bool:
	var way := crowd.player_place - position
	if not crowd.has_player or _greeted >= 0.0 or Vector2(way.x, way.z).length() >= 7.0:
		return false
	_greeted = _own.randf_range(crowd.wave_pause.x, crowd.wave_pause.y)
	_wait = 3.2
	_mood = &"wave"
	_wave_is_new = true
	greets = true
	_facing = Vector3(way.x, 0.0, way.z).normalized()
	return true


func blow_away(kick: Vector3) -> void:
	end_reply()
	if tumble and tumble.phase == Tumble.Phase.FLIES:
		tumble.velocity += kick
		return
	tumble = Tumble.new(position, basis, kick)
	_pushed = Vector3.ZERO


func _roll(delta: float, wind: Vector3) -> void:
	var before := tumble.place
	var ground := Vector3(before.x, crowd.get_ground(before), before.z)
	# Small steps, so that nobody bounces off the ground at random.
	var count := ceili(delta / 0.012)
	for i in count:
		tumble.step(delta / count, ground, Vector3.UP, 9.81, wind)
	var free := crowd.keep_out(tumble.place)
	if free != tumble.place:
		var wall := (free - tumble.place).normalized()
		tumble.velocity -= wall * minf(tumble.velocity.dot(wall), 0.0) * 1.4
		tumble.place = free
	transform = tumble.get_transform()
	soot = minf(soot + delta * 0.25, 0.85) if tumble.phase == Tumble.Phase.FLIES else soot
	_play(tumble.get_clip(), 1.0 if tumble.phase != Tumble.Phase.FLIES else clampf(tumble.velocity.length() * 0.12, 0.6, 1.8))
	if tumble.phase == Tumble.Phase.DONE:
		tumble = null
		_facing = basis.z
		position.y = crowd.get_ground(position)
		_dizzy = _own.randf_range(0.4, 1.5)
		_joy = _dizzy + _own.randf_range(2.5, 6.0)


func _play(clip: StringName, tempo := 1.0) -> void:
	if _clips.current_animation != clip and not (clip == &"get_up" and _clips.assigned_animation == clip):
		_clips.play(clip)
	_clips.speed_scale = tempo


## Black faces, for a while.
func _fade(delta: float) -> void:
	soot = maxf(soot - delta / SOOT_LASTS * 0.85, 0.0)
	if soot <= 0.0:
		if _dirt:
			_skin.material_overlay = null
			_dirt = null
		return
	if _dirt == null:
		_dirt = StandardMaterial3D.new()
		_dirt.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_dirt.roughness = 1.0
		_skin.material_overlay = _dirt
	_dirt.albedo_color = Color(0.05, 0.045, 0.04, soot * 0.75)
