// Each 16px tile gathers 5x5 nodes from the viewport-wide 4px grid. The
// stored samples belong to four independent 8px lattices, not a colour buffer.
layout(set = 0, binding = 7, std430) readonly restrict buffer Grid {
	uint samples[];
} grid;

const int TILE_SIDE = 5;
const int TILE_RAYS = TILE_SIDE * TILE_SIDE;
const int HALO = TILE_SIDE + 2;
const int BANK_SIZE = VOLUME_STEPS * HALO * HALO;
const float SHEET_FADE_START = 0.54;
shared uint volume_grid[2 * BANK_SIZE];
shared uint occupied[2];
shared uint visible_slices[2]; // Farthest slice any pixel in this tile can see.

// Inverse of slice_distance's quadratic spacing, in slice units.
float slice_coordinate(float f) {
	return float(VOLUME_STEPS) * (2.0 * f / (0.55 + sqrt(0.55 * 0.55 + 1.8 * f)));
}

// A per-tile upper bound only. Keep the full generation schedule and all
// interpolation neighbours, even where the previous frame had a solid object.
vec2 visible_span(int index, vec3 ray, float end) {
	vec2 span = volume_interval(index, ray);
	float stop = min(end, span.y);
	if (stop > max(0.006, span.x)) {
		uint count = uint(VOLUME_STEPS);
		if (stop < span.y) {
			float f = (stop - span.x) / (span.y - span.x);
			count = min(count, 1u + uint(slice_coordinate(f)));
		}
		atomicMax(visible_slices[index], count);
	}
	return span;
}

float sheet_weight(float distance, float reach) {
	return smoothstep(SHEET_FADE_START * reach, reach, distance);
}

// A single parity is always internally coherent, including after motion. Never
// interpolate between old cameras. Clamp to the last node of THIS parity.
vec2 phase_sample(int phase, vec2 coord, int plane) {
	ivec2 first = parity(phase);
	ivec2 limit = (grid_size() - 1 - first) / 2;
	vec2 p = clamp((coord - vec2(first)) * 0.5, vec2(0.0), vec2(limit));
	ivec2 cell = ivec2(p);
	ivec2 a = 2 * cell + first;
	ivec2 b = 2 * min(cell + 1, limit) + first;
	vec2 f = fract(p);
	vec2 tl = unpackHalf2x16(grid.samples[grid_address(a, plane)]);
	vec2 tr = unpackHalf2x16(grid.samples[grid_address(ivec2(b.x, a.y), plane)]);
	vec2 bl = unpackHalf2x16(grid.samples[grid_address(ivec2(a.x, b.y), plane)]);
	vec2 br = unpackHalf2x16(grid.samples[grid_address(b, plane)]);
	return mix(mix(tl, tr, f.x), mix(bl, br, f.x), f.y);
}

uint gather_sample(int index, ivec2 node, int slice) {
	int fresh = int(v.schedule.x);
	int phase = (node.x & 1) + 2 * (node.y & 1);
	int base = (index - first_deck()) * VOLUME_STEPS;
	if (fresh < 0 || phase == fresh) {
		return grid.samples[grid_address(node, base + slice)];
	}
	PhasePose old = v.history[index * 4 + phase];
	if (old.info.y > 0.0) {
		return grid.samples[grid_address(node, base + slice)];
	}
	vec3 ray = normalize(view_ray(vec2(node * GRID_PITCH)));
	vec2 span = volume_interval(index, ray);
	if (span.y <= span.x) {
		return 0u;
	}
	vec4 point = vec4(ray * slice_distance(span, float(slice) + 0.5), 1.0);
	vec3 prior = vec3(dot(old.x, point), dot(old.y, point), dot(old.z, point));
	if (prior.z < -0.0001) {
		vec2 ndc = prior.xy * old.projection.xy / -prior.z - old.projection.zw;
		vec2 coord = (ndc * vec2(0.5, -0.5) + 0.5) * v.depth_size.zw / float(GRID_PITCH);
		if (all(greaterThanEqual(coord, vec2(0.0))) && all(lessThanEqual(coord, vec2(grid_size() - 1)))) {
			float distance = length(prior);
			vec4 weather = v.layers[index].weather;
			weather.z = old.info.x;
			vec2 previous = volume_interval_at(weather, old.up_height, prior / distance);
			if (distance >= previous.x && distance <= previous.y && previous.y > previous.x) {
				// Invert the quadratic spacing in slice_distance, then interpolate
				// between actual sample centres, not slice boundaries.
				float q = (distance - previous.x) / (previous.y - previous.x);
				float z = clamp(slice_coordinate(q) - 0.5, 0.0, float(VOLUME_STEPS - 1));
				int lo = int(z);
				vec2 a = phase_sample(phase, coord, base + lo);
				vec2 b = phase_sample(phase, coord, base + min(lo + 1, VOLUME_STEPS - 1));
				return packHalf2x16(mix(a, b, fract(z)));
			}
		}
	}
	// New view edge or depth outside the old bank. Use nearby current rays,
	// without adding noise evaluations or feeding approximations into history.
	return packHalf2x16(phase_sample(fresh, vec2(node), base + slice));
}

// A three-tap tent on each axis removes the alternating phase bias. Its
// radius is one node. Gather a halo so tile boundaries use the very same
// filter. This never touches scene colour or depth, or the saved samples.
vec2 filter_row(int i) {
	return unpackHalf2x16(volume_grid[i - 1]) + 2.0 * unpackHalf2x16(volume_grid[i])
			+ unpackHalf2x16(volume_grid[i + 1]);
}

void load_volume(int index) {
	int first = index * BANK_SIZE;
	int id = int(gl_LocalInvocationIndex);
	int slices = int(visible_slices[index]);
	for (int lane = id; lane < slices * HALO * HALO; lane += 256) {
		int slice = lane / (HALO * HALO);
		ivec2 corner = ivec2(lane % HALO, (lane / HALO) % HALO) - 1;
		ivec2 node = (TILE_SIDE - 1) * ivec2(gl_WorkGroupID.xy) + corner;
		volume_grid[first + lane] = gather_sample(index, clamp(node, ivec2(0), grid_size() - 1), slice);
	}
	barrier();
	uint filtered[3]; // 600 values distributed over the 256 lanes.
	uint mask = 0u;
	for (int lane = id; lane < slices * TILE_RAYS; lane += 256) {
		int slice = lane / TILE_RAYS;
		int i = first + slice * HALO * HALO + ((lane / TILE_SIDE) % TILE_SIDE + 1) * HALO + lane % TILE_SIDE + 1;
		vec2 value = (filter_row(i - HALO) + 2.0 * filter_row(i) + filter_row(i + HALO)) / 16.0;
		uint packed = packHalf2x16(value);
		filtered[lane / 256] = packed;
		if (packed != 0u) {
			mask |= 1u << slice;
		}
	}
	// Compact in place only after all readers have finished with the halo.
	barrier();
	for (int lane = id; lane < slices * TILE_RAYS; lane += 256) {
		volume_grid[first + lane] = filtered[lane / 256];
	}
	if (mask != 0u) {
		atomicOr(occupied[index], mask);
	}
}

// Integrate front to back. Interpolate weather, never scene depth: the final step
// is cut at this pixel's first opaque surface, including the near side of a vessel.
void volume_crossing(Air air, int index, vec3 ray, float end, vec2 span, inout vec3 light, inout vec3 pass) {
	uint mask = occupied[index];
	if (mask == 0u) {
		return;
	}
	float start = max(span.x, 0.006);
	float stop = min(span.y, end);
	if (stop <= start) {
		return;
	}
	vec2 p = (vec2(gl_LocalInvocationID.xy) + 0.5) / float(GRID_PITCH);
	vec2 uv = fract(p);
	int base = index * BANK_SIZE + int(p.y) * TILE_SIDE + int(p.x);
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
		vec2 sample_light = mix(mix(unpackHalf2x16(volume_grid[i]), unpackHalf2x16(volume_grid[i + 1]), uv.x),
				mix(unpackHalf2x16(volume_grid[i + TILE_SIDE]), unpackHalf2x16(volume_grid[i + TILE_SIDE + 1]), uv.x), uv.y);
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
