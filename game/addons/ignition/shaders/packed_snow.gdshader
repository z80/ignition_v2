shader_type spatial;
render_mode cull_back;

#include "noise.gdshaderinc"
#include "snow_crystals.gdshaderinc"

varying vec3 location;
varying float footprint;

void vertex() {
	location = VERTEX + 8.0 * INSTANCE_CUSTOM.xyz;
}

void fragment() {
	footprint = max(length(dFdx(location)), length(dFdy(location)));
	float grain = 0.0;
	if (footprint < 0.012) {
		grain = (noise(location * 96.0) - 0.5) * (1.0 - smoothstep(0.003, 0.012, footprint));
	}
	ALBEDO = vec3(0.67, 0.73, 0.80) * (1.0 + 0.27 * grain);
	ROUGHNESS = 0.92;
}

void light() {
	float facing = max(dot(NORMAL, LIGHT), 0.0);
	vec3 arriving = LIGHT_COLOR * (ATTENUATION * facing / PI);
	// Leave headroom for crystal reflections on the sun-facing side.
	float diffuse = LIGHT_IS_DIRECTIONAL ? 1.0 / (1.0 + 0.95 * facing) : 1.0;
	DIFFUSE_LIGHT += arriving * diffuse;
	if (LIGHT_IS_DIRECTIONAL && facing > 0.0 && footprint < 0.007) {
		vec3 halfway = mat3(INV_VIEW_MATRIX) * normalize(LIGHT + VIEW);
		SPECULAR_LIGHT += arriving * 6.0 * snow_glint(location, halfway, footprint);
	}
}
