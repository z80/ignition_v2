class_name MenuLook
## Colours, sizes and building blocks of all menus.

const PALE := Color(0.93, 0.95, 0.98)
const DIM := Color(0.70, 0.75, 0.82)
const ORANGE := Color(1.0, 0.62, 0.2)
const RED := Color(1.0, 0.45, 0.35)
const DARK := Color(0.035, 0.05, 0.075, 0.90)
const FIELD := Color(0.13, 0.17, 0.23, 0.92)

static var _theme: Theme


## Size of everything: the height of the window, times the wish of the player.
static func get_scale(view: Viewport) -> float:
	# In a tiny window nothing can be read, but everything can still be drawn.
	return maxf(view.get_visible_rect().size.y / 900.0, 0.25) * float(Settings.get_value("access", "text_size"))


## Fills the window with a control whose texts keep their size relative to it.
static func fit(control: Control) -> void:
	var factor := get_scale(control.get_viewport())
	control.scale = Vector2.ONE * factor
	control.size = control.get_viewport().get_visible_rect().size / factor


static func box(color: Color, margin := 10.0, border := Color.TRANSPARENT, radius := 7) -> StyleBoxFlat:
	var out := StyleBoxFlat.new()
	out.bg_color = color
	out.set_corner_radius_all(radius)
	out.set_content_margin_all(margin)
	if border.a > 0.0:
		out.border_color = border
		out.set_border_width_all(2)
	return out


static func get_theme() -> Theme:
	if _theme:
		return _theme
	_theme = Theme.new()
	_theme.default_font_size = 17
	for type: String in ["Button", "OptionButton", "MenuButton"]:
		_theme.set_stylebox("normal", type, box(FIELD, 9.0))
		_theme.set_stylebox("hover", type, box(Color(0.22, 0.28, 0.37, 0.96), 9.0))
		_theme.set_stylebox("pressed", type, box(Color(0.42, 0.29, 0.13, 0.96), 9.0))
		_theme.set_stylebox("hover_pressed", type, box(Color(0.48, 0.33, 0.15, 0.96), 9.0))
		_theme.set_stylebox("disabled", type, box(Color(FIELD, 0.45), 9.0))
		_theme.set_stylebox("focus", type, box(Color.TRANSPARENT, 9.0, ORANGE))
		_theme.set_color("font_color", type, PALE)
		_theme.set_color("font_hover_color", type, Color.WHITE)
		_theme.set_color("font_disabled_color", type, Color(DIM, 0.5))
	for type: String in ["LineEdit", "SpinBox"]:
		_theme.set_stylebox("normal", type, box(Color(0.02, 0.03, 0.05, 0.9), 8.0))
		_theme.set_stylebox("focus", type, box(Color.TRANSPARENT, 8.0, ORANGE))
	for type: String in ["CheckButton", "HSlider"]:
		_theme.set_stylebox("focus", type, box(Color.TRANSPARENT, 4.0, ORANGE))
	_theme.set_stylebox("slider", "HSlider", box(Color(0.25, 0.31, 0.40), 3.0, Color.TRANSPARENT, 3))
	_theme.set_stylebox("grabber_area", "HSlider", box(ORANGE.darkened(0.15), 3.0, Color.TRANSPARENT, 3))
	_theme.set_stylebox("grabber_area_highlight", "HSlider", box(ORANGE, 3.0, Color.TRANSPARENT, 3))
	_theme.set_stylebox("panel", "PanelContainer", box(DARK, 18.0, Color.TRANSPARENT, 10))
	_theme.set_stylebox("panel", "TooltipPanel", box(Color(0.02, 0.03, 0.05, 0.96), 8.0))
	return _theme


static func label(parent: Node, text: String, points := 17, color := PALE) -> Label:
	var out := Label.new()
	out.text = text
	out.add_theme_font_size_override("font_size", points)
	out.add_theme_color_override("font_color", color)
	parent.add_child(out)
	return out


static func button(parent: Node, text: String, action: Callable, hint := "", sound := &"click") -> Button:
	var out := Button.new()
	out.text = text
	out.tooltip_text = hint
	out.pressed.connect(func() -> void:
		Sound.play(sound)
		action.call())
	parent.add_child(out)
	return out


## A list that scrolls. Returns the box for its lines.
static func list(parent: Node, separation := 8) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	parent.add_child(scroll)
	var out := VBoxContainer.new()
	out.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	out.add_theme_constant_override("separation", separation)
	scroll.add_child(out)
	return out


static func clear(parent: Node) -> void:
	for child in parent.get_children():
		parent.remove_child(child)
		child.queue_free()
