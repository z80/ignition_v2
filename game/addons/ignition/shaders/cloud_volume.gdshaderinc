// High only. The local cloud field drifts in the same frame as the visible sheet.
// One workgroup builds 16 samples on each of its four corner rays in parallel.
// Adjacent tiles evaluate the very same boundary rays. All lengths are in km.
const int VOLUME_STEPS = 16;
shared vec2 volume_grid[2 * VOLUME_STEPS * 4]; // Density and sunlight at four corners of two decks.

float sheet_weight(float distance, float reach) {
	return smoothstep(0.54 * reach, reach, distance);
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
	float r = radius + layer.weather.z;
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
	uint lane = gl_LocalInvocationIndex;
	vec2 corner = vec2(lane & 1u, (lane >> 1u) & 1u);
	vec3 ray = normalize(view_ray((vec2(gl_WorkGroupID.xy) + corner) * vec2(gl_WorkGroupSize.xy)));
	vec2 span = volume_interval(index, ray);
	vec2 sample_light = vec2(0.0);
	if (span.y > span.x) {
		float fraction = (float(lane / 4u) + 0.5) / float(VOLUME_STEPS);
		// Bias samples towards the eye inside long horizontal paths.
		vec3 pos = ray * mix(span.x, span.y, fraction * (0.55 + 0.45 * fraction));
		float density = volume_density(index, pos, 0.045);
		if (density > 0.0) {
			// Short secondary ray towards the sun. Filter fine detail on the longer probe.
			vec3 sun_step = v.to_sun.xyz * v.layers[index].weather.y;
			float shade = 0.34 * volume_density(index, pos + 0.28 * sun_step, 0.12);
			shade += 0.66 * volume_density(index, pos + 1.02 * sun_step, 0.22);
			sample_light = vec2(density, density * exp(-3.6 * shade));
		}
	}
	volume_grid[index * 64 + int(lane)] = sample_light;
}

// Integrate front to back. Interpolate weather, never scene depth: the final step
// is cut at this pixel's first opaque surface, including the near side of a vessel.
void volume_crossing(Air air, int index, vec3 ray, float end, inout vec3 light, inout vec3 pass) {
	vec2 span = volume_interval(index, ray);
	float start = max(span.x, 0.006);
	float stop = min(span.y, end);
	if (stop <= start) {
		return;
	}
	vec2 uv = (vec2(gl_LocalInvocationID.xy) + 0.5) / vec2(gl_WorkGroupSize.xy);
	float visibility = 1.0;
	float lit = 0.0;
	float distance_sum = 0.0;
	float previous = start;
	for (int n = 0; n < VOLUME_STEPS; ++n) {
		float f = float(n + 1) / float(VOLUME_STEPS);
		float next = min(stop, mix(span.x, span.y, f * (0.55 + 0.45 * f)));
		int i = index * 64 + 4 * n;
		vec2 sample_light = mix(mix(volume_grid[i], volume_grid[i+1], uv.x),
				mix(volume_grid[i+2], volume_grid[i+3], uv.x), uv.y);
		float opacity = 1.0 - exp(-20.0 * sample_light.x * max(next - previous, 0.0));
		float weight = visibility * opacity;
		lit += weight * sample_light.y / max(sample_light.x, 0.0001);
		distance_sum += weight * (next + previous) * 0.5;
		visibility -= weight;
		previous = max(previous, next);
		if (visibility < 0.008 || next >= stop) {
			break;
		}
	}
	float coverage = 1.0 - visibility;
	if (coverage < 0.001) {
		return;
	}
	float distance = distance_sum / coverage;
	float height = v.layers[index].x.w;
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
	light = mix(light, haze + through * tint, coverage);
	pass *= 1.0 - coverage;
}
