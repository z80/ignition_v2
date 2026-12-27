class_name MissionsPage
extends MenuPage
## Mission control: every vessel, everybody who is out there on foot, and what is left of old stages.

signal chosen(line: Dictionary)
signal removed(line: Dictionary)
signal fetched(line: Dictionary)
signal targeted(line: Dictionary)

## Returns one Dictionary for each line: "title", "place", "next", "problem" (why the player cannot go
## there, or nothing), "here" (that is where he is), "key" for the owner, "can_remove", "can_fetch",
## "can_target", "is_target".
var get_lines := func() -> Array: return []

var _list: VBoxContainer
var _age := 0.0


func _init() -> void:
	super("Mission control", 940.0, 640.0)
	_list = MenuLook.list(box)


func refresh() -> void:
	MenuLook.clear(_list)
	var lines: Array = get_lines.call()
	if lines.is_empty():
		MenuLook.label(_list, "No vessel is out there yet.", 17, MenuLook.DIM)
	for line: Dictionary in lines:
		_add(line)


func _add(line: Dictionary) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	_list.add_child(row)
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", MenuLook.box(MenuLook.FIELD, 9.0))
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(card)
	var words := VBoxContainer.new()
	card.add_child(words)
	MenuLook.label(words, line["title"], 19, MenuLook.ORANGE if line.get("here", false) else MenuLook.PALE)
	MenuLook.label(words, line["place"], 15, MenuLook.DIM)
	if line.get("next", "") != "":
		MenuLook.label(words, line["next"], 15, Color(0.6, 0.85, 1.0))
	if line.get("here", false):
		MenuLook.label(row, "You are here  ", 16, MenuLook.DIM)
	elif line.has("problem"):
		var go := MenuLook.button(row, "Go there", func() -> void: chosen.emit(line), line["problem"])
		go.disabled = line["problem"] != ""
		go.custom_minimum_size.x = 110.0
	if line.get("can_target", false):
		var aim := MenuLook.button(row, "Target", func() -> void:
			targeted.emit(line)
			refresh(), "The ship to meet and to dock with.")
		aim.disabled = line.get("is_target", false)
	if line.get("can_fetch", false):
		MenuLook.button(row, "Bring home", func() -> void:
			fetched.emit(line)
			refresh(), "Everybody goes back to the launch pad.")
	if line.get("can_remove", false):
		var remove := MenuLook.button(row, "Remove", func() -> void: pass, "Nobody is on board. It disappears for good.")
		remove.pressed.connect(func() -> void:
			if remove.text != "Really?":
				remove.text = "Really?"
				return
			removed.emit(line)
			refresh())
