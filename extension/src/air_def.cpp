#include "air_def.hpp"

using namespace godot;

ign::Air IgnAirDef::to_core(double radius) const {
	const auto per_meter = [](const Vector3 &v) { return ign::Vec3(v.x, v.y, v.z) * 1e-6; };
	ign::Air air;
	air.radius = radius;
	air.thickness = thickness_km * 1000.0;
	air.gas = per_meter(gas);
	air.gas_height = gas_height_km * 1000.0;
	air.haze = per_meter(haze);
	air.haze_absorption = per_meter(haze_absorption);
	air.haze_height = haze_height_km * 1000.0;
	air.haze_forward = haze_forward;
	air.layer = per_meter(layer);
	air.layer_height = layer_height_km * 1000.0;
	air.layer_width = layer_width_km * 1000.0;
	air.sunset = sunset;
	return air;
}

void IgnAirDef::_bind_methods() {
	IGN_BIND(IgnAirDef, Variant::FLOAT, thickness_km, PROPERTY_HINT_RANGE, "1,1000,0.1,exp,suffix:km");
	IGN_BIND(IgnAirDef, Variant::FLOAT, sunset, PROPERTY_HINT_RANGE, "1,6,0.05");
	IGN_BIND(IgnAirDef, Variant::BOOL, breathable, PROPERTY_HINT_NONE, "");
	IGN_BIND(IgnAirDef, Variant::FLOAT, density, PROPERTY_HINT_RANGE, "0,100,0.0001,exp,suffix:kg/m\u00b3");
	ADD_GROUP("Clouds", "cloud_");
	IGN_BIND(IgnAirDef, Variant::FLOAT, cloud_height_km, PROPERTY_HINT_RANGE, "0,100,0.01,suffix:km");
	IGN_BIND(IgnAirDef, Variant::FLOAT, cloud_relief_km, PROPERTY_HINT_RANGE, "0,1,0.01,suffix:km");
	IGN_BIND(IgnAirDef, Variant::FLOAT, cloud_thickness_km, PROPERTY_HINT_RANGE, "0,5,0.01,suffix:km");
	IGN_BIND(IgnAirDef, Variant::FLOAT, cloud_size_km, PROPERTY_HINT_RANGE, "0.1,500,0.1,exp,suffix:km");
	IGN_BIND(IgnAirDef, Variant::FLOAT, cloud_speed, PROPERTY_HINT_RANGE, "-100,100,0.1,suffix:m/s");
	IGN_BIND(IgnAirDef, Variant::INT, cloud_seed, PROPERTY_HINT_RANGE, "0,65535,1");
	IGN_BIND(IgnAirDef, Variant::FLOAT, cloud_bank_km, PROPERTY_HINT_RANGE, "0,100,0.01,suffix:km");
	IGN_BIND(IgnAirDef, Variant::FLOAT, cloud_bank_relief_km, PROPERTY_HINT_RANGE, "0,1,0.01,suffix:km");
	IGN_BIND(IgnAirDef, Variant::FLOAT, cloud_bank_speed, PROPERTY_HINT_RANGE, "-100,100,0.1,suffix:m/s");
	IGN_BIND(IgnAirDef, Variant::FLOAT, cloud_cirrus_km, PROPERTY_HINT_RANGE, "0,100,0.01,suffix:km");
	IGN_BIND(IgnAirDef, Variant::FLOAT, cloud_cirrus_relief_km, PROPERTY_HINT_RANGE, "0,1,0.01,suffix:km");
	IGN_BIND(IgnAirDef, Variant::FLOAT, cloud_cirrus_speed, PROPERTY_HINT_RANGE, "-100,100,0.1,suffix:m/s");
	ADD_GROUP("Gas", "gas");
	IGN_BIND(IgnAirDef, Variant::VECTOR3, gas, PROPERTY_HINT_RANGE, "0,1000,0.1,or_greater");
	IGN_BIND(IgnAirDef, Variant::FLOAT, gas_height_km, PROPERTY_HINT_RANGE, "0.1,200,0.01,exp,suffix:km");
	ADD_GROUP("Haze", "haze");
	IGN_BIND(IgnAirDef, Variant::VECTOR3, haze, PROPERTY_HINT_RANGE, "0,1000,0.1,or_greater");
	IGN_BIND(IgnAirDef, Variant::VECTOR3, haze_absorption, PROPERTY_HINT_RANGE, "0,1000,0.1,or_greater");
	IGN_BIND(IgnAirDef, Variant::FLOAT, haze_height_km, PROPERTY_HINT_RANGE, "0.05,100,0.01,exp,suffix:km");
	IGN_BIND(IgnAirDef, Variant::FLOAT, haze_forward, PROPERTY_HINT_RANGE, "0,0.95,0.01");
	ADD_GROUP("Absorbing layer", "layer");
	IGN_BIND(IgnAirDef, Variant::VECTOR3, layer, PROPERTY_HINT_RANGE, "0,1000,0.01,or_greater");
	IGN_BIND(IgnAirDef, Variant::FLOAT, layer_height_km, PROPERTY_HINT_RANGE, "0,500,0.01,suffix:km");
	IGN_BIND(IgnAirDef, Variant::FLOAT, layer_width_km, PROPERTY_HINT_RANGE, "0.1,200,0.01,suffix:km");
}
