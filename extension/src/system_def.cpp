#include "system_def.hpp"

#include <vector>

using namespace godot;

void IgnSystemDef::set_bodies(const TypedArray<IgnBodyDef> &value) {
	// By name: function pointers would not survive a hot reload.
	const Callable changed(this, "_body_changed");
	for (int i = 0; i < bodies.size(); ++i) {
		const Ref<IgnBodyDef> body = bodies[i];
		if (body.is_valid() && body->is_connected("changed", changed)) {
			body->disconnect("changed", changed);
		}
	}
	bodies = value;
	for (int i = 0; i < bodies.size(); ++i) {
		const Ref<IgnBodyDef> body = bodies[i];
		if (body.is_valid() && !body->is_connected("changed", changed)) {
			body->connect("changed", changed);
		}
	}
	emit_changed();
}

ign::System IgnSystemDef::build(PackedStringArray *problems) const {
	ign::System system;
	const auto report = [&](const String &text) {
		if (problems) {
			problems->push_back(text);
		}
	};
	std::vector<Ref<IgnBodyDef>> waiting;
	for (int i = 0; i < bodies.size(); ++i) {
		const Ref<IgnBodyDef> body = bodies[i];
		if (body.is_valid()) {
			waiting.push_back(body);
		} else {
			report(vformat("Entry %d in the list of bodies is empty.", i));
		}
	}
	// Parents first.
	for (bool progress = true; progress && !waiting.empty();) {
		progress = false;
		for (size_t i = 0; i < waiting.size();) {
			const Ref<IgnBodyDef> def = waiting[i];
			const String parent_id = def->get_parent_id();
			const int parent = parent_id.is_empty() ? -1 : system.find(parent_id.utf8().get_data());
			if (!parent_id.is_empty() && parent < 0) {
				++i;
				continue;
			}
			const String name = def->get_id();
			if (problems && def->get_terrain().is_valid()) {
				const auto rules = def->get_terrain()->get_scatters();
				for (int j = 0; j < rules.size(); ++j) {
					const Ref<IgnTerrainScatter> rule = rules[j];
					if (rule.is_valid() && rule->get_enabled() && rule->get_share() > 0.0 &&
							rule->get_kind() == static_cast<int>(ign::TerrainStamp::Kind::Village) && !rule->settlement_weights().probabilities()) {
						report(vformat("'%s' scatter %d skipped: settlement weights must be finite and nonnegative, with at least one positive weight.", name, j));
					}
				}
			}
			if (!name.is_empty() && !(name.is_valid_ascii_identifier() && name == name.to_lower())) {
				report(vformat("'%s' is not a permanent name: use only a-z, 0-9 and _.", name));
			}
			const int index = system.add(def->to_core(parent));
			if (index < 0) {
				report(String::utf8(system.error().c_str()) + ".");
			} else if (parent >= 0) {
				const double lowest = system.body(index).orbit.periapsis();
				if (lowest < system.body(parent).radius + system.body(index).radius) {
					report(vformat("'%s' collides with '%s'.", String(def->get_id()), parent_id));
				} else if (parent > 0 && system.body(index).orbit.apoapsis() > 0.5 * system.sphere_of_influence(parent)) {
					report(vformat("The orbit of '%s' reaches too far out; '%s' cannot hold it.", String(def->get_id()), parent_id));
				}
			}
			waiting.erase(waiting.begin() + i);
			progress = true;
		}
	}
	for (const Ref<IgnBodyDef> &def : waiting) {
		report(vformat("'%s' belongs to '%s', which does not exist.", String(def->get_id()), String(def->get_parent_id())));
	}
	return system;
}

PackedStringArray IgnSystemDef::check() const {
	PackedStringArray problems;
	if (bodies.is_empty()) {
		problems.push_back("The system has no bodies yet.");
	}
	build(&problems);
	return problems;
}

void IgnSystemDef::_bind_methods() {
	IGN_BIND(IgnSystemDef, Variant::STRING, display_name, PROPERTY_HINT_NONE, "");
	ClassDB::bind_method(D_METHOD("set_bodies", "bodies"), &IgnSystemDef::set_bodies);
	ClassDB::bind_method(D_METHOD("get_bodies"), &IgnSystemDef::get_bodies);
	ADD_PROPERTY(PropertyInfo(Variant::ARRAY, "bodies", PROPERTY_HINT_ARRAY_TYPE, vformat("%d/%d:IgnBodyDef", Variant::OBJECT, PROPERTY_HINT_RESOURCE_TYPE)), "set_bodies", "get_bodies");
	ClassDB::bind_method(D_METHOD("check"), &IgnSystemDef::check);
	ClassDB::bind_method(D_METHOD("_body_changed"), &IgnSystemDef::body_changed);
}
