shader_type spatial;

uniform int form = 0; // Cockpit, tank, turbojet, extension.
uniform vec2 scoop_origin = vec2(0.0); // SI-1 local coordinates back to the original paint stations.
varying float across;

const vec3 IVORY = vec3(0.80, 0.81, 0.78);
const vec3 GRAPHITE = vec3(0.048, 0.066, 0.092);
const vec3 ORANGE = vec3(0.96, 0.235, 0.025);
const vec3 ALLOY = vec3(0.39, 0.46, 0.52);
const vec3 INK = vec3(0.006, 0.010, 0.019);

void vertex() {
	across = VERTEX.x;
}

float fill(float d) {
	float w = max(0.0001, 0.6 * fwidth(d));
	return 1.0 - smoothstep(-w, w, d);
}

float band(float d, float half_width) {
	return fill(d - half_width) - fill(d + half_width);
}

void fragment() {
	float x = abs(across);
	float y = UV.x;
	float z = UV.y;
	float r = length(vec2(x, z));
	int finish = int(UV2.x + 0.5);
	float rough = 0.44;
	float metal = 0.095;
	vec3 paint = IVORY;
	if (form == 11) {
		// SI-3: bright rolled lip, dark diffuser, narrow edge stripe.
		float station = y + 0.22 * abs(z);
		if (finish == 4) {
			float depth = smoothstep(0.34, 0.84, y);
			paint = mix(INK * 0.14, GRAPHITE * 1.65, depth);
			paint = mix(paint, IVORY, smoothstep(0.64, 0.84, y));
			rough = 0.73;
		} else if (finish == 3) {
			paint = ALLOY;
			metal = 0.80;
			rough = 0.25;
		} else {
			float trim = abs(z) - 0.131 + 0.084 * smoothstep(0.37, 0.82, y);
			float edge = smoothstep(0.20, 0.34, y) * (1.0 - smoothstep(0.79, 0.91, y));
			paint = mix(IVORY, GRAPHITE, band(trim - 0.004, 0.014) * edge);
			paint = mix(paint, ORANGE, band(trim, 0.008) * edge);
			paint = mix(paint, GRAPHITE, band(station - 0.299, 0.046));
			paint = mix(paint, ORANGE, band(station - 0.288, 0.019));
			paint *= 1.0 - 0.39 * band(station - 0.166, 0.003);
		}
	} else if (form == 10) {
		// SI-2. The swept metal edge follows the same rake as the inlet rings.
		float station = y + (0.44 * (across + 0.16) - 0.15 * z) * smoothstep(0.54, 0.97, y);
		if (finish == 2) {
			paint = mix(GRAPHITE, ALLOY, 0.58);
			paint = mix(paint, INK, band(abs(z) - 0.154, 0.005));
			paint = mix(paint, GRAPHITE, band(y + 0.052, 0.022));
			paint = mix(paint, ORANGE, band(y + 0.313, 0.013));
			metal = 0.64;
		} else if (finish == 4) {
			paint = mix(INK * 0.3, GRAPHITE, smoothstep(0.53, 1.12, station));
			rough = 0.72;
		} else if (finish == 3) {
			paint = ALLOY;
			metal = 0.78;
			rough = 0.26;
		} else {
			float stripe = z - 0.135 * y + 0.077;
			paint = mix(IVORY, GRAPHITE, band(stripe + 0.017, 0.049));
			paint = mix(paint, ORANGE, band(stripe, 0.034));
			paint *= 1.0 - 0.4 * band(y - 0.56 + z * 0.23, 0.004);
			paint = mix(paint, GRAPHITE, smoothstep(0.969, 0.974, station));
			paint = mix(paint, ORANGE, band(station - 1.02, 0.025));
		}
	} else if (form == 9) {
		// SI-4: follow the raked lip; original UVs keep the trim symmetric.
		float station = y + 0.23 * (across + 0.115);
		if (finish == 4) {
			float depth = smoothstep(0.92, 1.53, station);
			paint = mix(INK * 0.24, GRAPHITE * 0.83, depth * depth);
			paint += ALLOY * 0.06 * band(station - 1.34, 0.005);
			rough = 0.72;
		} else if (finish == 3) {
			paint = ALLOY;
			metal = 0.78;
			rough = 0.24;
		} else {
			float edge = smoothstep(0.28, 1.17, y);
			float sweep = across + 0.15 - 0.24 * edge;
			paint = mix(IVORY, GRAPHITE, band(sweep, 0.045 * edge));
			paint = mix(paint, ORANGE, band(sweep - 0.025 * edge, 0.031 * edge));
			paint *= 1.0 - 0.32 * band(station - 0.98, 0.004);
			paint = mix(paint, GRAPHITE, smoothstep(1.402, 1.407, station));
			paint = mix(paint, ORANGE, band(station - 1.449, 0.027));
		}
	} else if (form == 7) {
		paint = mix(GRAPHITE, ALLOY, 0.28 + 0.32 * smoothstep(0.7, 1.75, y));
		paint = mix(paint, ORANGE, band(y - 1.16, 0.015));
		paint = mix(paint, ALLOY, fill(r - 0.034));
		metal = 0.78;
		rough = 0.28;
	} else if (form >= 4 && finish == 0) {
		float panels = abs(sin(8.0 * atan(x, z + 0.00001)));
		paint = mix(IVORY, GRAPHITE, smoothstep(0.79, 0.81, y));
		paint = mix(paint, ALLOY, smoothstep(0.92, 0.94, y));
		paint = mix(paint, ORANGE, band(y - 0.735, 0.036));
		if (form == 6) {
			paint = mix(paint, GRAPHITE, band(y - 0.355, 0.155) * smoothstep(0.08, 0.15, panels));
			paint = mix(paint, ALLOY, band(y - 0.49, 0.018));
		}
	} else if (finish == 1 || finish == 2) {
		// Sixteen leaves. Use the same angle on both sides of a reflected shell.
		float angle = atan(x, z + 0.00001);
		float leaf = 0.5 - 0.5 * cos(angle * 16.0);
		if (finish == 1) {
			float depth = smoothstep(0.0, 0.32, y);
			float blades = pow(0.5 + 0.5 * cos(32.0 * angle - r * 14.0), 4.0);
			paint = INK + GRAPHITE * (1.0 - depth) * (0.2 + 0.55 * leaf);
			paint += GRAPHITE * blades * depth * band(r - 0.205, 0.092);
			paint += ALLOY * 0.17 * band(r - 0.113, 0.008) * depth;
		} else {
			float along = y / (form == 2 ? 0.475 : 0.36);
			vec3 steel = mix(vec3(0.12, 0.135, 0.20), vec3(0.36, 0.30, 0.24), smoothstep(0.0, 0.45, along));
			steel = mix(steel, ALLOY, smoothstep(0.38, 0.92, along));
			paint = mix(GRAPHITE, steel, 0.32 + 0.65 * leaf);
			paint = mix(paint, INK, fill(leaf - 0.043));
			paint = mix(paint, ALLOY, fill(y - 0.018));
			paint *= 1.0 - 0.55 * band(along - 0.75 + 0.1 * leaf, 0.018);
		}
		metal = 0.68;
		rough = 0.33;
	} else if (finish == 3 || finish == 4) {
		// Follow the canted intake plane around the lip and into the shadowed duct.
		x = abs(across + scoop_origin.x);
		y += scoop_origin.y;
		float lip = y - 0.24 * (z + 0.105) + 0.29 * (x - sqrt(max(0.0, 0.36 - z*z)) - 0.135);
		paint = mix(GRAPHITE, INK, smoothstep(5.0, 5.43, lip));
		paint = mix(paint, ORANGE, band(lip - 5.39, 0.025));
		paint = mix(paint, ALLOY, fill(5.461 - lip));
		if (finish == 4) {
			paint = mix(INK * 0.32, GRAPHITE, smoothstep(5.28, 5.50, lip));
		}
		metal = 0.35;
		rough = 0.36;
	} else if (form == 3 || (form == 2 && y < 0.73)) {
		float collar = form == 2 ? y - 0.52 : y - 0.435;
		paint = mix(GRAPHITE, ALLOY * 0.64, band(collar, 0.05));
		paint = mix(paint, ORANGE, band(collar, form == 2 ? 0.016 : 0.032));
		paint = mix(paint, ALLOY, band(collar - 0.13, 0.012));
		metal = 0.48;
		rough = 0.35;
	} else {
		// A climbing spear on the tank continues around the engine jacket. Both
		// lines narrow to a point before the nose switches to the graphite radome.
		float rise = form == 2 ? 0.145 : 0.0;
		if (form == 1) {
			rise = 0.145 * (1.0 - smoothstep(0.0, 3.3, y));
		}
		float taper = form == 0 ? 1.0 - smoothstep(0.35, 2.87, y) : 1.0;
		float belt = z - rise - 0.055 * taper;
		paint = mix(paint, GRAPHITE, fill(z + 0.535));
		paint = mix(paint, GRAPHITE, band(belt + 0.036 * taper, 0.103 * taper));
		paint = mix(paint, ORANGE, band(belt, 0.067 * taper));
		paint = mix(paint, IVORY, band(belt + 0.094 * taper, 0.009 * taper));

		if (form == 0) {
			float h = z - 0.308;
			float ends = max(0.22 + 0.43 * h - y, y - 2.265 + 1.24 * h);
			vec2 corner = vec2(ends, -h) + 0.074;
			float rim = length(max(corner, vec2(0.0))) + min(max(corner.x, corner.y), 0.0) - 0.074;
			float bow = min(abs(y - 0.43 - 0.36 * h), abs(y - 1.62 + 0.69 * h));
			float pane = fill(max(rim + 0.018, 0.035 - bow));
			float sky = smoothstep(0.305, 0.965, z);
			float edge = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
			vec3 glass = mix(vec3(0.004, 0.012, 0.036), vec3(0.024, 0.105, 0.205), sky);
			glass += vec3(0.13, 0.25, 0.37) * edge;
			paint = mix(paint, GRAPHITE, fill(rim - 0.048));
			paint = mix(paint, IVORY, fill(rim - 0.032));
			paint = mix(paint, INK, fill(rim - 0.012));
			paint = mix(paint, ALLOY, fill(rim) * fill(bow - 0.021));
			paint = mix(paint, glass, pane);
			rough = mix(rough, 0.105, pane);
			metal = mix(metal, 0.34, pane);
			float joint = y + z * 0.28 - 2.915;
			paint = mix(paint, ORANGE, band(joint + 0.092, 0.025));
			paint = mix(paint, GRAPHITE * 0.75, fill(-joint));
			paint = mix(paint, ALLOY, fill(3.66 - y));
		} else if (form == 1) {
			float sweep = y + 0.79 * z - 0.99;
			paint = mix(paint, IVORY, band(sweep - 0.11, 0.30));
			paint = mix(paint, GRAPHITE, band(sweep + 0.105, 0.047));
			paint = mix(paint, ORANGE, band(sweep - 0.095, 0.119));
			paint = mix(paint, ORANGE, band(sweep - 0.30, 0.034));
			paint *= 1.0 - 0.34 * band(min(abs(y - 1.94), abs(y - 4.53)), 0.005);
			float cap = length(vec2(x, y - 4.13));
			paint = mix(paint, GRAPHITE, fill(cap - 0.108) * step(0.0, z));
			paint = mix(paint, ALLOY, fill(cap - 0.085) * step(0.0, z));
			paint = mix(paint, INK, fill(cap - 0.057) * band(y - 4.13, 0.01) * step(0.0, z));
		} else {
			float vent = y + 0.36 * z - 0.91;
			float slots = min(abs(vent), min(abs(vent - 0.085), abs(vent - 0.17)));
			float cut = length(vec2(slots, max(0.0, abs(z + 0.18) - 0.112)));
			paint = mix(paint, ALLOY, fill(cut - 0.033));
			paint = mix(paint, INK, fill(cut - 0.021));
			paint = mix(paint, ORANGE, fill(y - 0.81));
		}
		paint = mix(paint, GRAPHITE, fill(y - 0.011));
	}
	ALBEDO = paint;
	ROUGHNESS = rough;
	METALLIC = metal;
}
