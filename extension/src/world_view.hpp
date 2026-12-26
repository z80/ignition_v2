#pragma once

#include <godot_cpp/classes/directional_light3d.hpp>
#include <godot_cpp/classes/environment.hpp>
#include <godot_cpp/classes/mesh_instance3d.hpp>
#include <godot_cpp/classes/node3d.hpp>
#include <godot_cpp/classes/shader_material.hpp>
#include <vector>

#include "air_effect.hpp"
#include "ign/clock.hpp"
#include "star_system.hpp"

// A place in a star system in real size: one unit is one metre, and everything from a pebble to
// the farthest planet is in one scene. There is no switch between near and far.
//
// The origin of the world is the place itself, so everything close to it is exact. While
// travelling, the world moves around the origin: call move().
class IgnWorldView : public godot::Node3D {
	GDCLASS(IgnWorldView, godot::Node3D)

public:
	void set_system(const godot::Ref<IgnSystemDef> &value);
	godot::Ref<IgnSystemDef> get_system() const { return definition; }
	void set_time_days(double value);
	double get_time_days() const { return clock.time() / 86400.0; }
	void set_time_warp(double value);
	double get_time_warp() const { return time_warp; }

	// Where the origin is at the start, and in the editor.
	void set_body(const godot::StringName &value);
	godot::StringName get_body() const { return body; }
	void set_latitude(double value);
	double get_latitude() const { return latitude; }
	void set_longitude(double value);
	double get_longitude() const { return longitude; }
	void set_altitude(double value);
	double get_altitude() const { return altitude; }

	void set_air_effect(const godot::Ref<IgnAirEffect> &value);
	godot::Ref<IgnAirEffect> get_air_effect() const { return air_effect; }
	void set_sky(const godot::Ref<godot::ShaderMaterial> &value);
	godot::Ref<godot::ShaderMaterial> get_sky() const { return sky; }
	// Its tone mapping follows the light, like the eye: dusk is dim, but not black.
	void set_environment(const godot::Ref<godot::Environment> &value);
	godot::Ref<godot::Environment> get_environment() const { return environment; }
	void set_exposure(double value);
	double get_exposure() const { return exposure; }

	// Puts the origin at a place: Y up, -Z north, X east. Turns with the ground.
	void place(const godot::StringName &body_id, double latitude_deg, double longitude_deg, double altitude_m);
	// Moves the origin by some metres, in the axes of the world. Not below `lowest` metres.
	void move(const godot::Vector3 &offset, double lowest = 0.0);
	// True: the world stands still relative to the ground. False: relative to the stars.
	// Changing it moves nothing at that moment.
	void set_turning_with_ground(bool value);
	bool is_turning_with_ground() const { return turning; }

	godot::StringName get_reference() const; // The body that is closest in effect.
	double get_height() const; // Above its ground, m.
	godot::Vector3 get_up() const;
	double get_current_latitude() const; // Degrees.
	double get_current_longitude() const;
	// Direction to a body and distance to its centre.
	godot::Vector3 get_direction(const godot::StringName &id) const;
	double get_distance(const godot::StringName &id) const;
	double get_sun_elevation() const; // Degrees above the horizon.
	godot::Color get_sunlight() const; // At the origin; 1 without air.
	godot::Color get_skylight() const;
	double get_current_exposure() const { return exposure_here; }

	void _ready() override;
	void _process(double delta) override;
	godot::PackedStringArray _get_configuration_warnings() const override;

protected:
	static void _bind_methods();
	void _validate_property(godot::PropertyInfo &property) const;

private:
	struct Drawn {
		godot::MeshInstance3D *node = nullptr;
		godot::Ref<godot::ShaderMaterial> material;
		bool has_air = false;
		AirForDrawing air;
		ign::AirTables tables;
	};

	void definition_changed();
	void rebuild();
	void refresh();
	void place_again();
	void adapt_eye(double height, double sun_up);
	int index_of(const godot::StringName &id) const;
	ign::Quat to_fixed() const; // Axes of the world to the fixed axes of the system.
	ign::Vec3 fixed_position() const; // Origin relative to the reference body, fixed axes.
	void use_reference(int index);

	godot::Ref<IgnSystemDef> definition;
	godot::Ref<IgnStarSystem> star_system;
	ign::Clock clock;
	double time_warp = 0.0;
	godot::StringName body = "home";
	double latitude = 10.0, longitude = 0.0, altitude = 1.7;
	godot::Ref<IgnAirEffect> air_effect;
	godot::Ref<godot::ShaderMaterial> sky;
	godot::Ref<godot::Environment> environment;
	double exposure = 3.0, exposure_here = 1.0;

	// The origin: position and axes relative to the reference body, which turn with it or not.
	int reference = 0;
	bool turning = true;
	ign::Vec3 position;
	ign::Quat axes;

	std::vector<Drawn> bodies;
	godot::DirectionalLight3D *sun = nullptr;
	godot::Color sunlight_here, skylight_here;
};
