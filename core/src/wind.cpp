#include "ign/wind.hpp"

#include <algorithm>

namespace ign {

namespace {

constexpr double front_pressure = 0.95; // Air that hits a surface directly.
constexpr double rear_suction = 0.22;

} // namespace

WindForce look_with_the_wind(const std::vector<Vec3> &corners, const Vec3 &flow, int cells) {
	WindForce out;
	if (corners.size() < 3) {
		return out;
	}
	const Vec3 x = flow.any_perpendicular(), y = flow.cross(x);
	double low_x = 1e30, high_x = -1e30, low_y = 1e30, high_y = -1e30;
	for (const Vec3 &p : corners) {
		low_x = std::min(low_x, p.dot(x));
		high_x = std::max(high_x, p.dot(x));
		low_y = std::min(low_y, p.dot(y));
		high_y = std::max(high_y, p.dot(y));
	}
	const double size = std::max({ high_x - low_x, high_y - low_y, 1e-6 }) / cells;
	const int nx = std::max(1, static_cast<int>(std::ceil((high_x - low_x) / size))), ny = std::max(1, static_cast<int>(std::ceil((high_y - low_y) / size)));
	struct Hit {
		double front = 1e30, rear = -1e30;
		int front_triangle = -1, rear_triangle = -1;
	};
	std::vector<Hit> grid(static_cast<size_t>(nx) * ny);
	const int count = static_cast<int>(corners.size() / 3);
	for (int t = 0; t < count; ++t) {
		const Vec3 &a = corners[3 * t], &b = corners[3 * t + 1], &c = corners[3 * t + 2];
		const double ax = (a.dot(x) - low_x) / size, ay = (a.dot(y) - low_y) / size, bx = (b.dot(x) - low_x) / size, by = (b.dot(y) - low_y) / size;
		const double cx = (c.dot(x) - low_x) / size, cy = (c.dot(y) - low_y) / size;
		const double area = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax);
		if (std::abs(area) < 1e-12) {
			continue; // Seen from its edge.
		}
		const double az = a.dot(flow), bz = b.dot(flow), cz = c.dot(flow);
		const int x0 = std::max(0, static_cast<int>(std::ceil(std::min({ ax, bx, cx }) - 0.5))), x1 = std::min(nx - 1, static_cast<int>(std::floor(std::max({ ax, bx, cx }) - 0.5)));
		const int y0 = std::max(0, static_cast<int>(std::ceil(std::min({ ay, by, cy }) - 0.5))), y1 = std::min(ny - 1, static_cast<int>(std::floor(std::max({ ay, by, cy }) - 0.5)));
		for (int j = y0; j <= y1; ++j) {
			for (int i = x0; i <= x1; ++i) {
				const double px = i + 0.5, py = j + 0.5;
				const double u = ((bx - px) * (cy - py) - (by - py) * (cx - px)) / area;
				const double v = ((cx - px) * (ay - py) - (cy - py) * (ax - px)) / area;
				const double w = 1.0 - u - v;
				if (u < 0.0 || v < 0.0 || w < 0.0) {
					continue;
				}
				const double z = u * az + v * bz + w * cz;
				Hit &hit = grid[static_cast<size_t>(j) * nx + i];
				if (z < hit.front) {
					hit.front = z;
					hit.front_triangle = t;
				}
				if (z > hit.rear) {
					hit.rear = z;
					hit.rear_triangle = t;
				}
			}
		}
	}
	const auto normal = [&](int t) { return (corners[3 * t + 1] - corners[3 * t]).cross(corners[3 * t + 2] - corners[3 * t]).normalized(); };
	const double cell_area = size * size;
	for (int j = 0; j < ny; ++j) {
		for (int i = 0; i < nx; ++i) {
			const Hit &hit = grid[static_cast<size_t>(j) * nx + i];
			if (hit.front_triangle < 0) {
				continue;
			}
			const Vec3 beside = x * (low_x + (i + 0.5) * size) + y * (low_y + (j + 0.5) * size);
			// Whichever way the triangle is turned: its outside is where the wind comes from.
			Vec3 n = normal(hit.front_triangle);
			double facing = -n.dot(flow);
			if (facing < 0.0) {
				n = -n;
				facing = -facing;
			}
			const Vec3 press = n * (-front_pressure * facing * cell_area);
			out.force += press;
			out.torque += (beside + flow * hit.front).cross(press);
			n = normal(hit.rear_triangle);
			if (n.dot(flow) < 0.0) {
				n = -n;
			}
			const Vec3 pull = n * (rear_suction * cell_area);
			out.force += pull;
			out.torque += (beside + flow * hit.rear).cross(pull);
		}
	}
	return out;
}

WindTable::WindTable(const std::vector<Vec3> &corners, int directions, int cells) {
	for (int i = 0; i < directions; ++i) {
		// Evenly spread, with one direction exactly along the axis of a rocket.
		const double h = 1.0 - 2.0 * i / (directions - 1.0), a = i * 2.399963229728653, r = std::sqrt(std::max(1.0 - h * h, 0.0));
		flows.push_back({ r * std::cos(a), h, r * std::sin(a) });
		forces.push_back(look_with_the_wind(corners, flows.back(), cells));
	}
	// Sharp enough that only the nearest few directions count.
	sharp = 0.35 * static_cast<double>(flows.size());
}

WindTable WindTable::paired(const std::vector<Vec3> &corners, int directions, int cells) {
	WindTable table(corners, directions, cells);
	// Reflect the raster grid as well as the direction: look at a reflected copy
	// with the original grid, then express that measurement in the original axes.
	std::vector<Vec3> reflected = corners;
	for (Vec3 &p : reflected) {
		p.x = -p.x;
	}
	for (int i = 0; i < directions; ++i) {
		Vec3 flow = table.flows[i];
		WindForce f = look_with_the_wind(reflected, flow, cells);
		flow.x = -flow.x;
		f.force.x = -f.force.x;
		// Torque is an axial vector.
		f.torque.y = -f.torque.y;
		f.torque.z = -f.torque.z;
		table.flows.push_back(flow);
		table.forces.push_back(f);
	}
	return table; // Keep the same angular smoothing for both sets.
}

WindForce WindTable::at(const Vec3 &flow) const {
	WindForce out;
	double sum = 0.0;
	for (size_t i = 0; i < flows.size(); ++i) {
		const double w = std::exp(sharp * 2.0 * (flows[i].dot(flow) - 1.0));
		if (w > 1e-7) {
			out.force += forces[i].force * w;
			out.torque += forces[i].torque * w;
			sum += w;
		}
	}
	if (sum > 0.0) {
		out.force *= 1.0 / sum;
		out.torque *= 1.0 / sum;
	}
	return out;
}

double mach_factor(double m) {
	const double rise = std::clamp((m - 0.75) / 0.35, 0.0, 1.0);
	const double fall = std::max(m - 1.1, 0.0);
	return 1.0 + rise * rise * (3.0 - 2.0 * rise) * (0.45 + 0.65 * std::exp(-0.9 * fall));
}

} // namespace ign
