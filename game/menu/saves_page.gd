class_name SavesPage
extends MenuPage
## The list of save games, for loading and for saving.

signal chosen(save_name: String)

const SECTION := &"flight"

var saves := false ## Otherwise it loads.
var suggestion := "" ## Name for a new save game.

var _new: HBoxContainer
var _name: LineEdit
var _list: VBoxContainer


func _init() -> void:
	super("Load a game")
	_new = HBoxContainer.new()
	box.add_child(_new)
	_name = LineEdit.new()
	_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name.max_length = 60
	_name.text_submitted.connect(func(_text: String) -> void: _save_new())
	_new.add_child(_name)
	MenuLook.button(_new, "Save under this name", _save_new)
	_list = MenuLook.list(box)


func refresh() -> void:
	set_title("Save the game" if saves else "Load a game")
	_new.visible = saves
	_name.text = suggestion
	MenuLook.clear(_list)
	var infos := Saves.get_infos(SECTION)
	if infos.is_empty():
		MenuLook.label(_list, "There are no save games yet.", 17, MenuLook.DIM)
	for info in infos:
		if not (saves and info.get("automatic", false)):
			_make_line(info)


func _save_new() -> void:
	var save_name := _name.text.strip_edges()
	if save_name == "":
		_name.grab_focus()
		return
	chosen.emit(save_name)


func _make_line(info: Dictionary) -> void:
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", 10)
	_list.add_child(line)
	var card := Button.new()
	card.custom_minimum_size.y = 104.0
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(card)
	var save_name: String = info["name"]
	card.pressed.connect(func() -> void:
		Sound.play(&"click")
		if saves and card.tooltip_text == "":
			# Only the second click overwrites.
			card.tooltip_text = "Click again to overwrite it."
			(card.get_meta(&"words") as Label).text = "Overwrite \"%s\"? Click once more." % save_name
			return
		chosen.emit(save_name))
	var inside := HBoxContainer.new()
	inside.mouse_filter = Control.MOUSE_FILTER_IGNORE
	inside.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 6)
	inside.add_theme_constant_override("separation", 14)
	card.add_child(inside)
	var picture := TextureRect.new()
	picture.texture = Saves.get_picture(save_name)
	picture.custom_minimum_size = Vector2(164, 92)
	picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	inside.add_child(picture)
	var words := VBoxContainer.new()
	words.mouse_filter = Control.MOUSE_FILTER_IGNORE
	words.alignment = BoxContainer.ALIGNMENT_CENTER
	inside.add_child(words)
	card.set_meta(&"words", MenuLook.label(words, info.get("title", save_name), 19))
	MenuLook.label(words, info.get("place", ""), 15, MenuLook.DIM)
	var played := FlightHud.time(info.get("played", 0.0))
	MenuLook.label(words, "%s    played %s" % [info["saved_at"], played], 15, MenuLook.DIM)
	var remove := MenuLook.button(line, "Delete", func() -> void: pass)
	remove.pressed.connect(func() -> void:
		if remove.text != "Really?":
			remove.text = "Really?"
			return
		Saves.delete(save_name)
		refresh())
