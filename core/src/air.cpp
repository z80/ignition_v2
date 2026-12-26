#include "ign/air.hpp"

#include <algorithm>

namespace ign {

namespace {

Vec3 multiply(const Vec3 &a, const Vec3 &b) { return { a.x * b.x, a.y * b.y, a.z * b.z }; }
Vec3 divide(const Vec3 &a, const Vec3 &b) { return { a.x / b.x, a.y / b.y, a.z / b.z }; }
Vec3 fade(const Vec3 &depth) { return { std::exp(-depth.x), std::exp(-depth.y), std::exp(-depth.z) }; }
constexpr Vec3 one(1, 1, 1);

// Height after `t` metres. Written so that no digits are lost on large planets.
double height_after(double radius, double height, double up, double t) {
	const double r = radius + height;
	const double change = height * (2.0 * radius + height) + 2.0 * t * r * up + t * t; // r'^2 - radius^2
	return change / (std::sqrt(std::max(radius * radius + change, 0.0)) + radius);
}

// Distance to the end of the air, from inside.
double way_out(const Air &air, double height, double up) {
	const double b = (air.radius + height) * up;
	const double c = (height - air.thickness) * (2.0 * air.radius + height + air.thickness);
	const double root = std::sqrt(std::max(b * b - c, 0.0));
	return b > 0.0 ? -c / (b + root) : root - b;
}

// Distance to the ground, or a negative value.
double way_down(const Air &air, double height, double up) {
	const double b = (air.radius + height) * up;
	const double c = height * (2.0 * air.radius + height);
	const double d = b * b - c;
	return b < 0.0 && d >= 0.0 ? c / (-b + std::sqrt(d)) : -1.0;
}

double gas_phase(double c) { return 3.0 / (16.0 * pi) * (1.0 + c * c); }
double haze_phase(double c, double g) {
	const double d = 1.0 + g * g - 2.0 * g * c;
	return 3.0 / (8.0 * pi) * (1.0 - g * g) * (1.0 + c * c) / ((2.0 + g * g) * d * std::sqrt(d));
}

// The sun disappears behind the horizon over a small angle, not at once.
double above_horizon(const Air &air, double height, double up) {
	const double t = std::clamp((up - air.horizon(height)) / 0.01 + 0.5, 0.0, 1.0);
	return t * t * (3.0 - 2.0 * t);
}

} // namespace

Air::Medium Air::at(double height) const {
	const double h = std::max(height, 0.0);
	if (h >= thickness) {
		return {};
	}
	Medium m;
	m.gas = gas * std::exp(-h / gas_height);
	const double haze_density = std::exp(-h / haze_height);
	m.haze = haze * haze_density;
	const double in_layer = std::max(0.0, 1.0 - std::abs(h - layer_height) / layer_width);
	m.extinction = m.gas + m.haze + haze_absorption * haze_density + layer * in_layer;
	return m;
}

Vec3 Air::transmittance(double height, double up, int steps) const {
	const double length = way_out(*this, height, up);
	Vec3 depth;
	double before = 0.0;
	for (int i = 0; i < steps; ++i) {
		// Shorter steps at the start, where the air is usually densest.
		const double x = (i + 1.0) / steps, end = length * x * x;
		depth += at(height_after(radius, height, up, 0.5 * (before + end))).extinction * (end - before);
		before = end;
	}
	return fade(depth);
}

double Air::horizon(double height) const {
	const double h = std::max(height, 0.0);
	return -std::sqrt(h * (2.0 * radius + h)) / (radius + h);
}

Vec3 AirTable::sample(double x, double y) const {
	const double u = std::clamp(x * width - 0.5, 0.0, width - 1.0), v = std::clamp(y * height - 0.5, 0.0, height - 1.0);
	const int i = std::min(static_cast<int>(u), std::max(width - 2, 0)), k = std::min(static_cast<int>(v), std::max(height - 2, 0));
	const int right = std::min(i + 1, width - 1), above = std::min(k + 1, height - 1);
	const double a = u - i, b = v - k;
	return (data[k * width + i] * (1 - a) + data[k * width + right] * a) * (1 - b) + (data[above * width + i] * (1 - a) + data[above * width + right] * a) * b;
}

double sunlight_x(const Air &air, double height, double up) {
	// Column by the length of the way through the air, as proposed by E. Bruneton.
	const double h = std::clamp(height, 0.0, air.thickness);
	const double shortest = air.thickness - h;
	const double to_horizon = std::sqrt(h * (2.0 * air.radius + h));
	const double longest = to_horizon + std::sqrt(air.thickness * (2.0 * air.radius + air.thickness));
	return std::clamp((way_out(air, h, std::max(up, air.horizon(h))) - shortest) / (longest - shortest), 0.0, 1.0);
}

Vec3 sunlight(const Air &air, const AirTables &tables, double height, double up) {
	const AirTable &t = tables.sunlight;
	const double h = std::clamp(height, 0.0, air.thickness);
	// The first and the last column are exact, therefore half a cell is left out on both sides.
	const double x = (sunlight_x(air, h, up) * (t.width - 1) + 0.5) / t.width;
	const double y = (std::sqrt(h / air.thickness) * (t.height - 1) + 0.5) / t.height;
	return t.sample(x, y) * above_horizon(air, h, up);
}

SkyLight look(const Air &air, const AirTables &tables, const Vec3 &eye, const Vec3 &direction, const Vec3 &to_sun, double length, int steps) {
	SkyLight out{ {}, one };
	const double r = eye.length();
	const double height = r - air.radius, up = eye.dot(direction) / r;
	const double b = r * up;
	const double c = (height - air.thickness) * (r + air.radius + air.thickness);
	const double d = b * b - c;
	if (d <= 0.0) {
		return out;
	}
	const double start = std::max(0.0, -b - std::sqrt(d));
	double end = std::min(length, std::sqrt(d) - b);
	const double ground = way_down(air, height, up);
	if (ground >= 0.0) {
		end = std::min(end, ground);
	}
	if (end <= start) {
		return out;
	}
	const double cos_sun = direction.dot(to_sun);
	const double phase_gas = gas_phase(cos_sun), phase_haze = haze_phase(cos_sun, air.haze_forward);
	const double power = start > 0.0 ? 1.0 : 1.5;
	double before = start;
	for (int i = 0; i < steps; ++i) {
		const double next = start + (end - start) * std::pow((i + 1.0) / steps, power);
		const double t = 0.5 * (before + next), dt = next - before;
		before = next;
		const Vec3 p = eye + direction * t;
		const double h = std::max(height_after(air.radius, height, up, t), 0.0);
		const double sun_up = p.dot(to_sun) / p.length();
		const Air::Medium m = air.at(h);
		const Vec3 direct = sunlight(air, tables, h, sun_up);
		Vec3 source = multiply(direct, m.gas * phase_gas + m.haze * phase_haze);
		if (!tables.scattered.data.empty()) {
			source += multiply(tables.scattered.sample(sun_up * 0.5 + 0.5, h / air.thickness), m.gas + m.haze);
		}
		// Exact for a source that does not change within the step.
		const Vec3 pass = fade(m.extinction * dt);
		const Vec3 loss(std::max(m.extinction.x, 1e-30), std::max(m.extinction.y, 1e-30), std::max(m.extinction.z, 1e-30));
		out.light += multiply(out.transmittance, divide(multiply(source, one - pass), loss));
		out.transmittance = multiply(out.transmittance, pass);
	}
	return out;
}

AirTables calculate(const Air &air) {
	AirTables tables;

	AirTable &sun = tables.sunlight;
	sun = { 128, 48, std::vector<Vec3>(128 * 48) };
	for (int k = 0; k < sun.height; ++k) {
		const double part = static_cast<double>(k) / (sun.height - 1);
		const double h = part * part * air.thickness;
		const double shortest = air.thickness - h;
		const double to_horizon = std::sqrt(h * (2.0 * air.radius + h));
		const double longest = to_horizon + std::sqrt(air.thickness * (2.0 * air.radius + air.thickness));
		for (int i = 0; i < sun.width; ++i) {
			const double way = shortest + (longest - shortest) * i / (sun.width - 1);
			// Direction that has this way through the air.
			const double up = way > 0.0 ? std::clamp(((air.thickness - h) * (2.0 * air.radius + h + air.thickness) - way * way) / (2.0 * (air.radius + h) * way), -1.0, 1.0) : 1.0;
			Vec3 t = air.transmittance(h, up, 100);
			const double low = std::clamp(1.0 - up / 0.35, 0.0, 1.0);
			const double strength = 1.0 + (air.sunset - 1.0) * low * low * (3.0 - 2.0 * low);
			t = { std::pow(t.x, strength), std::pow(t.y, strength), std::pow(t.z, strength) };
			sun.data[k * sun.width + i] = t;
		}
	}

	// Light scattered twice or more: the first two times are calculated, the rest is a series.
	AirTable scattered{ 32, 32, std::vector<Vec3>(32 * 32) };
	constexpr int circle = 8;
	for (int k = 0; k < scattered.height; ++k) {
		const double h = std::max((k + 0.5) / scattered.height * air.thickness, 1.0);
		for (int i = 0; i < scattered.width; ++i) {
			const double c = 2.0 * (i + 0.5) / scattered.width - 1.0;
			const Vec3 to_sun(std::sqrt(std::max(1.0 - c * c, 0.0)), c, 0.0);
			const Vec3 eye(0.0, air.radius + h, 0.0);
			Vec3 second, again;
			for (int a = 0; a < circle; ++a) {
				for (int e = 0; e < circle; ++e) {
					const double y = 1.0 - 2.0 * (e + 0.5) / circle, side = std::sqrt(1.0 - y * y), angle = tau * (a + 0.5) / circle;
					const Vec3 direction(side * std::cos(angle), y, side * std::sin(angle));
					const double ground = way_down(air, h, y);
					const double length = ground >= 0.0 ? ground : way_out(air, h, y);
					constexpr int steps = 20;
					Vec3 pass = one;
					for (int s = 0; s < steps; ++s) {
						const double t = length * (s + 0.3) / steps, dt = length / steps;
						const Vec3 p = eye + direction * t;
						const double height = std::max(height_after(air.radius, h, y, t), 0.0);
						const Air::Medium m = air.at(height);
						const Vec3 scatter = m.gas + m.haze;
						const Vec3 step = fade(m.extinction * dt);
						const Vec3 loss(std::max(m.extinction.x, 1e-30), std::max(m.extinction.y, 1e-30), std::max(m.extinction.z, 1e-30));
						const Vec3 weight = multiply(pass, divide(multiply(scatter, one - step), loss));
						second += multiply(weight, sunlight(air, tables, height, p.dot(to_sun) / p.length())) * (1.0 / (4.0 * pi));
						again += weight;
						pass = multiply(pass, step);
					}
					if (ground >= 0.0) {
						// Light from the ground, which reflects 30 %.
						const Vec3 p = eye + direction * ground;
						const double sun_up = p.dot(to_sun) / p.length();
						second += multiply(pass, sunlight(air, tables, 0.0, sun_up)) * (std::max(sun_up, 0.0) * 0.3 / pi);
					}
				}
			}
			constexpr double share = 1.0 / (circle * circle);
			second = second * share;
			again = again * share;
			scattered.data[k * scattered.width + i] = divide(second, one - Vec3(std::min(again.x, 0.98), std::min(again.y, 0.98), std::min(again.z, 0.98)));
		}
	}
	tables.scattered = std::move(scattered);

	AirTable &sky = tables.skylight;
	sky = { 64, 1, std::vector<Vec3>(64) };
	for (int i = 0; i < sky.width; ++i) {
		const double c = 2.0 * (i + 0.5) / sky.width - 1.0;
		const Vec3 to_sun(std::sqrt(std::max(1.0 - c * c, 0.0)), c, 0.0);
		constexpr int rings = 8, parts = 16;
		for (int e = 0; e < rings; ++e) {
			// Equal parts of the light that falls on flat ground.
			const double y = std::sqrt((e + 0.5) / rings), side = std::sqrt(1.0 - y * y);
			for (int a = 0; a < parts; ++a) {
				const double angle = tau * (a + 0.5) / parts;
				const Vec3 direction(side * std::cos(angle), y, side * std::sin(angle));
				sky.data[i] += look(air, tables, Vec3(0, air.radius + 1.0, 0), direction, to_sun, 1e30, 24).light * (pi / (rings * parts));
			}
		}
	}
	return tables;
}

} // namespace ign
