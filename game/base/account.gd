class_name Account
extends RefCounted
## Money, science and materials, with a list of where they came from and where they went.

const LONGEST_LIST := 500

var amounts: Dictionary[StringName, float] = {}
## Entries: resource, amount, reason, time.
var bookings: Array[Dictionary] = []


func get_amount(resource: StringName) -> float:
	return amounts.get(resource, 0.0)


## [param costs]: resource -> amount.
func can_pay(costs: Dictionary) -> bool:
	for resource: StringName in costs:
		if get_amount(resource) < costs[resource]:
			return false
	return true


## Pays everything or nothing.
func pay(costs: Dictionary, reason: String, time: float) -> bool:
	if not can_pay(costs):
		return false
	for resource: StringName in costs:
		book(resource, -costs[resource], reason, time)
	return true


func book(resource: StringName, amount: float, reason: String, time: float) -> void:
	amounts[resource] = get_amount(resource) + amount
	bookings.append({"resource": resource, "amount": amount, "reason": reason, "time": time})
	if bookings.size() > LONGEST_LIST:
		bookings.pop_front()


func write() -> Dictionary:
	return {"amounts": amounts, "bookings": bookings}


func read(data: Dictionary) -> void:
	amounts.clear()
	bookings.clear()
	for resource: String in data.get("amounts", {}):
		amounts[StringName(resource)] = data["amounts"][resource]
	for entry: Dictionary in data.get("bookings", []):
		entry["resource"] = StringName(entry["resource"])
		bookings.append(entry)
