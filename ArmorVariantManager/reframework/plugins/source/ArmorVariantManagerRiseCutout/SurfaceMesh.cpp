#include "SurfaceMesh.hpp"
#include "WorldField.hpp"
#include <algorithm>
#include <bit>
#include <cmath>
#include <cstring>
#include <limits>
#include <numeric>
#include <stdexcept>
#include <unordered_map>

namespace {
void require(bool allowed, const char* error) {
    if (!allowed)
        throw std::runtime_error(error);
}
struct Reader {
    const Bytes& b;
    template <class T> T get(size_t pos) const {
        require(pos <= b.size() && b.size() - pos >= sizeof(T), "invalid Rise mesh offset");
        T v;
        std::memcpy(&v, b.data() + pos, sizeof(v));
        return v;
    }
    size_t ptr(size_t off) const {
        auto value = get<uint64_t>(off);
        require(value <= b.size(), "invalid Rise mesh pointer");
        return size_t(value);
    }
    std::string name(size_t pos) const {
        require(pos < b.size(), "invalid mesh material name");
        auto* p = b.data() + pos;
        auto* end = static_cast<const uint8_t*>(std::memchr(p, 0, std::min<size_t>(b.size() - pos, 4096)));
        require(end, "unterminated mesh name");
        return std::string(reinterpret_cast<const char*>(p), end - p);
    }
};
struct Corner {
    float x, y, z, u, v;
    uint32_t vertex;
};
using Triangle = std::array<Corner, 3>;
float half(uint16_t bits) {
    const auto exp = (bits >> 10) & 31;
    const auto frac = bits & 1023;
    if (exp == 31)
        return std::numeric_limits<float>::quiet_NaN();
    const float val = exp ? std::ldexp(1.f + float(frac) / 1024.f, exp - 15) : std::ldexp(float(frac), -24);
    return (bits & 0x8000) ? -val : val;
}
struct Stream {
    unsigned stride{}, offset{};
};
std::vector<Triangle> triangles(const Bytes& bytes, const std::string& name, unsigned channel,
                                bool inspectPlaceholder = false,
                                std::map<std::string, MaterialExtent>* extents = nullptr) {
    Reader f{bytes};
    const auto version = f.get<uint32_t>(4);
    require(f.get<uint32_t>(0) == 0x4853454d &&
                (version == 21061800 || version == 21091000 || (inspectPlaceholder && version == 21041600)),
            "unsupported Rise mesh version");
    auto main = f.ptr(24), buffer = f.ptr(80), remap = f.ptr(96), names = f.ptr(120);
    require(main && buffer && remap && names && f.get<uint8_t>(main) > 0, "missing mesh geometry");
    uint32_t count = f.get<uint8_t>(main + 1), nameCount = f.get<uint16_t>(18);
    std::vector<bool> selected(count, false);
    std::vector<std::string> labels(count);
    for (unsigned i = 0; i < count; i++) {
        auto n = f.get<uint16_t>(remap + 2 * i);
        require(n < nameCount, "invalid mesh material map");
        labels[i] = f.name(f.ptr(names + 8 * n));
        selected[i] = extents || labels[i] == name;
    }
    require(std::find(selected.begin(), selected.end(), true) != selected.end(), "material absent from mesh");
    auto lod = f.ptr(main + 64), elements = f.ptr(buffer), vb = f.ptr(buffer + 8), ib = f.ptr(buffer + 16);
    unsigned vbSize = f.get<uint32_t>(buffer + 32), ibSize = f.get<uint32_t>(buffer + 36),
             elementsCount = f.get<uint16_t>(buffer + 42);
    require(vbSize <= bytes.size() - vb && ibSize <= bytes.size() - ib && elementsCount <= 64,
            "invalid geometry buffers");
    Stream positions, uvs;
    for (unsigned i = 0; i < elementsCount; i++) {
        unsigned e = unsigned(elements + 8 * i);
        Stream s{f.get<uint16_t>(e + 2), f.get<uint32_t>(e + 4)};
        if (f.get<uint16_t>(e) == 0)
            positions = s;
        if (f.get<uint16_t>(e) == channel + 2)
            uvs = s;
    }
    require(positions.stride == 12 && positions.offset < vbSize &&
                (extents || (uvs.stride == 4 && uvs.offset < vbSize)),
            "unsupported position or UV layout");
    bool wide = f.get<uint8_t>(main + 6) != 0;
    std::vector<Triangle> result;
    size_t totalTriangles = 0;
    for (unsigned g = 0; g < f.get<uint8_t>(lod); g++) {
        auto group = f.ptr(lod + 16 + 8 * g);
        for (unsigned s = 0; s < f.get<uint8_t>(group + 1); s++) {
            auto sub = group + 16 + 24 * s;
            auto id = f.get<uint8_t>(sub);
            if (id >= selected.size() || !selected[id])
                continue;
            require(f.get<uint8_t>(sub + 1) == 0 && f.get<uint8_t>(sub + 2) == 0,
                    "unsupported mesh subdivision");
            auto count = f.get<uint32_t>(sub + 4), first = f.get<uint32_t>(sub + 8),
                 start = f.get<uint32_t>(sub + 12);
            totalTriangles += count / 3;
            require(count % 3 == 0 && totalTriangles <= 1000000 &&
                        (uint64_t(first) + count) * (wide ? 4 : 2) <= ibSize,
                    "invalid mesh index range");
            const size_t rowStart = result.size();
            if (!extents)
                result.resize(rowStart + count / 3);
            MaterialExtent* extent{};
            if (extents && count) {
                constexpr float inf = std::numeric_limits<float>::infinity();
                extent = &extents->try_emplace(labels[id], MaterialExtent{{inf, inf, inf}, {-inf, -inf, -inf}})
                              .first->second;
            }
            for (unsigned i = 0; i < count; i++) {
                const auto v = uint64_t(start) + (wide ? f.get<uint32_t>(ib + 4ull * (first + i))
                                                       : f.get<uint16_t>(ib + 2ull * (first + i)));
                auto pos = uint64_t(positions.offset) + v * 12, uv = uint64_t(uvs.offset) + v * 4;
                require(pos + 12 <= vbSize && (extents || uv + 4 <= vbSize), "invalid mesh vertex index");
                if (extent) {
                    for (unsigned axis = 0; axis < 3; ++axis) {
                        const auto value = f.get<float>(vb + pos + 4 * axis);
                        require(std::isfinite(value), "invalid bind position");
                        extent->low[axis] = std::min(extent->low[axis], value);
                        extent->high[axis] = std::max(extent->high[axis], value);
                    }
                    continue;
                }
                Corner c{f.get<float>(vb + pos),
                         f.get<float>(vb + pos + 4),
                         f.get<float>(vb + pos + 8),
                         half(f.get<uint16_t>(vb + uv)),
                         half(f.get<uint16_t>(vb + uv + 2)),
                         uint32_t(v)};
                require(std::isfinite(c.x) && std::isfinite(c.y) && std::isfinite(c.z) &&
                            std::isfinite(c.u) && std::isfinite(c.v),
                        "invalid mesh coordinate");
                result[rowStart + i / 3][i % 3] = c;
            }
        }
    }
    require(totalTriangles != 0, "empty material geometry");
    return result;
}
float area_uv(const Triangle& t) {
    return (t[1].u - t[0].u) * (t[2].v - t[0].v) - (t[1].v - t[0].v) * (t[2].u - t[0].u);
}
float area3(const Triangle& t) {
    float ax = t[1].x - t[0].x, ay = t[1].y - t[0].y, az = t[1].z - t[0].z, bx = t[2].x - t[0].x,
          by = t[2].y - t[0].y, bz = t[2].z - t[0].z;
    return std::hypot(ay * bz - az * by, az * bx - ax * bz, ax * by - ay * bx);
}
BindPoint world_corner(const Corner& c, const Corner& lo, const Corner& hi, float span) {
    // World packs each normalized bind-space axis on the original mesh
    // vertex. Height is a separate full-precision stream used by CoverageGS.
    const auto axis = [span](float x, float low, float high) {
        const float local = ((x - low) - .5f * (high - low)) / span;
        return float(std::lround(1023.f * std::clamp(local + .5f, 0.f, 1.f))) / 1023.f - .5f;
    };
    BindPoint p{axis(c.x, lo.x, hi.x), axis(c.y, lo.y, hi.y), axis(c.z, lo.z, hi.z),
                hi.y - lo.y > 1.e-6f ? std::clamp((c.y - lo.y) / (hi.y - lo.y), 0.f, 1.f) : 0.f};
    p.silverThreshold = worldfield::prepare(1, p.x, p.y, p.z, p.h).threshold;
    return p;
}
} // namespace
std::map<std::string, MaterialExtent> material_extents(const Bytes& bytes) {
    std::map<std::string, MaterialExtent> result;
    triangles(bytes, {}, 0, false, &result);
    return result;
}
Bytes read_slot_mesh(const std::filesystem::path& root, const std::string& asset, const std::string& slot) {
    auto bytes = read_asset(root, asset);
    if (slot != "dummy" && is_dummy_mesh(bytes) && std::filesystem::is_regular_file(root / std::filesystem::u8path(asset)))
        return read_packed_asset(root, asset);
    return bytes;
}
bool is_dummy_mesh(const Bytes& bytes) {
    // Some live outfit mounts restore the stock part while a tiny, fully
    // skinned dummy remains in natives at the same path. Only this known
    // 21041600 placeholder qualifies for a lookup below the loose override.
    if (bytes.size() < 128)
        return false;
    Reader f{bytes};
    if (f.get<uint32_t>(0) != 0x4853454d || f.get<uint32_t>(4) != 21041600 ||
        f.get<uint32_t>(8) != bytes.size())
        return false;
    const auto main = f.ptr(24), buffer = f.ptr(80), remap = f.ptr(96), names = f.ptr(120);
    if (!main || !buffer || !remap || !names || f.get<uint8_t>(main) != 1 ||
        f.get<uint8_t>(main + 1) != 1 || f.get<uint32_t>(buffer + 32) > 1024 ||
        f.get<uint32_t>(buffer + 36) > 128)
        return false;
    const auto material = f.get<uint16_t>(remap);
    if (material >= f.get<uint16_t>(18) || f.name(f.ptr(names + 8 * material)) != "dummy")
        return false;
    const auto lod = f.ptr(main + 64);
    if (!lod || f.get<uint8_t>(lod) != 1)
        return false;
    const auto group = f.ptr(lod + 16);
    if (!group || f.get<uint8_t>(group + 1) != 1 || f.get<uint8_t>(group + 16) != 0)
        return false;
    const auto geometry = triangles(bytes, "dummy", 0, true);
    if (geometry.size() > 12)
        return false;
    // The real dummy occupies about eleven micrometres. A functional asset
    // whose author simply named a material "dummy" must retain precedence.
    const auto& origin = geometry.front().front();
    for (const auto& tri : geometry)
        for (const auto& v : tri)
            if (std::hypot(v.x - origin.x, v.y - origin.y, v.z - origin.z) > .0001f)
                return false;
    return true;
}
SurfaceAtlas mesh_atlas(const Bytes& bytes, const std::string& material, unsigned uv) {
    const auto rows = triangles(bytes, material, uv);
    auto lo = rows.front()[0], hi = lo;
    double area = 0;
    for (const auto& tri : rows) {
        area += std::abs(area_uv(tri)) * .5;
        for (const auto& v : tri) {
            lo.x = std::min(lo.x, v.x);
            lo.y = std::min(lo.y, v.y);
            lo.z = std::min(lo.z, v.z);
            hi.x = std::max(hi.x, v.x);
            hi.y = std::max(hi.y, v.y);
            hi.z = std::max(hi.z, v.z);
        }
    }
    const float span = std::max({hi.x - lo.x, hi.y - lo.y, hi.z - lo.z});
    require(span > 1e-6f && area > 1e-8, "degenerate material coordinates");
    SurfaceAtlas atlas;
    // Estimate union coverage, rather than summing repeated front/back islands.
    // A small shared ornament chart needs substantially more texels than a full-sheet shirt.
    bool probe[64 * 64]{};
    std::vector<uint32_t> parent(rows.size());
    std::iota(parent.begin(), parent.end(), 0u);
    std::array<std::unordered_map<uint64_t, uint32_t>, 2> sharedEdges;
    auto find = [&](uint32_t key) {
        while (parent[key] != key) {
            parent[key] = parent[parent[key]];
            key = parent[key];
        }
        return key;
    };
    uint64_t probeWork = 0;
    for (uint32_t face = 0; face < rows.size(); face++) {
        const auto& t = rows[face];
        const float d = area_uv(t);
        if (std::abs(d) < 1.e-12f)
            continue;
        // Folded or mirrored islands may share a seam vertex or even a
        // complete edge. Connect only actual neighbours on the same UV side.
        auto& edges = sharedEdges[d > 0];
        for (unsigned i = 0; i < 3; i++) {
            const auto a = t[i].vertex, b = t[(i + 1) % 3].vertex;
            const uint64_t edge = uint64_t(std::min(a, b)) << 32 | std::max(a, b);
            const auto [it, fresh] = edges.try_emplace(edge, face);
            if (!fresh) {
                const auto x = find(face), y = find(it->second);
                parent[std::max(x, y)] = std::min(x, y);
            }
        }
        int x0 = int(std::floor(64 * std::min({t[0].u, t[1].u, t[2].u}))),
            x1 = int(std::floor(64 * std::max({t[0].u, t[1].u, t[2].u})));
        int y0 = int(std::floor(64 * std::min({t[0].v, t[1].v, t[2].v}))),
            y1 = int(std::floor(64 * std::max({t[0].v, t[1].v, t[2].v})));
        if (x1 - x0 > 512 || y1 - y0 > 512)
            continue;
        probeWork += uint64_t(x1 - x0 + 1) * (y1 - y0 + 1);
        require(probeWork < 50000000, "UV probe exceeds worker budget");
        for (int y = y0; y <= y1; y++)
            for (int x = x0; x <= x1; x++) {
                float u = (x + .5f) / 64 - t[0].u, v = (y + .5f) / 64 - t[0].v;
                float b = (u * (t[2].v - t[0].v) - v * (t[2].u - t[0].u)) / d,
                      c = ((t[1].u - t[0].u) * v - (t[1].v - t[0].v) * u) / d;
                if (b >= 0 && c >= 0 && b + c <= 1)
                    probe[(unsigned(y) & 63) * 64 + (unsigned(x) & 63)] = true;
            }
    }
    auto cells = std::count(std::begin(probe), std::end(probe), true);
    atlas.size = cells < 175 ? 1024 : 512;
    atlas.triangles = unsigned(rows.size());
    std::vector<float> islandArea(rows.size());
    for (uint32_t face = 0; face < rows.size(); face++)
        islandArea[find(face)] += area3(rows[face]);
    auto n = atlas.size, total = n * n;
    atlas.points.resize(total);
    atlas.valid.resize(total);
    std::vector<float> score(total, -1.f);
    std::vector<uint32_t> owner(total);
    std::vector<bool> collision(total), divergent(total);
    uint64_t work = 0;
    for (uint32_t face = 0; face < rows.size(); face++) {
        const auto& t = rows[face];
        const float det = area_uv(t);
        if (std::abs(det) < 1e-12f)
            continue;
        const float weight = area3(t) / std::abs(det);
        const auto island = find(face);
        const std::array<BindPoint, 3> corners{
            world_corner(t[0], lo, hi, span), world_corner(t[1], lo, hi, span), world_corner(t[2], lo, hi, span)};
        const float u0 = std::min({t[0].u, t[1].u, t[2].u}), u1 = std::max({t[0].u, t[1].u, t[2].u});
        const float v0 = std::min({t[0].v, t[1].v, t[2].v}), v1 = std::max({t[0].v, t[1].v, t[2].v});
        require(u1 - u0 <= 8 && v1 - v0 <= 8 && std::abs(u0) < 10000 && std::abs(v0) < 10000,
                "unsupported UV repeat span");
        for (int tileY = int(std::floor(v0)); tileY <= int(std::floor(v1)); tileY++)
            for (int tileX = int(std::floor(u0)); tileX <= int(std::floor(u1)); tileX++) {
                int left = std::max(0, int(std::ceil((u0 - tileX) * n - .5f))),
                    right = std::min(int(n) - 1, int(std::floor((u1 - tileX) * n - .5f)));
                int top = std::max(0, int(std::ceil((v0 - tileY) * n - .5f))),
                    bottom = std::min(int(n) - 1, int(std::floor((v1 - tileY) * n - .5f)));
                if (right < left || bottom < top)
                    continue;
                work += uint64_t(right - left + 1) * (bottom - top + 1);
                require(work < 250000000, "material UV coverage exceeds worker budget");
                for (int y = top; y <= bottom; y++)
                    for (int x = left; x <= right; x++) {
                        float du = (x + .5f) / n + tileX - t[0].u, dv = (y + .5f) / n + tileY - t[0].v;
                        float b = (du * (t[2].v - t[0].v) - dv * (t[2].u - t[0].u)) / det,
                              c = ((t[1].u - t[0].u) * dv - (t[1].v - t[0].v) * du) / det, a = 1 - b - c;
                        if (a < -1e-5f || b < -1e-5f || c < -1e-5f)
                            continue;
                        auto interpolate = [&](float BindPoint::*member) {
                            return a * (corners[0].*member) + b * (corners[1].*member) + c * (corners[2].*member);
                        };
                        BindPoint p{interpolate(&BindPoint::x), interpolate(&BindPoint::y), interpolate(&BindPoint::z),
                                    interpolate(&BindPoint::h), interpolate(&BindPoint::silverThreshold)};
                        const auto i = y * n + x;
                        if (atlas.valid[i]) {
                            const auto& old = atlas.points[i];
                            float dist = std::hypot(old.x - p.x, old.y - p.y, old.z - p.z);
                            collision[i] = true;
                            atlas.maxSeparation = std::max(atlas.maxSeparation, dist);
                            if (dist > .035f)
                                divergent[i] = true;
                        }
                        // A UV shared by physically distinct triangles can store only one sample.
                        // Choose the largest visible surface area per UV area, never an airborne midpoint.
                        if (!atlas.valid[i] ||
                            (owner[i] == island
                                 ? weight > score[i]
                                 : (islandArea[island] > islandArea[owner[i]] ||
                                    (islandArea[island] == islandArea[owner[i]] && island < owner[i])))) {
                            atlas.points[i] = p;
                            score[i] = weight;
                            atlas.valid[i] = 1;
                            owner[i] = island;
                        }
                    }
            }
    }
    atlas.covered = unsigned(std::count(atlas.valid.begin(), atlas.valid.end(), 1));
    atlas.collisions = unsigned(std::count(collision.begin(), collision.end(), true));
    atlas.divergent = unsigned(std::count(divergent.begin(), divergent.end(), true));
    require(atlas.covered > 0, "no rasterizable UV triangles");
    // Extend the nearest surface through the UV padding so bilinear and mip
    // filtering at chart seams still sample the actual neighboring surface.
    std::vector<unsigned> queue;
    queue.reserve(total);
    atlas.nearest.resize(total);
    for (unsigned i = 0; i < total; i++)
        if (atlas.valid[i]) {
            queue.push_back(i);
            atlas.nearest[i] = i;
        }
    for (size_t first = 0; first < queue.size(); first++) {
        unsigned i = queue[first], x = i % n, y = i / n;
        for (auto k : {y * n + (x + n - 1) % n, y * n + (x + 1) % n, ((y + n - 1) % n) * n + x,
                       ((y + 1) % n) * n + x}) {
            if (atlas.valid[k])
                continue;
            atlas.valid[k] = 2;
            atlas.points[k] = atlas.points[i];
            atlas.nearest[k] = atlas.nearest[i];
            queue.push_back(k);
        }
    }
    atlas.filled = total - atlas.covered;
    return atlas;
}
