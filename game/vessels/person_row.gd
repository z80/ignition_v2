extends HBoxContainer
## One person in a list: face, name, and radiation as a bar with a number. The same on board and at the base.

signal chosen(who: String)
signal dropped_on(who: String, on: String) ## Somebody else was dragged onto this face.

const FACE := 34.0
const BLUE := Color(0.35, 0.75, 1.0)
const RED := Color(1.0, 0.35, 0.25)

var who := ""
var face := Button.new()

var _name := Label.new()
var _bar := ProgressBar.new()
var _number := Label.new()


func _init(new_who: String, is_me: bool, can_drag := false) -> void:
	who = new_who
	add_theme_constant_override("separation", 6)
	face.focus_mode = Control.FOCUS_NONE # Space is for the next stage.
	face.custom_minimum_size = Vector2(FACE, FACE)
	face.icon = Figure.get_face(who)
	face.expand_icon = true
	face.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	face.text = "" if face.icon else who.left(1)
	face.tooltip_text = "This is you: %s" % who if is_me else "Continue as %s" % who
	frame(face, FlightHud.ORANGE if is_me else Color(0.55, 0.62, 0.7, 0.7), 2 if is_me else 1)
	face.pressed.connect(func() -> void: chosen.emit(who))
	if can_drag:
		face.set_drag_forwarding(_begin_drag, func(_at: Vector2, _data: Variant) -> bool: return false, Callable())
	add_child(face)
	var right := VBoxContainer.new()
	right.add_theme_constant_override("separation", 0)
	right.alignment = BoxContainer.ALIGNMENT_CENTER
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(right)
	_name.text = who
	_name.add_theme_font_size_override("font_size", 13)
	_name.add_theme_color_override("font_color", FlightHud.ORANGE if is_me else FlightHud.PALE)
	_name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	right.add_child(_name)
	var line := HBoxContainer.new()
	right.add_child(line)
	_bar.max_value = 1.0
	_bar.step = 0.001
	_bar.show_percentage = false
	_bar.custom_minimum_size.y = 7.0
	_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	for state: String in ["background", "fill"]:
		var look := StyleBoxFlat.new()
		look.bg_color = Color.WHITE if state == "fill" else Color(1.0, 1.0, 1.0, 0.22)
		look.set_corner_radius_all(3)
		_bar.add_theme_stylebox_override(state, look)
	line.add_child(_bar)
	_number.add_theme_font_size_override("font_size", 12)
	_number.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_number.custom_minimum_size.x = 38.0
	line.add_child(_number)


## The border and the colours of a face, or of a free place.
static func frame(button: Button, border: Color, wide: int) -> void:
	for state: String in ["normal", "hover", "pressed", "disabled"]:
		var look := StyleBoxFlat.new()
		look.bg_color = Color(0.35, 0.45, 0.58, 0.75 if state == "hover" else 0.4) if state != "disabled" else Color(0.2, 0.25, 0.32, 0.25)
		look.set_corner_radius_all(6)
		look.set_border_width_all(wide)
		look.border_color = border
		look.set_content_margin_all(1.0)
		button.add_theme_stylebox_override(state, look)


func show_dose(dose: float) -> void:
	_bar.value = dose
	_bar.modulate = RED if dose >= Agency.WARNINGS[0] else BLUE
	_number.text = "%d %%" % floori(dose * 100.0)
	_number.add_theme_color_override("font_color", RED if dose >= Agency.WARNINGS[0] else FlightHud.DIM)
	_bar.tooltip_text = "Radiation: 100 % is what a person can stand"


## Instead of the bar.
func show_words(words: String) -> void:
	_bar.hide()
	_number.text = words
	_number.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_number.add_theme_color_override("font_color", FlightHud.DIM)


func _begin_drag(_at: Vector2) -> Variant:
	var picture := TextureRect.new()
	picture.texture = face.icon
	picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	picture.size = Vector2.ONE * FACE * 1.2
	picture.modulate.a = 0.85
	face.set_drag_preview(picture)
	return {"person": who}
