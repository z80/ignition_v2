#pragma once

#include "ign/terrain.hpp"
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/string.hpp>
#include <godot_cpp/variant/dictionary.hpp>

// Read/write the native plans, not Godot scene nodes, player data or preview dictionaries.
namespace settlement_cache {
using Plans = std::vector<ign::SettlementLayout>;
constexpr const char *comparison = "res://bodies/home_terrain_first.ignsettlements";
constexpr const char *bundled = "res://bodies/home_settlements.ignsettlements";
godot::PackedByteArray key(const ign::Terrain &terrain, const ign::SettlementSearch &options,
		const std::vector<ign::TerrainStamp> &sites, bool terrain_first = false);
godot::PackedByteArray trial_key(const godot::PackedByteArray &base, uint32_t seed, int homes, int span);
bool build_comparison(const ign::Terrain &terrain, const ign::SettlementSearch &settings,
		const std::vector<ign::TerrainStamp> &sites, Plans &plans, godot::Dictionary &info, const godot::String &control_path);
bool read(const godot::String &path, const godot::PackedByteArray &key, size_t count, Plans &plans);
bool write(const godot::String &path, const godot::PackedByteArray &key, Plans &plans);
} // namespace settlement_cache
