class_name Spectators
extends Node3D
## The people around the launch pad. They stroll about, gather when somebody gets into a rocket, cheer at the
## launch, and are blown away by its exhaust if they stand too close. They always get up again.

enum Event {NOTHING, READY, LAUNCH}

const PAD := 20.0 ## m around the middle of the pad where nobody walks.
const HALL := Vector3(0.0, 0.0, 100.0)
const HALL_SIZE := Vector2(17.0, 22.0) ## Half of it, with some room around, m.
const FAR := 105.0 ## m. Nobody walks farther away from the pad.

@export var count := 20 ## People of the crowd. Those of the agency who are at home come too.

var world: IgnWorldView
var fleet: Fleet
var blast: Blast
var agency: Agency
var event := Event.NOTHING
var watched := Vector3.ZERO ## Where the rocket is, seen from the pad.
var has_player := false
var player_place := Vector3.ZERO
var time := 0.0
var away := "" ## Who the player is at the moment: not in the crowd.

var people: Array[Spectator] = []

var _look := 0.0


func setup(new_world: IgnWorldView, new_fleet: Fleet, new_blast: Blast, new_agency: Agency) -> void:
	world = new_world
	fleet = new_fleet
	blast = new_blast
	agency = new_agency
	process_priority = 64 # After the launch site and the engines.
	blast.exploded.connect(_on_exploded)
	var names: Array[String] = []
	names.assign(Figure.CROWD.slice(0, count) + Agency.PEOPLE)
	var places := RandomNumberGenerator.new()
	places.seed = 5
	for k in names.size():
		var someone := Spectator.new()
		add_child(someone)
		# In a wide arc in front of the hall, some bold and some careful.
		var angle := lerpf(-1.9, 1.9, (k * 7 % names.size() + 0.5) / names.size())
		var far: float = [23.0, 27.0, 32.0, 40.0, 54.0][k % 5] + places.randf_range(-2.0, 2.0)
		someone.stand = Vector3(sin(angle), 0.0, cos(angle)) * far
		someone.stand = keep_out(someone.stand)
		if absf(someone.stand.x) < 6.0:
			someone.stand.x = 6.0 * (1.0 if k % 2 else -1.0) # The road stays free.
		someone.setup(names[k], self, k)
		people.append(someone)


func _process(delta: float) -> void:
	if world == null:
		return
	var camera := get_viewport().get_camera_3d()
	var is_near := is_visible_in_tree() and camera != null and camera.global_position.distance_to(global_position) < 1200.0
	for someone in people:
		var here := is_near and (not someone.who in Agency.PEOPLE or (someone.who != away and agency.is_at_home(someone.who)))
		if someone.visible != here:
			someone.visible = here
			someone.process_mode = Node.PROCESS_MODE_INHERIT if here else Node.PROCESS_MODE_DISABLED
	if not is_near:
		return
	delta = minf(delta, 0.1)
	time += delta
	_look -= delta
	if _look < 0.0:
		_look = 0.15
		_see_what_happens()
	for someone in people:
		if someone.visible:
			someone.live(delta)


func _see_what_happens() -> void:
	event = Event.NOTHING
	var nearest := 9000.0
	for ship in fleet.vessels:
		if not is_instance_valid(ship) or ship.state == Vessel.State.DESTROYED or ship.instruments.is_empty() or not ship._is_near:
			continue
		var place := to_local(ship.to_global(ship.center_of_mass))
		if ship.state == Vessel.State.RESTING:
			if event == Event.NOTHING and not ship.crew.is_empty() and Vector2(place.x, place.z).length() < 15.0:
				event = Event.READY
		elif place.length() < nearest and (ship.instruments["thrust"] > 0.0 or ship.instruments["vertical_speed"] > 20.0 or not ship.crew.is_empty()):
			nearest = place.length()
			event = Event.LAUNCH
			watched = place


func _on_exploded(place: Vector3, energy: float) -> void:
	if world.get_reference() != &"home" or global_position.length() > 1.0e5:
		return
	var from := to_local(place)
	for someone in people:
		if someone.visible:
			var kick := Tumble.get_kick(from, energy, someone.position, Vector3.UP)
			if kick.length() > 3.4:
				someone.blow_away(kick)


# --- What the people know about the place

func get_wind(place: Vector3) -> Vector3:
	var out := global_basis.inverse() * blast.get_storm(to_global(place)) * Tumble.COMIC
	out.y = 0.0
	return out


func get_ground(place: Vector3) -> float:
	return to_local(world.get_ground(to_global(place))).y


## The nearest place where somebody can stand: not on the pad and not in a wall.
func keep_out(place: Vector3) -> Vector3:
	var flat := Vector2(place.x, place.z)
	if flat.length() < PAD:
		flat = flat.normalized() * PAD if flat.length() > 0.1 else Vector2(0.0, PAD)
	var beside := flat - Vector2(HALL.x, HALL.z)
	if absf(beside.x) < HALL_SIZE.x and absf(beside.y) < HALL_SIZE.y:
		if HALL_SIZE.x - absf(beside.x) < HALL_SIZE.y - absf(beside.y):
			beside.x = HALL_SIZE.x * (1.0 if beside.x >= 0.0 else -1.0)
		else:
			beside.y = HALL_SIZE.y * (1.0 if beside.y >= 0.0 else -1.0)
		flat = Vector2(HALL.x, HALL.z) + beside
	return Vector3(flat.x, place.y, flat.y)


## Around the pad and the hall instead of through them.
func around(place: Vector3, way: Vector3) -> Vector3:
	for thing: Array in [[Vector3.ZERO, PAD], [HALL, 27.0]]:
		var middle: Vector3 = thing[0]
		var beside := Vector3(place.x - middle.x, 0.0, place.z - middle.z)
		var gap: float = beside.length() - float(thing[1])
		if gap < 5.0 and way.dot(beside) < 0.0:
			var out := beside.normalized()
			var along := way - out * way.dot(out)
			if along.length() < 0.2:
				along = out.cross(Vector3.UP)
			way = way.lerp(along.normalized() + out * maxf(-gap, 0.0) * 0.2, clampf(1.0 - gap / 5.0, 0.0, 1.0)).normalized()
	return way


## Nobody walks through anybody else, or through the player.
func keep_apart(me: Spectator) -> Vector3:
	var out := Vector3.ZERO
	for other in people:
		if other != me and other.visible:
			var way := me.position - other.position
			way.y = 0.0
			var gap := way.length()
			if gap < 0.9:
				out += (way / gap if gap > 0.01 else Vector3.RIGHT.rotated(Vector3.UP, me.get_index())) * (0.9 - gap) * 2.0
	if has_player:
		var way := me.position - player_place
		way.y = 0.0
		if way.length() < 0.8 and way.length() > 0.01:
			out += way.normalized() * (0.8 - way.length()) * 8.0
	return out


func find_free_place(from: RandomNumberGenerator) -> Vector3:
	for attempt in 20:
		var angle := from.randf_range(-2.6, 2.6)
		var out := Vector3(sin(angle), 0.0, cos(angle)) * from.randf_range(PAD + 3.0, FAR * 0.65)
		if keep_out(out) == out:
			out.y = get_ground(out)
			return out
	return Vector3(12.0, 0.0, 40.0)
