// Materials of the ground: pictures that repeat, without showing that they do.
// The pictures are made by tools/ground_textures.py.

uniform sampler2DArray ground_colors : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2DArray ground_surfaces : filter_linear_mipmap_anisotropic, repeat_enable;

struct Material {
	vec3 color; // Relative to the average of the material.
	float height; // 0 to 1.
	vec3 slope; // Of the height, in the axes of the planet.
};

// The same picture twice with different offsets that change from place to place. (Inigo Quilez,
// "texture repetition", third technique)
void read_picture(float layer, vec2 uv, vec2 dx, vec2 dy, float place_noise, out vec3 color, out vec3 surface) {
	float index = place_noise * 9.0;
	float part = fract(index);
	vec2 a = sin(vec2(3.0, 7.0) * floor(index)), b = sin(vec2(3.0, 7.0) * (floor(index) + 1.0));
	float t = smoothstep(0.3, 0.7, part);
	if (t < 0.999) {
		color = textureGrad(ground_colors, vec3(uv + a, layer), dx, dy).rgb * (1.0 - t);
		surface = textureGrad(ground_surfaces, vec3(uv + a, layer), dx, dy).rgb * (1.0 - t);
	} else {
		color = vec3(0.0);
		surface = vec3(0.0);
	}
	if (t > 0.001) {
		color += textureGrad(ground_colors, vec3(uv + b, layer), dx, dy).rgb * t;
		surface += textureGrad(ground_surfaces, vec3(uv + b, layer), dx, dy).rgb * t;
	}
}

// One size of the pictures, seen along the axes that the ground faces.
void add_size(inout Material sum, float layer, float tile, float share, vec3 pattern, vec3 dx, vec3 dy, vec3 axes) {
	vec3 p = pattern / tile;
	float place_noise = noise_slope(p * 0.5, int(2048.0 / tile) - 1).x;
	dx /= tile;
	dy /= tile;
	// Larger sizes are only patches of light and dark.
	float strength_here = share * (tile < 4.0 ? 1.0 : (tile < 32.0 ? 0.75 : 0.5));
	for (int axis = 0; axis < 3; axis++) {
		float weight = axes[axis];
		if (weight <= 0.0) {
			continue;
		}
		vec2 uv = axis == 0 ? p.zy : (axis == 1 ? p.xz : p.xy);
		vec2 du = axis == 0 ? dx.zy : (axis == 1 ? dx.xz : dx.xy);
		vec2 dv = axis == 0 ? dy.zy : (axis == 1 ? dy.xz : dy.xy);
		vec3 color, surface;
		read_picture(layer, uv, du, dv, place_noise, color, surface);
		sum.color += (color * 4.0 - 1.0) * weight * strength_here;
		sum.height += surface.b * weight * share;
		vec2 n = surface.rg * 2.0 - 1.0;
		vec2 slope = -n / sqrt(max(1.0 - dot(n, n), 0.1)) * weight * strength_here;
		sum.slope += axis == 0 ? vec3(0.0, slope.y, slope.x) : (axis == 1 ? vec3(slope.x, 0.0, slope.y) : vec3(slope, 0.0));
	}
}

// `normal` in the axes of the planet; `pixel`: size of a pixel on the ground, m.
Material read_material(float layer, vec3 pattern, vec3 dx, vec3 dy, vec3 normal, float pixel) {
	vec3 axes = pow(abs(normal), vec3(6.0));
	axes = max(axes / (axes.x + axes.y + axes.z) - 0.08, vec3(0.0));
	axes /= axes.x + axes.y + axes.z;
	Material sum = Material(vec3(1.0), 0.0, vec3(0.0));
	// Pictures of 2, 16, 128 and 1024 m.
	float level = max(log(pixel / 0.02) / log(8.0) + 0.75, 0.0);
	if (level > 4.0) {
		sum.height = 0.5;
		return sum;
	}
	float whole = floor(level), next = smoothstep(0.5, 1.0, level - whole);
	float tile = 2.0 * pow(8.0, whole);
	add_size(sum, layer, tile, 1.0 - next, pattern, dx, dy, axes);
	if (next > 0.0) {
		if (tile < 1000.0) {
			add_size(sum, layer, tile * 8.0, next, pattern, dx, dy, axes);
		} else {
			sum.height += 0.5 * next;
		}
	}
	// Most of the colour comes from the planet, not from the picture.
	sum.color = max(mix(vec3(dot(sum.color, vec3(0.3, 0.6, 0.1))), sum.color, 0.6), vec3(0.05));
	return sum;
}
