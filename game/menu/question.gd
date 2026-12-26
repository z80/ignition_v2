class_name Question
extends Control
## Stops the time and asks. The first button gets the keyboard.

signal answered

var _words: Label
var _answers: HFlowContainer


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	theme = MenuLook.get_theme()
	hide()


func _ready() -> void:
	var shade := ColorRect.new()
	shade.color = Color(0.0, 0.01, 0.03, 0.45)
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(shade)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(620.0, 0.0)
	panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 18)
	panel.add_child(box)
	_words = MenuLook.label(box, "", 20)
	_words.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_answers = HFlowContainer.new()
	_answers.add_theme_constant_override("h_separation", 10)
	_answers.add_theme_constant_override("v_separation", 10)
	box.add_child(_answers)


func _process(_delta: float) -> void:
	if visible:
		MenuLook.fit(self)


## `answers`: [text, action, why it is not possible or nothing] for each button.
func ask(words: String, answers: Array) -> void:
	_words.text = words
	MenuLook.clear(_answers)
	for answer: Array in answers:
		var action: Callable = answer[1]
		var button := MenuLook.button(_answers, answer[0], func() -> void: _on_answer(action), answer[2])
		button.disabled = answer[2] != ""
	get_tree().paused = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	show()
	MenuLook.fit(self)
	for button: Button in _answers.get_children():
		if not button.disabled:
			button.grab_focus(true)
			break


func _on_answer(action: Callable) -> void:
	hide()
	get_tree().paused = false
	action.call()
	answered.emit()


## Escape is the last answer: nothing changes.
func _input(event: InputEvent) -> void:
	if visible and event.is_action_pressed(&"menu"):
		get_viewport().set_input_as_handled()
		(_answers.get_child(-1) as Button).pressed.emit()
