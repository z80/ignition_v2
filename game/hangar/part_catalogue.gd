class_name PartCatalogue
## All parts that exist: every scene in res://parts. The name of the file is the permanent name.

const FOLDER := "res://parts/"

static var _infos: Dictionary[StringName, PartInfo] = {}


static func get_all() -> Array[PartInfo]:
	if _infos.is_empty():
		for file in ResourceLoader.list_directory(FOLDER):
			if file.ends_with(".tscn"):
				var info := PartInfo.new()
				if info.read(StringName(file.get_basename()), load(FOLDER + file)):
					_infos[info.id] = info
	var out: Array[PartInfo] = []
	out.assign(_infos.values())
	out.sort_custom(func(a: PartInfo, b: PartInfo) -> bool:
		return a.price < b.price if a.category == b.category else a.category < b.category)
	return out


## Null for a part that does not exist, for example in a rocket from somebody else.
static func get_info(id: StringName) -> PartInfo:
	if _infos.is_empty():
		get_all()
	return _infos.get(id)


static func make(id: StringName) -> RocketPart:
	return get_info(id).scene.instantiate()
