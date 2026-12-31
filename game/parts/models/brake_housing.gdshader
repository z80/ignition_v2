shader_type spatial;

uniform bool pod;
uniform float bore;
varying vec3 local;

const vec3 IVORY = vec3(0.80, 0.81, 0.78);
const vec3 GRAPHITE = vec3(0.048, 0.066, 0.092);
const vec3 ORANGE = vec3(0.96, 0.235, 0.025);
const vec3 ALLOY = vec3(0.39, 0.46, 0.52);
const vec3 INK = vec3(0.006, 0.010, 0.019);

void vertex() {
	local = VERTEX;
}

float fill(float d) {
	float w = max(0.0001, 0.6 * fwidth(d));
	return 1.0 - smoothstep(-w, w, d);
}

float stripe(float d, float half_width) {
	return fill(abs(d) - half_width);
}

// The same parachute stencil on both hatch sizes. +X is up on a dorsal pod.
float emblem(vec2 p) {
	p.x = abs(p.x);
	float canopy = fill(max(length(p) - 0.39, 0.03 - p.y));
	float rib = stripe(p.x - 0.16 + p.y * p.y, 0.018);
	float lines = max(stripe(p.x - p.y - 0.33, 0.022), stripe(p.x, 0.018));
	float pack = fill(length(p - vec2(0.0, -0.315)) - 0.052);
	return max(pack, max(canopy * (1.0 - rib), lines * stripe(p.y + 0.145, 0.17)));
}

void fragment() {
	float y = local.y;
	float r = length(local.xz);
	float a = atan(local.x, local.z + 0.00001);
	int finish = int(UV2.x + 0.5);
	vec3 paint = IVORY;
	float metal = 0.12;
	float rough = 0.41;
	if (finish == 0) {
		if (pod) {
			paint = mix(paint, GRAPHITE, smoothstep(0.627, 0.631, y));
			paint = mix(paint, ORANGE, stripe(y - 0.612, 0.006));
			paint = mix(paint, ALLOY, stripe(y - 0.64, 0.002));
		} else {
			// Continue the jet fuselage's rising belt into the fairing.
			float fade = smoothstep(0.18, 0.90, y);
			float belt = local.z - 0.2 * fade;
			paint = mix(paint, GRAPHITE, stripe(belt + 0.036 * fade, 0.103 * fade));
			paint = mix(paint, ORANGE, stripe(belt, 0.067 * fade));
			paint = mix(paint, IVORY, stripe(belt - 0.094 * fade, 0.009 * fade));
			paint = mix(paint, GRAPHITE, fill(local.z + 0.535));
		}
		float edge = pod ? 0.125 : 0.20;
		float end = pod ? 0.55 : 1.115;
		float seam = pod ? 0.0013 : 0.0023;
		float panels = stripe(sin(a * 4.0 + 1.5708) * r, seam * 4.0);
		float joint = max(stripe(y - edge, seam), stripe(y - end, seam));
		joint = max(joint, panels * fill(max(edge - y, y - end)));
		paint = mix(paint, INK, 0.62 * joint);
		// Orange band and short diagonal caution marks just behind the service panels.
		float along = y / bore;
		paint = mix(paint, GRAPHITE, fill(along - 0.60));
		paint = mix(paint, ORANGE, stripe(along - 0.76, 0.15));
		paint = mix(paint, INK, stripe(along - 0.76, 0.15) * fill(sin(a * 16.0 + along * 9.0) + 0.32));
	} else if (finish == 1) {
		paint = INK * (1.0 - 0.76 * smoothstep(0.0, bore, y));
	} else if (finish == 2) {
		float lug = length(vec2(r / bore - 1.117, sin(6.0 * a) * 0.37));
		paint = mix(ALLOY, GRAPHITE, fill(lug - 0.053));
		paint = mix(paint, IVORY, fill(lug - 0.032));
		paint = mix(paint, GRAPHITE, stripe(y / bore - 0.20, 0.057));
		metal = 0.7;
		rough = 0.31;
	} else if (finish == 3) {
		float d = r / bore;
		paint = mix(GRAPHITE, ORANGE, fill(d - 0.85));
		paint = mix(paint, GRAPHITE, fill(d - 0.57));
		paint = mix(paint, IVORY, emblem((pod ? local.zx : local.xz) / bore));
		paint = mix(paint, ALLOY, stripe(d - 0.90, 0.021));
	} else {
		paint = mix(GRAPHITE, ALLOY, stripe(local.x + 0.168, 0.004));
		metal = 0.6;
	}
	ALBEDO = paint;
	METALLIC = metal;
	ROUGHNESS = rough;
}
