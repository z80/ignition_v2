extends PanelContainer
## Everybody at the base as whom the player can go on. The keys go through the same faces.

signal chosen(who: String)

const PersonRow := preload("res://vessels/person_row.gd")

var _rows := VBoxContainer.new()
var _shown := ""


func _init() -> void:
	var look := StyleBoxFlat.new()
	look.bg_color = FlightHud.PANEL
	look.set_corner_radius_all(8)
	look.set_content_margin_all(9.0)
	add_theme_stylebox_override("panel", look)
	custom_minimum_size.x = 176.0
	_rows.add_theme_constant_override("separation", 4)
	add_child(_rows)
	hide()


## `people`: in this order. `me`: the player.
func show_people(people: Array[String], me: String, agency: Agency) -> void:
	show()
	var s := MenuLook.get_scale(get_viewport())
	scale = Vector2.ONE * s
	position = Vector2(10.0, 10.0) * s
	var key := str([people, me, people.map(agency.is_hurt)])
	if key == _shown:
		return
	_shown = key
	for child in _rows.get_children():
		_rows.remove_child(child)
		child.queue_free()
	for who in people:
		var line := PersonRow.new(who, who == me)
		line.show_words("Skips %d flight%s" % [agency.get_skips(who), "" if agency.get_skips(who) == 1 else "s"] if agency.is_hurt(who) else "Ready to fly")
		line.chosen.connect(func(one: String) -> void: chosen.emit(one))
		_rows.add_child(line)
	var hint := Label.new()
	hint.text = "%s %s, or hold %s and click" % [Actions.label(&"last_ship"), Actions.label(&"next_ship"), Actions.label(&"pointer")]
	hint.add_theme_font_size_override("font_size", 11)
	hint.add_theme_color_override("font_color", FlightHud.DIM)
	_rows.add_child(hint)
	size = Vector2.ZERO
