shader_type spatial;
// Orbit line: a ribbon with constant width on the screen, bright ahead of the body, faint behind.
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;

#include "no_far_limit.gdshaderinc"

uniform float width = 2.0; // Pixels.
uniform float faintest : hint_range(0.0, 1.0) = 0.12;

varying float half_width;
varying vec2 across; // Position across the ribbon, see below.

void vertex() {
	vec4 here = PROJECTION_MATRIX * (MODELVIEW_MATRIX * vec4(VERTEX, 1.0));
	vec4 along = PROJECTION_MATRIX * (MODELVIEW_MATRIX * vec4(CUSTOM0.xyz, 0.0));
	// Direction of the line on the screen. This form also works behind the camera, and it is the
	// same at both ends of a straight piece, so the width stays constant along it.
	vec2 direction = (along.xy * here.w - here.xy * along.w) * VIEWPORT_SIZE;
	float size = length(direction);
	direction = size > 0.0 ? direction / size : vec2(1.0, 0.0);
	half_width = 0.5 * width + 1.0; // One more pixel for the soft edge.
	here.xy += vec2(-direction.y, direction.x) * UV.x * half_width * 2.0 / VIEWPORT_SIZE * here.w;
	// The ribbon is a flat strip on the screen, but the graphics card interpolates with
	// perspective. Multiplying by w here and dividing in fragment() cancels that; otherwise a
	// piece that runs from the camera into the distance looks thin and dotted.
	across = vec2(UV.x, 1.0) * here.w;
	POSITION = no_far_limit(here, PROJECTION_MATRIX);
}

void fragment() {
	float edge = clamp(0.5 * width + 0.5 - abs(across.x / across.y) * half_width, 0.0, 1.0);
	ALBEDO = COLOR.rgb;
	ALPHA = edge * mix(1.0, faintest, smoothstep(0.0, 1.0, UV.y));
}
