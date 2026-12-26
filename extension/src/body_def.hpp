#pragma once

#include <godot_cpp/classes/resource.hpp>

#include "ign/system.hpp"
#include "property_macros.hpp"

// Description of a star, planet or moon, edited in the inspector.
class IgnBodyDef : public godot::Resource {
	GDCLASS(IgnBodyDef, godot::Resource)

	IGN_PROPERTY(godot::StringName, id, "")
	IGN_PROPERTY(godot::String, display_name, "")
	IGN_PROPERTY(godot::StringName, parent_id, "")
	IGN_PROPERTY(godot::Color, color, godot::Color(0.7f, 0.7f, 0.7f))

	IGN_PROPERTY(double, radius_km, 200.0)
	IGN_PROPERTY(double, surface_gravity, 9.81)
	IGN_PROPERTY(double, rotation_period_hours, 24.0)
	IGN_PROPERTY(double, axial_tilt, 0.0)

	IGN_PROPERTY(double, semi_major_axis_km, 0.0)
	IGN_PROPERTY(double, eccentricity, 0.0)
	IGN_PROPERTY(double, inclination, 0.0)
	IGN_PROPERTY(double, ascending_node, 0.0)
	IGN_PROPERTY(double, argument_of_periapsis, 0.0)
	IGN_PROPERTY(double, mean_anomaly, 0.0)

public:
	double get_mu() const; // m^3/s^2
	double get_orbital_speed() const; // m/s, just above the ground
	double get_escape_speed() const; // m/s
	ign::Body to_core(int parent) const;

protected:
	static void _bind_methods();
};
