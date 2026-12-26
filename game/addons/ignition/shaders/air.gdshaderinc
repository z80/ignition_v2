// Air of a planet. Used by materials, by the sky and by the compute shader air_effect.glsl, so
// only what both languages understand may be used here. Lengths are in kilometres.
// The formulas are the same as in core/src/air.cpp, where they are tested.

const float AIR_PI = 3.14159265;

struct Air {
	float radius;
	float thickness;
	float gas_height;
	float haze_height;
	vec3 gas;
	vec3 haze;
	vec3 haze_absorption;
	float haze_forward;
	vec3 layer;
	float layer_height;
	float layer_width;
};

float air_horizon(Air air, float height) {
	float h = max(height, 0.0);
	return -sqrt(h * (2.0 * air.radius + h)) / (air.radius + h);
}

// Sunlight that arrives at a height; `up` is the cosine of the sun from the vertical.
vec3 air_sunlight(Air air, sampler2D sunlight, float height, float up) {
	float h = clamp(height, 0.0, air.thickness);
	float horizon = air_horizon(air, h);
	float seen = smoothstep(-0.005, 0.005, up - horizon);
	float to_horizon = sqrt(h * (2.0 * air.radius + h));
	float all = sqrt(air.thickness * (2.0 * air.radius + air.thickness));
	float b = (air.radius + h) * max(up, horizon);
	float c = (h - air.thickness) * (2.0 * air.radius + h + air.thickness);
	float root = sqrt(max(b * b - c, 0.0));
	float way = b > 0.0 ? -c / (b + root) : root - b;
	float shortest = air.thickness - h;
	float x = clamp((way - shortest) / (to_horizon + all - shortest), 0.0, 1.0);
	vec2 cells = vec2(textureSize(sunlight, 0));
	vec2 uv = (vec2(x, sqrt(h / air.thickness)) * (cells - 1.0) + 0.5) / cells;
	return textureLod(sunlight, uv, 0.0).rgb * seen;
}

// Follows a line of sight. `height` and `up_eye` belong to the eye, `end` is the distance to what
// lies behind. `light` is added along the way, `pass` is the part of the light from behind that
// arrives. Sunlight has the strength 1.
void air_look(Air air, sampler2D sunlight, sampler2D scattered, float height, vec3 up_eye, vec3 direction,
		vec3 to_sun, float end, int steps, out vec3 light, out vec3 pass) {
	light = vec3(0.0);
	pass = vec3(1.0);
	float r = air.radius + height;
	float b = r * dot(up_eye, direction);
	float c = (height - air.thickness) * (2.0 * air.radius + height + air.thickness);
	float d = b * b - c;
	if (d <= 0.0) {
		return;
	}
	float root = sqrt(d);
	float start = max(0.0, -b - root);
	float out_again = b > 0.0 && c < 0.0 ? -c / (b + root) : root - b;
	float stop = min(end, out_again);
	if (stop <= start) {
		return;
	}
	float cos_sun = dot(direction, to_sun);
	float g = air.haze_forward;
	float k = 1.0 + g * g - 2.0 * g * cos_sun;
	float phase_gas = 3.0 / (16.0 * AIR_PI) * (1.0 + cos_sun * cos_sun);
	float phase_haze = 3.0 / (8.0 * AIR_PI) * (1.0 - g * g) * (1.0 + cos_sun * cos_sun) / ((2.0 + g * g) * k * sqrt(k));
	float power = start > 0.0 ? 1.0 : 1.5;
	float ground = height * (2.0 * air.radius + height);
	float before = start;
	for (int i = 0; i < steps; i++) {
		float next = start + (stop - start) * pow((float(i) + 1.0) / float(steps), power);
		float t = 0.5 * (before + next);
		float dt = next - before;
		before = next;
		// Height without loss of digits on large planets.
		float change = ground + 2.0 * t * b + t * t;
		float r_now = sqrt(max(air.radius * air.radius + change, 0.0));
		float h = max(change / (r_now + air.radius), 0.0);
		float sun_up = dot(up_eye * r + direction * t, to_sun) / r_now;

		vec3 gas = air.gas * exp(-h / air.gas_height);
		float haze_density = exp(-h / air.haze_height);
		vec3 haze = air.haze * haze_density;
		float in_layer = max(0.0, 1.0 - abs(h - air.layer_height) / air.layer_width);
		vec3 loss = max(gas + haze + air.haze_absorption * haze_density + air.layer * in_layer, vec3(1e-9));

		vec3 source = air_sunlight(air, sunlight, h, sun_up) * (gas * phase_gas + haze * phase_haze);
		source += textureLod(scattered, vec2(sun_up * 0.5 + 0.5, h / air.thickness), 0.0).rgb * (gas + haze);
		vec3 step_pass = exp(-loss * dt);
		light += pass * source * (1.0 - step_pass) / loss;
		pass *= step_pass;
	}
}
