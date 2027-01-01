class_name RocketsPage
extends MenuPage
## Rockets that can go to the launch pad at once: the ready-made ones, and those of the player.

signal chosen(design: VesselDesign)

var show_prebuilt := func() -> bool: return true
var vehicle_folder := VesselDesign.FOLDER
var _list: VBoxContainer


func _init() -> void:
	super("Choose a vehicle", 700.0, 560.0)
	_list = MenuLook.list(box)


func refresh() -> void:
	MenuLook.clear(_list)
	if show_prebuilt.call():
		MenuLook.label(_list, "Ready-made", 17, MenuLook.DIM)
		for title: StringName in ReadyMade.get_titles():
			_add(ReadyMade.get_design(title))
	MenuLook.label(_list, "Yours", 17, MenuLook.DIM)
	var own := VesselDesign.get_saved_titles(vehicle_folder)
	for title in own:
		_add(VesselDesign.load_file(VesselDesign.path_of(title, vehicle_folder)))
	if own.is_empty():
		MenuLook.label(_list, "Vehicles that you save in the hangar appear here.", 15, MenuLook.DIM)


func _add(design: VesselDesign) -> void:
	if design == null or not design.has(&"is_command"):
		return
	var button := MenuLook.button(_list, "%s, %s    (%d parts)" % [design.title, design.describe_goal(), design.parts.size()], func() -> void: chosen.emit(design))
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.custom_minimum_size.y = 46.0
