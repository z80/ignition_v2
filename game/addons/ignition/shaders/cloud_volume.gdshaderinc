// High only. Cache a tile's 3x3 neighbourhood in workgroup memory. Every
// boundary value comes from the same node in the viewport-wide grid.
layout(set = 0, binding = 7, std430) readonly restrict buffer Grid {
	uint samples[];
} grid;

const int TILE_RAYS = 9;
const float SHEET_FADE_START = 0.54;
shared vec2 volume_grid[2 * VOLUME_STEPS * TILE_RAYS];
shared uint occupied[2];

float sheet_weight(float distance, float reach) {
	return smoothstep(SHEET_FADE_START * reach, reach, distance);
}

void load_volume(int index) {
	int lane = int(gl_LocalInvocationIndex);
	int slice = lane / TILE_RAYS;
	if (slice >= VOLUME_STEPS) {
		return;
	}
	ivec2 corner = ivec2(lane % 3, (lane / 3) % 3);
	ivec2 node = 2 * ivec2(gl_WorkGroupID.xy) + corner;
	vec2 sample_light = vec2(0.0);
	// A partial tile may have a whole unused cell beyond the last pixel.
	if (all(lessThan(node, grid_size()))) {
		int plane = (index - first_deck()) * VOLUME_STEPS + slice;
		sample_light = unpackHalf2x16(grid.samples[grid_address(node, plane)]);
		if (sample_light.x > 0.0) {
			atomicOr(occupied[index], 1u << slice);
		}
	}
	volume_grid[index * VOLUME_STEPS * TILE_RAYS + lane] = sample_light;
}

// Integrate front to back. Interpolate weather, never scene depth: the final step
// is cut at this pixel's first opaque surface, including the near side of a vessel.
void volume_crossing(Air air, int index, vec3 ray, float end, inout vec3 light, inout vec3 pass) {
	uint mask = occupied[index];
	if (mask == 0u) {
		return;
	}
	vec2 span = volume_interval(index, ray);
	float start = max(span.x, 0.006);
	float stop = min(span.y, end);
	if (stop <= start) {
		return;
	}
	vec2 p = (vec2(gl_LocalInvocationID.xy) + 0.5) / float(GRID_PITCH);
	vec2 uv = fract(p);
	int base = index * VOLUME_STEPS * TILE_RAYS + int(p.y) * 3 + int(p.x);
	float visibility = 1.0;
	float lit = 0.0;
	float distance_sum = 0.0;
	while (mask != 0u) {
		int n = findLSB(mask);
		mask &= mask - 1u;
		// Use this slice's own bounds, not the end of the last nonempty slice.
		float previous = max(start, slice_distance(span, float(n)));
		if (previous >= stop) {
			break;
		}
		float next = min(stop, slice_distance(span, float(n + 1)));
		int i = base + TILE_RAYS * n;
		vec2 sample_light = mix(mix(volume_grid[i], volume_grid[i + 1], uv.x),
				mix(volume_grid[i + 3], volume_grid[i + 4], uv.x), uv.y);
		float opacity = 1.0 - exp(-20.0 * sample_light.x * max(next - previous, 0.0));
		float weight = visibility * opacity;
		lit += weight * sample_light.y / max(sample_light.x, 0.0001);
		distance_sum += weight * (next + previous) * 0.5;
		visibility -= weight;
		if (visibility < 0.008 || next >= stop) {
			break;
		}
	}
	float coverage = 1.0 - visibility;
	if (coverage < 0.001) {
		return;
	}
	float distance = distance_sum / coverage;
	float height = v.layers[index].x.w + v.layers[index].relief.z;
	vec3 radial = normalize(v.up_height.xyz * (air.radius + v.up_height.w) + ray * distance);
	float sun_up = dot(radial, v.to_sun.xyz);
	vec3 direct = air_sunlight(air, sunlight, height, sun_up);
	vec3 ambient = textureLod(scattered, vec2(sun_up * 0.5 + 0.5, height / air.thickness), 0.0).rgb;
	float glow = pow(max(dot(ray, v.to_sun.xyz), 0.0), 8.0);
	float beam = lit / coverage;
	coverage *= 1.0 - sheet_weight(distance, v.layers[index].weather.w);
	vec3 warm = mix(vec3(1.18, 0.77, 0.58), vec3(1.0), smoothstep(-0.06, 0.28, sun_up));
	vec3 tint = ambient * 0.60 + direct * warm * (0.075 + beam * (0.21 + 0.19 * glow))
			* (0.33 + 0.67 * max(sun_up, 0.0)) / AIR_PI;
	vec3 haze, through;
	air_look(air, sunlight, scattered, v.up_height.w, v.up_height.xyz, ray, v.to_sun.xyz, distance, 4, haze, through);
	tint = storm_light(tint, index, radial, ray * distance, coverage);
	light = mix(light, haze + through * tint, coverage);
	pass *= 1.0 - coverage;
}
