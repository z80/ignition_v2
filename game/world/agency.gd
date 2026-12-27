class_name Agency
extends Node3D
## The people of the space agency: who is at home, who is on board, and who stands around somewhere.
##
## Far from Earth there is radiation. Everybody collects his own dose; crew quarters have thick walls, one place
## behind them for each bed. Whoever has had too much is back at the launch pad at once, and glows for a while.
## This is a game: nobody glows because of cosmic rays.
##
## Whoever is on board is known by his vessel (Vessel.crew). Here are only those who were left behind
## on foot, far from home. Everybody else is at home.

const PEOPLE: Array[String] = ["Lin", "Ada", "Edwin", "Maya", "Ravi", "Otto"]

signal overexposed(people: Array[String], vessel: Vessel) ## They are at home already. The vessel is null for somebody on foot.
signal exposed(who: String, vessel: Vessel, level: float) ## One of [constant WARNINGS] is reached.

const LIMIT_DAYS := 20.0 ## So long somebody can stay between the planets without protection.
const WALLS := 0.05 ## This part of the radiation comes through the walls of crew quarters.
const THIN_AIR := 0.6 ## This part comes through the air of a planet that is not Earth.
const PROTECTED := 1.0 ## Up to this height, in radii of Earth, its magnetic field keeps the radiation away.
const WARNINGS: Array[float] = [0.75, 0.95] ## Parts of the limit.
const MOON_DAYS := 1.7 ## A flight to the Moon and back.
const MARS_DAYS := 172.0 ## To Mars and back, with the time of waiting there.

const SKIPS := 1 ## So many flights somebody stays at home after a crash.

var world: IgnWorldView
var fleet: Fleet

## name: {"body", "latitude", "longitude", "heading"}
var _standing: Dictionary[String, Dictionary] = {}
var _figures: Dictionary[String, Placed] = {}
var get_walker := func() -> Array: return [] ## The player on foot: [name, body]. Empty: he is not.
var _dose: Dictionary[String, float] = {} ## Radiation of everybody who is out there. 1 is the limit.
var _seen_at := NAN
var _hurt: Dictionary[String, int] = {} ## Flights that he still has to skip.
var _glowing: Dictionary[String, bool] = {} ## Those of them who were hurt by radiation.
var _has_lifted := false ## Something has left the launch pad since the last mission has ended.


func get_standing() -> Array[String]:
	return _standing.keys()


func get_place(who: String) -> Dictionary:
	return _standing.get(who, {})


func is_at_home(who: String) -> bool:
	return not _standing.has(who) and fleet.find_crew(who) == null


# --- After a crash. Nobody dies: he limps around for a while.

func is_hurt(who: String) -> bool:
	return _hurt.has(who)


func can_fly(who: String) -> bool:
	return is_at_home(who) and not is_hurt(who)


func hurt(who: String, by_radiation := false) -> void:
	_hurt[who] = SKIPS
	if by_radiation:
		_glowing[who] = true
	else:
		_glowing.erase(who)


## He shines blue and ticks until he is well again.
func is_glowing(who: String) -> bool:
	return _glowing.has(who)


## Something has left the launch pad.
func lift_off() -> void:
	_has_lifted = true


## A mission is over, well or badly. One flight less to skip for everybody who has not been part of it.
func end_mission() -> void:
	if not _has_lifted:
		return
	_has_lifted = false
	for who: String in _hurt.keys():
		_hurt[who] -= 1
		if _hurt[who] <= 0:
			_hurt.erase(who)
			_glowing.erase(who)


func write_hurt() -> Dictionary:
	return {"people": _hurt.duplicate(), "glowing": _glowing.keys(), "lifted": _has_lifted}


func read_hurt(data: Dictionary) -> void:
	_hurt.clear()
	for who: String in data.get("people", {}):
		_hurt[who] = int(data["people"][who])
	_glowing.clear()
	for who: String in data.get("glowing", []):
		_glowing[who] = true
	_has_lifted = data.get("lifted", false)


## All who may be asked to fly, the best ones first.
static func get_everybody() -> Array[String]:
	var out: Array[String] = PEOPLE.duplicate()
	out.append_array(Figure.CROWD.slice(0, Figure.VOLUNTEERS))
	return out


## Somebody who can start now. The agency never runs out of people: volunteers come from the crowd.
func get_free(wish := "") -> String:
	if wish != "" and can_fly(wish):
		return wish
	for who in get_everybody():
		if can_fly(who):
			return who
	var number := 1
	while not is_at_home("Recruit %d" % number):
		number += 1
	return "Recruit %d" % number


## Somebody else who is at home.
func get_free_besides(those: Array[String]) -> String:
	for who in get_everybody():
		if can_fly(who) and not who in those:
			return who
	var number := 1
	while not is_at_home("Recruit %d" % number) or "Recruit %d" % number in those:
		number += 1
	return "Recruit %d" % number


# --- Radiation

func _process(_delta: float) -> void:
	var now := world.get_time_seconds()
	var step := now - _seen_at if is_finite(_seen_at) else 0.0
	_seen_at = now
	if step > 0.0:
		live(step)


## So much time passes for everybody.
func live(step: float) -> void:
	var walker: Array = get_walker.call()
	var is_out: bool = not walker.is_empty() and walker[1] != "home"
	for who: String in _dose.keys():
		if is_at_home(who) and not (is_out and who == walker[0]):
			_dose.erase(who)
	for ship in fleet.get_ships():
		if not ship.crew.is_empty():
			_expose(ship.crew.duplicate(), ship.get_beds(), get_rate(ship.instruments.get("body", "home"), ship.instruments.get("height", 0.0)) * step, ship)
	for who in get_standing():
		_expose([who] as Array[String], 0, get_rate(_standing[who]["body"], 0.0) * step, null)
	if is_out:
		_expose([walker[0]] as Array[String], 0, get_rate(walker[1], 0.0) * step, null)


## What somebody without protection collects at this place, in parts of the limit for each second.
func get_rate(body: String, height: float) -> float:
	for def in world.system.bodies:
		if String(def.id) == body:
			var radius: float = def.radius_km * 1000.0
			if body == "home" and height < radius * PROTECTED:
				return 0.0
			# The ground hides a part of the sky, half of it for somebody who stands there.
			var sine := minf(radius / (radius + maxf(height, 0.0)), 1.0)
			var out := 0.5 + 0.5 * sqrt(1.0 - sine * sine)
			if def.air and height < def.air.thickness_km * 1000.0:
				out *= THIN_AIR
			return out / (LIMIT_DAYS * 86400.0)
	return 0.0


func _expose(who: Array[String], beds: int, amount: float, ship: Vessel) -> void:
	if amount <= 0.0:
		return
	var doses: Array[float] = []
	doses.assign(who.map(get_dose))
	_share_out(doses, beds, amount)
	var victims: Array[String] = []
	for k in who.size():
		var before := get_dose(who[k])
		_dose[who[k]] = doses[k]
		if doses[k] >= 1.0:
			victims.append(who[k])
			continue
		for level in WARNINGS:
			if before < level and doses[k] >= level:
				exposed.emit(who[k], ship, level)
	if not victims.is_empty():
		_bring_home(victims, ship)


## The beds are for those who have had the most.
static func _share_out(doses: Array[float], beds: int, amount: float) -> void:
	var order := range(doses.size())
	order.sort_custom(func(a: int, b: int) -> bool: return doses[a] > doses[b])
	for k in order.size():
		doses[order[k]] += amount * (WALLS if k < beds else 1.0)


## Too much. Their ship flies on, also without anybody.
func _bring_home(victims: Array[String], ship: Vessel) -> void:
	for who in victims:
		if ship:
			ship.lose(who)
		elif _standing.has(who):
			pick_up(who)
		_dose.erase(who)
	if ship == null or ship.crew.is_empty():
		end_mission()
	for who in victims:
		hurt(who, true)
	overexposed.emit(victims, ship)


## 0: nothing, 1: the limit.
func get_dose(who: String) -> float:
	return _dose.get(who, 0.0)


func get_worst(vessel: Vessel) -> float:
	return vessel.crew.reduce(func(most: float, who: String) -> float: return maxf(most, get_dose(who)), 0.0)


## The highest dose on board after so much time between the planets.
func forecast(vessel: Vessel, seconds: float) -> float:
	var doses: Array[float] = []
	doses.assign(vessel.crew.map(get_dose))
	return _expect(doses, vessel.get_beds(), seconds / 86400.0)


## The same for a rocket that is still a plan.
static func expect(people: int, beds: int, days: float) -> float:
	var doses: Array[float] = []
	doses.resize(people)
	doses.fill(0.0)
	return _expect(doses, beds, days)


static func _expect(doses: Array[float], beds: int, days: float) -> float:
	if doses.is_empty():
		return 0.0
	const STEPS := 60 # In turns, if there are not enough beds.
	for k in STEPS:
		_share_out(doses, beds, days / LIMIT_DAYS / STEPS)
	return doses.max()


## s until the first one on board reaches the limit, if the ship stays where it is. INF: never.
func get_time_left(vessel: Vessel) -> float:
	var rate := get_rate(vessel.instruments.get("body", "home"), vessel.instruments.get("height", 0.0))
	if rate <= 0.0 or vessel.crew.is_empty():
		return INF
	var beds := vessel.get_beds()
	if beds == 0 or beds >= vessel.crew.size():
		return (1.0 - get_worst(vessel)) / (rate * (WALLS if beds > 0 else 1.0))
	var doses: Array[float] = []
	doses.assign(vessel.crew.map(get_dose))
	var amount := 0.0
	while doses.max() < 1.0:
		_share_out(doses, beds, 0.02)
		amount += 0.02
	return amount / rate


## Those on board who should go home.
func get_exposed(vessel: Vessel) -> Array[String]:
	return vessel.crew.filter(func(who: String) -> bool: return get_dose(who) >= WARNINGS[0])


## "Lin has had 80 % of the radiation that a person can stand". Empty: nobody has had much.
func describe_exposed(vessel: Vessel) -> String:
	var who := get_exposed(vessel)
	if who.is_empty():
		return ""
	return "%s %s had %d %% of the radiation that a person can stand" % [" and ".join(who), "have" if who.size() > 1 else "has", floori(get_worst(vessel) * 100.0)]


func write_doses() -> Dictionary:
	return _dose.duplicate()


func read_doses(data: Dictionary) -> void:
	_dose.clear()
	_seen_at = NAN
	for who: String in data:
		_dose[who] = data[who]


func leave_standing(who: String, place: Dictionary) -> void:
	_standing[who] = place
	_show(who)


func pick_up(who: String) -> void:
	_standing.erase(who)
	if _figures.has(who):
		_figures[who].queue_free()
		_figures.erase(who)


func clear() -> void:
	for who in get_standing():
		pick_up(who)


func _show(who: String) -> void:
	if _figures.has(who):
		_figures[who].queue_free()
	var place := _standing[who]
	var spot := Placed.new()
	spot.world = world
	spot.body = StringName(place["body"])
	spot.latitude = place["latitude"]
	spot.longitude = place["longitude"]
	spot.heading = place["heading"]
	spot.visible_to = 1500.0
	var needs_suit := true
	for def in world.system.bodies:
		if def.id == spot.body:
			needs_suit = Figure.needs_suit(def)
	var figure := Figure.make(who, needs_suit)
	figure.rotation.y = PI # The figures look along +Z.
	spot.add_child(figure)
	add_child(spot)
	Figure.get_player(figure).play(&"idle")
	_figures[who] = spot


func write() -> Dictionary:
	return _standing.duplicate(true)


func read(data: Dictionary) -> void:
	clear()
	for who: String in data:
		leave_standing(who, data[who])
