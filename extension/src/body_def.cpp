#include "body_def.hpp"

using namespace godot;

void IgnBodyDef::set_air(const Ref<IgnAirDef> &value) {
	const Callable changed(this, "_air_changed");
	if (air.is_valid() && air->is_connected("changed", changed)) {
		air->disconnect("changed", changed);
	}
	air = value;
	if (air.is_valid() && !air->is_connected("changed", changed)) {
		air->connect("changed", changed);
	}
	emit_changed();
}

double IgnBodyDef::get_mu() const {
	const double r = radius_km * 1000.0;
	return surface_gravity * r * r;
}

double IgnBodyDef::get_orbital_speed() const { return Math::sqrt(surface_gravity * radius_km * 1000.0); }
double IgnBodyDef::get_escape_speed() const { return Math::sqrt(2.0 * surface_gravity * radius_km * 1000.0); }

ign::Body IgnBodyDef::to_core(int parent) const {
	constexpr double degree = ign::pi / 180.0;
	ign::Body body;
	body.id = String(id).utf8().get_data();
	body.parent = parent;
	body.mu = get_mu();
	body.radius = radius_km * 1000.0;
	body.rotation_period = rotation_period_hours * 3600.0;
	body.rotation_axis = ign::Vec3(Math::sin(axial_tilt * degree), Math::cos(axial_tilt * degree), 0.0);
	if (parent >= 0) {
		body.orbit = ign::Elements::from_semi_major_axis(semi_major_axis_km * 1000.0, eccentricity, inclination * degree,
				ascending_node * degree, argument_of_periapsis * degree, mean_anomaly * degree);
	}
	return body;
}

void IgnBodyDef::_bind_methods() {
	const char *angle = "0,360,0.001,degrees,or_less,or_greater";
	IGN_BIND(IgnBodyDef, Variant::STRING_NAME, id, PROPERTY_HINT_PLACEHOLDER_TEXT, "permanent name, never changes");
	IGN_BIND(IgnBodyDef, Variant::STRING, display_name, PROPERTY_HINT_NONE, "");
	IGN_BIND(IgnBodyDef, Variant::STRING_NAME, parent_id, PROPERTY_HINT_PLACEHOLDER_TEXT, "empty for the central star");
	IGN_BIND(IgnBodyDef, Variant::COLOR, color, PROPERTY_HINT_COLOR_NO_ALPHA, "");
	ADD_GROUP("Body", "");
	IGN_BIND(IgnBodyDef, Variant::FLOAT, radius_km, PROPERTY_HINT_RANGE, "0.1,1000000,0.1,exp,suffix:km");
	IGN_BIND(IgnBodyDef, Variant::FLOAT, surface_gravity, PROPERTY_HINT_RANGE, "0.001,300,0.001,exp,suffix:m/s\u00b2");
	IGN_BIND(IgnBodyDef, Variant::FLOAT, rotation_period_hours, PROPERTY_HINT_RANGE, "-10000,10000,0.0001,suffix:h");
	IGN_BIND(IgnBodyDef, Variant::FLOAT, axial_tilt, PROPERTY_HINT_RANGE, "0,180,0.01,degrees");
	ClassDB::bind_method(D_METHOD("set_air", "air"), &IgnBodyDef::set_air);
	ClassDB::bind_method(D_METHOD("get_air"), &IgnBodyDef::get_air);
	ClassDB::bind_method(D_METHOD("_air_changed"), &IgnBodyDef::air_changed);
	ADD_PROPERTY(PropertyInfo(Variant::OBJECT, "air", PROPERTY_HINT_RESOURCE_TYPE, "IgnAirDef"), "set_air", "get_air");
	ADD_GROUP("Orbit", "");
	IGN_BIND(IgnBodyDef, Variant::FLOAT, semi_major_axis_km, PROPERTY_HINT_RANGE, "0,10000000000,1,exp,suffix:km");
	IGN_BIND(IgnBodyDef, Variant::FLOAT, eccentricity, PROPERTY_HINT_RANGE, "0,0.99,0.0001");
	IGN_BIND(IgnBodyDef, Variant::FLOAT, inclination, PROPERTY_HINT_RANGE, "0,180,0.001,degrees");
	IGN_BIND(IgnBodyDef, Variant::FLOAT, ascending_node, PROPERTY_HINT_RANGE, angle);
	IGN_BIND(IgnBodyDef, Variant::FLOAT, argument_of_periapsis, PROPERTY_HINT_RANGE, angle);
	IGN_BIND(IgnBodyDef, Variant::FLOAT, mean_anomaly, PROPERTY_HINT_RANGE, angle);

	ADD_GROUP("Look (provisional)", "");
	IGN_BIND(IgnBodyDef, Variant::FLOAT, sea_share, PROPERTY_HINT_RANGE, "0,1,0.01");
	IGN_BIND(IgnBodyDef, Variant::COLOR, sea_color, PROPERTY_HINT_COLOR_NO_ALPHA, "");

	ClassDB::bind_method(D_METHOD("get_mu"), &IgnBodyDef::get_mu);
	ClassDB::bind_method(D_METHOD("get_orbital_speed"), &IgnBodyDef::get_orbital_speed);
	ClassDB::bind_method(D_METHOD("get_escape_speed"), &IgnBodyDef::get_escape_speed);
}
