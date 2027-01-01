#[compute]
#version 450
// One invocation owns an entire ray. Update only the selected parity; the
// other three retain their original samples until their scheduled turn.
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

#include "volume_grid.gdshaderinc"
#include "noise.gdshaderinc"
#include "cloud_field.gdshaderinc"

layout(set = 0, binding = 7, std430) writeonly restrict buffer Grid {
	uint samples[];
} grid;

float volume_density(int index, vec3 offset, float blur) {
	Cloud layer = v.layers[index];
	float radius = v.lengths.x + layer.x.w;
	float r = v.lengths.x + v.up_height.w;
	vec3 up = v.up_height.xyz;
	vec3 pos = up * r + offset;
	float rise = (2.0 * r * dot(up, offset) + dot(offset, offset)) / (length(pos) + r);
	float z = (layer.weather.z + rise) / layer.weather.y;
	if (abs(z) >= 1.0) {
		return 0.0;
	}
	vec3 p = vec3(dot(layer.x.xyz, pos), dot(layer.y.xyz, pos), dot(layer.z.xyz, pos));
	float field = cloud_field(normalize(p) * radius, blur, layer.y.w, layer.z.w) + layer.weather.x;
	if (field < -0.12) {
		return 0.0;
	}
	// Dense centres grow tall, wisps stay shallow. A flatter base and eroded
	// upper lobes give the bank its silhouette when viewed from the side.
	vec3 q = p / (layer.weather.y * 1.10);
	float detail = noise(q) - 0.5;
	if (blur < 0.10) {
		detail += 0.46 * (noise(q * 2.35 + 7.3) - 0.5);
	}
	float crest = smoothstep(-0.45, 1.0, z);
	float edge = field + 0.24 * detail - 0.19 * crest * crest;
	float profile = smoothstep(-1.0, -0.48, z + 0.23 * detail) * (1.0 - smoothstep(0.29, 1.0, z - 0.56 * detail));
	return smoothstep(0.002, 0.25, edge) * profile;
}

void main() {
	ivec2 node = ivec2(gl_GlobalInvocationID.xy);
	int phase = int(v.schedule.x);
	if (phase >= 0) {
		node = node * 2 + parity(phase);
	}
	if (any(greaterThanEqual(node, grid_size()))) {
		return;
	}
	int slot = int(gl_GlobalInvocationID.z);
	int index = first_deck() + slot;
	vec3 ray = normalize(view_ray(vec2(node * GRID_PITCH)));
	vec2 span = volume_interval(index, ray);
	vec3 sun_step = v.to_sun.xyz * v.layers[index].weather.y;
	for (int slice = 0; slice < VOLUME_STEPS; ++slice) {
		vec2 sample_light = vec2(0.0);
		if (span.y > span.x) {
			vec3 pos = ray * slice_distance(span, float(slice) + 0.5);
			float density = volume_density(index, pos, 0.045);
			if (density > 0.0) {
				// Filter fine detail on the longer probe towards the sun.
				float shade = 0.34 * volume_density(index, pos + 0.28 * sun_step, 0.12);
				shade += 0.66 * volume_density(index, pos + 1.02 * sun_step, 0.22);
				sample_light = vec2(density, density * exp(-3.6 * shade));
			}
		}
		// Overwrite misses too. A full rebuild initializes every depth slice.
		int plane = slot * VOLUME_STEPS + slice;
		grid.samples[grid_address(node, plane)] = packHalf2x16(sample_light);
	}
}
