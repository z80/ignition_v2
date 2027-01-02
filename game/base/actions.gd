class_name Actions
extends RefCounted
## All controls of the game. Actions are named after what they do, never after a key.
##
## Each situation has its own set. Navigation is shared by walking and flight.
## Every action has two slots for keys.

enum Set { ALWAYS, ON_FOOT, FLIGHT, SPACE_WALK, HANGAR, MAP, NAVIGATION }

const SLOTS := 2
const SECTION := "controls"
const TITLES := ["Always", "On foot", "In flight", "In space", "In the hangar", "On the map", "Navigation (on foot and in flight)"]
const NOT_YET: Array[Set] = [Set.SPACE_WALK] ## The menu does not show them.

## action: [set, text, first slot, second slot]
const LIST := {
	&"menu": [Set.ALWAYS, "Menu", "key:Escape", "joy:6"],
	&"map": [Set.ALWAYS, "Map", "key:M", "joy:4"],
	&"finish_mission": [Set.ALWAYS, "Finish the mission", "key:Enter", ""],
	&"quick_save": [Set.ALWAYS, "Quick save", "key:F5", ""],
	&"quick_load": [Set.ALWAYS, "Quick load", "key:F9", ""],
	&"screenshot": [Set.ALWAYS, "Screenshot", "key:F12", ""],
	&"time_faster": [Set.ALWAYS, "Faster time", "key:Period", "joy:14"],
	&"time_slower": [Set.ALWAYS, "Slower time", "key:Comma", "joy:13"],
	&"home_base": [Set.NAVIGATION, "Select or clear home base", "key:H", ""],
	&"destinations": [Set.NAVIGATION, "Destinations", "key:K", ""],

	&"walk_forward": [Set.ON_FOOT, "Walk forward", "key:W", "axis:1-"],
	&"walk_back": [Set.ON_FOOT, "Walk back", "key:S", "axis:1+"],
	&"walk_left": [Set.ON_FOOT, "Walk left", "key:A", "axis:0-"],
	&"walk_right": [Set.ON_FOOT, "Walk right", "key:D", "axis:0+"],
	&"jump": [Set.ON_FOOT, "Jump", "key:Space", "joy:0"],
	&"sprint": [Set.ON_FOOT, "Run", "key:Shift", "joy:7"],
	&"use": [Set.ON_FOOT, "Use, enter", "key:F", "joy:2"],
	&"talk": [Set.ON_FOOT, "Talk", "key:T", "joy:3"],
	&"next_ship": [Set.ALWAYS, "Next person on board or at the base", "key:BracketRight", ""],
	&"last_ship": [Set.ALWAYS, "Previous person on board or at the base", "key:BracketLeft", ""],
	&"other_ship": [Set.ALWAYS, "Next ship with a crew", "key:BackSlash", ""],
	&"pointer": [Set.ON_FOOT, "Mouse pointer, while held", "key:Tab", ""],
	&"change_view": [Set.ON_FOOT, "Through the eyes, from behind", "key:V", "joy:9"],
	&"camera_closer": [Set.ON_FOOT, "Camera closer", "mouse:4", ""],
	&"camera_farther": [Set.ON_FOOT, "Camera farther away", "mouse:5", ""],

	&"pitch_down": [Set.FLIGHT, "Nose down", "key:W", "axis:1-"],
	&"pitch_up": [Set.FLIGHT, "Nose up", "key:S", "axis:1+"],
	&"yaw_left": [Set.FLIGHT, "Turn left", "key:A", "axis:0-"],
	&"yaw_right": [Set.FLIGHT, "Turn right", "key:D", "axis:0+"],
	&"roll_left": [Set.FLIGHT, "Roll left", "key:Q", "axis:2-"],
	&"roll_right": [Set.FLIGHT, "Roll right", "key:E", "axis:2+"],
	&"throttle_up": [Set.FLIGHT, "More thrust", "key:Shift", "axis:5+"],
	&"throttle_down": [Set.FLIGHT, "Less thrust", "key:Ctrl", "axis:4+"],
	&"throttle_full": [Set.FLIGHT, "Full thrust", "key:Z", ""],
	&"wheel_brake": [Set.FLIGHT, "Hold airbrakes / wheel brakes", "key:B", ""],
	&"brake_chute": [Set.FLIGHT, "Deploy / retract brake chute", "key:C", ""],
	&"throttle_cut": [Set.FLIGHT, "Engines off", "key:X", "joy:1"],
	&"stage": [Set.FLIGHT, "Next stage", "key:Space", "joy:0"],
	&"stabilise": [Set.FLIGHT, "ATT: hold the attitude", "key:T", "joy:3"],
	&"switch_camera": [Set.FLIGHT, "View: surface, free orbit, launch crowd", "key:V", ""],
	&"leave_vessel": [Set.FLIGHT, "Leave the vessel", "key:F", "joy:2"],
	&"aim_forward": [Set.FLIGHT, "AIM: nose along the flight", "key:1", "joy:11"],
	&"aim_backward": [Set.FLIGHT, "AIM: nose against the flight", "key:2", "joy:12"],
	&"aim_guide": [Set.FLIGHT, "AIM: nose to the orange ring", "key:3", "joy:9"],
	&"aim_target": [Set.FLIGHT, "AIM: nose to the target", "key:4", ""],
	&"target": [Set.FLIGHT, "Next target ship", "key:Y", ""],
	&"target_port": [Set.FLIGHT, "Next docking port of the target", "key:P", ""],
	&"own_port": [Set.FLIGHT, "Next docking port of this ship", "key:O", ""],
	&"gas": [Set.FLIGHT, "RCS: cold gas thrusters", "key:R", ""],
	&"push_left": [Set.FLIGHT, "Cold gas: push left", "key:Left", ""],
	&"push_right": [Set.FLIGHT, "Cold gas: push right", "key:Right", ""],
	&"push_up": [Set.FLIGHT, "Cold gas: push up", "key:Up", ""],
	&"push_down": [Set.FLIGHT, "Cold gas: push down", "key:Down", ""],
	&"push_away": [Set.FLIGHT, "Cold gas: push away from you", "key:PageUp", ""],
	&"push_closer": [Set.FLIGHT, "Cold gas: push towards you", "key:PageDown", ""],
	&"undock": [Set.FLIGHT, "Docked ships: undock, steer", "key:U", ""],
	&"next_step": [Set.FLIGHT, "Plan the next step", "key:N", ""],
	&"afterburner": [Set.FLIGHT, "Toggle jet afterburner", "key:J", ""],
	&"legs": [Set.FLIGHT, "Landing legs / jet wheels", "key:L", ""],
	&"autopilot": [Set.FLIGHT, "AP: autopilot", "key:G", "joy:10"],
	&"map_focus_next": [Set.FLIGHT, "Hold to inspect parts; map: focus ship or planet", "key:Tab", ""],
	&"zoom_in": [Set.FLIGHT, "Camera closer", "mouse:4", ""],
	&"zoom_out": [Set.FLIGHT, "Camera farther away", "mouse:5", ""],

	&"move_forward": [Set.SPACE_WALK, "Move forward", "key:W", "axis:1-"],
	&"move_back": [Set.SPACE_WALK, "Move back", "key:S", "axis:1+"],
	&"move_left": [Set.SPACE_WALK, "Move left", "key:A", "axis:0-"],
	&"move_right": [Set.SPACE_WALK, "Move right", "key:D", "axis:0+"],
	&"move_up": [Set.SPACE_WALK, "Move up", "key:Shift", "axis:5+"],
	&"move_down": [Set.SPACE_WALK, "Move down", "key:Ctrl", "axis:4+"],
	&"board": [Set.SPACE_WALK, "Enter", "key:F", "joy:2"],

	&"place_part": [Set.HANGAR, "Place part", "mouse:1", "joy:0"],
	&"copy_part": [Set.HANGAR, "Copy part", "mouse:3", "joy:3"],
	&"delete_part": [Set.HANGAR, "Remove part", "key:Delete", "joy:1"],
	&"rotate_part_left": [Set.HANGAR, "Rotate part left", "key:Q", "joy:9"],
	&"rotate_part_right": [Set.HANGAR, "Rotate part right", "key:E", "joy:10"],
	&"cycle_mount": [Set.HANGAR, "Next assembly mount", "key:R", ""],
	&"symmetry": [Set.HANGAR, "Radial symmetry", "key:X", "joy:2"],
	&"build_horizontal": [Set.HANGAR, "Horizontal / upright", "key:H", ""],
	&"build_mirror": [Set.HANGAR, "Mirror left and right", "key:B", ""],
	&"view_up": [Set.HANGAR, "Move camera pivot up", "key:W", ""],
	&"view_down": [Set.HANGAR, "Move camera pivot down", "key:S", ""],
	&"focus_part": [Set.HANGAR, "Focus on part", "key:F", ""],
	&"frame_rocket": [Set.HANGAR, "Fit rocket and resume auto framing", "key:Home", ""],
}

static var active_set := Set.MAP


## Creates the actions with the keys chosen by the player.
static func install() -> void:
	for action: StringName in LIST:
		if not InputMap.has_action(action):
			InputMap.add_action(action)
		InputMap.action_set_deadzone(action, Settings.get_value("pad", "dead_zone"))
	activate(active_set)


static func _applies(group: Set, situation: Set) -> bool:
	return group == Set.ALWAYS or group == situation or (group == Set.NAVIGATION and situation in [Set.ON_FOOT, Set.FLIGHT])


## Switches to the controls of another situation.
static func activate(new_set: Set) -> void:
	active_set = new_set
	for action: StringName in LIST:
		InputMap.action_erase_events(action)
		if _applies(LIST[action][0], new_set):
			for slot in SLOTS:
				var event := text_to_event(get_binding(action, slot))
				if event:
					InputMap.action_add_event(action, event)


static func get_binding(action: StringName, slot: int) -> String:
	return Settings.get_value(SECTION, "%s.%d" % [action, slot], LIST[action][2 + slot])


## How far the mouse turns the view, after the wishes of the player.
static func get_view_change(event: InputEventMouseMotion) -> Vector2:
	var speed: float = Settings.get_value("game", "mouse_speed")
	return event.relative * Vector2(speed, -speed if Settings.get_value("game", "invert_mouse") else speed)


## An empty text removes the key.
static func bind(action: StringName, slot: int, binding: String) -> void:
	Settings.set_value(SECTION, "%s.%d" % [action, slot], binding)
	activate(active_set)


static func reset() -> void:
	Settings.clear_section(SECTION)
	activate(active_set)


## Other actions that would react to the same key in the same situation.
static func conflicts(action: StringName, binding: String) -> Array[StringName]:
	var found: Array[StringName] = []
	var own_set: Set = LIST[action][0]
	for other: StringName in LIST:
		var other_set: Set = LIST[other][0]
		if other == action or not (_applies(own_set, other_set) or _applies(other_set, own_set)):
			continue
		for slot in SLOTS:
			if binding != "" and get_binding(other, slot) == binding:
				found.append(other)
				break
	return found


## What hints in the game show, for example "Space".
static func label(action: StringName) -> String:
	for slot in SLOTS:
		var binding := get_binding(action, slot)
		if binding != "":
			return label_of(binding)
	return "-"


## Shared by the hangar and the Controls page, including remapped keys.
static func hangar_camera_help() -> String:
	var text := "Right-drag to orbit the rocket. Scroll to zoom.\n"
	text += "Move the pivot up or down with %s / %s, Shift + wheel, or by dragging the middle mouse button. " % [label(&"view_up"), label(&"view_down")]
	if get_binding(&"copy_part", 0) == "mouse:3" or get_binding(&"copy_part", 1) == "mouse:3":
		text += "A middle click without dragging copies a part. "
	text += "\nPoint at a part and press %s to orbit around it. " % label(&"focus_part")
	text += "Panning, zooming or focusing keeps that section in view as you build. "
	text += "Press %s to fit the whole rocket and resume automatic framing." % label(&"frame_rocket")
	text += "\n%s changes between upright and horizontal building. In horizontal view the pivot moves along the fuselage. " % label(&"build_horizontal")
	text += "%s toggles left/right mirroring; %s selects radial copies." % [label(&"build_mirror"), label(&"symmetry")]
	text += "\nPick a wing and open Controls to hinge its trailing edge. In horizontal view, hold Pitch, Roll or Yaw in the wind tunnel to test the mounted surfaces. Hold Shift for the opposite direction."
	return text


static func label_of(binding: String) -> String:
	const BUTTONS := {1: "Left button", 2: "Right button", 3: "Middle button", 4: "Wheel up", 5: "Wheel down"}
	const PAD := {0: "Pad A", 1: "Pad B", 2: "Pad X", 3: "Pad Y", 4: "Pad Back", 6: "Pad Start", 7: "Left stick press", 8: "Right stick press",
		9: "Pad LB", 10: "Pad RB", 11: "Pad up", 12: "Pad down", 13: "Pad left", 14: "Pad right"}
	const AXES := {0: "Left stick x", 1: "Left stick y", 2: "Right stick x", 3: "Right stick y", 4: "Left trigger", 5: "Right trigger"}
	var event := text_to_event(binding)
	if event is InputEventKey:
		var layout_key := KEY_NONE
		if DisplayServer.get_name() != "headless":
			layout_key = DisplayServer.keyboard_get_keycode_from_physical(event.physical_keycode)
		const SIGNS := {KEY_BRACKETLEFT: "[", KEY_BRACELEFT: "[", KEY_BRACKETRIGHT: "]", KEY_BRACERIGHT: "]", KEY_BACKSLASH: "\\", KEY_BAR: "\\"}
		var key: Key = layout_key if layout_key != KEY_NONE else event.physical_keycode
		return SIGNS.get(key, OS.get_keycode_string(key))
	if event is InputEventMouseButton:
		return BUTTONS.get(event.button_index, "Mouse button %d" % event.button_index)
	if event is InputEventJoypadButton:
		return PAD.get(event.button_index, "Pad button %d" % event.button_index)
	if event is InputEventJoypadMotion:
		var axis: String = AXES.get(event.axis, "Axis %d" % event.axis)
		return axis if event.axis in [4, 5] else "%s %s" % [axis, "+" if event.axis_value > 0.0 else "-"]
	return "-"


## Keys are stored by their place on the keyboard, so WASD also works on other keyboard layouts.
static func event_to_text(event: InputEvent) -> String:
	if event is InputEventKey:
		var code: Key = event.physical_keycode if event.physical_keycode != KEY_NONE else event.keycode
		return "key:" + OS.get_keycode_string(code)
	if event is InputEventMouseButton:
		return "mouse:%d" % event.button_index
	if event is InputEventJoypadButton:
		return "joy:%d" % event.button_index
	if event is InputEventJoypadMotion:
		return "axis:%d%s" % [event.axis, "+" if event.axis_value >= 0.0 else "-"]
	return ""


static func text_to_event(text: String) -> InputEvent:
	var kind := text.get_slice(":", 0)
	var value := text.substr(kind.length() + 1)
	match kind:
		"key":
			var code := OS.find_keycode_from_string(value)
			if code != KEY_NONE:
				var event := InputEventKey.new()
				event.physical_keycode = code
				return event
		"mouse":
			var event := InputEventMouseButton.new()
			event.button_index = value.to_int() as MouseButton
			return event
		"joy":
			var event := InputEventJoypadButton.new()
			event.button_index = value.to_int() as JoyButton
			return event
		"axis":
			var event := InputEventJoypadMotion.new()
			event.axis = value.to_int() as JoyAxis
			event.axis_value = -1.0 if value.ends_with("-") else 1.0
			return event
	return null
