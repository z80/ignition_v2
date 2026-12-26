#pragma once

#include <godot_cpp/classes/array_mesh.hpp>
#include <godot_cpp/classes/mesh_instance3d.hpp>
#include <godot_cpp/classes/node3d.hpp>
#include <godot_cpp/classes/shader_material.hpp>
#include <godot_cpp/classes/sphere_mesh.hpp>
#include <future>
#include <vector>

#include "ign/clock.hpp"
#include "star_system.hpp"
#include "vessel.hpp"

// Draws a star system: bodies and their orbits. Works the same way in the editor and in the game.
class IgnSpaceView : public godot::Node3D {
	GDCLASS(IgnSpaceView, godot::Node3D)

public:
	void set_system(const godot::Ref<IgnSystemDef> &value);
	godot::Ref<IgnSystemDef> get_system() const { return definition; }
	// The body in the middle of the view. Everything is calculated relative to it.
	void set_focus(const godot::StringName &value);
	godot::StringName get_focus() const { return focus; }
	void set_time_days(double value);
	double get_time_days() const { return clock.time() / 86400.0; }
	void set_time_warp(double value);
	double get_time_warp() const { return time_warp; }
	void set_km_per_unit(double value);
	double get_km_per_unit() const { return km_per_unit; }
	void set_orbit_width(double value);
	double get_orbit_width() const { return orbit_width; }
	void set_orbit_points(int value);
	int get_orbit_points() const { return orbit_points; }
	void set_smallest_body(double value);
	double get_smallest_body() const { return smallest_body; }

	// Draws the path of a vessel too.
	void set_vessel(const godot::Ref<IgnVessel> &value);
	// Everything at once, for every picture.
	void show_moment(const godot::StringName &body, double days, const godot::Ref<IgnVessel> &value);
	godot::Dictionary get_vessel_points() const;
	// Other vessels: their orbits as thin pale lines.
	void set_others(const godot::Array &value);
	godot::Vector3 get_place_of(const godot::Ref<IgnVessel> &value) const;
	// What the path of the vessel offers for marks and for the mouse, if IgnVessel.predict() was called.
	// Dictionaries with "kind" (lowest, highest, burn, body, hit), "place", "time", "height", "body",
	// "index" (of a burn) and, for burns, "forward", "sideways", "outward".
	godot::Array get_path_marks() const;
	// Points of the drawn path and their times.
	godot::PackedVector3Array get_path_places() const;
	godot::PackedFloat64Array get_path_times() const;

	// Position of a body in this node's own coordinates.
	godot::Vector3 get_body_position(const godot::StringName &id) const;
	// A place on its ground.
	godot::Vector3 get_place_position(const godot::StringName &id, double latitude, double longitude) const;
	// Vertices of the drawn orbit of a body; for tests.
	godot::PackedVector3Array get_orbit_line(const godot::StringName &id) const;
	godot::Ref<IgnStarSystem> get_star_system() const { return star_system; }

	void _ready() override;
	void _process(double delta) override;
	godot::PackedStringArray _get_configuration_warnings() const override;

protected:
	static void _bind_methods();
	void _notification(int what);
	void _validate_property(godot::PropertyInfo &property) const;

private:
	void definition_changed();
	void rebuild(); // After a change of the system.
	void refresh(); // After a change of time or view.
	void create_materials();
	int focus_index() const;
	struct LinePoint {
		godot::Vector3 position;
		float part; // 0 at the body, 1 after one revolution.
	};
	std::vector<LinePoint> orbit_line(int index) const;
	std::vector<LinePoint> vessel_line(const ign::Flight &flight) const;
	// Where a leg is drawn: a point of it at a time, in the coordinates of this node.
	bool leg_place(const ign::Leg &leg, const ign::Vec3 &r, double time, ign::Vec3 &out) const;

	godot::Ref<IgnSystemDef> definition;
	godot::Ref<IgnStarSystem> star_system;
	godot::StringName focus;
	ign::Clock clock;
	double time_warp = 0.0;
	godot::Ref<IgnVessel> vessel;
	std::vector<godot::Ref<IgnVessel>> others;
	godot::Color vessel_color = godot::Color(1.0f, 0.62f, 0.2f);
	double km_per_unit = 1000.0;
	double orbit_width = 2.0;
	double smallest_body = 3.0;
	int orbit_points = 512;

	std::vector<godot::MeshInstance3D *> spheres;
	std::vector<godot::Ref<godot::ShaderMaterial>> body_materials;
	std::vector<godot::Color> colors;
	godot::MeshInstance3D *orbits = nullptr;
	godot::Ref<godot::ArrayMesh> orbit_mesh;
	godot::Ref<godot::SphereMesh> sphere_mesh;
	godot::Ref<godot::ShaderMaterial> orbit_material;
	godot::Ref<godot::Shader> body_shader;

	// Heights of the ground for the look of the bodies, calculated in the background.
	void take_relief();
	struct Relief {
		int body;
		std::future<std::vector<float>> heights;
	};
	std::vector<Relief> relief;
};
