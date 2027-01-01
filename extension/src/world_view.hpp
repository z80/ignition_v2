#pragma once

#include <godot_cpp/classes/camera3d.hpp>
#include <godot_cpp/classes/directional_light3d.hpp>
#include <godot_cpp/classes/environment.hpp>
#include <godot_cpp/classes/mesh_instance3d.hpp>
#include <godot_cpp/classes/node3d.hpp>
#include <godot_cpp/classes/shader_material.hpp>
#include <vector>

#include "air_effect.hpp"
#include "ign/clock.hpp"
#include "star_system.hpp"
#include "surface_view.hpp"
#include "terrain_solid.hpp"
#include "terrain_view.hpp"
#include "vessel.hpp"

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

	// Controlled by the precipitation setting, not the visible cloud count.
	void set_showers(bool value);
	void set_cloud_shadows(bool value);
	bool get_cloud_shadows() const { return cloud_shadows; }
	void set_clouds(bool value);
	bool get_clouds() const { return cloud_quality != 0; }
	void set_cloud_quality(int value);
	int get_cloud_quality() const { return cloud_quality; }
	void set_air_effect(const godot::Ref<IgnAirEffect> &value);
	godot::Ref<IgnAirEffect> get_air_effect() const { return air_effect; }
	void set_sky(const godot::Ref<godot::ShaderMaterial> &value);
	godot::Ref<godot::ShaderMaterial> get_sky() const { return sky; }
	// Its tone mapping follows the light, like the eye: dusk is dim, but not black.
	void set_environment(const godot::Ref<godot::Environment> &value);
	godot::Ref<godot::Environment> get_environment() const { return environment; }
	void set_exposure(double value);
	double get_exposure() const { return exposure; }

	// Smaller is finer.
	void set_pixels_per_cell(double value) { pixels_per_cell = value; }
	double get_pixels_per_cell() const { return pixels_per_cell; }
	// Factor for the distances up to which plants and stones are drawn. For slow computers.
	void set_things_reach(double value);
	double get_things_reach() const { return things_reach; }

	// Lamps around the eye: it does not adapt to the darkness outside. 0: none, 1: as bright as day.
	void set_lamplight(double value) { lamplight = value; }
	double get_lamplight() const { return lamplight; }

	// Puts the origin at a place: Y up, -Z north, X east. Turns with the ground. The altitude
	// counts from the ground, or from the sea.
	void place(const godot::StringName &body_id, double latitude_deg, double longitude_deg, double altitude_m);
	// Moves the origin by some metres, in the axes of the world. Not closer to the ground or the
	// sea than `lowest` metres.
	void move(const godot::Vector3 &offset, double lowest = 0.0);
	// Puts the origin elsewhere without moving anything on the ground: every node that stands in the
	// world must subtract the offset from its position. They hear the signal `origin_moved`.
	void move_origin(const godot::Vector3 &offset);
	// Makes the ground solid around a node, at least this far. 0 ends it. For walking and landing.
	void keep_solid_near(godot::Node3D *node, double reach);
	bool is_solid_near(godot::Node3D *node) const;
	// Something at `at` pushes a body of the ground with the speed `velocity` and at most this
	// impulse (kg m/s). True if it was a stone or the like, which then moves.
	bool push(const godot::RID &body, const godot::Vector3 &at, const godot::Vector3 &velocity, double strongest);
	// Everything that is not where it was generated, by body. For save games.
	godot::Dictionary get_changes() const;
	void set_changes(const godot::Dictionary &value);
	// A crater, or only burnt ground if `depth` is 0. `size`: radius, m. Close to another one, that one grows.
	// Not in the water. Stays until set_changes(). False if nothing has changed.
	bool dig(const godot::StringName &body_id, double latitude_deg, double longitude_deg, double size, double depth, double soot);
	// Of a body: latitude, longitude, radius, depth, soot for each.
	godot::Array get_craters(const godot::StringName &body_id) const;
	godot::Array get_things_near(const godot::Vector3 &point, double reach) const;
	int get_thing_count() const;
	int get_loose_count() const;
	// True: the world stands still relative to the ground. False: relative to the stars.
	// Changing it moves nothing at that moment.
	void set_turning_with_ground(bool value);
	bool is_turning_with_ground() const { return turning; }

	godot::StringName get_reference() const; // The body that is closest in effect.
	double get_height() const; // Above its radius, which is also the height of the sea, m.
	double get_height_above_ground() const; // Or above the sea.
	// Highest ground below or above a point of the world.
	godot::Vector3 get_ground(const godot::Vector3 &point) const;
	// Local weather, or an empty dictionary on bodies without weather.
	godot::Dictionary get_weather(const godot::Vector3 &point) const;
	// Local centres of the three decks in metres above sea level, zero if absent.
	godot::Vector3 get_cloud_heights(const godot::Vector3 &point) const;
	static constexpr int LIGHTNING_WINDOW = 6; // seconds
	godot::Dictionary get_lightning(const godot::Vector3 &point, int64_t slot) const;
	godot::Vector2 get_surface_weather(const godot::Vector3 &point) const;
	bool has_overhangs_near(const godot::Vector3 &point, double reach) const;
	void set_surface_weather(const godot::Vector4 &response, const godot::Ref<godot::Texture2D> &cover, const godot::Transform3D &to_cover);
	// Distance to the ground in a direction, or -1. For clicking into the landscape.
	double get_cave_darkness(const godot::Vector3 &point) const;
	double look_for_ground(const godot::Vector3 &from, const godot::Vector3 &direction) const;
	godot::Vector2 get_place(const godot::Vector3 &point) const; // Latitude and longitude, degrees.
	godot::Vector3 get_point(double latitude_deg, double longitude_deg) const; // On the ground.
	godot::Ref<IgnBodyDef> get_body_def() const; // Of the reference.
	godot::Vector3 get_vertical(const godot::Vector3 &point) const; // Away from the centre.
	double get_height_of(const godot::Vector3 &point) const; // Above the radius, or the sea.
	bool has_sea() const; // Of the reference.
	bool is_terrain_ready() const; // Everything for the present view is built.
	int prepare_arrival(const godot::Vector3 &point, bool collision);
	int get_cube_count() const;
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

	~IgnWorldView();
	// For vessels. A flight is relative to a body, in the fixed axes of the system.
	const ign::System &system_core() const { return star_system->core(); }
	ign::Quat to_fixed() const; // Axes of the world to the fixed axes of the system.
	ign::Vec3 from_flight(const ign::Flight &flight) const; // Place in the world.
	ign::Flight flight_at(const ign::Vec3 &place) const; // At rest relative to the axes.
	ign::AirState air_at(const ign::Flight &flight) const;
	double height_over_ground(const ign::Flight &flight) const; // Or over the sea.
	double height_over_sea(const ign::Flight &flight) const; // Very high if there is none.
	bool is_over_sea(const ign::Flight &flight) const;
	double top_of_air(int index) const; // Or of the highest mountain, if there is no air. Height, m.
	bool has_air(int index) const { return bodies[index].has_air; }
	double ground_height(int index, const ign::Vec3 &direction) const; // Or the sea.
	// The origin of the world goes along with a vessel, and the time is that of its flight.
	void follow(const godot::Ref<IgnVessel> &vessel);
	double get_time_seconds() const { return clock.time(); }
	// For things that stand at a fixed place: Y up, -Z towards `heading` (degrees from north to east).
	godot::Transform3D get_place_transform(double latitude_deg, double longitude_deg, double height, double heading) const;
	// Middle of the reference body, with the axes that turn with it: longitude 0 is +X, the north pole +Y. Good to some centimetres.
	godot::Transform3D get_planet_transform() const;

	void _ready() override;
	void _process(double delta) override;
	void _physics_process(double delta) override;
	godot::PackedStringArray _get_configuration_warnings() const override;

protected:
	static void _bind_methods();
	void _validate_property(godot::PropertyInfo &property) const;

private:
	struct Drawn {
		std::string id;
		godot::MeshInstance3D *node = nullptr;
		godot::Ref<godot::ShaderMaterial> material;
		bool has_air = false;
		double air_density = 0.0;
		godot::Ref<IgnAirDef> atmosphere;
		AirForDrawing air;
		ign::AirTables tables;
		godot::MeshInstance3D *sea = nullptr;
		godot::Ref<godot::ShaderMaterial> ground_material, sea_material;
		std::unique_ptr<TerrainView> terrain;
		std::unique_ptr<SurfaceView> surface;
		bool terrain_shown = false;
		bool wet = false;
		std::vector<ign::TerrainStamp> dug;
	};

	struct Weather {
		float temperature, moisture, amount, rain, storm;
	};
	bool has_weather() const;
	Weather weather_at(const ign::Vec3 &at, double time) const;
	void definition_changed();
	void apply_dug(Drawn &d);
	void rebuild();
	void refresh();
	void place_again();
	void adapt_eye(double height, double sun_up);
	int index_of(const godot::StringName &id) const;
	ign::Vec3 fixed_position() const; // Origin relative to the reference body, fixed axes.
	void use_reference(int index);
	ign::Vec3 to_planet(const godot::Vector3 &point) const; // Reference body, axes that turn with it.
	void update_terrain(const ign::Vec3 *arrival = nullptr);
	void update_solid();
	std::vector<ign::Vec3> heavy_places();
	godot::Camera3D *find_camera() const;

	godot::Ref<IgnSystemDef> definition;
	godot::Ref<IgnStarSystem> star_system;
	ign::Clock clock;
	double time_warp = 0.0;
	godot::StringName body = "home";
	double latitude = 10.0, longitude = 0.0, altitude = 1.7;
	int cloud_quality = 1;
	bool cloud_shadows = false;
	bool showers = false;
	godot::Ref<IgnAirEffect> air_effect;
	uint64_t last_camera = 0, last_followed = 0;
	godot::Ref<godot::ShaderMaterial> sky;
	godot::Ref<godot::Environment> environment;
	double exposure = 3.0, exposure_here = 1.0;
	double pixels_per_cell = 8.0;
	double things_reach = 1.0, lamplight = 0.0;
	bool terrain_outdated = true;
	std::unique_ptr<TerrainSolid> solid;
	std::vector<std::pair<uint64_t, double>> heavy; // Nodes that need solid ground, and how far.

	// The origin: position and axes relative to the reference body, which turn with it or not.
	int reference = 0;
	bool turning = true;
	ign::Vec3 position;
	ign::Quat axes;

	std::vector<Drawn> bodies;
	godot::DirectionalLight3D *sun = nullptr;
	godot::Color sunlight_here, skylight_here;
};
