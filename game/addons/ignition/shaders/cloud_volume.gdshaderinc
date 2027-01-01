// High only. All lengths in km. Neighbouring tiles share boundary rays.
// At low render scales keep the spacing at eight pixels to limit softness.
const int VOLUME_STEPS = 24; // Must fit a 32-bit mask and 9 rays in 256 lanes.
const float SHEET_FADE_START = 0.54;
shared vec2 volume_grid[2 * VOLUME_STEPS * 9];
shared uint occupied[2]; // One bit per depth slice; empty slices cost no per-pixel reads.

int volume_width() {
	return v.depth_size.w <= 720.0 ? 3 : 2;
}

float slice_distance(vec2 span, float step_index) {
	float f = step_index / float(VOLUME_STEPS);
	return mix(span.x, span.y, f * (0.55 + 0.45 * f));
}

float sheet_weight(float distance, float reach) {
	return smoothstep(SHEET_FADE_START * reach, reach, distance);
}

// Bound the curved band by a chord and its maximum sag. At 4.8 km the sag is
// under 15 m on home Earth. Actual density uses the spherical altitude below.
vec2 volume_interval(int index, vec3 ray) {
	vec4 w = v.layers[index].weather;
	float slope = dot(v.up_height.xyz, ray);
	float r = v.lengths.x + v.up_height.w;
	float bend = (1.0 - slope * slope) * w.w / (2.0 * r);
	float gradient = slope + bend;
	float low = -w.y - w.z;
	float high = w.y - w.z + 0.26 * bend * w.w;
	if (min(0.0, gradient * w.w) > high || max(0.0, gradient * w.w) < low) {
		return vec2(0.0);
	}
	// At grazing angles the exact hit distance changes by kilometres across
	// a tile. Keep slices at common distances there, not on the moving chord.
	vec2 full = vec2(0.0, w.w);
	if (abs(gradient) < 0.11) {
		return full;
	}
	vec2 hits = vec2(low, high) / gradient;
	vec2 clipped = clamp(vec2(min(hits.x, hits.y), max(hits.x, hits.y)), 0.0, w.w);
	return mix(full, clipped, smoothstep(0.11, 0.35, abs(gradient)));
}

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

void prepare_volume(int index) {
	int width = volume_width();
	int stride = width * width;
	int lane = int(gl_LocalInvocationIndex);
	int slice = lane / stride;
	if (slice >= VOLUME_STEPS) {
		return;
	}
	int corner = lane % stride;
	vec2 uv = vec2(corner % width, corner / width) / float(width - 1);
	vec3 ray = normalize(view_ray((vec2(gl_WorkGroupID.xy) + uv) * vec2(gl_WorkGroupSize.xy)));
	vec2 span = volume_interval(index, ray);
	vec2 sample_light = vec2(0.0);
	if (span.y > span.x) {
		vec3 pos = ray * slice_distance(span, float(slice) + 0.5);
		float density = volume_density(index, pos, 0.045);
		if (density > 0.0) {
			atomicOr(occupied[index], 1u << slice);
			// Short secondary ray towards the sun. Filter fine detail on the longer probe.
			vec3 sun_step = v.to_sun.xyz * v.layers[index].weather.y;
			float shade = 0.34 * volume_density(index, pos + 0.28 * sun_step, 0.12);
			shade += 0.66 * volume_density(index, pos + 1.02 * sun_step, 0.22);
			sample_light = vec2(density, density * exp(-3.6 * shade));
		}
	}
	volume_grid[index * VOLUME_STEPS * stride + lane] = sample_light;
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
	int width = volume_width();
	vec2 p = (vec2(gl_LocalInvocationID.xy) + 0.5) * float(width - 1) / vec2(gl_WorkGroupSize.xy);
	vec2 uv = fract(p);
	int base = index * VOLUME_STEPS * width * width + int(p.y) * width + int(p.x);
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
		int i = base + width * width * n;
		vec2 sample_light = mix(mix(volume_grid[i], volume_grid[i + 1], uv.x),
				mix(volume_grid[i + width], volume_grid[i + width + 1], uv.x), uv.y);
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
