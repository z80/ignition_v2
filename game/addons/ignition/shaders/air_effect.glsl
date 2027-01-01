#[compute]
#version 450
// Adds the air of one planet to the finished picture: the sky, the haze in front of mountains,
// the red of the setting sun and the blue rim from space are all the same calculation.

// Keep the 16x16 dispatch in IgnAirEffect in sync: 243 lanes cover the three
// sheet grids; up to 216 lanes sample a volume (see cloud_volume.gdshaderinc).
layout(local_size_x = 16, local_size_y = 16, local_size_z = 1) in;

layout(set = 0, binding = 0, rgba16f) uniform restrict image2D picture;
layout(set = 0, binding = 1) uniform sampler2D depth_buffer;
layout(set = 0, binding = 2) uniform sampler2D sunlight;
layout(set = 0, binding = 3) uniform sampler2D scattered;

struct Cloud {
	vec4 x; // View to drifting pattern, row 0; height in km (0: off).
	vec4 y; // Row 1; characteristic size in km.
	vec4 z; // Row 2; pattern seed.
	vec4 weather; // Coverage bias, volume half height, signed local eye offset, reach (km).
	vec4 relief; // Amplitude, broad wavelength, displacement at the eye (km), unused.
};

layout(set = 0, binding = 4, std140) uniform Values {
	vec4 up_height; // View axes; km.
	vec4 to_sun; // View axes.
	vec4 light; // Strength of the sunlight; number of steps.
	vec4 projection; // [0][0], [1][1], [2][0], [2][1]
	vec4 depth_size; // Depth terms A and B; size of the picture.
	vec4 lengths; // Radius, thickness, gas height, haze height; km.
	vec4 gas_forward; // Per km.
	vec4 haze_layer_height;
	vec4 absorption_layer_width;
	vec4 layer_glare; // How much a bright sky hides the stars behind it.
	Cloud layers[3];
	vec4 mist; // Half-thickness, signed eye offset (km), mist layer index, layer count.
	vec4 precipitation; // Local rain, snow, enable distant showers, local storm strength.
	vec4 flash; // Discharge in view space (km) and instantaneous pulse.
	vec4 impact; // Ground end of the channel, same frame.
	vec4 moisture[3]; // View to rotating moisture frame; w: source half heights.
} v;

// The picture before flames and smoke, if there is an IgnAirBefore. They have no depth, so they
// would get all the air up to the sky or the ground far behind them.
layout(set = 0, binding = 5, rgba16f) uniform restrict image2D before;
layout(set = 0, binding = 6) uniform sampler2D before_depth;

#include "air.gdshaderinc"
#include "noise.gdshaderinc"

#include "cloud_field.gdshaderinc"

// Thin filaments with a slow bend and a separate, broad coverage envelope.
// Sampling the rotated sphere avoids longitude seams and polar singularities.
float cirrus_field(vec3 p, float footprint) {
	// Bend the filaments at several scales before stretching. Break them into
	// feathered groups rather than drawing long, even bands across the sky.
	float broad = noise(p * 0.53) - 0.5;
	float bend = 0.54 * broad + 0.16 * noise(p * 1.7 + 3.7) + 0.05 * noise(p * 4.3);
	p.y = 3.7 * (p.y + bend);
	float weight = 0.49;
	float field = 0.56 * broad;
	for (int i = 0; i < 5; ++i) {
		if (footprint >= 0.32) {
			break;
		}
		field += weight * (noise(p) - 0.5) * (1.0 - smoothstep(0.08, 0.32, footprint));
		p = p.zxy * 2.13 + vec3(5.6, -2.3, 1.2);
		weight *= 0.70;
		footprint *= 2.13;
	}
	return field;
}

float height_offset(int index, vec3 normal) {
	Cloud layer = v.layers[index];
	vec3 hit = normal * (v.lengths.x + layer.x.w);
	vec3 p = vec3(dot(layer.x.xyz, hit), dot(layer.y.xyz, hit), dot(layer.z.xyz, hit));
	return cloud_offset(p, layer.y.w, layer.z.w, layer.relief.xy, index == 2);
}

float cloud_cover(int index, vec3 hit, float footprint) {
	Cloud layer = v.layers[index];
	vec3 p = vec3(dot(layer.x.xyz, hit), dot(layer.y.xyz, hit), dot(layer.z.xyz, hit));
	if (index == 2) {
		vec3 offset = random_way(ivec3(int(layer.z.w), 3, 7)) * 41.0;
		return cirrus_field(p / layer.y.w + offset, footprint / layer.y.w) + layer.weather.x;
	}
	return cloud_field(p, footprint, layer.y.w, layer.z.w) + layer.weather.x;
}

float mist_density(vec3 normal, float radius) {
	float field = cloud_cover(int(v.mist.z), normal * radius, 0.04);
	return smoothstep(-0.045, 0.24, field);
}

vec3 view_ray(vec2 pixel) {
	vec2 ndc = pixel / v.depth_size.zw * vec2(2.0, -2.0) + vec2(-1.0, 1.0);
	return vec3((ndc + v.projection.zw) / v.projection.xy, -1.0);
}

// Each 16x16 tile samples the same smooth field at the eye and at its four corners
// at three distances. Adjacent tiles share their boundary rays. Scene depth is
// NOT interpolated: even a thin nearby object gets its own optical distance.
const float MIST_REACH = 0.65; // km
shared float mist_grid[13];

void prepare_mist() {
	uint index = gl_LocalInvocationIndex;
	if (index < 13u) {
		vec3 up = v.up_height.xyz;
		float radius = v.lengths.x + v.layers[int(v.mist.z)].x.w;
		vec3 normal = up;
		if (index > 0u) {
			uint i = index - 1u;
			vec2 corner = vec2(i & 1u, (i >> 1u) & 1u);
			vec3 ray = view_ray((vec2(gl_WorkGroupID.xy) + corner) * vec2(gl_WorkGroupSize.xy));
			float distance = float(i / 4u + 1u) * (MIST_REACH / 6.0);
			normal = normalize(up * (v.lengths.x + v.up_height.w) + normalize(ray) * distance);
		}
		mist_grid[index] = mist_density(normal, radius);
	}
}

float mist_slice(int slice) {
	if (slice == 0) {
		return mist_grid[0];
	}
	int i = 1 + (slice - 1) * 4;
	vec2 f = (vec2(gl_LocalInvocationID.xy) + 0.5) / vec2(gl_WorkGroupSize.xy);
	return mix(mix(mist_grid[i], mist_grid[i + 1], f.x), mix(mist_grid[i + 2], mist_grid[i + 3], f.x), f.y);
}

// A soft vertical profile with zero slope at both boundaries.
float vertical_density(float z) {
	float f = max(1.0 - z * z, 0.0);
	return f * f;
}

// One local optical path, not a march through the whole planet's weather. Returns
// fog light and opacity, and a weight for replacing just the nearby part of the sheet.
vec4 cloud_mist(Air air, vec3 direction, float end, out float replace_sheet) {
	replace_sheet = 0.0;
	float half_depth = v.mist.x;
	if (half_depth <= 0.0) {
		return vec4(0.0);
	}
	vec3 up = v.up_height.xyz;
	float here = mist_grid[0];
	if (here <= 0.0) {
		return vec4(0.0); // Clear gap, even at the nominal centre height.
	}
	float z = v.mist.y / half_depth;
	float slope = dot(up, direction);
	float to_edge = half_depth - sign(slope) * v.mist.y;
	float path = min(min(end, MIST_REACH), to_edge / max(abs(slope), 1e-5));
	float dz = slope * path / half_depth;
	// Simpson average of the vertical profile. A second coverage sample shortens
	// the path into a break in the clouds, without evaluating noise at every step.
	float vertical = (vertical_density(z) + 4.0 * vertical_density(z + 0.5 * dz) + vertical_density(z + dz)) / 6.0;
	float midpoint = 3.0 * path / MIST_REACH;
	int slice = min(int(midpoint), 2);
	float ahead = mix(mist_slice(slice), mist_slice(slice + 1), midpoint - float(slice));
	float density = mix(here, ahead, 0.7);
	float blend = (1.0 - smoothstep(0.7, 1.0, abs(z))) * smoothstep(0.0, 0.18, here);
	replace_sheet = blend * smoothstep(0.0, 0.65, density);
	// Keep cockpit-scale details visible and attenuate only up to the first surface.
	float extinction = v.mist.z == 2.0 ? 1.4 : 22.0;
	float optical_depth = extinction * max(path - 0.006, 0.0) * vertical * density * blend;
	float altitude = v.layers[int(v.mist.z)].x.w + v.layers[int(v.mist.z)].relief.z;
	float sun_up = dot(up, v.to_sun.xyz);
	vec3 direct = air_sunlight(air, sunlight, altitude, sun_up);
	vec3 ambient = textureLod(scattered, vec2(sun_up * 0.5 + 0.5, altitude / air.thickness), 0.0).rgb;
	float glow = 0.42 + 0.13 * z + 0.08 * dot(direction, v.to_sun.xyz);
	vec3 tint = ambient * 0.65 + direct * glow * (0.32 + 0.68 * max(sun_up, 0.0)) / AIR_PI;
	return vec4(tint, 1.0 - exp(-optical_depth));
}

// Darken dense banks, not the entire frame. High can see the wet side of a
// distant cell even from outside it. No additional samples with weather off.
vec3 storm_light(vec3 light, int index, vec3 normal, vec3 hit, float density) {
	if (index == 2) {
		return light;
	}
	float charge = v.precipitation.w;
	if (v.precipitation.z > 0.0 && index == 1 && density > 0.0) {
		vec3 p = vec3(dot(v.moisture[0].xyz, normal), dot(v.moisture[1].xyz, normal), dot(v.moisture[2].xyz, normal));
		vec3 region = p * (v.lengths.x / (4.0 * v.layers[0].y.w));
		float humidity = noise(region + random_way(ivec3(int(v.layers[0].z.w), 9, 2)) * 31.0);
		float warm = 1.0 - smoothstep(0.67, 0.75, abs(p.y));
		charge = max(charge, warm * density * smoothstep(0.50, 0.67, humidity));
	}
	light *= mix(vec3(1.0), vec3(0.34, 0.40, 0.49), charge * density);
	if (v.flash.w > 0.0) {
		vec3 delta = hit - v.flash.xyz;
		light += vec3(0.42, 0.52, 0.83) * v.flash.w * exp(-0.65 * dot(delta, delta));
	}
	return light;
}

#include "cloud_volume.gdshaderinc"

// Premultiply before filtering so that clear samples do not darken the edge.
vec4 sheet_light(Air air, int index, vec3 direction, float t) {
	float nominal = v.layers[index].x.w;
	vec3 hit = v.up_height.xyz * (air.radius + v.up_height.w) + direction * t;
	vec3 normal = normalize(hit);
	float slope = dot(normal, direction);
	float footprint = 2.0 * t / (abs(v.projection.y) * v.depth_size.w * max(abs(slope), 0.08));
	float field = cloud_cover(index, normal * (air.radius + nominal), footprint);
	float height = max(0.0, length(hit) - air.radius);
	float opacity = index == 2 ? 0.23 : (index == 1 ? 0.84 : 0.965);
	float alpha = smoothstep(-0.045, 0.19, field) * opacity;
	if (alpha <= 0.0) {
		return vec4(0.0);
	}
	float sun_up = dot(normal, v.to_sun.xyz);
	vec3 direct = air_sunlight(air, sunlight, height, sun_up);
	vec3 ambient = textureLod(scattered, vec2(sun_up * 0.5 + 0.5, height / air.thickness), 0.0).rgb;
	float thickness = smoothstep(0.0, 0.35, field);
	float top = 1.0 - smoothstep(-0.08, 0.08, slope);
	float shade = mix(0.65 - 0.43 * thickness, 0.54 + 0.21 * thickness, top);
	float rim = pow(max(dot(direction, v.to_sun.xyz), 0.0), 12.0) * (1.0 - thickness);
	vec3 cloud = ambient * 0.65 + direct * (shade + rim) * (0.32 + 0.68 * max(sun_up, 0.0)) / AIR_PI;
	if (v.mist.w > 1.0) {
		// Diffuse cool bases, translucent fringes and a sun-facing rim. Sample the
		// local sun angle at each height: upper layers stay lit after sunset.
		float base = (1.0 - top) * thickness;
		float edge = (1.0 - thickness) * pow(max(dot(direction, v.to_sun.xyz), 0.0), 3.0);
		float dusk = 1.0 - smoothstep(-0.06, 0.28, sun_up);
		vec3 warm = mix(vec3(1.0), vec3(1.18, 0.77, 0.58), dusk);
		float diffuse = index == 2 ? 0.55 : shade * (1.0 - 0.30 * base);
		cloud = ambient * (0.65 + 0.18 * base) + direct * warm *
				(diffuse + 0.22 * edge + 0.72 * rim) * (0.29 + 0.61 * max(sun_up, 0.0)) / AIR_PI;
	}
	vec3 haze, through;
	air_look(air, sunlight, scattered, v.up_height.w, v.up_height.xyz, direction, v.to_sun.xyz, t, 8, haze, through);
	// The top of a trough receives less skylight than a raised crest. Fade
	// this small contrast cue out at orbital distances.
	float lift = clamp((height - nominal) / max(v.layers[index].relief.x, 0.001), -1.0, 1.0);
	float relief = v.layers[index].relief.x > 0.0 ? top * (1.0 - smoothstep(25.0, 100.0, t)) : 0.0;
	cloud *= 1.0 - relief * (index == 2 ? 0.10 : 0.17) * (1.0 - lift);
	cloud = storm_light(cloud, index, normal, direction * t, thickness);
	return vec4(haze + through * cloud, 1.0) * alpha;
}

// A relief sheet is confined between two spheres. Split each ray at its
// closest approach to the planet, preserving far/near order at the limb.
float sphere_root(float eye, float b, float tangent2, float h, bool outward) {
	float radius = v.lengths.x + h;
	float c = (v.up_height.w - h) * (eye + radius);
	// Avoid subtracting the squares of Earth-sized radii near the ground.
	float d = eye < 2.0 * radius ? b * b - c : radius * radius - tangent2;
	if (d <= 0.0) {
		return -b; // Inner sphere missed: the interval ends at the tangent.
	}
	float root = sqrt(d);
	if (outward) {
		return b > 0.0 ? -c / (b + root) : root - b;
	}
	return b < 0.0 ? c / (root - b) : -b - root;
}

float sheet_level(int index, vec3 ray, float eye, float t) {
	Cloud layer = v.layers[index];
	// Match the flat immersion approximation at the eye. Use the actual
	// displaced surface before the nearby High volumes yield to the sheets.
	float blend = smoothstep(MIST_REACH, 2.5, t);
	float lift = layer.relief.z;
	if (blend > 0.0) {
		vec3 normal = normalize(v.up_height.xyz * eye + ray * t);
		lift = mix(lift, height_offset(index, normal), blend);
	}
	return layer.x.w + lift;
}

float sheet_gap(int index, vec3 ray, float eye, float b, float t) {
	float h = sheet_level(index, ray, eye, t);
	float r = v.lengths.x + h;
	float squared_gap = (v.up_height.w - h) * (eye + r) + t * (2.0 * b + t);
	return squared_gap / (length(v.up_height.xyz * eye + ray * t) + r);
}

float sheet_hit(int index, vec3 ray, float eye, float b, float tangent2, bool outward, out float silhouette) {
	silhouette = 1.0;
	Cloud layer = v.layers[index];
	float h = layer.x.w;
	float amplitude = layer.relief.x;
	if (h <= 0.0 || (!outward && b >= 0.0)) {
		return -1.0;
	}
	// The far crossing behind solid Earth cannot contribute to the image.
	if (outward && b < 0.0 && tangent2 < v.lengths.x * v.lengths.x) {
		return -1.0;
	}
	if (amplitude <= 0.0) {
		float r = v.lengths.x + h;
		return tangent2 < r * r ? sphere_root(eye, b, tangent2, h, outward) : -1.0;
	}
	float outer = sphere_root(eye, b, tangent2, h + amplitude, outward);
	float inner = sphere_root(eye, b, tangent2, h - amplitude, outward);
	float start = max(0.0, outward ? inner : outer);
	float stop = outward ? outer : inner;
	if (stop <= start) {
		return -1.0;
	}
	// At ordinary angles a pair of corrections to the nominal hit suffices.
	float slope = abs(b + inner) / (v.lengths.x + h);
	if (slope > 0.12) {
		if (start == 0.0 && (outward ? layer.weather.z >= 0.0 : layer.weather.z <= 0.0)) {
			return -1.0;
		}
		float t = clamp(sphere_root(eye, b, tangent2, h, outward), start, stop);
		for (int n = 0; n < 2; ++n) {
			float level = sheet_level(index, ray, eye, t);
			t = clamp(sphere_root(eye, b, tangent2, level, outward), start, stop);
		}
		return t;
	}
	// Near the horizon even a nominal miss may cross a crest. Walk only the
	// bounded interval, then refine the first sign change with a guarded secant.
	float a = max(0.001, start);
	float fa = sheet_gap(index, ray, eye, b, a);
	float closest = a, gap = abs(fa);
	for (int n = 1; n <= 8; ++n) {
		float z = mix(start, stop, float(n) / 8.0);
		float fz = sheet_gap(index, ray, eye, b, z);
		if (fa * fz <= 0.0) {
			for (int j = 0; j < 3; ++j) {
				float m = mix(a, z, clamp(abs(fa) / max(1e-8, abs(fa) + abs(fz)), 0.08, 0.92));
				float fm = sheet_gap(index, ray, eye, b, m);
				if (fm * fa <= 0.0) {
					z = m;
					fz = fm;
				} else {
					a = m;
					fa = fm;
				}
			}
			return mix(a, z, abs(fa) / max(1e-8, abs(fa) + abs(fz)));
		}
		if (abs(fz) < gap) {
			gap = abs(fz);
			closest = z;
		}
		a = z;
		fa = fz;
	}
	// A ray through a half-resolution sample can just miss the crest within
	// its pixel footprint. Feather that silhouette, never outside the bounds.
	float width = min(amplitude * 0.3, 4.0 * closest / (v.depth_size.w * abs(v.projection.y)));
	if (gap < width && closest > MIST_REACH) {
		silhouette = 1.0 - smoothstep(0.0, width, gap);
		return closest;
	}
	return -1.0;
}

// The same 9x9 grid for each deck. Store the refined distances as well as
// premultiplied light; every pixel still clips to its own solid scene depth.
const int SHEET_SIDE = 3 * 81;
shared vec4 sheet_grid[2 * SHEET_SIDE];
shared float sheet_depth[2 * SHEET_SIDE];

void prepare_sheets(Air air) {
	int lane = int(gl_LocalInvocationIndex);
	int index = lane / 81;
	if (index >= int(v.mist.w)) {
		return;
	}
	int sample_id = lane % 81;
	vec2 pixel = vec2(gl_WorkGroupID.xy * gl_WorkGroupSize.xy) + 2.0 * vec2(sample_id % 9, sample_id / 9);
	vec3 ray = normalize(view_ray(pixel));
	float eye = air.radius + v.up_height.w;
	float b = eye * dot(v.up_height.xyz, ray);
	vec3 sideways = eye * cross(v.up_height.xyz, ray);
	for (int side = 0; side < 2; ++side) {
		float silhouette;
		float t = sheet_hit(index, ray, eye, b, dot(sideways, sideways), side == 0, silhouette);
		vec4 sample_light = vec4(0.0);
		float reach = v.layers[index].weather.w;
		if (t > SHEET_FADE_START * reach) {
			float blend = reach > 0.0 ? sheet_weight(t, reach) : 1.0;
			sample_light = sheet_light(air, index, ray, t) * blend * silhouette * smoothstep(0.0, 0.09, t);
		}
		int i = side * SHEET_SIDE + lane;
		sheet_grid[i] = sample_light;
		sheet_depth[i] = t;
	}
}

vec4 visible_sheet(int i, float end, float replace_sheet) {
	float t = sheet_depth[i];
	float fade = 1.0 - replace_sheet * (1.0 - smoothstep(0.25, MIST_REACH, t));
	return sheet_grid[i] * (fade * smoothstep(0.0, 0.025, end - t));
}

vec4 filtered_sheet(int index, bool outward, float end, float replace_sheet) {
	vec2 p = (vec2(gl_LocalInvocationID.xy) + 0.5) * 0.5;
	int i = (outward ? 0 : SHEET_SIDE) + index * 81 + 9 * int(p.y) + int(p.x);
	vec2 f = fract(p);
	return mix(mix(visible_sheet(i, end, replace_sheet), visible_sheet(i + 1, end, replace_sheet), f.x),
			mix(visible_sheet(i + 9, end, replace_sheet), visible_sheet(i + 10, end, replace_sheet), f.x), f.y);
}

// Use the same crossing to order precipitation against the low sheet. A
// missing sheet (including Clouds Off) needs no such split.
float low_crossing(bool outward) {
	if (v.mist.w <= 0.0) {
		return -1.0;
	}
	vec2 p = (vec2(gl_LocalInvocationID.xy) + 0.5) * 0.5;
	int i = (outward ? 0 : SHEET_SIDE) + 9 * int(p.y) + int(p.x);
	vec2 f = fract(p);
	vec4 rays = vec4(sheet_depth[i], sheet_depth[i + 1], sheet_depth[i + 9], sheet_depth[i + 10]);
	vec4 weights = vec4(1.0 - f.x, f.x, 1.0 - f.x, f.x) * vec4(1.0 - f.y, 1.0 - f.y, f.y, f.y);
	weights *= step(0.0, rays);
	float count = dot(weights, vec4(1.0));
	return count > 0.0 ? dot(weights, rays) / count : -1.0;
}

#include "showers.gdshaderinc"

void add_clouds(Air air, vec3 direction, float end, float replace_sheet, inout vec3 light, inout vec3 pass) {
	int count = int(v.mist.w);
	bool showers = v.precipitation.z > 0.0;
	Shower shower;
	if (showers) {
		shower = trace_showers(air, direction, end);
		if (count == 0) {
			vec3 clear = 1.0 - shower.opacity;
			apply_shower(shower.tint, 1.0 - clear.x * clear.y * clear.z, light, pass);
			return;
		}
	}
	// Separated cloud bands: outbound crossings are farthest on the highest layer,
	// then inbound crossings are farthest on the lowest. This also orders the limb
	// correctly when both sides are visible, without sorting or a second air pass.
	for (int k = -count; k < count; k++) {
		int index = k < 0 ? -1 - k : k;
		if (showers && index == 0) {
			apply_shower(shower.tint, k < 0 ? shower.opacity.x : shower.opacity.y, light, pass);
		}
		vec4 weather = v.layers[index].weather;
		float fade = index == int(v.mist.z) ? replace_sheet : 0.0;
		vec4 cloud = filtered_sheet(index, k < 0, end, fade);
		light = (1.0 - cloud.a) * light + cloud.rgb;
		pass *= 1.0 - cloud.a;
		// Only once per deck, even for rays missing the centre or crossing it
		// twice. When inside the deck put the volume in front of both hits.
		if (weather.w > 0.0 && ((k < 0) == (weather.z < -weather.y))) {
			volume_crossing(air, index, direction, end, light, pass);
		}
		if (showers && k == 0) {
			apply_shower(shower.tint, shower.opacity.z, light, pass);
		}
	}
}

void main() {
	Air air;
	air.radius = v.lengths.x;
	air.thickness = v.lengths.y;
	air.gas_height = v.lengths.z;
	air.haze_height = v.lengths.w;
	air.gas = v.gas_forward.rgb;
	air.haze_forward = v.gas_forward.a;
	air.haze = v.haze_layer_height.rgb;
	air.layer_height = v.haze_layer_height.a;
	air.haze_absorption = v.absorption_layer_width.rgb;
	air.layer_width = v.absorption_layer_width.a;
	air.layer = v.layer_glare.rgb;

	ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
	bool valid = all(lessThan(pixel, ivec2(v.depth_size.zw)));
	vec3 ray = view_ray(vec2(pixel) + 0.5);
	float ray_length = length(ray);

	// See no_far_limit.gdshaderinc for the two parts of the depth.
	float depth = valid ? texelFetch(depth_buffer, pixel, 0).r : 0.0;
	float end = 1e12;
	if (depth > 0.0) {
		float ahead = depth > v.depth_size.x ? v.depth_size.y / (depth + v.depth_size.x) : 0.5 * v.depth_size.y / depth;
		end = ahead * ray_length * 0.001;
	}

	if (v.mist.w > 0.0) {
		prepare_sheets(air);
	}
	// Uniform branch before the viewport bounds check: every lane must reach the barrier.
	bool volumes = v.layers[0].weather.w > 0.0 || v.layers[1].weather.w > 0.0;
	bool showers = v.precipitation.z > 0.0;
	if (volumes || showers) {
		if (gl_LocalInvocationIndex == 0u) {
			shower_mask = 0u;
			shower_end = 0u;
		}
		if (gl_LocalInvocationIndex < 2u) {
			occupied[gl_LocalInvocationIndex] = 0u;
		}
		barrier();
		if (showers) {
			// Nonnegative distances have the same order as their unsigned bits.
			// Keep padded lanes in both barriers without reading outside the image.
			atomicMax(shower_end, valid ? floatBitsToUint(end) : 0u);
			barrier();
			prepare_showers();
		}
		if (v.layers[0].weather.w > 0.0) {
			prepare_volume(0);
		}
		if (v.layers[1].weather.w > 0.0) {
			prepare_volume(1);
		}
	}
	if (v.mist.x > 0.0) {
		prepare_mist();
	}
	if (v.mist.w > 0.0 || showers) {
		barrier();
	}
	if (!valid) {
		return;
	}

	vec3 light, pass;
	air_look(air, sunlight, scattered, v.up_height.w, v.up_height.xyz, ray / ray_length, v.to_sun.xyz, end, int(v.light.w), light, pass);
	if (v.mist.w > 0.0 || showers) {
		float replace_sheet;
		vec4 fog = cloud_mist(air, ray / ray_length, end, replace_sheet);
		add_clouds(air, ray / ray_length, end, replace_sheet, light, pass);
		// Even rays that miss the middle sheet can travel through local mist.
		light = mix(light, fog.rgb, fog.a);
		pass *= 1.0 - fog.a;
	}
	float amount = v.precipitation.x + v.precipitation.y;
	if (amount > 0.0) {
		// Local haze, not a second cloud. Cap the path at the edge of
		// the shower; keep cockpit details clear and attenuate to scene depth.
		float path = clamp(end - 0.008, 0.0, 1.25);
		if (showers) {
			// Integrate the complement of the linear curtain ramp, not two fogs.
			float start = shower_scale(ray / ray_length) * SHOWER_START;
			float fade = clamp(end - start, 0.0, 1.25 - start);
			path = min(path, start - 0.008) + fade * (1.0 - 0.5 * fade / (1.25 - start));
		}
		// Flakes scatter more light than drops. Mix extinction before applying it once.
		float frozen = v.precipitation.y / amount;
		float loss = mix(0.45 + 1.8 * amount, 1.1 + 2.6 * amount, frozen);
		float opacity = 1.0 - exp(-path * amount * loss);
		float elevation = dot(v.up_height.xyz, v.to_sun.xyz);
		vec3 sky = textureLod(scattered, vec2(elevation * 0.5 + 0.5, 0.0), 0.0).rgb;
		vec3 sun = air_sunlight(air, sunlight, v.up_height.w, elevation);
		vec3 haze = sky * 0.65 + sun * vec3(0.087, 0.097, 0.11) * max(elevation, 0.0) / AIR_PI;
		vec3 snow_light = sky * 0.86 + sun * vec3(0.19, 0.21, 0.24) * max(elevation, 0.0) / AIR_PI;
		light = mix(light, mix(haze, snow_light, frozen), opacity);
		pass *= 1.0 - opacity;
	}
	// A localized halo in the suspended water. Stop at opaque geometry so a
	// mountain, a roof or the side of a vessel can mask the discharge.
	if (v.flash.w > 0.0) {
		vec3 dir = ray / ray_length;
		float along = dot(dir, v.flash.xyz);
		vec3 offset = dir * along - v.flash.xyz;
		float glow = exp(-0.72 * dot(offset, offset)) * smoothstep(0.0, 0.65, along);
		glow *= smoothstep(-0.45, 0.1, end - along) * smoothstep(0.0, 0.4, end);
		light += vec3(0.10, 0.13, 0.22) * (glow * v.flash.w);
		// Brief scattered light at the ground contact, clipped to the first
		// surface and dimmed by intervening clouds and precipitation.
		if (end < 18.0) {
			vec3 delta = dir * end - v.impact.xyz;
			float pool = exp(-2.8 * dot(delta, delta));
			light += pass * vec3(0.11, 0.14, 0.22) * (pool * v.flash.w);
		}
	}
	light *= v.light.rgb;

	vec4 color = imageLoad(picture, pixel);
	int turn = int(v.to_sun.w + 0.5); // 1: first planet, 2: last planet, 4: `before` is there.
	if ((turn & 5) == 5) {
		vec4 earlier = imageLoad(before, pixel);
		vec3 near = vec3(0.0);
		if (depth == texelFetch(before_depth, pixel, 0).r) { // Otherwise it is water.
			near = color.rgb - earlier.rgb;
			color.rgb = earlier.rgb;
		}
		imageStore(before, pixel, vec4(near, 1.0));
	}
	if (depth == 0.0 || end > 1e6) {
		// A bright sky hides stars and planets, but not the sun.
		float bright = dot(color.rgb, vec3(0.333));
		pass *= exp(-v.layer_glare.a * dot(light, vec3(0.333)) / (1.0 + bright * bright));
	}
	// The limit keeps glow and tone mapping from overflowing in the middle of the sun.
	color.rgb = color.rgb * pass + light;
	if ((turn & 6) == 6) {
		color.rgb = max(color.rgb + imageLoad(before, pixel).rgb, vec3(0.0));
	}
	color.rgb = min(color.rgb, vec3(40.0));
	imageStore(picture, pixel, color);
}
