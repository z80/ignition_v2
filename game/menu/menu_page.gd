class_name MenuPage
extends PanelContainer
## One page of the menus, in the middle of the window.

signal left ## Back to the page before.

var box: VBoxContainer
var _title: Label


func _init(title := "", wide := 900.0, high := 660.0) -> void:
	custom_minimum_size = Vector2(wide, high)
	set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	grow_horizontal = Control.GROW_DIRECTION_BOTH
	grow_vertical = Control.GROW_DIRECTION_BOTH
	box = VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	add_child(box)
	var head := HBoxContainer.new()
	box.add_child(head)
	_title = MenuLook.label(head, title, 28)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	MenuLook.button(head, "  Back  ", func() -> void: left.emit(), "Escape", &"back")
	hide()


func set_title(title: String) -> void:
	_title.text = title


## Is called every time the page appears.
func refresh() -> void:
	pass


## Escape was pressed. True if the page needs it itself.
func takes_escape() -> bool:
	return false
