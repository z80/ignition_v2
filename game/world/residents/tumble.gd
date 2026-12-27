class_name Tumble
extends RefCounted
## Somebody is blown away: he flies, rolls over the ground, lies there for a moment and gets up again.
## Nobody is ever hurt.
##
## One stiff body with its own small physics, so it also works where the ground moves away below a
## flying vessel. Arms and legs are waved by the clip "tumble".

enum Phase {FLIES, LIES, GETS_UP, DONE}

const MIDDLE := 0.62 ## Height of the centre of a standing figure, m.
const THICK := 0.2 ## From the middle of the body to the back, m.
const LONG := 0.42 ## From the middle of the body to the feet, without the thickness.
const PUSH := 0.02 ## Acceleration in a wind of 1 m/s, 1/m. More than in reality: it shall be seen.
const LIFT := 0.023 ## The same, upwards.
const FASTEST := 17.0 ## m/s. So that they stay in sight.
const RISES := 6.5 ## m/s, at most.
const COMIC := 1.9 ## People feel this much more of the wind of an engine than they would.
const LIFTS_OFF := 17.0 ## m/s. A wind that nobody can stand in.
const GET_UP := 1.3 ## s, as the clip.

var phase := Phase.FLIES
var place: Vector3 ## Of the middle of the body.
var velocity: Vector3
var body: Basis
var spin: Vector3
var bounces := 0

var _time := 0.0
var _rest := 1.5 ## s on the ground.
var _from: Basis
var _to: Basis
var _feet: Vector3


## `feet`: where the figure stands. `figure`: its directions; it looks along +Z.
func _init(feet: Vector3, figure: Basis, kick: Vector3) -> void:
	body = figure.orthonormalized()
	place = feet + body.y * MIDDLE
	velocity = kick
	spin = body.y.cross(kick) * randf_range(0.35, 0.6) + body.y * randf_range(-2.5, 2.5)
	_rest = randf_range(0.9, 2.4)


## Speed that an explosion gives to somebody at this place. Below 3 m/s he only stumbles.
static func get_kick(from: Vector3, energy: float, at: Vector3, up: Vector3) -> Vector3:
	var reach := 12.0 * pow(energy / 1.0e8, 1.0 / 3.0)
	var way := at - from
	way -= up * way.dot(up)
	var speed := minf(22.0 * pow(reach / maxf(way.length(), 1.0), 1.6), 24.0)
	return way.normalized() * speed + up * speed * 0.55


## `ground`: the point below him.
func step(delta: float, ground: Vector3, up: Vector3, gravity: float, wind: Vector3) -> void:
	_time += delta
	match phase:
		Phase.FLIES:
			_fly(delta, ground, up, gravity, wind)
		Phase.LIES:
			_turn(delta, 6.0)
			place += up * ((ground - place).dot(up) + THICK) * minf(8.0 * delta, 1.0)
			if wind.length() > LIFTS_OFF * 0.8:
				phase = Phase.FLIES
				_time = 0.0
			elif _time > _rest:
				phase = Phase.GETS_UP
				_time = 0.0
				_from = body
				_feet = place - body.y * MIDDLE
				_feet += up * (ground - _feet).dot(up)
				var ahead := -(body.y - up * body.y.dot(up)).normalized()
				_to = Basis(up.cross(ahead), up, ahead).orthonormalized()
		Phase.GETS_UP:
			var part := smoothstep(0.0, 0.62, _time / GET_UP)
			body = _from.slerp(_to, part)
			place = _feet + up * THICK * 0.75 * (1.0 - part) + body.y * MIDDLE
			if _time > GET_UP:
				phase = Phase.DONE


func _fly(delta: float, ground: Vector3, up: Vector3, gravity: float, wind: Vector3) -> void:
	velocity -= up * gravity * delta
	var strength := wind.length()
	if strength > 5.0:
		var past := wind - velocity
		velocity += past * past.length() * PUSH * delta + up * minf(strength * strength * LIFT, 1.9 * maxf(gravity, 4.0)) * delta
	velocity = velocity.limit_length(FASTEST)
	velocity -= up * maxf(velocity.dot(up) - RISES, 0.0)
	place += velocity * delta
	var needs := THICK + LONG * absf(body.y.dot(up))
	var above := (place - ground).dot(up)
	if above < needs:
		place += up * (needs - above)
		var falls := velocity.dot(up)
		if falls < -1.2:
			velocity -= up * falls * 1.38
			bounces += 1
		elif falls < 0.0:
			velocity -= up * falls
		var along := velocity - up * velocity.dot(up)
		spin = spin.lerp(up.cross(along) / 0.42, 1.0 - exp(-9.0 * delta))
		velocity += along.move_toward(Vector3.ZERO, 8.0 * delta) - along
		if (along.length() < 0.9 and absf(falls) < 1.5 and strength < 9.0) or _time > 25.0:
			phase = Phase.LIES
			_time = 0.0
			_from = body
			var head := body.y - up * body.y.dot(up)
			if head.length() < 0.15:
				head = body.z - up * body.z.dot(up)
			head = head.normalized()
			_to = Basis(head.cross(up), head, up).orthonormalized() # On the back.
			return
	if spin.length_squared() > 1.0e-6:
		body = (Basis(spin.normalized(), spin.length() * delta) * body).orthonormalized()


func _turn(delta: float, speed: float) -> void:
	body = body.orthonormalized().slerp(_to, 1.0 - exp(-speed * delta))


## The coordinates have changed.
func move(way: Vector3) -> void:
	place += way
	_feet += way


## For the figure, whose origin is between the feet.
func get_transform() -> Transform3D:
	return Transform3D(body, place - body.y * MIDDLE)


func get_clip() -> StringName:
	return [&"tumble", &"lie", &"get_up", &"idle"][phase]
