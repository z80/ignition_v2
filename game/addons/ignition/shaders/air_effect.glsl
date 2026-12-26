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
} v;

// The picture before flames and smoke, if there is an IgnAirBefore. They have no depth, so they
// would get all the air up to the sky or the ground far behind them.
layout(set = 0, binding = 5, rgba16f) uniform restrict image2D before;
layout(set = 0, binding = 6) uniform sampler2D before_depth;

#include "air.gdshaderinc"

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
