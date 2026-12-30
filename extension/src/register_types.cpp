#include <gdextension_interface.h>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/godot.hpp>

#include "air_def.hpp"
#include "air_effect.hpp"
#include "body_def.hpp"
#include "space_view.hpp"
#include "star_system.hpp"
#include "surface_def.hpp"
#include "system_def.hpp"
#include "terrain_def.hpp"
#include "vessel.hpp"
#include "world_view.hpp"

using namespace godot;

namespace {

void initialize(ModuleInitializationLevel level) {
	if (level != MODULE_INITIALIZATION_LEVEL_SCENE) {
		return;
	}
	// Normal classes also run in the editor, so the editor shows what the game shows.
	GDREGISTER_CLASS(IgnAirDef);
	GDREGISTER_CLASS(IgnSurfaceRule);
	GDREGISTER_CLASS(IgnTerrainLayer);
	GDREGISTER_CLASS(IgnCaveSettings);
	GDREGISTER_CLASS(IgnTerrainStamp);
	GDREGISTER_CLASS(IgnTerrainScatter);
	GDREGISTER_CLASS(IgnTerrainPath);
	GDREGISTER_CLASS(IgnTerrainDef);
	GDREGISTER_CLASS(IgnBodyDef);
	GDREGISTER_CLASS(IgnSystemDef);
	GDREGISTER_CLASS(IgnStarSystem);
	GDREGISTER_CLASS(IgnSpaceView);
	GDREGISTER_CLASS(IgnAirEffect);
	GDREGISTER_CLASS(IgnAirBefore);
	GDREGISTER_CLASS(IgnVessel);
	GDREGISTER_CLASS(IgnWorldView);
}

void terminate(ModuleInitializationLevel level) {
	if (level == MODULE_INITIALIZATION_LEVEL_SCENE) {
		// While threads still run: afterwards the end of the program would wait for them for ever.
		IgnVessel::forget_wind_tables();
		// Godot keeps helper objects of this library for its own singletons. godot-cpp releases them
		// only at the core level, which a library that starts at the scene level never reaches.
		// Without this, Godot calls code that is already gone, at the end or after a hot reload.
		ClassDB::deinitialize(GDEXTENSION_INITIALIZATION_CORE);
	}
}

} // namespace

extern "C" {

GDExtensionBool GDE_EXPORT ignition_library_init(GDExtensionInterfaceGetProcAddress get_proc_address, GDExtensionClassLibraryPtr library, GDExtensionInitialization *initialization) {
	const GDExtensionBinding::InitObject init(get_proc_address, library, initialization);
	init.register_initializer(initialize);
	init.register_terminator(terminate);
	init.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
	return init.init();
}
}
