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
	bool prepare_grid(godot::RenderingDevice *device, uint64_t bytes);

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

	// Frame-local contents, reusable allocation. No per-frame CPU readback.
	godot::Ref<godot::RDShaderFile> grid_file;
	godot::RID grid_shader, grid_pipeline, grid_buffer, empty_grid;
	uint64_t grid_capacity = 0;
	bool grid_failed = false;
};
