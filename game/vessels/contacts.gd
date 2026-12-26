class_name Contacts
extends Node
## Vessels that touch each other, everywhere: in the air and in space too.
##
## Close to the ground, Godot's physics does it. In flight there is none, because every vessel is moved
## exactly by its core. There, this node asks Godot only where two shapes meet, and gives both cores the
## impulse that follows.
##
## Right after a separation the two pieces are still inside each other: an engine sits in its interstage.
## Until they are apart for the first time, they only slide along the axis of the separation, and cannot
## come closer again.

const LAYER := 1 << 9
const FASTEST := 4.0 ## No contacts if the time runs faster.
const FRICTION := 0.35
const BOUNCE := 0.15
const MARGIN := 0.02 ## m

var fleet: Fleet

var _apart: Dictionary[Vector2i, bool] = {} ## By the numbers of both vessels.
var _rails: Dictionary[Vector2i, Vector3] = {} ## From the second to the first vessel, axes of the second one.
var _starts: Dictionary[Vector2i, float] = {} ## Distance of the origins along the rail at the separation.
var _before: Dictionary[int, Vector3] = {} ## Places in the last picture.


func _init() -> void:
	process_priority = 47 # After every vessel has moved.


## `away`: where the fallen piece goes, in the axes that both had at that moment.
func separated(from: Vessel, rest: Vessel, away: Vector3) -> void:
	var key := Vector2i(from.id, rest.id)
	_apart[key] = false
	var axis := from.global_basis * -away.normalized()
	_rails[key] = (rest.global_basis.inverse() * axis).normalized()
	_starts[key] = (from.global_position - rest.global_position).dot(axis)


func clear() -> void:
	_apart.clear()
	_rails.clear()
	_starts.clear()
	_before.clear()


func _process(delta: float) -> void:
	var near: Array[Vessel] = []
	var warp := 1.0
	for vessel in fleet.vessels:
		if is_instance_valid(vessel) and vessel.state != Vessel.State.DESTROYED and vessel._is_near and not vessel.is_queued_for_deletion():
			near.append(vessel)
			if vessel.is_followed:
				warp = vessel.warp
	if near.size() < 2 or warp > FASTEST:
		_before.clear()
		return
	var close := {}
	for i in near.size():
		for k in range(i + 1, near.size()):
			var a := near[i]
			var b := near[k]
			var gap := a.to_global(a.center_of_mass).distance_to(b.to_global(b.center_of_mass)) - a.radius - b.radius
			if gap < 30.0:
				close[a] = true
				close[b] = true
	for vessel in near:
		vessel.set_has_neighbour(close.has(vessel))
	for i in near.size():
		for k in range(i + 1, near.size()):
			if close.has(near[i]) and close.has(near[k]):
				_treat(near[i], near[k], near, delta)
	_before.clear()
	for vessel in near:
		_before[vessel.id] = vessel.global_position


func _treat(a: Vessel, b: Vessel, near: Array[Vessel], delta: float) -> void:
	if a.state == Vessel.State.DESTROYED or b.state == Vessel.State.DESTROYED:
		return
	var key := Vector2i(a.id, b.id)
	if _rails.has(Vector2i(b.id, a.id)):
		key = Vector2i(b.id, a.id)
		var other := a
		a = b
		b = other
	var in_flight := a.state == Vessel.State.FLYING or b.state == Vessel.State.FLYING
	if not in_flight and _apart.get(key, false):
		return # Godot's physics does everything.
	var motion := Vector3.ZERO
	if _before.has(a.id) and _before.has(b.id):
		motion = (a.global_position - _before[a.id]) - (b.global_position - _before[b.id])
	var gap := a.to_global(a.center_of_mass).distance_to(b.to_global(b.center_of_mass)) - a.radius - b.radius
	var touch: PhysicsTestMotionResult3D = null
	if gap < motion.length() + 0.5:
		var is_apart: bool = _apart.get(key, false)
		touch = _ask(a, b, near, motion if is_apart else Vector3.ZERO, not is_apart)
	if not _apart.get(key, false):
		if touch == null:
			_apart[key] = true
			_rails.erase(key)
			a.remove_collision_exception_with(b)
			b.remove_collision_exception_with(a)
		else:
			_apart[key] = false
			_slide(a, b, _rails.get(key, Vector3.ZERO), _starts.get(key, 0.0))
	elif touch:
		_collide(a, b, touch, motion, delta)


## Where the shapes of both meet, when `a` has moved by this way relative to `b`. Null: nowhere.
## `excepted`: until now, Godot's physics must not see that they are inside each other.
func _ask(a: Vessel, b: Vessel, near: Array[Vessel], motion: Vector3, excepted := false) -> PhysicsTestMotionResult3D:
	var question := PhysicsTestMotionParameters3D.new()
	question.from = a.global_transform.translated(-motion)
	question.motion = motion
	question.margin = MARGIN
	question.max_collisions = 6
	question.recovery_as_collision = true
	var others: Array[RID] = []
	for vessel in near:
		if vessel != a and vessel != b:
			others.append(vessel.get_rid())
	question.exclude_bodies = others
	if excepted:
		a.remove_collision_exception_with(b)
		b.remove_collision_exception_with(a)
	var mask := a.collision_mask
	a.collision_mask = LAYER
	var answer := PhysicsTestMotionResult3D.new()
	var meets := PhysicsServer3D.body_test_motion(a.get_rid(), question, answer)
	a.collision_mask = mask
	if excepted:
		a.add_collision_exception_with(b)
		b.add_collision_exception_with(a)
	return answer if meets and answer.get_collision_count() > 0 else null


## Still inside each other: they do not come closer again along the axis on which they were pushed apart.
func _slide(a: Vessel, b: Vessel, rail: Vector3, start: float) -> void:
	if rail == Vector3.ZERO:
		return
	var axis := (b.global_basis * rail).normalized()
	var way := (a.global_position - b.global_position).dot(axis) - start
	if way > 0.0:
		return
	var closing := -(a.ground_velocity - b.ground_velocity).dot(axis)
	var share := 1.0 / a.mass + 1.0 / b.mass
	if closing > 0.0:
		var impulse := axis * (closing / share)
		a.push_at(a.to_global(a.center_of_mass), impulse)
		b.push_at(b.to_global(b.center_of_mass), -impulse)
	a.move_by(axis * (-way * (1.0 / a.mass) / share))
	b.move_by(axis * (way * (1.0 / b.mass) / share))


func _collide(a: Vessel, b: Vessel, touch: PhysicsTestMotionResult3D, motion: Vector3, _delta: float) -> void:
	# As far as both went into each other in this picture.
	var too_far := motion.dot(touch.get_collision_normal(0)) * (1.0 - touch.get_collision_safe_fraction())
	var hardest := 0.0
	# First in the middle of the area that touches, so that a straight hit turns nothing. Then the corners.
	var places: Array[Vector3] = [Vector3.ZERO]
	var normals: Array[Vector3] = [Vector3.ZERO]
	for k in touch.get_collision_count():
		places.append(touch.get_collision_point(k))
		normals.append(touch.get_collision_normal(k))
		places[0] += touch.get_collision_point(k) / touch.get_collision_count()
		normals[0] += touch.get_collision_normal(k)
	normals[0] = normals[0].normalized()
	for repeat in 3:
		for k in places.size():
			var at := places[k]
			var normal := normals[k]
			var speed := a.get_velocity_at(at) - b.get_velocity_at(at)
			var closing := -speed.dot(normal)
			if closing <= 0.0:
				continue
			hardest = maxf(hardest, closing)
			var yields := a.get_yield(at, normal) + b.get_yield(at, normal)
			if yields <= 0.0:
				continue
			var strength := closing * (1.0 + (BOUNCE if closing > 0.5 and k == 0 else 0.0)) / yields
			var impulse := normal * strength
			var sideways := speed + normal * closing
			if sideways.length() > 0.01:
				var drag := sideways.normalized()
				var stops := sideways.length() / maxf(a.get_yield(at, drag) + b.get_yield(at, drag), 1.0e-9)
				impulse -= drag * minf(FRICTION * strength, stops)
			a.push_at(at, impulse)
			b.push_at(at, -impulse)
	var deepest := maxf(-too_far, 0.0)
	var way_out := touch.get_collision_normal(0)
	for k in touch.get_collision_count():
		if touch.get_collision_depth(k) > deepest:
			deepest = touch.get_collision_depth(k)
			way_out = touch.get_collision_normal(k)
	var light := a.get_yield(a.to_global(a.center_of_mass), way_out)
	var other := b.get_yield(b.to_global(b.center_of_mass), way_out)
	if deepest > 0.0 and light + other > 0.0:
		a.move_by(way_out * deepest * light / (light + other))
		b.move_by(way_out * -deepest * other / (light + other))
	if hardest > Vessel.BREAKS_AT:
		a.destroy(hardest)
		b.destroy(hardest)
