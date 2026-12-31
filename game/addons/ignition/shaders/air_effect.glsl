#[compute]
#version 450
// Adds the air of one planet to the finished picture: the sky, the haze in front of mountains,
// the red of the setting sun and the blue rim from space are all the same calculation.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0, rgba16f) uniform restrict image2D picture;
layout(set = 0, binding = 1) uniform sampler2D depth_buffer;
layout(set = 0, binding = 2) uniform sampler2D sunlight;
layout(set = 0, binding = 3) uniform sampler2D scattered;

struct Cloud {
	vec4 x; // View to drifting pattern, row 0; height in km (0: off).
	vec4 y; // Row 1; characteristic size in km.
	vec4 z; // Row 2; pattern seed.
	vec4 weather; // Coverage bias, volume half height, signed eye offset, reach (km).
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

// Each 8x8 tile samples the same smooth field at the eye and at its four corners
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
			normal = normalize(up * (radius + v.mist.y) + normalize(ray) * distance);
		}
		mist_grid[index] = mist_density(normal, radius);
	}
	barrier();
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
	float altitude = v.layers[int(v.mist.z)].x.w;
	float sun_up = dot(up, v.to_sun.xyz);
	vec3 direct = air_sunlight(air, sunlight, altitude, sun_up);
	vec3 ambient = textureLod(scattered, vec2(sun_up * 0.5 + 0.5, altitude / air.thickness), 0.0).rgb;
	float glow = 0.42 + 0.13 * z + 0.08 * dot(direction, v.to_sun.xyz);
	vec3 tint = ambient * 0.65 + direct * glow * (0.32 + 0.68 * max(sun_up, 0.0)) / AIR_PI;
	return vec4(tint, 1.0 - exp(-optical_depth));
}

// Composite the sheet in depth order. Only the light arriving from behind it is
// obscured. The foreground haze is the same air as in the clear view.
void cloud_crossing(Air air, int index, vec3 direction, float t, float end, float replace_sheet, float sheet,
		inout vec3 light, inout vec3 pass) {
	sheet *= 1.0 - replace_sheet * (1.0 - smoothstep(0.25, MIST_REACH, t));
	if (sheet <= 0.0) {
		return;
	}
	float height = v.layers[index].x.w;
	vec3 hit = v.up_height.xyz * (air.radius + v.up_height.w) + direction * t;
	vec3 normal = normalize(hit);
	float slope = dot(normal, direction);
	float footprint = 2.0 * t / (abs(v.projection.y) * v.depth_size.w * max(abs(slope), 0.08));
	float field = cloud_cover(index, hit, footprint);
	float opacity = index == 2 ? 0.23 : (index == 1 ? 0.84 : 0.965);
	float alpha = sheet * smoothstep(-0.045, 0.19, field) * opacity;
	// Fade at the eye and soften the line where the sheet meets a hillside.
	alpha *= smoothstep(0.0, 0.09, t) * smoothstep(0.0, 0.025, end - t);
	if (alpha <= 0.0) {
		return;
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
	light = mix(light, haze + through * cloud, alpha);
	pass *= 1.0 - alpha;
}

#include "cloud_volume.gdshaderinc"

void add_clouds(Air air, vec3 direction, float end, float replace_sheet, inout vec3 light, inout vec3 pass) {
	float eye = air.radius + v.up_height.w;
	float b = eye * dot(v.up_height.xyz, direction);
	vec3 sideways = eye * cross(v.up_height.xyz, direction);
	float tangent2 = dot(sideways, sideways);
	int count = int(v.mist.w);
	// Concentric spheres: outbound crossings are farthest on the highest layer,
	// then inbound crossings are farthest on the lowest. This also orders the limb
	// correctly when both sides are visible, without sorting or a second air pass.
	for (int k = -count; k < count; k++) {
		int index = k < 0 ? -1 - k : k;
		float height = v.layers[index].x.w;
		float radius = air.radius + height;
		float d = radius * radius - tangent2;
		if (height <= 0.0) {
			continue;
		}
		float t = -1.0;
		if (d > 0.0) {
			float root = sqrt(d);
			float c = (v.up_height.w - height) * (eye + radius);
			if (k < 0) {
				t = b > 0.0 ? -c / (b + root) : root - b;
			} else {
				t = b < 0.0 ? c / (root - b) : -b - root;
			}
		}
		vec4 weather = v.layers[index].weather;
		if (t > 0.0 && t < end) {
			float fade = index == int(v.mist.z) ? replace_sheet : 0.0;
			float sheet = weather.w > 0.0 ? sheet_weight(t, weather.w) : 1.0;
			cloud_crossing(air, index, direction, t, end, fade, sheet, light, pass);
		}
		// Only once per deck, even for rays missing the centre or crossing it
		// twice. When inside the deck put the volume in front of both hits.
		if (weather.w > 0.0 && ((k < 0) == (weather.z < -weather.y))) {
			volume_crossing(air, index, direction, end, light, pass);
		}
	}
}

void main() {
	// Uniform branch before the viewport bounds check: every lane must reach the barrier.
	if (v.layers[0].weather.w > 0.0 || v.layers[1].weather.w > 0.0) {
		if (v.layers[0].weather.w > 0.0) {
			prepare_volume(0);
		}
		if (v.layers[1].weather.w > 0.0) {
			prepare_volume(1);
		}
		barrier();
	}
	if (v.mist.x > 0.0) {
		prepare_mist();
	}
	ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(pixel, ivec2(v.depth_size.zw)))) {
		return;
	}
	vec3 ray = view_ray(vec2(pixel) + 0.5);
	float ray_length = length(ray);

	// See no_far_limit.gdshaderinc for the two parts of the depth.
	float depth = texelFetch(depth_buffer, pixel, 0).r;
	float end = 1e12;
	if (depth > 0.0) {
		float ahead = depth > v.depth_size.x ? v.depth_size.y / (depth + v.depth_size.x) : 0.5 * v.depth_size.y / depth;
		end = ahead * ray_length * 0.001;
	}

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

	vec3 light, pass;
	air_look(air, sunlight, scattered, v.up_height.w, v.up_height.xyz, ray / ray_length, v.to_sun.xyz, end, int(v.light.w), light, pass);
	if (v.mist.w > 0.0) {
		float replace_sheet;
		vec4 fog = cloud_mist(air, ray / ray_length, end, replace_sheet);
		add_clouds(air, ray / ray_length, end, replace_sheet, light, pass);
		// Even rays that miss the middle sheet can travel through local mist.
		light = mix(light, fog.rgb, fog.a);
		pass *= 1.0 - fog.a;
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
