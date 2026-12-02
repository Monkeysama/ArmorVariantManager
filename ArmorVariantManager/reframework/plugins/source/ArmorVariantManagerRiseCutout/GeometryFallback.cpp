#include "GeometryFallback.hpp"
#include "WorldField.hpp"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstring>
#include <filesystem>
#include <limits>
#include <set>
#include <stdexcept>
#include <tuple>

namespace avm_geometry {
namespace {
using u8 = std::uint8_t;
using u16 = std::uint16_t;
using u32 = std::uint32_t;
using u64 = std::uint64_t;
void expect(bool condition, const char *error) {
    if (!condition)
        throw std::runtime_error(error);
}
template <class T> T read(const Bytes &b, size_t pos) {
    expect(pos <= b.size() && sizeof(T) <= b.size() - pos, "geometry data exceeds resource");
    T value;
    std::memcpy(&value, b.data() + pos, sizeof(T));
    return value;
}
size_t ptr(const Bytes &b, size_t at) {
    const auto p = read<u64>(b, at);
    expect(p <= b.size(), "invalid resource pointer");
    return size_t(p);
}
std::string name8(const Bytes &b, size_t p) {
    expect(p < b.size(), "invalid mesh name");
    const auto end = b.begin() + p + std::min<size_t>(4096, b.size() - p);
    const auto last = std::find(b.begin() + p, end, 0);
    expect(last != end, "unterminated mesh name");
    return {b.begin() + p, last};
}
std::u16string name16(const Bytes &b, size_t p) {
    std::u16string result;
    for (u16 v; (v = read<u16>(b, p)); p += 2) {
        expect(result.size() < 4096, "unterminated material name");
        result.push_back(char16_t(v));
    }
    return result;
}
struct Draw {
    size_t start{}, bytes{};
    u32 base{};
    bool target{}, reference{};
};
struct Reader {
    const Bytes &mesh;
    size_t main{}, buffer{}, vb{}, ib{}, vb_size{}, ib_size{}, positions{}, position_bytes{};
    unsigned iw{}, count{};
    std::vector<Draw> draws;
    explicit Reader(const Bytes &mesh_) : mesh(mesh_) {
        const auto ver = read<u32>(mesh, 4);
        expect(read<u32>(mesh, 0) == 0x4853454d && (ver == 21061800 || ver == 21091000) &&
                   read<u32>(mesh, 8) == mesh.size(),
               "unsupported Rise mesh format");
        main = ptr(mesh, 24);
        buffer = ptr(mesh, 80);
        expect(main && buffer, "missing mesh geometry");
        expect(!ptr(mesh, 40) && !ptr(mesh, 56), "independent occlusion or normal-recalculation geometry");
        vb = ptr(mesh, buffer + 8);
        ib = ptr(mesh, buffer + 16);
        vb_size = read<u32>(mesh, buffer + 32);
        ib_size = read<u32>(mesh, buffer + 36);
        const auto second = read<u32>(mesh, buffer + 44);
        const auto width = read<u8>(mesh, main + 6);
        expect(width <= 1 && vb && ib && vb + vb_size <= ib && ib_size <= mesh.size() - ib &&
                   !ptr(mesh, buffer + 24) && (!second || second == ib_size),
               "unsupported auxiliary/index buffer");
        iw = width ? 4u : 2u;
        count = read<u8>(mesh, main + 1);
        // A stage can write only to the dedicated index buffer of a canonical Rise mesh.
        // The engine's geometry, skeleton, name, and shape descriptors precede the vertex data.
        for (size_t at = 24; at < 128; at += 8)
            expect(ptr(mesh, at) < vb, "metadata overlaps geometry buffer");
        const auto elements = ptr(mesh, buffer);
        unsigned ec = read<u16>(mesh, buffer + 42);
        expect(ec > 0 && ec <= 64 && elements && elements + 8ull * ec <= vb, "invalid vertex descriptors");
        bool found = false;
        size_t end = vb_size;
        for (unsigned e = 0; e < ec; ++e) {
            const auto rec = elements + 8ull * e;
            if (read<u16>(mesh, rec) == 0) {
                expect(!found && read<u16>(mesh, rec + 2) == 12, "unsupported position stream");
                positions = read<u32>(mesh, rec + 4);
                found = true;
            }
        }
        for (unsigned e = 0; e < ec; ++e) {
            size_t next = read<u32>(mesh, elements + 8ull * e + 4);
            expect(next <= vb_size, "vertex descriptor outside buffer");
            if (next > positions)
                end = std::min(end, next);
        }
        expect(found && positions < end, "missing bind positions");
        position_bytes = end - positions;
    }
    unsigned find_mesh_slot(const std::string &name) const {
        auto map = ptr(mesh, 96), names = ptr(mesh, 120);
        const unsigned nc = read<u16>(mesh, 18);
        expect(map && names && map + 2ull * count <= vb && names + 8ull * nc <= vb,
               "invalid mesh material table");
        unsigned result = count;
        for (unsigned i = 0; i < count; ++i) {
            const unsigned ni = read<u16>(mesh, map + i * 2);
            expect(ni < nc, "invalid mesh material map");
            if (name8(mesh, ptr(mesh, names + 8ull * ni)) != name)
                continue;
            expect(result == count, "duplicate mesh material name");
            result = i;
        }
        expect(result < count, "material missing from mesh");
        return result;
    }
    void collect_lod(size_t lod, unsigned slot, bool reference) {
        expect(lod && lod + 16 <= vb, "invalid LOD");
        auto groups = ptr(mesh, lod + 8);
        const unsigned ng = read<u8>(mesh, lod);
        expect(groups && groups + 8ull * ng <= vb, "invalid draw groups");
        for (unsigned i = 0; i < ng; ++i) {
            auto g = ptr(mesh, groups + 8 * i);
            const unsigned n = read<u8>(mesh, g + 1);
            expect(g && g + 16 + 24ull * n <= vb, "invalid draw table");
            for (unsigned j = 0; j < n; ++j) {
                const auto d = g + 16 + 24ull * j;
                const unsigned mat = read<u8>(mesh, d);
                expect(mat < count, "unknown draw material");
                const u64 first = read<u32>(mesh, d + 8), indices = read<u32>(mesh, d + 4);
                if (!indices)
                    continue;
                expect(read<u8>(mesh, d + 2) == 0 && !read<u64>(mesh, d + 16), "separate streaming geometry");
                expect((first + indices) * iw <= ib_size, "draw index range outside buffer");
                bool target = mat == slot;
                if (target)
                    expect(!read<u8>(mesh, d + 1) && indices % 3 == 0, "unsupported target primitive");
                draws.push_back({ib + size_t(first * iw), size_t(indices * iw), read<u32>(mesh, d + 12),
                                 target, reference});
            }
        }
    }
    void collect(unsigned slot) {
        const unsigned n = read<u8>(mesh, main);
        expect(n && n <= 32 && main + 64 + 8ull * n <= vb, "invalid LOD count");
        std::set<size_t> lods;
        for (unsigned i = 0; i < n; ++i) {
            const auto lod = ptr(mesh, main + 64 + 8 * i);
            if (lods.insert(lod).second)
                collect_lod(lod, slot, i == 0);
        }
        // Linked shadow draws consume exactly the same index span. No separate GPU geometry is assumed.
        if (const auto sh = ptr(mesh, 32)) {
            const unsigned sn = read<u8>(mesh, sh);
            expect(ptr(mesh, sh + 8) == sh + 64 && sh + 64 + 8ull * sn <= vb, "unknown shadow layout");
            for (unsigned i = 0; i < sn; ++i)
                expect(lods.contains(ptr(mesh, sh + 64 + 8 * i)), "unlinked shadow draw");
        }
        std::sort(draws.begin(), draws.end(), [](const auto &a, const auto &b) {
            return std::tie(a.start, a.bytes, a.base, a.target) <
                   std::tie(b.start, b.bytes, b.base, b.target);
        });
        std::vector<Draw> targets;
        size_t previous_other_end = 0;
        for (const auto &cur : draws) {
            const auto end = cur.start + cur.bytes;
            if (!cur.target) {
                expect(targets.empty() || targets.back().start + targets.back().bytes <= cur.start,
                       "target shares indices with another material");
                previous_other_end = std::max(previous_other_end, end);
            } else {
                expect(previous_other_end <= cur.start, "target shares indices with another material");
                if (!targets.empty() && cur.start < targets.back().start + targets.back().bytes) {
                    auto &prior = targets.back();
                    expect(prior.start == cur.start && prior.bytes == cur.bytes && prior.base == cur.base,
                           "target draws overlap incompatible geometry");
                    prior.reference = prior.reference || cur.reference;
                } else
                    targets.push_back(cur);
            }
        }
        draws = std::move(targets);
        expect(!draws.empty(), "empty target geometry");
    }
    std::array<float, 3> position(const Draw &draw, size_t off) const {
        const u64 index = iw == 4 ? read<u32>(mesh, off) : read<u16>(mesh, off);
        const auto v = (index + draw.base) * 12;
        expect(v + 12 <= position_bytes, "target vertex outside position stream");
        std::array<float, 3> p;
        for (unsigned a = 0; a < 3; ++a) {
            p[a] = read<float>(mesh, vb + positions + v + 4 * a);
            expect(std::isfinite(p[a]), "invalid bind coordinate");
        }
        return p;
    }
};
unsigned material_slot(const Bytes &mdf, const std::string &name) {
    expect(read<u32>(mdf, 0) == 0x0046444d && read<u16>(mdf, 4) == 1, "unsupported MDF23");
    const auto n = read<u16>(mdf, 6);
    expect(n && n <= 32767 && 16 + 80ull * n <= mdf.size(), "invalid material table");
    const auto wide = std::filesystem::u8path(name).u16string();
    unsigned result = n;
    for (unsigned i = 0; i < n; ++i) {
        const auto h = 16 + 80ull * i;
        const auto nm = ptr(mdf, h);
        expect(nm >= 16 + 80ull * n, "invalid MDF name");
        if (name16(mdf, nm) != wide)
            continue;
        expect(result == n, "duplicate MDF name");
        result = i;
    }
    expect(result < n, "material missing from MDF");
    return result;
}
} // namespace
Stages prepare_stages(Bytes mesh, const Bytes &mdf, const std::string &slot, unsigned style, unsigned steps) {
    expect(style <= 2 && steps >= 12 && steps <= 24, "invalid stage settings");
    expect(mesh.size() <= (192ull << 20) && mdf.size() <= (8ull << 20), "source exceeds stage size limit");
    Stages plan;
    plan.steps = steps;
    plan.source_mdf_slot = material_slot(mdf, slot);
    Reader r(mesh);
    plan.source_mesh_slot = r.find_mesh_slot(slot);
    plan.index_width = r.iw;
    r.collect(plan.source_mesh_slot);
    std::array<float, 3> lo{INFINITY, INFINITY, INFINITY}, hi{-INFINITY, -INFINITY, -INFINITY};
    // Use the highest-detail occurrence. Some legitimate materials are present only on distant LODs.
    const bool ref = std::any_of(r.draws.begin(), r.draws.end(), [](const Draw &d) { return d.reference; });
    for (const auto &draw : r.draws)
        if (!ref || draw.reference) {
            for (auto off = draw.start; off < draw.start + draw.bytes; off += r.iw) {
                const auto p = r.position(draw, off);
                for (unsigned a = 0; a < 3; ++a) {
                    lo[a] = std::min(lo[a], p[a]);
                    hi[a] = std::max(hi[a], p[a]);
                }
            }
        }
    float span = std::max({hi[0] - lo[0], hi[1] - lo[1], hi[2] - lo[2]});
    expect(std::isfinite(span) && span > 1e-8f, "empty material extent");
    for (const Draw &d : r.draws) {
        StageSpan entry;
        entry.offset = d.start;
        entry.bins.reserve(d.bytes / (3 * r.iw));
        for (size_t off = d.start; off < d.start + d.bytes; off += 3 * r.iw) {
            std::array<float, 3> center{};
            for (unsigned j = 0; j < 3; ++j) {
                auto p = r.position(d, off + j * r.iw);
                for (unsigned a = 0; a < 3; ++a)
                    center[a] += p[a] / 3.f;
            }
            const float h = hi[1] - lo[1] > 1.e-6f ? (center[1] - lo[1]) / (hi[1] - lo[1]) : .5f;
            for (unsigned a = 0; a < 3; ++a)
                center[a] = std::clamp((center[a] - (lo[a] + hi[a]) * .5f) / span, -.5f, .5f);
            const float order = worldfield::prepare(style, center[0], center[1], center[2], h).threshold;
            expect(std::isfinite(order), "invalid triangle order");
            entry.bins.push_back(
                static_cast<u8>(std::min(steps - 1, unsigned(std::clamp(order, 0.f, 1.f) * steps))));
        }
        plan.spans.emplace_back(std::move(entry));
    }
    plan.mesh = std::move(mesh);
    return plan;
}
Bytes stage_mesh(const Stages &s, unsigned phase) {
    expect(s.steps >= 12 && s.steps <= 24 && phase <= s.steps && (s.index_width == 2 || s.index_width == 4),
           "invalid prepared stage");
    Bytes result = s.mesh;
    if (phase == s.steps)
        return result;
    const auto width = s.index_width;
    for (const auto &span : s.spans) {
        expect(span.offset <= result.size() &&
                   span.bins.size() <= (result.size() - span.offset) / (3 * width),
               "invalid prepared span");
        size_t off = span.offset;
        for (u8 bin : span.bins) {
            if (bin >= phase) {
                // All corners now use one original skinned vertex, also after shape/cloth deformation.
                std::memcpy(result.data() + off + width, result.data() + off, width);
                std::memcpy(result.data() + off + 2 * width, result.data() + off, width);
            }
            off += 3 * width;
        }
    }
    return result;
}
} // namespace avm_geometry
