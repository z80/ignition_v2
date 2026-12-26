// For everything that SurfaceView places on the ground in groups.
// INSTANCE_CUSTOM: number of the shape, random value, scale, distance up to which it is drawn.

uniform float radius = 200000.0; // m
uniform float origin_height = 0.0;
uniform vec3 origin_up = vec3(0.0, 1.0, 0.0);
uniform mat3 to_body; // From the axes of the world to those of the planet.
uniform vec3 origin_pattern; // Origin of the world in the axes of the planet, repeats every 4096 m.

// Things grow out of the ground at the limit of the view instead of appearing suddenly.
float grown(mat4 model, vec3 camera, float reach, float random) {
	float away = distance(model[3].xyz, camera) / max(reach, 0.01);
	return 1.0 - smoothstep(0.72 + 0.2 * random, 0.80 + 0.2 * random, away);
}

// Leaning in the wind, m. `soft`: how far this point can move.
vec3 wind(vec3 place, float soft, float phase, float time) {
	float gust = 0.6 + 0.4 * sin(time * 0.43 + place.x * 0.021 + place.z * 0.017);
	float sway = sin(time * 1.1 + place.x * 0.13 + place.z * 0.09 + phase * 6.3);
	float flutter = sin(time * 4.3 + phase * 31.0 + place.x * 1.7 + place.z * 1.3);
	vec3 side = vec3(0.8, 0.0, 0.6);
	return side * soft * gust * (0.35 + 0.5 * sway + 0.18 * flutter) - vec3(0.0, 1.0, 0.0) * soft * 0.12 * gust;
}
