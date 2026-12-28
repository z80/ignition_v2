shader_type spatial;

uniform int form = 0; // Cockpit, fuselage, tail, cowling.
uniform bool rotor = false;
varying float across;

// Linear colours shared with the wings. UV is the side elevation in metres.
const vec3 IVORY = vec3(0.80, 0.81, 0.78);
const vec3 GRAPHITE = vec3(0.048, 0.066, 0.092);
const vec3 ORANGE = vec3(0.96, 0.235, 0.025);
const vec3 ALLOY = vec3(0.39, 0.46, 0.52);
const vec3 RUBBER = vec3(0.009, 0.014, 0.023);

void vertex() {
	across = VERTEX.x;
}

// Negative inside. Filter the edges of narrow stripes at hangar zoom levels.
float fill(float d) {
	float w = max(0.0001, 0.6 * fwidth(d));
	return 1.0 - smoothstep(-w, w, d);
}

float stripe(float d, float half_width) {
	return fill(d - half_width) - fill(d + half_width);
}

void fragment() {
	float y = UV.x;
	float z = UV.y;
	float r = length(vec2(across, z));
	vec3 paint = IVORY;
	float rough = 0.48;
	float metal = 0.08;
	if (rotor) {
		paint = mix(GRAPHITE * 0.55, ALLOY, fill(r - 0.27));
		paint = mix(paint, IVORY, stripe(r - 0.911, 0.022));
		paint = mix(paint, ORANGE, fill(0.958 - r));
		metal = 0.22;
	} else {
		// The waist stripe sweeps up at the tail and meets every mating ring.
		float rise = form == 1 ? 0.19 * (1.0 - smoothstep(0.0, 2.8, y)) : 0.0;
		float scale = 1.0;
		if (form == 2) {
			scale = r / 0.6;
			rise = 0.19 * scale;
		}
		float belt = z - rise - 0.055 * scale;
		paint = mix(paint, ORANGE, stripe(belt, 0.071 * scale));
		paint = mix(paint, GRAPHITE, stripe(belt + 0.122 * scale, 0.022 * scale));
		paint = mix(paint, GRAPHITE, fill(z + 0.54));

		if (form == 0) {
			// Raked windscreen, rounded corners at the sill and two framed bows.
			float h = z - 0.315;
			float end = max(0.15 + 0.58 * h - y, y - 1.90 + 0.52 * h);
			vec2 corner = vec2(end, -h) + 0.085;
			float rim = length(max(corner, vec2(0.0))) + min(max(corner.x, corner.y), 0.0) - 0.085;
			float bow = min(abs(y - 0.41 - 0.25 * h), abs(y - 1.51 + 0.40 * h));
			float frame = max(rim, 0.026 - bow);
			float pane = fill(frame + 0.012);
			float sky = smoothstep(0.30, 1.14, z);
			float grazing = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
			vec3 glass = mix(vec3(0.006, 0.023, 0.057), vec3(0.032, 0.137, 0.224), sky);
			glass += vec3(0.14, 0.27, 0.38) * grazing;
			paint = mix(paint, GRAPHITE, fill(rim - 0.046));
			paint = mix(paint, IVORY, fill(rim - 0.032));
			paint = mix(paint, RUBBER, fill(rim - 0.012));
			paint = mix(paint, ALLOY, fill(rim) * fill(bow - 0.020));
			paint = mix(paint, glass, pane);
			rough = mix(rough, 0.115, pane);
			metal = mix(metal, 0.32, pane);
		} else if (form == 1) {
			// Swept racing bands, panel joints and a flush filler cap on the spine.
			float band = y - 0.83 + 0.42 * z;
			paint = mix(paint, GRAPHITE, stripe(band - 0.24, 0.045));
			paint = mix(paint, IVORY, stripe(band - 0.155, 0.040));
			paint = mix(paint, ORANGE, stripe(band, 0.115));
			paint *= 1.0 - 0.32 * stripe(min(abs(y - 1.64), abs(y - 3.23)), 0.004);
			float cap = length(vec2(across, y - 3.77));
			paint = mix(paint, GRAPHITE, fill(cap - 0.104) * step(0.0, z));
			paint = mix(paint, ALLOY, fill(cap - 0.082) * step(0.0, z));
			paint = mix(paint, GRAPHITE, fill(cap - 0.054) * stripe(y - 3.77, 0.009) * step(0.0, z));
		} else if (form == 2) {
			paint = mix(paint, GRAPHITE, stripe(y - 0.445, 0.032));
			paint = mix(paint, ORANGE, fill(y - 0.365));
		} else {
			// Cheek vents, rolled intake lip and the recessed radial grille.
			float slot = y + 0.24 * z - 0.104;
			float vents = min(abs(slot), min(abs(slot - 0.069), abs(slot - 0.138)));
			float vent = length(vec2(vents, max(abs(z + 0.245) - 0.073, 0.0)));
			paint = mix(paint, ALLOY, fill(vent - 0.025));
			paint = mix(paint, RUBBER, fill(vent - 0.016));
			paint = mix(paint, GRAPHITE, stripe(y - 0.376, 0.020));
			paint = mix(paint, ORANGE, fill(0.416 - y));
			float recess = fill(r - 0.405) * step(0.33, y);
			float vanes = pow(abs(cos(12.0 * atan(z, abs(across) + 0.00001))), 12.0);
			paint = mix(paint, RUBBER + GRAPHITE * vanes, recess);
			paint = mix(paint, ALLOY, stripe(r - 0.401, 0.009) * step(0.33, y));
			paint = mix(paint, GRAPHITE, fill(r - 0.226) * step(0.33, y));
			paint = mix(paint, ORANGE, fill(0.548 - y));
			paint = mix(paint, IVORY, stripe(y - 0.72, 0.026));
			rough = 0.36;
			metal = 0.23;
		}
		// A fine dark joint at the rear edge, including the exposed stack face.
		if (form != 2) {
			paint = mix(paint, GRAPHITE, fill(y - 0.011));
		}
	}
	ALBEDO = paint;
	ROUGHNESS = rough;
	METALLIC = metal;
}
