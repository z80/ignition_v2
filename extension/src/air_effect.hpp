#pragma once

#include <godot_cpp/classes/compositor_effect.hpp>
#include <godot_cpp/classes/image_texture.hpp>
#include <godot_cpp/classes/rd_shader_file.hpp>
#include <godot_cpp/classes/render_data.hpp>
#include <godot_cpp/classes/rendering_device.hpp>
#include <mutex>
#include <vector>

#include "ign/air.hpp"

// Ordered from the ground up. A disabled slot has zero height.
struct CloudLayer {
	godot::Basis to_cloud;
	ign::Quat drift; // Body to pattern; keep the camera translation in double precision.
	double height_km = 0.0, size_km = 1.0, half_km = 0.0, bias = 0.0;
	int seed = 0;
	// The pattern is sampled at the nominal radius even when the surface moves.
	double amplitude_km = 0.0, wavelength_km = 1.0;
	bool cirrus = false;
	float offset_at(const godot::Vector3 &nominal_point_km) const;
};

// Air of one planet as the graphics card needs it.
struct AirForDrawing {
	ign::Air air;
	godot::Ref<godot::ImageTexture> sunlight, scattered, skylight;
	// Place of the origin of the world above this planet, in the axes of the world.
	ign::Vec3 up;
	double height = 0.0;
	ign::Vec3 to_sun;
	godot::Color strength;
	CloudLayer layers[3]; // Low clouds, banks, cirrus.
	int layer_count = 0;
	bool near_volumes = false;
	int planet_index = -1;
	double time = 0.0;
	ign::Quat to_body;
	bool showers = false;
	godot::Basis to_moisture; // Same frame as the CPU weather sample.
};

// Keeps the picture from before transparent things are drawn, so that IgnAirEffect does not lay
// kilometres of air over a flame in front of the sky. Belongs into the same compositor.
class IgnAirBefore : public godot::CompositorEffect {
	GDCLASS(IgnAirBefore, godot::CompositorEffect)

public:
	IgnAirBefore();
	~IgnAirBefore();
	void _render_callback(int32_t type, godot::RenderData *data) override;

protected:
	static void _bind_methods() {}

private:
	godot::Ref<godot::RDShaderFile> shader_file;
	godot::RID shader, pipeline, sampler;
};

// Adds the air of all planets to the finished picture. Belongs into the compositor of the
// environment, so it also works in the editor. IgnWorldView supplies the planets.
class IgnAirEffect : public godot::CompositorEffect {
	GDCLASS(IgnAirEffect, godot::CompositorEffect)

public:
	IgnAirEffect();
	~IgnAirEffect();

	// Farthest planet first.
	void set_planets(std::vector<AirForDrawing> value);
	void reset_cloud_history();
	// Returns false until the render thread has prepared the jet pipeline.
	bool set_jet(int64_t id, const godot::Transform3D &box, double strength, bool reheat);
	void remove_jet(int64_t id);
	godot::Dictionary get_cloud_grid_stats();
	void set_precipitation(double liquid, double frozen);
	void set_storm(double strength, const godot::Vector3 &source, const godot::Vector3 &impact, double pulse);
	void set_rain(double intensity) { set_precipitation(intensity, 0.0); }

	void set_steps(int value) { steps = godot::CLAMP(value, 4, 128); }
	int get_steps() const { return steps; }
	// How much a bright sky hides the stars.
	void set_glare(double value) { glare = value; }
	double get_glare() const { return glare; }

	void _render_callback(int32_t type, godot::RenderData *data) override;

protected:
	static void _bind_methods();

private:
	bool prepare(); // Runs on the render thread.
	// A phase is always reprojected from its last real samples. No copied
	// or interpolated data ever becomes input to the next frame.
	struct Pose {
		godot::Basis to_pattern;
		ign::Vec3 eye_km;
		godot::Vector4 up_height, projection;
		double delta = 0.0;
	};
	struct Grid {
		godot::RID buffer, target;
		uint64_t capacity = 0, frame = 0, generation = 0;
		godot::Vector2i size;
		int planet = -1, mask = 0, next = 0;
		double time = 0.0;
		Pose poses[2][4];
	};
	bool prepare_grid(godot::RenderingDevice *device, Grid &grid, uint64_t bytes);
	void release_grids(godot::RenderingDevice *device);
	int update_history(Grid &grid, const AirForDrawing &planet, const Pose (&current)[2], int mask,
			const godot::Vector2i &size, godot::RID target, godot::PackedFloat32Array &values);

	struct Jet {
		int64_t id;
		godot::Transform3D box;
		double strength;
		bool reheat;
	};
	std::vector<Jet> jets;
	godot::Ref<godot::RDShaderFile> jet_file;
	godot::RID jet_shader, jet_pipeline;
	bool jet_failed = false;
	void draw_jets(godot::RenderingDevice *device, godot::RID target, godot::RID depth, const godot::Vector2i &size,
			const godot::Transform3D &camera, const godot::Projection &projection);

	std::mutex mutex;
	std::vector<AirForDrawing> planets;
	int steps = 32;
	double glare = 800.0;
	double rain = 0.0, snow = 0.0;
	double storm = 0.0, pulse = 0.0;
	godot::Vector3 flash_source, flash_impact;

	godot::Ref<godot::RDShaderFile> shader_file;
	godot::RID shader, pipeline, smooth_sampler, exact_sampler;
	std::vector<godot::RID> buffers;
	bool failed = false;

	// The two eyes of a stereo view must never reuse each other's rays.
	godot::Ref<godot::RDShaderFile> grid_file;
	godot::RID grid_shader, grid_pipeline, empty_grid;
	std::vector<Grid> grids;
	uint64_t frame = 0, generation = 0, rebuilds = 0;
	int last_phase = -1;
	uint32_t rays_per_deck = 0, active_decks = 0;
	bool grid_failed = false;
};
