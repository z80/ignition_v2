class_name PauseMenu
extends Control
## Opens with Escape and stops the time.

signal back_to_pad(rocket: StringName) ## Empty: the same rocket again.
signal to_hangar
signal opened
signal closed

var _box: VBoxContainer


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_preset(Control.PRESET_FULL_RECT)
	hide()


func _ready() -> void:
	var shade := ColorRect.new()
	shade.color = Color(0.0, 0.01, 0.03, 0.55)
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(shade)
	_box = VBoxContainer.new()
	_box.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_box.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_box.grow_vertical = Control.GROW_DIRECTION_BOTH
	_box.add_theme_constant_override("separation", 12)
	add_child(_box)
	var title := Label.new()
	title.text = "Ignition"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 44)
	_box.add_child(title)
	_button("Continue", close)
	_button("The same rocket again", _start.bind(&""))
	_button("To the hangar", func() -> void:
		close()
		to_hangar.emit())
	_button("New flight: Sparrow, to orbit and back", _start.bind(&"Sparrow"))
	_button("New flight: Heron, to the Moon", _start.bind(&"Heron"))
	_button("Quit", func() -> void: get_tree().quit())


func _start(rocket: StringName) -> void:
	close()
	back_to_pad.emit(rocket)


func _button(text: String, action: Callable) -> void:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(420, 48)
	button.add_theme_font_size_override("font_size", 20)
	button.pressed.connect(action)
	_box.add_child(button)


func _input(event: InputEvent) -> void:
	if event.is_action_pressed(&"menu"):
		if visible:
			close()
		else:
			open()
		get_viewport().set_input_as_handled()


func open() -> void:
	show()
	get_tree().paused = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	(_box.get_child(1) as Button).grab_focus()
	opened.emit()


func close() -> void:
	hide()
	get_tree().paused = false
	closed.emit()
