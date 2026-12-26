shader_type spatial;
// Trees far away: one picture out of eight, seen from the nearest side. The pictures are made by
// tools/surface_assets/bake_far_trees.gd. INSTANCE_CUSTOM.x: row of the tree.
render_mode cull_disabled, diffuse_lambert, specular_disabled, alpha_to_coverage;

#include "thing.gdshaderinc"

uniform sampler2D pictures_color : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D pictures_direction : filter_linear_mipmap_anisotropic, repeat_disable;
uniform float rows = 1.0;
uniform float first_row = 0.0;
uniform float sizes[8]; // Edge length of the picture of each shape, m.
uniform float variety = 0.25;
uniform float brightness = 1.0;

varying flat vec2 cell;
varying flat float random;
varying flat mat3 turn;

void vertex() {
	int shape = int(INSTANCE_CUSTOM.x + 0.5);
	random = INSTANCE_CUSTOM.y;
	mat3 model = mat3(MODEL_MATRIX);
	float scale = length(model[1]);
	turn = model / scale;
	vec3 to_eye = (CAMERA_POSITION_WORLD - MODEL_MATRIX[3].xyz) * turn;
	float angle = atan(to_eye.x, to_eye.z);
	float step_angle = TAU / 8.0;
	float frame = floor(angle / step_angle + 0.5);
	cell = vec2(mod(frame, 8.0), first_row + float(shape));
	// Turns to the eye around the vertical.
	vec3 right = vec3(cos(angle), 0.0, -sin(angle));
	float size = sizes[shape] * grown(MODEL_MATRIX, CAMERA_POSITION_WORLD, INSTANCE_CUSTOM.w, random);
	VERTEX = (right * (UV.x - 0.5) + vec3(0.0, 1.0 - UV.y, 0.0)) * size;
	NORMAL = vec3(0.0, 1.0, 0.0);
}

void fragment() {
	vec2 at = (cell + clamp(UV, 0.01, 0.99)) / vec2(8.0, rows);
	vec4 color = texture(pictures_color, at);
	vec3 own = 1.0 + variety * vec3(random - 0.5, 0.35 * (fract(random * 7.3) - 0.5), -0.4 * (random - 0.5));
	ALBEDO = color.rgb * own * brightness;
	ALPHA = color.a;
	ALPHA_SCISSOR_THRESHOLD = 0.35;
	ALPHA_ANTIALIASING_EDGE = 0.3;
	ALPHA_TEXTURE_COORDINATE = at * vec2(textureSize(pictures_color, 0));
	vec3 direction = normalize(texture(pictures_direction, at).rgb * 2.0 - 1.0);
	NORMAL = normalize(mat3(VIEW_MATRIX) * (turn * direction));
	BACKLIGHT = ALBEDO * 0.4;
}
