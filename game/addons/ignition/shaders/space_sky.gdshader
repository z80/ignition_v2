shader_type sky;
// Stars and Milky Way. In the reflections of vessels and people also the air of the planet; in the
// picture itself, air is added by air_effect.glsl.

#include "air.gdshaderinc"

uniform sampler2D stars : source_color, filter_linear_mipmap, repeat_enable;
uniform float brightness = 0.6;
uniform mat3 to_fixed; // From the axes of the world to the fixed stars.

uniform bool has_air = false;
uniform sampler2D sunlight : filter_linear, repeat_disable;
uniform sampler2D scattered : filter_linear, repeat_disable;
uniform vec3 up = vec3(0.0, 1.0, 0.0);
uniform vec3 to_sun = vec3(0.0, 1.0, 0.0);
uniform vec3 strength = vec3(1.0);
uniform float height = 0.0; // km
uniform vec4 air_lengths; // Radius, thickness, gas height, haze height; km.
uniform vec4 air_gas_forward;
uniform vec4 air_haze_layer_height;
uniform vec4 air_absorption_layer_width;
uniform vec3 air_layer;
uniform vec3 ground_light = vec3(0.1);
uniform float glare = 800.0; // How much a bright sky hides the stars, as in IgnAirEffect.

Air read_air() {
	Air air;
	air.radius = air_lengths.x;
	air.thickness = air_lengths.y;
	air.gas_height = air_lengths.z;
	air.haze_height = air_lengths.w;
	air.gas = air_gas_forward.rgb;
	air.haze_forward = air_gas_forward.a;
	air.haze = air_haze_layer_height.rgb;
	air.layer_height = air_haze_layer_height.a;
	air.haze_absorption = air_absorption_layer_width.rgb;
	air.layer_width = air_absorption_layer_width.a;
	air.layer = air_layer;
	return air;
}

void sky() {
	vec3 d = to_fixed * EYEDIR;
	vec2 uv = vec2(0.5 - atan(d.z, d.x) / TAU, acos(clamp(d.y, -1.0, 1.0)) / PI);
	vec3 starlight = textureLod(stars, uv, 0.0).rgb;
	starlight = starlight * starlight * brightness * 1.6;
	if (AT_CUBEMAP_PASS && has_air) {
		Air air = read_air();
		air.haze_forward = min(air.haze_forward, 0.6); // The sun itself is a light already.
		float r = air.radius + height, b = r * dot(up, EYEDIR);
		float k = b * b - height * (2.0 * air.radius + height);
		float end = 1e12;
		vec3 behind = starlight;
		if (b < 0.0 && k > 0.0) {
			end = max(height * (2.0 * air.radius + height) / (sqrt(k) - b), 0.0);
			behind = ground_light;
		}
		vec3 light, pass;
		air_look(air, sunlight, scattered, height, up, EYEDIR, to_sun, end, 10, light, pass);
		COLOR = light * strength + behind * pass;
	} else {
		float bright = dot(starlight, vec3(0.333));
		if (has_air && bright > 0.002 && dot(up, to_sun) > -0.35) {
			// Air_effect.glsl hides them behind a bright sky, but only after smoke and steam were drawn over them: there,
			// a dark dot would be left of each star. So by day they are not even drawn.
			vec3 light, pass;
			air_look(read_air(), sunlight, scattered, height, up, EYEDIR, to_sun, 1e12, 8, light, pass);
			float seen = exp(-glare * dot(light * strength, vec3(0.333)) / (1.0 + bright * bright));
			starlight *= smoothstep(0.01, 0.15, seen);
		}
		COLOR = starlight;
	}
}
