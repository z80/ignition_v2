shader_type spatial;
// A translucent, depth-tested layer over the original paint and reflections.
render_mode unshaded, blend_mix, depth_draw_never, shadows_disabled, fog_disabled;

uniform vec3 stored_glow = vec3(0.0);
uniform vec3 flight = vec3(0.0);
uniform float wind_glow = 0.0;
uniform float shield_radius = 0.0;
uniform float ablation = 0.0;
uniform float scorch = 0.0;
uniform bool inspected = false;

varying vec3 world_normal;
varying vec3 local_point;

void vertex() {
	world_normal = MODEL_NORMAL_MATRIX * NORMAL;
	local_point = VERTEX;
}

// Stable in shield coordinates: the marks stay put when the vehicle rotates.
float hash_patch(vec2 p) {
	vec3 q = fract(p.xyx * vec3(0.1031, 0.1030, 0.0973));
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

float patches(vec2 p) {
	vec2 cell = floor(p);
	vec2 w = smoothstep(vec2(0.0), vec2(1.0), fract(p));
	return mix(mix(hash_patch(cell), hash_patch(cell + vec2(1.0, 0.0)), w.x),
		mix(hash_patch(cell + vec2(0.0, 1.0)), hash_patch(cell + vec2(1.0)), w.x), w.y);
}

void fragment() {
	float face = clamp(dot(normalize(world_normal), flight), 0.0, 1.0);
	float direct = wind_glow * pow(face, 1.6);
	// Stored glow persists in vacuum; the wind-facing wash falls away immediately.
	vec3 emission = stored_glow + direct * vec3(1.18, 0.16 + 0.24 * direct, 0.025);
	float opacity = 0.0;
	vec3 pigment = vec3(0.0);
	if (shield_radius > 0.0) {
		vec2 uv = local_point.xz / shield_radius;
		float rim = smoothstep(0.72, 0.97, length(uv));
		float grain = 0.65 * patches(uv * 6.0) + 0.35 * patches(uv * 32.0);
		// The curved bottom is ablative; leave the metal mounting plate alone.
		float coating = 1.0 - smoothstep(0.205, 0.225, local_point.y / shield_radius);
		float burn = coating * smoothstep(0.0, 0.86, scorch * (0.64 + grain + 0.28 * rim));
		opacity = 0.91 * burn;
		pigment = mix(vec3(0.135, 0.046, 0.012), vec3(0.013, 0.011, 0.010), burn) * opacity;
		float hot = coating * ablation * (face + 1.6 * rim * (0.2 + 0.8 * face)) * (0.65 + 0.7 * grain);
		emission += hot * vec3(1.95, 0.49 + 0.36 * hot, 0.075 + 0.14 * hot);
	}
	// Retain surface detail even at high temperatures. The tint also reads on white paint.
	float tint = 0.63 * smoothstep(0.0, 0.9, sqrt(max(emission.r, 0.0)));
	opacity = max(opacity, tint);
	if (inspected) {
		float edge = pow(1.0 - abs(dot(normalize(NORMAL), VIEW)), 2.2);
		float accent = 0.09 + 0.78 * edge;
		emission = mix(emission, vec3(0.17, 0.95, 1.8), accent);
		opacity = max(opacity, accent);
	}
	float coverage = max(0.001, opacity);
	ALPHA = coverage;
	ALBEDO = (pigment + emission) / coverage;
}
