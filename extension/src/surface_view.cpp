#include "surface_view.hpp"

#include <algorithm>
#include <godot_cpp/classes/convex_polygon_shape3d.hpp>
#include <godot_cpp/classes/physics_server3d.hpp>
#include <godot_cpp/classes/rendering_server.hpp>
#include <godot_cpp/classes/shader_material.hpp>
#include <godot_cpp/classes/time.hpp>

using namespace godot;

namespace {

constexpr uint64_t upload_time = 1500; // Per frame, microseconds.
constexpr double solid_reach = 9.0; // m around everything heavy.

Basis to_basis(const ign::Quat &q) { return Basis(Quaternion(q.x, q.y, q.z, q.w)); }
Vector3 to_godot(const ign::Vec3 &v) { return Vector3(v.x, v.y, v.z); }
ign::Vec3 to_core(const Vector3 &v) { return { v.x, v.y, v.z }; }

} // namespace

SurfaceView::SurfaceView(const RID &scenario_, std::shared_ptr<ign::Workers> workers_) :
		scenario(scenario_), workers(std::move(workers_)) {}

SurfaceView::~SurfaceView() {
	for (auto &entry : loose) {
		RenderingServer::get_singleton()->free_rid(entry.second.group.instance);
		RenderingServer::get_singleton()->free_rid(entry.second.group.data);
		free_solid(entry.second.solid);
	}
	clear();
}

void SurfaceView::free_groups(Cell &cell) {
	for (const Group &group : cell.groups) {
		RenderingServer::get_singleton()->free_rid(group.instance);
		RenderingServer::get_singleton()->free_rid(group.data);
	}
	cell.groups.clear();
}

void SurfaceView::free_solid(Solid &solid) {
	if (solid.body.is_valid()) {
		by_body.erase(solid.body.get_id());
		PhysicsServer3D::get_singleton()->free_rid(solid.body);
		PhysicsServer3D::get_singleton()->free_rid(solid.shape);
		solid = Solid();
	}
}

void SurfaceView::clear() {
	for (auto &entry : cells) {
		if (entry.second.job) {
			entry.second.job->cancelled = true;
		}
		free_groups(entry.second);
	}
	cells.clear();
	for (auto &entry : solids) {
		free_solid(entry.second);
	}
	solids.clear();
	solids_outdated = true;
	for (Rule &rule : rules) {
		rule.selected = false;
	}
}

void SurfaceView::hide() {
	while (!loose.empty()) {
		settle(loose.begin()->first);
	}
	clear();
}

void SurfaceView::set_rules(const TypedArray<IgnSurfaceRule> &defs, std::shared_ptr<const ign::Terrain> terrain_, double far, HullCache &hulls) {
	const Dictionary kept = get_changes();
	std::vector<Rule> made;
	for (int i = 0; i < defs.size(); ++i) {
		const Ref<IgnSurfaceRule> def = defs[i];
		if (def.is_null() || !def->get_enabled() || def->get_meshes().is_empty()) {
			continue;
		}
		Rule rule;
		rule.core = def->to_core();
		rule.name = String(def->get_id()) + ":" + itos(def->get_version());
		rule.meshes = def->get_meshes();
		// A copy, because each planet gives other values.
		const auto own = [&](const Ref<Material> &material) { return material.is_valid() ? Ref<Material>(material->duplicate()) : material; };
		rule.material = own(def->get_material());
		rule.far_mesh = def->get_far_mesh();
		rule.far_material = own(def->get_far_material());
		rule.reach = def->get_reach() * far;
		rule.far_from = def->get_far_from() * std::min(far, 1.0);
		rule.trunk_radius = def->get_trunk_radius();
		rule.trunk_height = def->get_trunk_height();
		rule.mass = def->get_mass();
		rule.shadow = def->get_casts_shadow();
		rule.movable = def->get_movable();
		rule.solid = def->get_solid();
		if (rule.solid == 1) {
			for (int k = 0; k < rule.meshes.size(); ++k) {
				const Ref<Mesh> mesh = rule.meshes[k];
				if (mesh.is_null()) {
					rule.hulls.emplace_back();
					continue;
				}
				auto [entry, inserted] = hulls.try_emplace(mesh->get_instance_id());
				if (inserted) {
					const Ref<ConvexPolygonShape3D> hull = mesh->create_convex_shape(true, true);
					if (hull.is_valid()) {
						entry->second = hull->get_points();
					}
				}
				rule.hulls.push_back(entry->second);
			}
		}
		made.push_back(rule);
	}
	// Things that are the same rule as before stay visible until their cells are filled again.
	bool same = made.size() == rules.size();
	for (size_t i = 0; same && i < made.size(); ++i) {
		same = made[i].name == rules[i].name && made[i].core.cell == rules[i].core.cell && made[i].meshes.size() == rules[i].meshes.size();
	}
	if (!same) {
		while (!loose.empty()) {
			settle(loose.begin()->first);
		}
		clear();
	}
	rules = std::move(made);
	terrain = std::move(terrain_);
	++generation;
	if (!same) {
		set_changes(kept);
	}
	for (const auto &value : material_values) {
		set_material_value(value.first, value.second);
	}
}

void SurfaceView::set_terrain(std::shared_ptr<const ign::Terrain> value, const std::vector<ign::TerrainTree::Area> &areas) {
	const std::shared_ptr<const ign::Terrain> before = terrain;
	terrain = std::move(value);
	if (!before || areas.empty()) {
		return;
	}
	const auto touches = [&](const ign::Vec3 &place, double more) {
		const ign::Vec3 on_sphere = place.normalized() * terrain->radius;
		return std::any_of(areas.begin(), areas.end(), [&](const ign::TerrainTree::Area &area) { return (on_sphere - area.center).length() < area.reach + more; });
	};
	for (auto &entry : cells) {
		Cell &cell = entry.second;
		const ign::SurfaceRule &rule = rules[entry.first.first].core;
		if (cell.generation != 0 && touches(ign::center_of(rule, entry.first.second), 0.87 * rule.cell)) {
			if (cell.job) {
				cell.job->cancelled = true;
				cell.job.reset();
			}
			cell.generation = UINT64_MAX; // Is filled again; until then the old things stay visible.
		}
	}
	for (auto &entry : changes) {
		ign::SurfaceObject &object = entry.second;
		if (touches(object.place, 0.0)) {
			const ign::Vec3 up = object.place.normalized();
			object.place = object.place + up * (terrain->ground(up) - before->ground(up));
		}
	}
	for (auto &entry : solids) {
		free_solid(entry.second);
	}
	solids.clear();
	solids_outdated = true;
}

void SurfaceView::set_material_value(const StringName &name, const Variant &value) {
	material_values[name] = value;
	for (Rule &rule : rules) {
		for (const Ref<Material> &material : { rule.material, rule.far_material }) {
			const Ref<ShaderMaterial> shader = material;
			if (shader.is_valid()) {
				shader->set_shader_parameter(name, value);
			}
		}
	}
}

Transform3D SurfaceView::to_world(const ign::Vec3 &place, const ign::Quat &turn) const {
	return Transform3D(to_basis(frame.to_world * turn), to_godot(frame.to_world * (place - frame.origin)));
}

// --- Cells

void SurfaceView::select(int index, const Frame &now) {
	Rule &rule = rules[index];
	if (rule.selected && (rule.last_eye - now.eye).length() < 0.12 * rule.core.cell && std::abs(rule.last_height - now.eye_height) < 0.12 * rule.core.cell) {
		return;
	}
	rule.selected = true;
	rule.last_eye = now.eye;
	rule.last_height = now.eye_height;
	const auto first = cells.lower_bound({ index, { INT32_MIN, INT32_MIN, INT32_MIN } });
	const auto last = cells.lower_bound({ index + 1, { INT32_MIN, INT32_MIN, INT32_MIN } });
	for (auto entry = first; entry != last; ++entry) {
		entry->second.wanted = false;
	}
	for (const ign::NearCell &near : ign::cells_near(*terrain, rule.core, now.eye, now.eye_height, rule.reach)) {
		Cell &cell = cells[{ index, near.cell }];
		cell.wanted = true;
		cell.distance = near.distance;
		// Relative to the real ground, so that numbers stay small.
		if (cell.generation == 0 && !cell.job) {
			const ign::Vec3 up = ign::center_of(rule.core, near.cell).normalized();
			cell.center = up * now.eye.length();
		}
	}
	for (auto entry = cells.lower_bound({ index, { INT32_MIN, INT32_MIN, INT32_MIN } }); entry != cells.end() && entry->first.first == index;) {
		if (entry->second.wanted) {
			++entry;
			continue;
		}
		if (entry->second.job) {
			entry->second.job->cancelled = true;
		}
		free_groups(entry->second);
		entry = cells.erase(entry);
		solids_outdated = true;
	}
}

void SurfaceView::for_each_thing(const CellKey &key, const Cell &cell, const std::function<void(const Id &, const ign::SurfaceObject &)> &call) const {
	for (const ign::SurfaceObject &object : cell.objects) {
		const Id id(key.first, key.second, object.number);
		if (changes.empty() || changes.find(id) == changes.end()) {
			if (loose.empty() || loose.find(id) == loose.end()) {
				call(id, object);
			}
		}
	}
	const auto guests = visitors.find(key);
	if (guests != visitors.end()) {
		for (const Id &id : guests->second) {
			if (loose.find(id) == loose.end()) {
				call(id, changes.at(id));
			}
		}
	}
}

SurfaceView::Group SurfaceView::make_group(const Rule &rule, bool far, int variant, const std::vector<const ign::SurfaceObject *> &objects, const ign::Vec3 &center) const {
	const Ref<Mesh> mesh = far ? rule.far_mesh : Ref<Mesh>(rule.meshes[variant]);
	PackedFloat32Array values;
	values.resize(static_cast<int64_t>(objects.size()) * 16);
	float *w = values.ptrw();
	for (const ign::SurfaceObject *o : objects) {
		const ign::Mat3 m = o->turn.matrix();
		const ign::Vec3 p = o->place - center;
		const double origin[3] = { p.x, p.y, p.z };
		for (int r = 0; r < 3; ++r) {
			*w++ = static_cast<float>(m.row[r].x * o->scale);
			*w++ = static_cast<float>(m.row[r].y * o->scale);
			*w++ = static_cast<float>(m.row[r].z * o->scale);
			*w++ = static_cast<float>(origin[r]);
		}
		*w++ = static_cast<float>(o->variant);
		*w++ = o->tint;
		*w++ = o->scale;
		*w++ = static_cast<float>(rule.reach);
	}
	RenderingServer *server = RenderingServer::get_singleton();
	Group group;
	group.data = server->multimesh_create();
	server->multimesh_set_mesh(group.data, mesh->get_rid());
	server->multimesh_allocate_data(group.data, static_cast<int>(objects.size()), RenderingServer::MULTIMESH_TRANSFORM_3D, false, true);
	server->multimesh_set_buffer(group.data, values);
	group.instance = server->instance_create2(group.data, scenario);
	const Ref<Material> material = far ? rule.far_material : rule.material;
	if (material.is_valid()) {
		server->instance_geometry_set_material_override(group.instance, material->get_rid());
	}
	group.mesh = mesh;
	group.material = material;
	server->instance_geometry_set_cast_shadows_setting(group.instance, rule.shadow && !far ? RenderingServer::SHADOW_CASTING_SETTING_ON : RenderingServer::SHADOW_CASTING_SETTING_OFF);
	server->instance_set_transform(group.instance, to_world(center, ign::Quat()));
	return group;
}

void SurfaceView::draw(const CellKey &key, Cell &cell) {
	const Rule &rule = rules[key.first];
	free_groups(cell);
	cell.outdated = false;
	cell.far = rule.far_mesh.is_valid() && cell.distance > rule.far_from;
	std::vector<std::vector<const ign::SurfaceObject *>> by_variant(cell.far ? 1 : rule.meshes.size());
	for_each_thing(key, cell, [&](const Id &, const ign::SurfaceObject &object) {
		by_variant[cell.far ? 0 : std::min<size_t>(object.variant, by_variant.size() - 1)].push_back(&object);
	});
	for (size_t variant = 0; variant < by_variant.size(); ++variant) {
		if (!by_variant[variant].empty() && (cell.far || Ref<Mesh>(rule.meshes[variant]).is_valid())) {
			cell.groups.push_back(make_group(rule, cell.far, static_cast<int>(variant), by_variant[variant], cell.center));
		}
	}
}

void SurfaceView::update(const Frame &now, const std::vector<ign::Vec3> &heavy) {
	const bool moved = first_frame || (now.origin - frame.origin).length_squared() > 0.0 || now.to_world.w != frame.to_world.w || now.to_world.x != frame.to_world.x ||
			now.to_world.y != frame.to_world.y || now.to_world.z != frame.to_world.z;
	frame = now;
	first_frame = false;
	if (rules.empty()) {
		return;
	}
	for (size_t i = 0; i < rules.size(); ++i) {
		select(static_cast<int>(i), now);
	}

	RenderingServer *server = RenderingServer::get_singleton();
	const uint64_t start = Time::get_singleton()->get_ticks_usec();
	std::vector<std::pair<double, std::map<CellKey, Cell>::iterator>> needed;
	size_t busy = 0;
	missing = 0;
	for (auto entry = cells.begin(); entry != cells.end(); ++entry) {
		Cell &cell = entry->second;
		const Rule &rule = rules[entry->first.first];
		if (moved) {
			for (const Group &group : cell.groups) {
				server->instance_set_transform(group.instance, to_world(cell.center, ign::Quat()));
			}
		}
		const bool in_time = Time::get_singleton()->get_ticks_usec() - start < upload_time;
		if (cell.job && cell.job->done && in_time) {
			cell.objects = std::move(cell.job->objects);
			cell.job.reset();
			cell.outdated = true;
			solids_outdated = solids_outdated || rule.solid != 0;
		}
		if (cell.job) {
			++busy;
			++missing;
		} else if (cell.generation != generation) {
			++missing;
			needed.push_back({ cell.distance, entry });
		}
		if (cell.generation != 0 && !cell.job) {
			// Between near and far view, with some distance so it does not change back and forth.
			const bool far = rule.far_mesh.is_valid() && cell.distance > rule.far_from * (cell.far ? 0.92 : 1.0);
			if ((cell.outdated || far != cell.far) && in_time) {
				draw(entry->first, cell);
			} else if (cell.outdated || far != cell.far) {
				++missing;
			}
		}
	}
	const size_t most = static_cast<size_t>(workers->count()) * 2;
	if (busy < most && !needed.empty()) {
		const size_t count = std::min(needed.size(), most - busy);
		std::partial_sort(needed.begin(), needed.begin() + static_cast<std::ptrdiff_t>(count), needed.end(), [](const auto &a, const auto &b) { return a.first < b.first; });
		for (size_t i = 0; i < count; ++i) {
			Cell &cell = needed[i].second->second;
			const CellKey key = needed[i].second->first;
			cell.generation = generation;
			cell.job = std::make_shared<Job>();
			workers->add([job = cell.job, shape = terrain, rule = rules[key.first].core, place = key.second] {
				if (!job->cancelled) {
					job->objects = ign::fill_cell(*shape, rule, place);
				}
				job->done = true;
			});
		}
	}

	for (auto &entry : solids) {
		if (moved) {
			const auto change = changes.find(entry.first);
			const CellKey home(std::get<0>(entry.first), std::get<1>(entry.first));
			const ign::SurfaceObject *object = change != changes.end() ? &change->second : nullptr;
			if (!object) {
				const auto cell = cells.find(home);
				if (cell != cells.end()) {
					for (const ign::SurfaceObject &o : cell->second.objects) {
						object = o.number == std::get<2>(entry.first) ? &o : object;
					}
				}
			}
			if (object) {
				PhysicsServer3D::get_singleton()->body_set_state(entry.second.body, PhysicsServer3D::BODY_STATE_TRANSFORM, to_world(object->place, object->turn));
			}
		}
	}
	update_solids(heavy);
}

size_t SurfaceView::get_count() const {
	size_t count = 0;
	for (const auto &entry : cells) {
		count += entry.second.objects.size();
	}
	return count;
}

// --- Touching

SurfaceView::Solid SurfaceView::make_solid(const Id &id, const ign::SurfaceObject &object, bool moves) {
	const Rule &rule = rules[std::get<0>(id)];
	PhysicsServer3D *server = PhysicsServer3D::get_singleton();
	Solid out;
	Transform3D offset;
	if (rule.solid == 1) {
		PackedVector3Array points = rule.hulls[std::min<size_t>(object.variant, rule.hulls.size() - 1)];
		for (int64_t i = 0; i < points.size(); ++i) {
			points[i] = points[i] * object.scale;
		}
		out.shape = server->convex_polygon_shape_create();
		server->shape_set_data(out.shape, points);
	} else {
		Dictionary data;
		data["radius"] = rule.trunk_radius * object.scale;
		data["height"] = rule.trunk_height * object.scale;
		out.shape = server->cylinder_shape_create();
		server->shape_set_data(out.shape, data);
		offset.origin.y = 0.5 * rule.trunk_height * object.scale;
	}
	out.body = server->body_create();
	server->body_set_mode(out.body, moves ? PhysicsServer3D::BODY_MODE_RIGID : PhysicsServer3D::BODY_MODE_STATIC);
	server->body_attach_object_instance_id(out.body, frame.owner);
	server->body_add_shape(out.body, out.shape, offset);
	server->body_set_state(out.body, PhysicsServer3D::BODY_STATE_TRANSFORM, to_world(object.place, object.turn));
	server->body_set_param(out.body, PhysicsServer3D::BODY_PARAM_FRICTION, 0.8);
	server->body_set_space(out.body, frame.space);
	by_body[out.body.get_id()] = id;
	return out;
}

void SurfaceView::update_solids(const std::vector<ign::Vec3> &heavy) {
	bool changed = solids_outdated || heavy.size() != last_heavy.size();
	for (size_t i = 0; !changed && i < heavy.size(); ++i) {
		changed = (heavy[i] - last_heavy[i]).length() > 1.0;
	}
	if (!changed) {
		return;
	}
	solids_outdated = false;
	last_heavy = heavy;
	std::set<Id> needed;
	for (size_t index = 0; index < rules.size(); ++index) {
		const Rule &rule = rules[index];
		if (rule.solid == 0) {
			continue;
		}
		for (const ign::Vec3 &place : heavy) {
			for (const ign::NearCell &near : ign::cells_near(*terrain, rule.core, place, 0.0, solid_reach)) {
				const CellKey key(static_cast<int>(index), near.cell);
				const auto cell = cells.find(key);
				if (cell == cells.end() || cell->second.generation == 0) {
					continue;
				}
				for_each_thing(key, cell->second, [&](const Id &id, const ign::SurfaceObject &object) {
					if ((object.place - place).length() < solid_reach + object.scale) {
						needed.insert(id);
						if (solids.find(id) == solids.end()) {
							solids[id] = make_solid(id, object, false);
						}
					}
				});
			}
		}
	}
	for (auto entry = solids.begin(); entry != solids.end();) {
		if (needed.count(entry->first)) {
			++entry;
		} else {
			free_solid(entry->second);
			entry = solids.erase(entry);
		}
	}
}

bool SurfaceView::is_movable(const RID &body, double *mass, Vector3 *velocity) const {
	const auto found = by_body.find(body.get_id());
	if (found == by_body.end() || !rules[std::get<0>(found->second)].movable) {
		return false;
	}
	const auto rolling = loose.find(found->second);
	if (rolling != loose.end()) {
		*mass = rolling->second.mass;
		*velocity = PhysicsServer3D::get_singleton()->body_get_state(body, PhysicsServer3D::BODY_STATE_LINEAR_VELOCITY);
		return true;
	}
	*velocity = Vector3();
	const Rule &rule = rules[std::get<0>(found->second)];
	const auto change = changes.find(found->second);
	double scale = change != changes.end() ? change->second.scale : 1.0;
	if (change == changes.end()) {
		const auto cell = cells.find({ std::get<0>(found->second), std::get<1>(found->second) });
		if (cell != cells.end()) {
			for (const ign::SurfaceObject &o : cell->second.objects) {
				scale = o.number == std::get<2>(found->second) ? o.scale : scale;
			}
		}
	}
	*mass = rule.mass * scale * scale * scale;
	return true;
}

bool SurfaceView::push(const RID &body, const Vector3 &at, const Vector3 &impulse) {
	const auto found = by_body.find(body.get_id());
	if (found == by_body.end() || !rules[std::get<0>(found->second)].movable) {
		return false;
	}
	const Id id = found->second;
	auto rolling = loose.find(id);
	PhysicsServer3D *server = PhysicsServer3D::get_singleton();
	if (rolling == loose.end()) {
		// Out of its group, and a body of its own.
		const Rule &rule = rules[std::get<0>(id)];
		ign::SurfaceObject object;
		const auto change = changes.find(id);
		if (change != changes.end()) {
			object = change->second;
		} else {
			bool known = false;
			const auto cell = cells.find({ std::get<0>(id), std::get<1>(id) });
			if (cell != cells.end()) {
				for (const ign::SurfaceObject &o : cell->second.objects) {
					if (o.number == std::get<2>(id)) {
						object = o;
						known = true;
					}
				}
			}
			if (!known) {
				return false;
			}
		}
		free_solid(solids[id]);
		solids.erase(id);
		Loose made;
		made.object = object;
		// It lies half in the ground. The physics would push it out at the wrong side, and down it falls.
		find_ground(made, true);
		made.rise = std::max(get_depth(std::get<0>(id), made) + 0.01, 0.0);
		made.object.place = made.object.place + made.normal * made.rise;
		made.mass = std::max(rule.mass * object.scale * object.scale * object.scale, 0.05);
		made.solid = make_solid(id, made.object, true);
		server->body_set_param(made.solid.body, PhysicsServer3D::BODY_PARAM_MASS, made.mass);
		server->body_set_param(made.solid.body, PhysicsServer3D::BODY_PARAM_GRAVITY_SCALE, 0.0); // Towards the planet instead.
		server->body_set_param(made.solid.body, PhysicsServer3D::BODY_PARAM_ANGULAR_DAMP, 1.2); // Rough ground.
		server->body_set_param(made.solid.body, PhysicsServer3D::BODY_PARAM_LINEAR_DAMP, 0.08);
		// Its turn comes with the body, therefore not in the group as well.
		ign::SurfaceObject upright = object;
		upright.turn = ign::Quat();
		made.group = make_group(rule, false, object.variant, { &upright }, object.place);
		RenderingServer::get_singleton()->instance_set_transform(made.group.instance, to_world(object.place, object.turn)); // Where it lay.
		rolling = loose.emplace(id, made).first;
		redraw_at(id, object.place);
	}
	rolling->second.still = 0.0;
	const Transform3D now = server->body_get_state(rolling->second.solid.body, PhysicsServer3D::BODY_STATE_TRANSFORM);
	server->body_apply_impulse(rolling->second.solid.body, impulse, at - now.origin);
	return true;
}

// The groups that show the thing at its generated and at its present place.
void SurfaceView::redraw_at(const Id &id, const ign::Vec3 &place) {
	const int index = std::get<0>(id);
	for (const CellKey &key : { CellKey(index, std::get<1>(id)), CellKey(index, ign::cell_at(*terrain, rules[index].core, place)) }) {
		const auto cell = cells.find(key);
		if (cell != cells.end() && cell->second.generation != 0) {
			cell->second.outdated = true;
			if (!cell->second.job) {
				draw(key, cell->second); // At once, otherwise it is missing or doubled for a moment.
			}
		}
	}
	solids_outdated = true;
}

void SurfaceView::remember(const Id &id, const ign::SurfaceObject &object) {
	const int index = std::get<0>(id);
	const auto before = changes.find(id);
	if (before != changes.end()) {
		const CellKey key(index, ign::cell_at(*terrain, rules[index].core, before->second.place));
		visitors[key].erase(id);
		if (visitors[key].empty()) {
			visitors.erase(key);
		}
	}
	changes[id] = object;
	visitors[{ index, ign::cell_at(*terrain, rules[index].core, object.place) }].insert(id);
}

void SurfaceView::settle(const Id &id) {
	Loose stone = loose.at(id);
	loose.erase(id);
	free_solid(stone.solid);
	remember(id, stone.object);
	redraw_at(id, stone.object.place);
	RenderingServer::get_singleton()->free_rid(stone.group.instance);
	RenderingServer::get_singleton()->free_rid(stone.group.data);
}

void SurfaceView::find_ground(Loose &stone, bool always) const {
	const ign::Vec3 p = stone.object.place;
	if (!always && (p - stone.known_at).length() < std::max(0.1, 0.4 * std::abs(stone.distance))) {
		return;
	}
	constexpr double e = 0.1;
	const ign::Terrain::Region region = terrain->collect(p, 1.0, 0.0);
	const double here = terrain->value(region, p);
	const ign::Vec3 slope(
			terrain->value(region, p + ign::Vec3(e, 0, 0)) - terrain->value(region, p - ign::Vec3(e, 0, 0)),
			terrain->value(region, p + ign::Vec3(0, e, 0)) - terrain->value(region, p - ign::Vec3(0, e, 0)),
			terrain->value(region, p + ign::Vec3(0, 0, e)) - terrain->value(region, p - ign::Vec3(0, 0, e)));
	const double steep = slope.length() / (2.0 * e);
	stone.known_at = p;
	stone.normal = steep > 0.2 ? slope.normalized() : p.normalized();
	stone.distance = here / std::max(steep, 0.2);
	stone.ground = p - stone.normal * stone.distance;
}

double SurfaceView::get_depth(int rule, const Loose &stone) const {
	const std::vector<PackedVector3Array> &hulls = rules[rule].hulls;
	double lowest = 0.0;
	if (!hulls.empty()) {
		const ign::Vec3 down = stone.object.turn.conjugate() * stone.normal; // Turned back instead of all points.
		const Vector3 side(static_cast<real_t>(down.x), static_cast<real_t>(down.y), static_cast<real_t>(down.z));
		for (const Vector3 &point : hulls[std::min<size_t>(stone.object.variant, hulls.size() - 1)]) {
			lowest = std::min(lowest, static_cast<double>(point.dot(side)));
		}
	}
	return -((stone.object.place - stone.ground).dot(stone.normal) + lowest * stone.object.scale);
}

void SurfaceView::physics(double delta) {
	if (loose.empty()) {
		return;
	}
	PhysicsServer3D *server = PhysicsServer3D::get_singleton();
	const ign::Quat to_planet = frame.to_world.conjugate();
	std::vector<Id> resting;
	for (auto &entry : loose) {
		Loose &stone = entry.second;
		const RID body = stone.solid.body;
		const Transform3D now = server->body_get_state(body, PhysicsServer3D::BODY_STATE_TRANSFORM);
		const Quaternion q = now.basis.get_rotation_quaternion();
		stone.object.place = frame.origin + to_planet * to_core(now.origin);
		stone.object.turn = (to_planet * ign::Quat(q.w, q.x, q.y, q.z)).normalized();
		const ign::Vec3 up = stone.object.place.normalized();
		server->body_apply_central_force(body, to_godot(frame.to_world * up) * -frame.gravity * stone.mass);

		Vector3 speed = server->body_get_state(body, PhysicsServer3D::BODY_STATE_LINEAR_VELOCITY);
		// Somebody who steps on a stone can press it through the thin skin of solid ground. The rock below it is not
		// thin: it stops here, whatever presses.
		find_ground(stone, false);
		const double depth = get_depth(std::get<0>(entry.first), stone);
		Vector3 place = now.origin;
		if (depth > 0.04 + 0.15 * stone.object.scale) {
			stone.object.place = stone.object.place + stone.normal * depth;
			stone.rise += depth;
			const Vector3 away = to_godot(frame.to_world * stone.normal);
			place += away * static_cast<real_t>(depth);
			speed -= away * std::min(speed.dot(away), static_cast<real_t>(0.0));
			server->body_set_state(body, PhysicsServer3D::BODY_STATE_TRANSFORM, Transform3D(now.basis, place));
			server->body_set_state(body, PhysicsServer3D::BODY_STATE_LINEAR_VELOCITY, speed);
		}
		stone.rise *= std::exp(-delta / 0.06);
		const Vector3 lower = to_godot(frame.to_world * stone.normal) * static_cast<real_t>(stone.rise);
		RenderingServer::get_singleton()->instance_set_transform(stone.group.instance, Transform3D(now.basis, place - lower));
		const Vector3 spin = server->body_get_state(body, PhysicsServer3D::BODY_STATE_ANGULAR_VELOCITY);
		stone.still = speed.length() < 0.12 && spin.length() < 0.25 ? stone.still + delta : 0.0;
		stone.age += delta;
		if (stone.still > 1.0 || stone.age > 120.0 || (stone.object.place - frame.eye).length() > rules[std::get<0>(entry.first)].reach) {
			resting.push_back(entry.first);
		}
	}
	for (const Id &id : resting) {
		settle(id);
	}
}

void SurfaceView::add_loose_places(std::vector<ign::Vec3> &out) const {
	for (const auto &entry : loose) {
		out.push_back(entry.second.object.place);
	}
}

void SurfaceView::shift(const Vector3 &offset) {
	PhysicsServer3D *server = PhysicsServer3D::get_singleton();
	for (auto &entry : loose) {
		Transform3D now = server->body_get_state(entry.second.solid.body, PhysicsServer3D::BODY_STATE_TRANSFORM);
		now.origin -= offset;
		server->body_set_state(entry.second.solid.body, PhysicsServer3D::BODY_STATE_TRANSFORM, now);
	}
}

Array SurfaceView::get_near(const ign::Vec3 &place, double reach) const {
	Array out;
	const auto add = [&](const Id &id, const ign::SurfaceObject &object) {
		if ((object.place - place).length() > reach) {
			return;
		}
		Dictionary thing;
		thing["rule"] = rules[std::get<0>(id)].name.get_slice(":", 0);
		thing["place"] = to_world(object.place, object.turn).origin;
		thing["scale"] = object.scale;
		thing["movable"] = rules[std::get<0>(id)].movable;
		const auto solid = solids.find(id);
		const auto rolling = loose.find(id);
		thing["body"] = solid != solids.end() ? solid->second.body : (rolling != loose.end() ? rolling->second.solid.body : RID());
		out.push_back(thing);
	};
	for (const auto &entry : cells) {
		if ((entry.second.center.normalized() - place.normalized()).length() * terrain->radius < reach + 2.0 * rules[entry.first.first].core.cell) {
			for_each_thing(entry.first, entry.second, add);
		}
	}
	for (const auto &entry : loose) {
		add(entry.first, entry.second.object);
	}
	return out;
}

// --- Saving

Dictionary SurfaceView::get_changes() const {
	Dictionary out = waiting_changes.duplicate(true);
	const auto write = [&](const Id &id, const ign::SurfaceObject &o) {
		const String &rule = rules[std::get<0>(id)].name;
		if (!out.has(rule)) {
			out[rule] = Dictionary();
		}
		const ign::SurfaceCell &cell = std::get<1>(id);
		Dictionary things = out[rule];
		const String key = vformat("%d,%d,%d,%d", cell[0], cell[1], cell[2], static_cast<int64_t>(std::get<2>(id)));
		things[key] = Array::make(o.place.x, o.place.y, o.place.z, o.turn.w, o.turn.x, o.turn.y, o.turn.z, o.scale, o.variant, o.tint);
	};
	for (const auto &entry : changes) {
		if (loose.find(entry.first) == loose.end()) {
			write(entry.first, entry.second);
		}
	}
	for (const auto &entry : loose) {
		write(entry.first, entry.second.object); // Where it is just now.
	}
	return out;
}

void SurfaceView::set_changes(const Dictionary &value) {
	while (!loose.empty()) {
		settle(loose.begin()->first);
	}
	changes.clear();
	visitors.clear();
	waiting_changes.clear();
	const Array names = value.keys();
	for (int i = 0; i < names.size(); ++i) {
		int index = -1;
		for (size_t k = 0; k < rules.size(); ++k) {
			index = rules[k].name == String(names[i]) ? static_cast<int>(k) : index;
		}
		if (index < 0) {
			// Another version of the rule has other places: forgotten. Otherwise it may come back.
			const String id = String(names[i]).get_slice(":", 0);
			bool replaced = false;
			for (const Rule &rule : rules) {
				replaced = replaced || rule.name.get_slice(":", 0) == id;
			}
			if (!replaced) {
				waiting_changes[names[i]] = value[names[i]];
			}
			continue;
		}
		const Dictionary things = value[names[i]];
		const Array keys = things.keys();
		for (int k = 0; k < keys.size(); ++k) {
			const PackedStringArray parts = String(keys[k]).split(",");
			const Array v = things[keys[k]];
			if (parts.size() != 4 || v.size() != 10) {
				continue;
			}
			ign::SurfaceObject o;
			o.number = static_cast<uint32_t>(parts[3].to_int());
			o.place = ign::Vec3(v[0], v[1], v[2]);
			o.turn = ign::Quat(v[3], v[4], v[5], v[6]).normalized();
			o.scale = v[7];
			o.variant = v[8];
			o.tint = v[9];
			if (terrain && terrain->value(o.place) < -1.2 * o.scale) { // Older versions lost stones in the ground.
				Loose lost;
				lost.object = o;
				find_ground(lost, true);
				o.place = lost.ground;
			}
			remember(Id(index, { static_cast<int32_t>(parts[0].to_int()), static_cast<int32_t>(parts[1].to_int()), static_cast<int32_t>(parts[2].to_int()) }, o.number), o);
		}
	}
	for (auto &entry : cells) {
		entry.second.outdated = true;
	}
	for (auto &entry : solids) {
		free_solid(entry.second);
	}
	solids.clear();
	solids_outdated = true;
}
