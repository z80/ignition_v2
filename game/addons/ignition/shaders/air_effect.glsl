#[compute]
#version 450
// Adds the air of one planet to the finished picture: the sky, the haze in front of mountains,
// the red of the setting sun and the blue rim from space are all the same calculation.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0, rgba16f) uniform restrict image2D picture;
layout(set = 0, binding = 1) uniform sampler2D depth_buffer;
layout(set = 0, binding = 2) uniform sampler2D sunlight;
layout(set = 0, binding = 3) uniform sampler2D scattered;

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
	vec4 cloud_x; // View to drifting pattern, row 0; height in km (0: off).
	vec4 cloud_y; // Row 1; characteristic size in km.
	vec4 cloud_z; // Row 2; pattern seed.
} v;

// The picture before flames and smoke, if there is an IgnAirBefore. They have no depth, so they
// would get all the air up to the sky or the ground far behind them.
layout(set = 0, binding = 5, rgba16f) uniform restrict image2D before;
layout(set = 0, binding = 6) uniform sampler2D before_depth;

#include "air.gdshaderinc"
#include "noise.gdshaderinc"

// A 3D field sampled on a sphere has no seam at the date line or poles. Filter out
// fine detail when a pixel covers a large area, especially along the horizon.
float cloud_cover(vec3 point, float footprint) {
	vec3 p = point / v.cloud_y.w + random_way(ivec3(int(v.cloud_z.w), 3, 7)) * 41.0;
	vec3 region = p * 0.075;
	vec3 bend = vec3(noise(region), noise(region.yzx + 8.0), noise(region.zxy - 2.0));
	float field = 0.78 * (noise(region * 0.43 + bend) - 0.5);
	// Stretch patches along latitude bands, bending them into larger banks.
	p += 4.0 * bend;
	p.y *= 1.55;
	float weight = 0.69;
	float width = footprint / v.cloud_y.w;
	for (int octave = 0; octave < 7; octave++) {
		if (width >= 1.2) {
			break;
		}
		field += weight * (1.0 - smoothstep(0.3, 1.2, width)) * (noise(p) - 0.5);
		p = p.yzx * 2.07 + vec3(2.7, 13.4, -3.1);
		width *= 2.07;
		weight *= 0.64;
	}
	return field;
}

// Composite the sheet in depth order. Only the light arriving from behind it is
// obscured. The foreground haze is the same air as in the clear view.
void cloud_crossing(Air air, vec3 direction, float t, float end, inout vec3 light, inout vec3 pass) {
	if (t <= 0.0 || t >= end) {
		return;
	}
	float height = v.cloud_x.w;
	vec3 hit = v.up_height.xyz * (air.radius + v.up_height.w) + direction * t;
	vec3 normal = normalize(hit);
	vec3 point = vec3(dot(v.cloud_x.xyz, hit), dot(v.cloud_y.xyz, hit), dot(v.cloud_z.xyz, hit));
	float slope = dot(normal, direction);
	float footprint = 2.0 * t / (abs(v.projection.y) * v.depth_size.w * max(abs(slope), 0.08));
	float field = cloud_cover(point, footprint);
	float alpha = smoothstep(-0.045, 0.19, field) * 0.965;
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
	vec3 haze, through;
	air_look(air, sunlight, scattered, v.up_height.w, v.up_height.xyz, direction, v.to_sun.xyz, t, 8, haze, through);
	light = mix(light, haze + through * cloud, alpha);
	pass *= 1.0 - alpha;
}

void add_clouds(Air air, vec3 direction, float end, inout vec3 light, inout vec3 pass) {
	float eye = air.radius + v.up_height.w;
	float radius = air.radius + v.cloud_x.w;
	float b = eye * dot(v.up_height.xyz, direction);
	float c = (v.up_height.w - v.cloud_x.w) * (eye + radius);
	// The cross product keeps the discriminant accurate from the Moon.
	vec3 sideways = eye * cross(v.up_height.xyz, direction);
	float d = radius * radius - dot(sideways, sideways);
	if (d <= 0.0) {
		return;
	}
	float root = sqrt(d);
	// Stable roots close to the sheet. Both can be visible at the limb.
	float far_hit = b > 0.0 ? -c / (b + root) : root - b;
	float near_hit = b < 0.0 ? c / (root - b) : -b - root;
	cloud_crossing(air, direction, far_hit, end, light, pass);
	cloud_crossing(air, direction, near_hit, end, light, pass);
}

void main() {
	ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(pixel, ivec2(v.depth_size.zw)))) {
		return;
	}
	vec2 ndc = (vec2(pixel) + 0.5) / v.depth_size.zw * vec2(2.0, -2.0) + vec2(-1.0, 1.0);
	vec3 ray = vec3((ndc + v.projection.zw) / v.projection.xy, -1.0);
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
	if (v.cloud_x.w > 0.0) {
		add_clouds(air, ray / ray_length, end, light, pass);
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
