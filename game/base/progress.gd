extends Node
## What the player has reached and may use. Autoload [code]Progress[/code].
##
## The rest of the game only asks these questions. In the sandbox the answer is always yes; other
## modes change the answers here and nothing else.

signal technology_unlocked(technology: StringName)

const SANDBOX := &"sandbox"
const DISCOVERY := &"discovery"
const CAREER := &"career"

var mode := SANDBOX
var account := Account.new()

var _unlocked: Dictionary[StringName, bool] = {}


func _ready() -> void:
	Saves.register(&"progress", 1, _write, _read)


## [param item] is a part or anything else with a property [code]required_technology[/code].
func can_use(item: Object) -> bool:
	var technology: Variant = item.get(&"required_technology")
	return technology == null or is_unlocked(StringName(technology))


func is_unlocked(technology: StringName) -> bool:
	return mode == SANDBOX or technology == &"" or _unlocked.has(technology)


func unlock(technology: StringName) -> void:
	if not _unlocked.has(technology):
		_unlocked[technology] = true
		technology_unlocked.emit(technology)


## [param costs]: resource -> amount, for example [code]{&"money": 1200.0}[/code].
func can_pay(costs: Dictionary) -> bool:
	return mode != CAREER or account.can_pay(costs)


func pay(costs: Dictionary, reason: String, time: float) -> bool:
	return mode != CAREER or account.pay(costs, reason, time)


func start_new(new_mode: StringName) -> void:
	mode = new_mode
	account = Account.new()
	_unlocked.clear()


func _write() -> Dictionary:
	return {"mode": mode, "unlocked": _unlocked.keys(), "account": account.write()}


func _read(data: Dictionary) -> void:
	start_new(StringName(data.get("mode", SANDBOX)))
	for technology: String in data.get("unlocked", []):
		_unlocked[StringName(technology)] = true
	account.read(data.get("account", {}))
