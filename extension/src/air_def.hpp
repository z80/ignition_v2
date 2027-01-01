#pragma once

#include <godot_cpp/classes/resource.hpp>

#include "ign/air.hpp"
#include "property_macros.hpp"

// Air of a planet, edited in the inspector. The default is the air of the home planet: as much as
// on Earth, but in a layer that fits a planet of 200 km.
class IgnAirDef : public godot::Resource {
	GDCLASS(IgnAirDef, godot::Resource)

	IGN_PROPERTY(double, thickness_km, 35.0)
	IGN_PROPERTY(double, sunset, 1.0)
	IGN_PROPERTY(bool, breathable, true) // Otherwise people wear a suit.
	IGN_PROPERTY(double, density, 1.225) // At the ground, kg/m^3. For flying.
	// Scattering and absorption at the ground, per 1000 km.
	IGN_PROPERTY(godot::Vector3, gas, godot::Vector3(16.6f, 38.7f, 94.6f))
	IGN_PROPERTY(double, gas_height_km, 2.8)
	IGN_PROPERTY(godot::Vector3, haze, godot::Vector3(11.4f, 11.4f, 11.4f))
	IGN_PROPERTY(godot::Vector3, haze_absorption, godot::Vector3(12.6f, 12.6f, 12.6f))
	IGN_PROPERTY(double, haze_height_km, 0.42)
	IGN_PROPERTY(double, haze_forward, 0.8)
	IGN_PROPERTY(godot::Vector3, layer, godot::Vector3(1.86f, 5.37f, 0.24f))
	IGN_PROPERTY(double, layer_height_km, 8.75)
	IGN_PROPERTY(double, layer_width_km, 5.25)

	// Optional visual layer. Not part of the air tables or flight physics.
	IGN_PROPERTY(double, cloud_height_km, 0.0) // Zero disables clouds.
	IGN_PROPERTY(double, cloud_relief_km, 0.12)
	IGN_PROPERTY(double, cloud_thickness_km, 0.0) // Full depth of local mist; zero keeps the sheet alone.
	IGN_PROPERTY(double, cloud_size_km, 5.0)
	IGN_PROPERTY(double, cloud_speed, 9.0) // Eastward at the equator, m/s.
	IGN_PROPERTY(int, cloud_seed, 1)
	// Medium: optional additional shells, ordered above the original layer.
	IGN_PROPERTY(double, cloud_bank_km, 0.0)
	IGN_PROPERTY(double, cloud_bank_relief_km, 0.30)
	IGN_PROPERTY(double, cloud_bank_speed, 15.0)
	IGN_PROPERTY(double, cloud_cirrus_km, 0.0)
	IGN_PROPERTY(double, cloud_cirrus_relief_km, 0.20)
	IGN_PROPERTY(double, cloud_cirrus_speed, 28.0)

public:
	ign::Air to_core(double radius) const;

protected:
	static void _bind_methods();
};
