#pragma once
#include "Pak.hpp"
#include <array>
#include <map>
#include <string>

struct BindPoint {
    float x{}, y{}, z{}, h{};
    float silverThreshold{};
};
struct SurfaceAtlas {
    unsigned size{}, triangles{}, covered{}, collisions{}, divergent{}, filled{};
    float maxSeparation{};
    std::vector<BindPoint> points;
    std::vector<uint8_t> valid;
    std::vector<unsigned> nearest;
};
SurfaceAtlas mesh_atlas(const Bytes& bytes, const std::string& material, unsigned uv);
bool is_dummy_mesh(const Bytes& bytes);
Bytes read_slot_mesh(const std::filesystem::path& root, const std::string& asset, const std::string& slot);
struct MaterialExtent {
    std::array<float, 3> low, high;
};
std::map<std::string, MaterialExtent> material_extents(const Bytes& bytes);
