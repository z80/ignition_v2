class_name MissionRoutes
extends RefCounted
## The chart is a cheap screen. Only a finite-burn solution may become a flight plan.

enum Choice { FIRST, ARRIVAL, SHORTEST, CHEAPEST, BALANCED, CUSTOM }
const LABELS := ["Earliest departure", "Earliest arrival", "Shortest flight", "Lowest Δv", "Balanced", "Custom"]
const WIDTH := 150
const HEIGHT := 84
const DAY := 86400.0
const PREPARE := 90.0
const HOME_RESERVE := 700.0 # Also kept when filling the lander in Mars orbit.
const MARGIN := 0.05


static func available(core: IgnVessel) -> float:
	var result := 0.0
	for stage: Dictionary in core.get_stages():
		if stage.thrust_space > 0.0:
			result += stage.speed_change
	return result


static func reserve(to: StringName) -> float:
	return HOME_RESERVE if to == &"rust" else 0.0


static func affordable(cost: float, budget: float, keep: float) -> bool:
	return cost >= 0.0 and cost * (1.0 + MARGIN) + keep <= budget


static func cost(burns: PackedFloat64Array) -> float:
	var total := 0.0
	for k in range(0, burns.size(), 4):
		total += Vector3(burns[k + 1], burns[k + 2], burns[k + 3]).length()
	return total


static func height(world: IgnWorldView, to: StringName) -> float:
	for body in world.system.bodies:
		if body.id == to:
			return 0.0 if to == &"home" else FlightGuide.get_height_above(body)
	return 0.0


static func chart(core: IgnVessel, world: IgnWorldView, origin: StringName, to: StringName, first: float) -> Dictionary:
	return core.get_transfer_chart(world, origin, to, height(world, to), first, 0.0, WIDTH, HEIGHT)


static func score(mode: int, departure: float, duration: float, price: float, first: float) -> float:
	match mode:
		Choice.FIRST: return departure
		Choice.ARRIVAL: return departure + duration
		Choice.SHORTEST: return duration
		Choice.CHEAPEST: return price
	return price + 0.5 * (departure + duration - first) / DAY


## Each column is a departure, so FIRST can stop at the first affordable column.
static func rank(grid: Dictionary, mode: int, budget: float, keep: float, start := 0) -> Dictionary:
	var best := {}
	var least := INF
	var cheapest := INF
	var costs: PackedFloat32Array = grid.cost
	for x in range(start, WIDTH):
		var departure := lerpf(grid.first, grid.last, float(x) / (WIDTH - 1))
		for y in HEIGHT:
			var price := costs[y * WIDTH + x]
			if not affordable(price, budget, keep):
				continue
			var duration := lerpf(grid.shortest, grid.longest, float(y) / (HEIGHT - 1))
			var value := score(mode, departure, duration, price, grid.first)
			if value < least or (value == least and price < cheapest):
				least = value
				cheapest = price
				best = {"departs": departure, "arrives": departure + duration, "column": x}
		if mode == Choice.FIRST and not best.is_empty():
			break
	return best


static func recommend(core: IgnVessel, world: IgnWorldView, origin: StringName, to: StringName, grid: Dictionary, mode: int, budget: float, start := 0) -> Dictionary:
	var low := height(world, to)
	var keep := reserve(to)
	if mode == Choice.BALANCED and origin != &"sun":
		var balanced := core.find_transfer(world, origin, to, low, grid.first, grid.last)
		if balanced.get("found", false) and affordable(balanced.leave + balanced.stay, budget, keep):
			return balanced
	var dates := rank(grid, mode, budget, keep, start)
	if dates.is_empty():
		return {}
	var chosen := core.get_transfer(world, origin, to, low, dates.departs, dates.arrives)
	if not chosen.get("found", false):
		return {}
	# Refine the first crossing of the budget boundary rather than rounding up a whole column.
	if mode == Choice.FIRST and dates.column > start:
		var step: float = (grid.last - grid.first) / (WIDTH - 1)
		var left: float = dates.departs - step
		var width: float = (grid.longest - grid.shortest) / (HEIGHT - 1)
		while chosen.departs - left > 300.0:
			var mid := 0.5 * (float(chosen.departs) + left)
			var duration: float = chosen.arrives - chosen.departs
			var candidate := {}
			for offset: float in [-1.0, -0.5, 0.0, 0.5, 1.0]:
				var trial := core.get_transfer(world, origin, to, low, mid, mid + clampf(duration + width * offset, grid.shortest, grid.longest))
				if trial.get("found", false) and affordable(trial.leave + trial.stay, budget, keep) and (candidate.is_empty() or trial.leave + trial.stay < candidate.leave + candidate.stay):
					candidate = trial
			if candidate.is_empty():
				left = mid
			else:
				chosen = candidate
			width *= 0.65
	chosen.column = dates.column
	return chosen


## The approximation has no thrust or split-burn information. Check the exact sequence too.
static func validate(vessel: Vessel, to: StringName, route: Dictionary) -> String:
	var core := vessel.core
	var now := core.get_time()
	if route.departs < now + PREPARE or route.arrives <= route.departs:
		return "Departure is stale. Choose a new date in Mission planner."
	var budget := available(core)
	if budget <= 0.0:
		return "No usable rocket thrust."
	if not affordable(route.leave + route.stay, budget, reserve(to)):
		return "Not enough Δv for departure, arrival and reserve. Try Mission planner."
	var burns := core.plan_transfer(vessel.world, to, FlightGuide.get_height_at(vessel, to), route.departs, route.arrives)
	if burns.is_empty():
		return "Cannot reach this encounter from this orbit. Try another date."
	var spent := 0.0
	var end := now + 30.0
	for k in range(0, burns.size(), 4):
		var before := core.get_burn_time(spent)
		spent += Vector3(burns[k + 1], burns[k + 2], burns[k + 3]).length()
		var duration := core.get_burn_time(spent) - before
		if duration <= 0.0 or not is_finite(duration) or burns[k] - 0.5 * duration < end:
			return "Not enough preparation time for the departure burns."
		end = burns[k] + 0.5 * duration
	if end >= route.arrives or not affordable(spent + route.stay, budget, reserve(to)):
		return "The split burns leave too little Δv or time for arrival and reserve."
	route.burns = burns
	route.actual_leave = spent
	return ""


static func nearest(vessel: Vessel, to: StringName) -> Dictionary:
	var origin := StringName(vessel.instruments.body)
	var core := vessel.core
	var budget := available(core)
	var first := core.get_time() + (600.0 if origin == &"sun" else 1800.0)
	var grid := chart(core, vessel.world, origin, to, first)
	var error := "No departure fits the available Δv, capture and reserve. Try Mission planner."
	var column := 0
	while column < WIDTH and not grid.is_empty():
		var option := recommend(core, vessel.world, origin, to, grid, Choice.FIRST, budget, column)
		if option.is_empty():
			break
		error = validate(vessel, to, option)
		if error.is_empty():
			return option
		# Try the unrefined date too when only the edge of this window failed.
		var next: int = option.column
		column = next if next > column and option.departs < lerpf(grid.first, grid.last, float(next) / (WIDTH - 1)) else next + 1
	return {"error": error}
