#include "ign/wind.hpp"

#include <algorithm>

namespace ign {

namespace {

constexpr double front_pressure = 0.95; // Air that hits a surface directly.
constexpr double rear_suction = 0.22;

WindForce project(const std::vector<Vec3> &corners, const Vec3 &flow, int cells, const WindOwners &owners, double *areas, bool heat_only = false) {
	WindForce out;
	const int count = static_cast<int>(corners.size() / 3) - (heat_only ? 0 : owners.thermal_only);
	if (count < 1) {
		return out;
	}
	const Vec3 x = flow.any_perpendicular(), y = flow.cross(x);
	double low_x = 1e30, high_x = -1e30, low_y = 1e30, high_y = -1e30;
	for (int i = 0; i < 3 * count; ++i) {
		const Vec3 &p = corners[i];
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
			// Each covered cell belongs to exactly one front triangle. The grid
			// already projects the area; do not weight by incidence a second time.
			if (areas) {
				areas[owners.triangle[hit.front_triangle]] += cell_area;
			}
			if (heat_only) {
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

} // namespace

WindForce look_with_the_wind(const std::vector<Vec3> &corners, const Vec3 &flow, int cells) {
	return project(corners, flow, cells, {}, nullptr);
}

WindTable::WindTable(const std::vector<Vec3> &corners, int directions, int cells, const WindOwners &owners) :
		WindTable(corners, directions, cells, owners, false) {}

WindTable WindTable::paired(const std::vector<Vec3> &corners, int directions, int cells, const WindOwners &owners) {
	return WindTable(corners, directions, cells, owners, true);
}

WindTable::WindTable(const std::vector<Vec3> &corners, int directions, int cells, const WindOwners &owners, bool mirror) {
	if (directions < 2 || cells < 1 || owners.thermal_only < 0 || owners.thermal_only > static_cast<int>(corners.size() / 3)) {
		return;
	}
	std::shared_ptr<std::vector<double>> rows;
	if (owners.parts > 0 && owners.triangle.size() * 3 == corners.size() &&
			std::all_of(owners.triangle.begin(), owners.triangle.end(), [&](int part) { return part >= 0 && part < owners.parts; })) {
		rows = std::make_shared<std::vector<double>>(static_cast<size_t>(directions) * (mirror ? 2 : 1) * owners.parts);
	}
	const auto sample = [&](const std::vector<Vec3> &mesh, const Vec3 &flow) {
		double *row = rows ? rows->data() + forces.size() * owners.parts : nullptr;
		// Keep the pressure grid and its extents identical to the original. For
		// thermal visibility all faces compete in one common depth buffer.
		if (row && owners.thermal_only) {
			project(mesh, flow, cells, owners, row, true);
			row = nullptr;
		}
		return project(mesh, flow, cells, owners, row);
	};
	for (int i = 0; i < directions; ++i) {
		// Evenly spread, with one direction exactly along the axis of a rocket.
		const double h = 1.0 - 2.0 * i / (directions - 1.0), a = i * 2.399963229728653, r = std::sqrt(std::max(1.0 - h * h, 0.0));
		flows.push_back({ r * std::cos(a), h, r * std::sin(a) });
		forces.push_back(sample(corners, flows.back()));
	}
	sharp = 0.35 * static_cast<double>(flows.size());
	if (mirror) {
		// Reflect the grid too. Triangle order, hence part ownership, does not change.
		std::vector<Vec3> reflected = corners;
		for (Vec3 &p : reflected) {
			p.x = -p.x;
		}
		for (int i = 0; i < directions; ++i) {
			Vec3 flow = flows[i];
			WindForce f = sample(reflected, flow);
			flow.x = -flow.x;
			f.force.x = -f.force.x;
			// Torque is an axial vector.
			f.torque.y = -f.torque.y;
			f.torque.z = -f.torque.z;
			flows.push_back(flow);
			forces.push_back(f);
		}
	}
	areas = std::move(rows);
}

std::vector<double> WindTable::exposed_areas(const Vec3 &flow) const {
	if (!areas) {
		return {};
	}
	const size_t count = areas->size() / flows.size();
	std::vector<double> out(count);
	const Vec3 unit = flow.normalized();
	if (unit.length_squared() == 0) {
		return out;
	}
	// Drag deliberately smooths across neighbouring views. For exposure, inverse
	// squared distance also makes exact views (notably shield-first) interpolate
	// exactly, rather than leaking side-on heat through a fully covering shield.
	double sum = 0;
	bool exact = false;
	for (size_t i = 0; i < flows.size(); ++i) {
		const double d2 = (flows[i] - unit).length_squared();
		const bool match = d2 < 1e-16;
		if (match && !exact) {
			std::fill(out.begin(), out.end(), 0.0);
			sum = 0;
			exact = true;
		}
		if (exact && !match) {
			continue;
		}
		const double w = match ? 1.0 : std::exp(-sharp * d2) / d2;
		if (w > 1e-7) {
			const double *row = areas->data() + i * count;
			for (size_t j = 0; j < count; ++j) {
				out[j] += row[j] * w;
			}
			sum += w;
		}
	}
	if (sum > 0) {
		for (double &value : out) {
			value /= sum;
		}
	}
	return out;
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
