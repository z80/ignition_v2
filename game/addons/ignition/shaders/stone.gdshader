shader_type spatial;
// Stones of all sizes, from the same rock as the mountains of their planet.
render_mode diffuse_lambert, specular_schlick_ggx;

#include "noise.gdshaderinc"
#include "ground_materials.gdshaderinc"
#include "thing.gdshaderinc"

uniform vec3 rock_color : source_color = vec3(0.4);
uniform vec3 ground_color : source_color = vec3(0.4);
uniform vec4 pictures = vec4(0.0, 1.0, 6.0, 2.0);
uniform float dusty = 0.25; // Share of the colour of the ground.

varying vec3 local;
varying vec3 local_normal;
varying flat vec2 own;
varying flat mat3 turn;

void vertex() {
	float scale = max(length(MODEL_MATRIX[0].xyz), 1e-6);
	turn = mat3(MODEL_MATRIX) / scale;
	own = INSTANCE_CUSTOM.xy;
	local = VERTEX * scale + vec3(7.0, 3.0, 11.0) * INSTANCE_CUSTOM.y;
	local_normal = NORMAL;
	VERTEX *= INSTANCE_CUSTOM.w > 0.0 ? grown(MODEL_MATRIX, CAMERA_POSITION_WORLD, INSTANCE_CUSTOM.w, INSTANCE_CUSTOM.y) : 1.0;
}

void fragment() {
	vec3 n = normalize(local_normal);
	float pixel = length(VERTEX) * 2.0 / (abs(PROJECTION_MATRIX[1][1]) * VIEWPORT_SIZE.y);
	Material m = read_material(pictures.z, local + 100.0, dFdx(local), dFdy(local), n, pixel);
	vec3 slope = m.slope - n * dot(m.slope, n);
	NORMAL = normalize(mat3(VIEW_MATRIX) * (turn * normalize(n - 0.8 * slope)));
	vec3 color = mix(rock_color, ground_color, dusty) * (0.75 + 0.5 * own.y);
	ALBEDO = color * m.color;
	ROUGHNESS = 0.95;
	SPECULAR = 0.2;
	AO = mix(0.6, 1.0, m.height);
}
