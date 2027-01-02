class_name Fleet
extends Node
## All vessels of this world, wherever they are, and all stages that have fallen off.
##
## Every vessel moves by itself (see [Vessel]). The fleet knows them all, warns before a crew needs its
## player, keeps the number of old stages in bounds, and writes everything into the save game.

signal needs_player(vessel: Vessel, words: String) ## The clock should stop now.
signal news(text: String)
signal added(vessel: Vessel)

const MOST_STAGES := 100 ## The oldest ones disappear first.
const WARNING := 60.0 ## s before something happens.
const LOOK := 2.0 ## s between two looks at the path of a crew.
const BUSY_WARP := 50.0
const FORGET_AT := 4.0 ## Times the orbit of the outermost planet.

var world: IgnWorldView
var agency: Agency
var blast: Blast
var vessels: Array[Vessel] = []

var contacts := Contacts.new()
var docking := Docking.new()

var _world_moves := false
var _next_id := 1
var _dangers: Dictionary[int, Dictionary] = {} ## id: what comes next for a crew: kind, body, time.
var _accepted: Dictionary[int, float] = {} ## id: until then the player does not want to be asked again.
var _passes: Dictionary[int, Dictionary] = {} ## id: what thin air will do, see [method _look_through_air].
var _age := 0.0


func _init() -> void:
	process_priority = 46
	contacts.fleet = self
	add_child(contacts)
	docking.fleet = self
	docking.joined.connect(func(vessel: Vessel, other_name: String) -> void:
		if not vessel.is_followed:
			news.emit("%s has docked with %s." % [vessel.vessel_name, other_name])
			if vessel.own_pilot:
				vessel.own_pilot.finish_docking(other_name))
	add_child(docking)


## The world goes along with a flying vessel, or stands still on the ground.
func set_world_moves(value: bool) -> void:
	_world_moves = value
	for vessel in vessels:
		vessel.world_moves = value
	if value:
		hand_over_all()


func add(vessel: Vessel) -> void:
	if vessel.id == 0:
		vessel.id = _next_id
	_next_id = maxi(_next_id, vessel.id + 1)
	note_numbers(vessel)
	vessels.append(vessel)
	vessel.world_moves = _world_moves
	vessel.fleet = self
	vessel.undocked.connect(func(rest: Vessel, away: Vector3) -> void:
		add(rest)
		vessel.remember_companion(rest)
		contacts.separated(vessel, rest, away)
		docking.released(vessel, rest))
	vessel.dropped.connect(func(rest: Vessel, away: Vector3) -> void:
		add(rest)
		vessel.remember_companion(rest)
		contacts.separated(vessel, rest, away))
	vessel.crashed.connect(_on_crashed.bind(vessel))
	vessel.landed.connect(_on_landed.bind(vessel))
	if blast:
		blast.watch(vessel)
	if not vessel.is_ship():
		vessel.add_to_group(&"debris")
		_limit()
	added.emit(vessel)


## Numbers that are used from now on.
func note_numbers(vessel: Vessel) -> void:
	for number in vessel.ships:
		_next_id = maxi(_next_id, number + 1)


## The number of the next vessel, and of those after it.
func get_next_id() -> int:
	return _next_id


func remove(vessel: Vessel) -> void:
	vessels.erase(vessel)
	_dangers.erase(vessel.id)
	_accepted.erase(vessel.id)
	_passes.erase(vessel.id)
	vessel.queue_free()


func clear() -> void:
	for vessel in vessels.duplicate():
		remove(vessel)
	contacts.clear()
	docking.clear()
	_next_id = 1


func find(id: int) -> Vessel:
	for vessel in vessels:
		if vessel.id == id or vessel.ships.has(id):
			return vessel
	return null


func find_crew(who: String) -> Vessel:
	for vessel in vessels:
		if who in vessel.crew and vessel.state != Vessel.State.DESTROYED:
			return vessel
	return null


func get_ships() -> Array[Vessel]:
	return vessels.filter(func(vessel: Vessel) -> bool: return vessel.is_ship() and vessel.state != Vessel.State.DESTROYED)


func get_stages() -> Array[Vessel]:
	return vessels.filter(func(vessel: Vessel) -> bool: return not vessel.is_ship() and vessel.state != Vessel.State.DESTROYED)


## "Sparrow", then "Sparrow 2" and so on.
func get_free_name(title: String) -> String:
	var used := vessels.map(func(vessel: Vessel) -> String: return vessel.vessel_name)
	for vessel in vessels:
		used.append_array(vessel.ships.values().map(func(ship: Dictionary) -> String: return ship["name"]))
	var out := title
	var number := 2
	while out in used:
		out = "%s %d" % [title, number]
		number += 1
	return out


## The player goes elsewhere: nothing may depend on Godot's physics around him any more.
func hand_over_all() -> void:
	for vessel in vessels:
		if not vessel.is_followed:
			vessel.hand_over()


func _limit() -> void:
	var stages := get_stages()
	for k in stages.size() - MOST_STAGES:
		remove(stages[k])


func _on_crashed(speed: float, vessel: Vessel) -> void:
	if vessel.is_followed:
		return
	if not vessel.crew.is_empty():
		news.emit("%s is lost: it came down with %s. %s: hurt, and back at the launch pad." % [vessel.vessel_name, FlightHud.speed(speed), " and ".join(vessel.crew)])
	vessels.erase(vessel) # It frees itself.
	_dangers.erase(vessel.id)


func _on_landed(vessel: Vessel) -> void:
	if vessel.is_ship():
		if vessel.own_pilot:
			vessel.own_pilot.autopilot = false
		news.emit("%s has %s." % [vessel.vessel_name, describe(vessel)])


# --- What comes next

func _process(delta: float) -> void:
	_age -= delta
	if _age < 0.0:
		_age = LOOK
		_look_ahead()
	var now := world.get_time_seconds()
	for vessel in get_ships():
		_write_story(vessel, now)
		_miss_burns(vessel, now)
		if _dangers.has(vessel.id) and _dangers[vessel.id]["kind"] != "thin" and _dangers[vessel.id]["time"] - now < WARNING and _accepted.get(vessel.id, -INF) < now and vessel.state == Vessel.State.FLYING:
			var danger := _dangers[vessel.id]
			_accepted[vessel.id] = danger["time"] + (1800.0 if danger["kind"] == "air" else 60.0)
			needs_player.emit(vessel, _say(vessel, danger, now))


## Also at once when a vessel is left alone.
func _look_ahead() -> void:
	_dangers.clear()
	for vessel in get_ships():
		if vessel.is_followed or vessel.state != Vessel.State.FLYING:
			_passes.erase(vessel.id) # Somebody may change its path.
			continue
		if vessel.crew.is_empty():
			continue
		if vessel.own_pilot and vessel.own_pilot.autopilot:
			continue # He knows what to do.
		if vessel.own_pilot and vessel.own_pilot.carries_on() and vessel.core.get_instruments(world)["vertical_speed"] > 0.0:
			continue # Nobody knows yet where it will end.
		vessel.core.predict(world, PackedFloat64Array())
		var danger := vessel.core.get_danger(world)
		if danger.get("kind", "") == "air":
			danger = _look_through_air(vessel, danger)
		if vessel.get_burn_count() > 0 and vessel.plan[0] < danger.get("time", INF):
			danger = {"kind": "burn", "time": vessel.plan[0] - 30.0, "body": ""}
		if not danger.is_empty():
			_dangers[vessel.id] = danger
	_forget_the_lost()


## The highest air only brakes a little on every lap. That is no reason to ask, as long as the ship has some laps left.
## Flies through the next pass with a copy. Kind "thin": nothing happens until this time, then it looks again.
func _look_through_air(vessel: Vessel, danger: Dictionary) -> Dictionary:
	const LAPS := 3.0
	const LONGEST := 1500.0 ## s in the air: whoever stays longer is coming down.
	const STEP := 30.0
	var known: Dictionary = _passes.get(vessel.id, {})
	if not known.is_empty() and known["body"] == danger["body"] and world.get_time_seconds() < known["again"]:
		return known["danger"]
	var i := vessel.core.get_instruments(world)
	if i["body"] != danger["body"] or not is_finite(i["apoapsis"]):
		return danger # It comes from far away, and fast.
	var top := vessel.get_body_def().air.thickness_km * 1000.0
	if i["periapsis"] < top * 0.7:
		return danger # That is not thin any more.
	var ahead := vessel.core.copy()
	ahead.throttle = 0.0
	var time := maxf(float(danger["time"]), ahead.get_time())
	var end := time + LONGEST
	var out := danger
	while time < end:
		time += STEP
		if ahead.drift(world, time, false) != IgnVessel.FLIES:
			break
		var then := ahead.get_instruments(world)
		if then["height"] > top and then["vertical_speed"] > 0.0:
			var loses := maxf(float(i["apoapsis"]) - float(then["apoapsis"]), 1.0)
			if (float(then["apoapsis"]) - top) / loses > LAPS:
				out = {"kind": "thin", "body": danger["body"], "time": time + float(then["period"]) * 0.4}
			break
	# A pass that is found to be harmful stays so until it is over.
	_passes[vessel.id] = {"body": danger["body"], "danger": out, "again": float(out["time"]) if out["kind"] == "thin" else time}
	return out


func _say(vessel: Vessel, danger: Dictionary, now: float) -> String:
	var wait := FlightHud.time(maxf(danger["time"] - now, 0.0))
	match danger["kind"]:
		"air":
			return "%s reaches the air of %s in %s." % [vessel.vessel_name, FlightGuide.call_body(vessel, danger["body"]), wait]
		"ground":
			return "%s hits the ground of %s in %s." % [vessel.vessel_name, FlightGuide.call_body(vessel, danger["body"]), wait]
	return "%s should start its engines in %s, and its autopilot is off." % [vessel.vessel_name, wait]


## Without autopilot a burn is missed, like under the eyes of a player who does nothing.
func _miss_burns(vessel: Vessel, now: float) -> void:
	if vessel.is_followed or vessel.own_pilot and vessel.own_pilot.autopilot:
		return
	if not vessel.core.is_burning() and vessel.get_burn_count() > 0 and vessel.plan[0] < now - 30.0:
		# Later nodes assumed this burn had happened, just as on a followed vessel.
		vessel.get_pilot().discard_burn(0)
		news.emit("%s has missed its burn: the autopilot is off." % vessel.vessel_name)


## The clock may run this fast: it slows down before somebody needs the player, and while a crew works.
func get_fastest() -> float:
	var out := INF
	var now := world.get_time_seconds()
	for vessel in get_ships():
		if vessel.is_followed or vessel.state != Vessel.State.FLYING:
			continue
		if vessel.own_pilot and vessel.own_pilot.is_busy():
			out = minf(out, 4.0 if vessel.own_pilot.is_docking() else BUSY_WARP)
		if _dangers.has(vessel.id) and _accepted.get(vessel.id, -INF) < now:
			out = minf(out, maxf((_dangers[vessel.id]["time"] - WARNING - now) / 2.0, 1.0))
	return out


## Whatever leaves the Sun for good is gone, unless somebody is on board.
func _write_story(vessel: Vessel, now: float) -> void:
	if vessel.instruments.is_empty() or vessel.state == Vessel.State.DESTROYED:
		return
	var story := vessel.story
	var body: String = vessel.instruments["body"]
	if vessel.state != Vessel.State.RESTING:
		if story["began"] < 0.0:
			story["began"] = now
		if body == "home":
			story["highest"] = maxf(story["highest"], vessel.instruments["height"])
		elif body != "sun" and not body in story["visited"]:
			story["visited"].append(body)
	elif body != "home" and not body in story["landed"]:
		story["landed"].append(body)


func _forget_the_lost() -> void:
	var edge := 0.0
	for def in world.system.bodies:
		if def.parent_id == &"sun":
			edge = maxf(edge, def.semi_major_axis_km * 1000.0)
	for vessel in get_stages():
		if vessel.instruments.get("body", "") == "sun" and not is_finite(vessel.instruments["apoapsis"]) and vessel.instruments["height"] > edge * FORGET_AT:
			remove(vessel)


# --- For lists

## Where it is and what it does.
func describe(vessel: Vessel) -> String:
	var i := vessel.core.get_instruments(world)
	var body := FlightGuide.call_body(vessel, i["body"])
	var exposed := agency.describe_exposed(vessel) if agency else ""
	var more := ". " + exposed if exposed != "" else ""
	if vessel.state != Vessel.State.FLYING:
		return "on the launch pad" if is_on_pad(vessel) else "landed on %s" % body + more
	var def := vessel.get_body_def()
	var top := def.air.thickness_km * 1000.0 if def and def.air else 0.0
	return "%s %s, %s high" % ["in orbit around" if i["periapsis"] > top else "above", body, FlightHud.length(i["height"])] + more


## "Swift", or "Swift, docked with Swift 2".
func get_title(vessel: Vessel) -> String:
	var others := PackedStringArray()
	for number in vessel.ships:
		if number != vessel.id:
			others.append(vessel.ships[number]["name"])
	return vessel.vessel_name if others.is_empty() else "%s, docked with %s" % [vessel.vessel_name, " and ".join(others)]


func describe_next(vessel: Vessel) -> String:
	var now := world.get_time_seconds()
	if vessel.own_pilot and vessel.own_pilot.autopilot:
		if vessel.get_burn_count() > 0:
			return "Autopilot. Next burn in %s" % FlightHud.time(maxf(vessel.plan[0] - now, 0.0))
		return "The autopilot flies"
	if _dangers.has(vessel.id):
		if _dangers[vessel.id]["kind"] == "thin":
			return "Sinks a little on every lap"
		var words := {"air": "Reaches the air in %s", "ground": "Hits the ground in %s", "burn": "Burn in %s, autopilot off"}
		return words[_dangers[vessel.id]["kind"]] % FlightHud.time(maxf(_dangers[vessel.id]["time"] - now, 0.0))
	return ""


func is_on_pad(vessel: Vessel) -> bool:
	if vessel.instruments.is_empty() or vessel.instruments["body"] != "home" or vessel.state != Vessel.State.RESTING:
		return false
	return vessel.core.get_way_over_ground(world, vessel.home.x, vessel.home.y).length() < 40.0


# --- Saving

func write() -> Array:
	return vessels.filter(func(vessel: Vessel) -> bool: return vessel.state != Vessel.State.DESTROYED).map(func(vessel: Vessel) -> Dictionary: return vessel.write())
