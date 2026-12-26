// Sunlight and light of the sky on the ground of a planet, at every distance.
#include "no_far_limit.gdshaderinc"
#include "air.gdshaderinc"
#include "noise.gdshaderinc"

// The origin of the world as seen from the planet. Calculated in double precision.
uniform vec3 origin_up = vec3(0.0, 1.0, 0.0);
uniform float origin_height = 0.0; // m
uniform float radius = 200000.0; // m
uniform mat3 to_body;
uniform vec3 to_sun = vec3(0.0, 1.0, 0.0);
uniform vec3 strength = vec3(1.0); // Sunlight; 1 lights a white surface to 1.
uniform float seed = 0.0;

// Air. Without air, `air_thickness` is 0.
uniform float air_thickness = 0.0; // km
uniform sampler2D sunlight : filter_linear, repeat_disable;
uniform sampler2D skylight : filter_linear, repeat_disable;

varying vec3 sunlit;
varying vec3 under_lamps; // Colour of the ground for lamps.

void arriving_light(float sun_up, float height, out vec3 direct, out vec3 from_sky) {
	if (air_thickness > 0.0) {
		Air air;
		air.radius = radius * 0.001;
		air.thickness = air_thickness;
		direct = air_sunlight(air, sunlight, max(height, 0.0) * 0.001, sun_up);
		from_sky = textureLod(skylight, vec2(sun_up * 0.5 + 0.5, 0.5), 0.0).rgb;
	} else {
		float dip = sqrt(max(2.0 * height / radius, 0.0));
		direct = vec3(smoothstep(-0.003, 0.003, sun_up + dip));
		from_sky = vec3(0.0);
	}
}

void light() {
	// Only the shadows are taken from Godot; strength and colour differ from place to place.
	if (LIGHT_IS_DIRECTIONAL) {
		DIFFUSE_LIGHT += sunlit * ATTENUATION;
	} else {
		DIFFUSE_LIGHT += under_lamps * LIGHT_COLOR * (ATTENUATION * max(dot(NORMAL, LIGHT), 0.0) / PI);
	}
}
