// Sunlight and light of the sky on the ground of a planet, at every distance.
#include "no_far_limit.gdshaderinc"
#include "air.gdshaderinc"
#include "noise.gdshaderinc"
#include "cloud_field.gdshaderinc"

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

uniform vec3 shadow_layer = vec3(0.0); // Height (zero: off), patch size in km, seed.
uniform vec4 shadow_bank = vec4(0.0); // As above, plus weather bias.
uniform vec4 shadow_relief; // Amplitude and broad wavelength (km) for each deck.
uniform mat3 to_bank;
uniform mat3 to_cloud; // Same rotating, drifting coordinates as the visible layer.

// Trace from the surface towards the sun. A stable positive root avoids a loss of
// precision on real Earth. Filter out small wisps rather than casting hard speckles.
float layer_light(vec3 radial, float altitude, float pixel_size, vec4 params, mat3 rotation, vec2 relief) {
	float layer = params.x * 1000.0;
	float elevation = dot(radial, to_sun);
	if (layer <= 0.0 || altitude >= layer + relief.x * 1000.0 || elevation <= 0.0) {
		return 1.0;
	}
	float r = radius + altitude;
	float b = r * elevation;
	// Match local_cloud_light for nearby Godot materials.
	float nominal = layer;
	vec3 hit = vec3(0.0);
	// Under high sun the first correction already lands very close to the
	// filtered shadow. Keep both corrections for raking sun and near a deck.
	float bound = relief.x * sqrt(max(0.0, 1.0 - elevation * elevation)) / (params.y * elevation);
	float clearance = nominal - altitude - 1000.0 * relief.x;
	float refine = max(smoothstep(0.024, 0.040, bound), 1.0 - smoothstep(100.0, 200.0, clearance));
	for (int i = 0; i < 3; ++i) {
		float c = max(0.0, layer - altitude) * (r + radius + layer);
		float along = c / (sqrt(b * b + c) + b);
		hit = rotation * (normalize(radial * r + to_sun * along) * ((radius + nominal) * 0.001));
		if (i == 2 || (i == 1 && refine <= 0.0) || relief.x <= 0.0) {
			break;
		}
		float corrected = nominal + 1000.0 * cloud_offset(hit, params.y, params.z, relief, false);
		layer = i == 0 ? corrected : mix(layer, corrected, refine);
	}
	float blur = max(params.y * 0.06, pixel_size * 0.001);
	float cover = cloud_field(hit, blur, params.y, params.z) + params.w;
	float fade = smoothstep(0.0, 0.12, elevation) * smoothstep(0.0, 100.0, layer - altitude);
	return 1.0 - 0.65 * fade * smoothstep(-0.045, 0.19, cover);
}

// The thin cirrus does not cast a separate ground shadow.
float cloud_light(vec3 radial, float altitude, float pixel_size) {
	float low = layer_light(radial, altitude, pixel_size, vec4(shadow_layer, 0.0), to_cloud, shadow_relief.xy);
	if (shadow_bank.x > 0.0) {
		low *= layer_light(radial, altitude, pixel_size, shadow_bank, to_bank, shadow_relief.zw);
	}
	return low;
}

varying vec3 sunlit;
varying vec3 under_lamps; // Colour of the ground for lamps.

// The scene's directional light switches off at local sunset. Beyond the reach of its
// shadow map, keep the body's own sunlight even if the observer is on the night side.
float distant_sunlight() {
	return smoothstep(1.0, 2.0, origin_height / radius);
}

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
