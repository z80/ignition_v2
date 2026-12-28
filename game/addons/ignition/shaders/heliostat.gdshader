shader_type spatial;
// The mirrors around a solar tower. Each turns so that it throws the sunlight onto the top of the tower; at night they lie
// flat. Everything with UV2.y = 1 turns around the point (0, 3, 0) of its own mirror.
render_mode cull_back, diffuse_lambert;

uniform vec3 to_sun = vec3(0.0, 1.0, 0.0); // In the world.
uniform vec3 up = vec3(0.0, 1.0, 0.0);
uniform vec3 target = vec3(0.0, 65.0, 0.0); // Top of the tower, in the world.
uniform float works = 1.0; // 0: night, 1: day.
uniform float snow = 0.0;

varying flat float is_glass;
varying flat float turns;
varying float upwards;

void vertex() {
	turns = UV2.y;
	is_glass = UV2.y > 0.5 && UV2.x > 12.5 ? 1.0 : 0.0;
	if (UV2.y > 0.5) {
		mat3 model = mat3(MODEL_MATRIX);
		vec3 pivot = (MODEL_MATRIX * vec4(0.0, 3.0, 0.0, 1.0)).xyz;
		vec3 to_tower = normalize(target - pivot);
		vec3 wanted = normalize(to_tower + to_sun);
		vec3 looks = normalize(mix(up, wanted, works));
		vec3 side = normalize(cross(up, looks) + vec3(0.0001, 0.0, 0.0002));
		vec3 high = cross(looks, side);
		vec3 own = VERTEX - vec3(0.0, 3.0, 0.0);
		vec3 world = pivot + side * own.x + high * own.y + looks * own.z;
		VERTEX = (inverse(MODEL_MATRIX) * vec4(world, 1.0)).xyz;
		NORMAL = normalize(transpose(model) * (NORMAL.z > 0.0 ? looks : -looks));
		upwards = dot(looks, up);
	} else {
		upwards = 0.0;
	}
}

void fragment() {
	vec2 cell = abs(fract(UV / vec2(1.27, 1.05)) - 0.5);
	float gap = smoothstep(0.47, 0.49, max(cell.x, cell.y)) * smoothstep(0.08, 0.02, length(fwidth(UV)));
	ALBEDO = mix(vec3(0.30, 0.32, 0.34), vec3(0.86, 0.90, 0.93) * (1.0 - 0.5 * gap), is_glass);
	METALLIC = 0.98 * is_glass;
	ROUGHNESS = mix(0.6, 0.04, is_glass);
}
