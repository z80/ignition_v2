// High precipitation only. Distances in km. Sample more often across a
// curtain than along its vertical streaks. At low resolution keep all 3 rows.
// Only weather is interpolated. The farthest depth in the tile is for culling.
const int SHOWER_STEPS = 28;
const float SHOWER_START = 0.35;
const float SHOWER_END = 16.0;
// Pack the two rates so the enlarged cloud grid and curtain still fit in
// 16 KiB of shared storage together with the sheet and mist samples.
shared uint shower_grid[9 * SHOWER_STEPS];
shared uint shower_mask;
shared uint shower_end;

int shower_rows() {
	return v.depth_size.w >= 900.0 ? 2 : 3;
}

// Keep shallow slices almost vertical: neighbouring elevations sample the
// same horizontal columns, rather than streaking across different storms.
float shower_scale(vec3 ray) {
	float slope = dot(v.up_height.xyz, ray);
	return inversesqrt(1.0 - min(slope * slope, 0.25));
}

float shower_distance(float n) {
	float f = n / float(SHOWER_STEPS);
	return mix(SHOWER_START, SHOWER_END, f * (0.55 + 0.45 * f));
}

// Vertical column, not a sun ray. Match IgnWorldView::get_weather, including
// its filtered footprint, layer bias, moisture rotation and cloud-base fade.
float shower_source(int index, vec3 normal, float height) {
	Cloud layer = v.layers[index];
	float below = layer.x.w - height;
	if (layer.x.w <= 0.0 || below <= -layer.relief.x) {
		return 0.0;
	}
	if (below < max(0.05, v.moisture[index].w) + layer.relief.x) {
		below += height_offset(index, normal);
	}
	float field = cloud_cover(index, normal * (v.lengths.x + layer.x.w), 0.06 * layer.y.w);
	return smoothstep(0.045, 0.28, field) * smoothstep(0.0, max(0.05, v.moisture[index].w), below);
}

vec2 shower_density(vec3 ray, float distance) {
	float radius = v.lengths.x;
	float eye = radius + v.up_height.w;
	vec3 position = eye * v.up_height.xyz + distance * ray;
	float r = length(position);
	float rise = distance * (2.0 * eye * dot(v.up_height.xyz, ray) + distance) / (r + eye);
	float height = v.up_height.w + rise;
	if (height < 0.0 || height >= max(v.layers[0].x.w + v.layers[0].relief.x, v.layers[1].x.w + v.layers[1].relief.x)) {
		return vec2(0.0);
	}
	vec3 normal = position / r;
	vec3 p = vec3(dot(v.moisture[0].xyz, normal), dot(v.moisture[1].xyz, normal), dot(v.moisture[2].xyz, normal));
	vec3 region = p * (radius / (4.0 * v.layers[0].y.w));
	float humidity = noise(region + random_way(ivec3(int(v.layers[0].z.w), 9, 2)) * 31.0);
	if (humidity <= 0.41) {
		return vec2(0.0);
	}
	float amount = smoothstep(0.41, 0.69, humidity) * (0.30 * shower_source(0, normal, height)
			+ 0.70 * shower_source(1, normal, height));
	if (amount <= 0.0) {
		return vec2(0.0);
	}
	float temperature = 26.0 - 48.0 * p.y * p.y - 6.5 * height;
	float snow = 1.0 - smoothstep(-1.0, 2.0, temperature);
	float loss = mix(0.45 + 1.8 * amount, 1.1 + 2.6 * amount, snow);
	// Fade out the near-camera approximation as the sampled field takes over.
	float start = SHOWER_START * shower_scale(ray);
	float ramp = clamp((distance - start) / (1.25 - start), 0.0, 1.0);
	float fade = 1.0 - smoothstep(10.0, SHOWER_END, distance);
	// Finer fall streaks share the moving weather frame. Shear their lower
	// ends slightly east. They only modulate a cloud-fed shower, never seed one.
	vec3 east = cross(vec3(0.0, 1.0, 0.0), p);
	vec3 column = p * radius + east * (0.047 * height);
	float streaks = noise(column * 4.0) + 0.30 * noise(column * 8.0 + 3.7);
	float structure = mix(0.40, 1.20, smoothstep(0.24, 1.06, streaks));
	float extinction = loss * amount * ramp * fade * mix(1.0, structure, ramp);
	return vec2(extinction, extinction * snow);
}

void prepare_showers() {
	int lane = int(gl_LocalInvocationIndex);
	int rows = shower_rows();
	int slice = lane / (3 * rows);
	// shower_scale is never below one, so this lower bound is conservative.
	// A skipped slice never sets its mask bit or reads the unwritten samples.
	if (slice >= SHOWER_STEPS || shower_distance(float(slice)) >= uintBitsToFloat(shower_end)) {
		return;
	}
	vec2 corner = vec2(lane % 3, (lane / 3) % rows) / vec2(2.0, rows - 1);
	vec3 ray = normalize(view_ray((vec2(gl_WorkGroupID.xy) + corner) * vec2(gl_WorkGroupSize.xy)));
	vec2 sample_depth = shower_density(ray, shower_scale(ray) * shower_distance(float(slice) + 0.5));
	shower_grid[lane] = packHalf2x16(sample_depth);
	if (sample_depth.x > 0.0) {
		atomicOr(shower_mask, 1u << slice);
	}
}

// A low cloud can hide part of a taller shower. Keep three optical depths:
// above the far low hit, under the low deck, above the near low hit.
struct Shower {
	vec3 opacity;
	vec3 tint;
};

Shower trace_showers(Air air, vec3 direction, float end) {
	Shower result = Shower(vec3(0.0), vec3(0.0));
	uint mask = shower_mask;
	if (mask == 0u || end <= SHOWER_START) {
		return result;
	}
	int rows = shower_rows();
	vec2 p = (vec2(gl_LocalInvocationID.xy) + 0.5) * vec2(2.0, rows - 1) / vec2(gl_WorkGroupSize.xy);
	vec2 uv = fract(p);
	int base = 3 * int(p.y) + int(p.x);
	vec3 depth = vec3(0.0);
	float eye = air.radius + v.up_height.w;
	float b = eye * dot(v.up_height.xyz, direction);
	float exit_low = low_crossing(true);
	float enter_low = low_crossing(false);
	float scale = shower_scale(direction);
	float snow = 0.0, weight = 0.0, distance_sum = 0.0;
	while (mask != 0u) {
		int n = findLSB(mask);
		mask &= mask - 1u;
		float start = scale * shower_distance(float(n));
		if (start >= end) {
			break;
		}
		float stop = min(end, scale * shower_distance(float(n + 1)));
		int i = base + n * (3 * rows);
		vec2 sample_depth = mix(mix(unpackHalf2x16(shower_grid[i]), unpackHalf2x16(shower_grid[i + 1]), uv.x),
				mix(unpackHalf2x16(shower_grid[i + 3]), unpackHalf2x16(shower_grid[i + 4]), uv.x), uv.y) * (stop - start);
		// Clamp the final contribution too: no sudden tint jump when the
		// next slice would pass the opaque cutoff.
		sample_depth *= min(1.0, (6.0 - weight) / max(sample_depth.x, 1e-6));
		float t = 0.5 * (start + stop);
		// Split straddling slices at the displaced low sheet. If this ray
		// misses it, compositing on that side of the tangent is equivalent.
		float outbound = step(0.0, b + t);
		float cross_at = mix(enter_low, exit_low, outbound);
		float before = clamp((cross_at - start) / (stop - start), 0.0, 1.0);
		float below = mix(1.0 - before, before, outbound);
		depth += sample_depth.x * vec3((1.0 - below) * outbound, below, (1.0 - below) * (1.0 - outbound));
		snow += sample_depth.y;
		weight += sample_depth.x;
		distance_sum += sample_depth.x * t;
		if (weight >= 5.9999) {
			break;
		}
	}
	if (weight <= 0.0001) {
		return result;
	}
	float distance = distance_sum / weight;
	vec3 hit = v.up_height.xyz * eye + direction * distance;
	float elevation = dot(normalize(hit), v.to_sun.xyz);
	float height = max(0.0, length(hit) - air.radius);
	vec3 sky = textureLod(scattered, vec2(0.5 + 0.5 * elevation, height / air.thickness), 0.0).rgb;
	vec3 sun = air_sunlight(air, sunlight, height, elevation) * max(elevation, 0.0) / AIR_PI;
	vec3 rain_light = sky * 0.43 + sun * vec3(0.045, 0.053, 0.068);
	vec3 snow_light = sky * 1.05 + sun * vec3(0.24, 0.26, 0.29);
	vec3 haze, through;
	air_look(air, sunlight, scattered, v.up_height.w, v.up_height.xyz, direction, v.to_sun.xyz, distance, 4, haze, through);
	result.tint = haze + through * mix(rain_light, snow_light, snow / weight);
	result.opacity = 1.0 - exp(-depth * (1.0 - smoothstep(8.0, 10.0, v.up_height.w)));
	return result;
}

void apply_shower(vec3 tint, float opacity, inout vec3 light, inout vec3 pass) {
	light = mix(light, tint, opacity);
	pass *= 1.0 - opacity;
}
