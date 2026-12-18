#include "Draw/DrawMesh.hpp"
#include <algorithm>
#include <cmath>
#include <cstring>
#include <limits>
#include <map>
#include <set>
#include <stdexcept>
#include <string_view>
#include <tuple>

namespace avm_wilds {
namespace {
using U8 = std::uint8_t;
using U16 = std::uint16_t;
using U32 = std::uint32_t;
using U64 = std::uint64_t;
void check(bool b, const char *why) {
    if (!b)
        throw std::runtime_error(why);
}
template <class T> T read(const Bytes &b, size_t p) {
    check(p <= b.size() && sizeof(T) <= b.size() - p, "Wilds mesh field out of range");
    T v;
    std::memcpy(&v, b.data() + p, sizeof(v));
    return v;
}
size_t ptr(const Bytes &b, size_t p) {
    U64 at = read<U64>(b, p);
    check(at && at < b.size(), "missing Wilds mesh table");
    return size_t(at);
}
void header(const Bytes &b) {
    check(read<U32>(b, 0) == 0x4853454d && read<U32>(b, 4) == 240704828 && read<U32>(b, 8) == b.size(),
          "unsupported Wilds mesh.241111606");
}
struct Attribute {
    size_t offset{}, size{};
    U16 stride{};
};
struct Buffer {
    size_t vb{}, ib{}, indices{};
    Attribute pos;
    Buffer(const Bytes &mesh, const Bytes &bytes, size_t vertex, size_t vsize, size_t total, size_t elems,
           unsigned count) {
        check(vsize <= total && vertex <= bytes.size() && total <= bytes.size() - vertex && count &&
                  count <= 64,
              "invalid Wilds vertex/index buffer");
        vb = vertex;
        ib = vertex + vsize;
        indices = total - vsize;
        for (unsigned i = 0; i < count; ++i) {
            auto rec = elems + 8 * i;
            unsigned type = read<U16>(mesh, rec);
            size_t start = read<U32>(mesh, rec + 4), end = vsize;
            check(start <= vsize, "invalid Wilds attribute offset");
            for (unsigned j = 0; j < count; ++j) {
                auto next = read<U32>(mesh, elems + 8 * j + 4);
                if (next > start)
                    end = std::min<size_t>(end, next);
            }
            if (type == 0) {
                check(!pos.stride, "duplicate Wilds position attribute");
                pos = {start, end - start, read<U16>(mesh, rec + 2)};
            }
        }
        check(pos.stride == 12, "unsupported Wilds bind position format");
    }
};
struct Draw {
    unsigned buffer, lod;
    size_t offset, count;
    U32 base;
    unsigned material;
};
struct Reader {
    const Bytes &mesh;
    const Bytes &stream;
    std::vector<Buffer> buffers;
    std::vector<Draw> draws;
    unsigned width{}, best{};
    Reader(const Bytes &mesh_, const Bytes &stream_)
        : mesh(mesh_), stream(stream_) {
        header(mesh);
        const auto main = ptr(mesh, 48), buf = ptr(mesh, 88);
        const unsigned nm = read<U8>(mesh, main + 1);
        auto w = read<U8>(mesh, main + 6);
        check(w <= 1, "invalid Wilds index width");
        width = w ? 4 : 2;
        const U16 elements = read<U16>(mesh, buf + 34), main_elements = read<U16>(mesh, buf + 32);
        buffers.emplace_back(mesh, mesh, ptr(mesh, buf + 8), read<U32>(mesh, buf + 28),
                             read<U32>(mesh, buf + 36), ptr(mesh, buf), elements);
        const auto si = read<U64>(mesh, 160);
        unsigned chunks = si ? read<U32>(mesh, si) : 0;
        check(chunks <= 32, "unsupported streaming chunk count");
        if (chunks) {
            const auto entries = ptr(mesh, si + 8);
            const auto attrs = ptr(mesh, buf + 64);
            for (unsigned i = 0; i < chunks; ++i) {
                auto h = buf + 80 + 64 * i;
                size_t start = read<U32>(mesh, entries + 8 * i),
                       capacity = read<U32>(mesh, entries + 8 * i + 4);
                size_t total = read<U32>(mesh, h + 20);
                check(total <= capacity, "invalid streamed geometry extent");
                const size_t stride = (8u * main_elements + 15) & ~size_t(15);
                buffers.emplace_back(mesh, stream, start, read<U32>(mesh, h + 12), total, attrs + i * stride,
                                     main_elements);
            }
        }
        unsigned lods = read<U8>(mesh, main);
        best = lods;
        check(lods && lods <= 32, "invalid Wilds LOD count");
        const auto lodTable = ptr(mesh, main + 56);
        std::set<size_t> seen;
        for (unsigned l = 0; l < lods; ++l) {
            auto lod = ptr(mesh, lodTable + 8 * l);
            if (!seen.insert(lod).second)
                continue;
            auto groups = ptr(mesh, lod + 8);
            for (unsigned g = 0; g < read<U8>(mesh, lod); ++g) {
                auto group = ptr(mesh, groups + 8 * g);
                for (unsigned j = 0; j < read<U8>(mesh, group + 1); ++j) {
                    auto d = group + 16 + 32 * j;
                    auto count = read<U32>(mesh, d + 8), first = read<U32>(mesh, d + 12);
                    if (!count)
                        continue;
                    auto buffer = read<U8>(mesh, d + 2), material = read<U8>(mesh, d);
                    check(buffer < buffers.size() && material < nm, "invalid stream/material reference");
                    auto &b = buffers[buffer];
                    check((U64(first) + count) * width <= b.indices, "Wilds triangle indices outside buffer");
                        check(read<U8>(mesh, d + 1) == 0 && count % 3 == 0, "unsupported Wilds primitive");
                        best = std::min(best, l);
                    draws.push_back(
                        {buffer, l, b.ib + size_t(first) * width, count, read<U32>(mesh, d + 16), material});
                }
            }
        }
        check(best < lods, "empty Wilds material geometry");
    }
    std::array<float,3> position(const Draw &d, size_t index) const {
        auto &b = buffers[d.buffer];
        auto &bytes = d.buffer ? stream : mesh;
        auto off = d.offset + index * width;
        size_t v = size_t(d.base) + (width == 4 ? read<U32>(bytes, off) : read<U16>(bytes, off));
        check(v < b.pos.size / 12, "vertex outside Wilds position stream");
        auto p = b.vb + b.pos.offset + 12 * v;
        std::array<float,3> xyz{read<float>(bytes,p),read<float>(bytes,p+4),read<float>(bytes,p+8)};
        for(auto v:xyz)check(std::isfinite(v),"nonfinite Wilds position");
        return xyz;
    }
};
} // namespace
// Use the same checked mesh reader for the input assembler. Preserve every
// stream's vertex numbering, including unused vertices and LOD offsets.
DrawMesh read_draw_mesh(const Bytes &mesh, const Bytes &stream) {
    Reader r(mesh, stream);
    DrawMesh out{r.width};
    const auto remap = ptr(mesh, 128), names = ptr(mesh, 152);
    const auto nm = read<U8>(mesh, ptr(mesh, 48) + 1);
    const unsigned nn = read<U16>(mesh, 20);
    check(nm && nm <= nn && nn <= (mesh.size() - names) / 8, "invalid draw materials");
    for (size_t i = 0; i < r.buffers.size(); ++i) {
        const auto &b = r.buffers[i];
        const auto &bytes = i ? stream : mesh;
        auto start = bytes.begin() + b.vb + b.pos.offset;
        // D3D12 uses the padded stream allocation. The mesh reader must still
        // bounds-check indices against the unpadded payload above.
        const auto aligned = (b.indices + 15) & ~size_t(15);
        check(aligned <= UINT32_MAX, "oversized draw index buffer");
        out.buffers.push_back({unsigned(aligned), Bytes(start, start + b.pos.size)});
    }
    std::map<std::array<unsigned, 3>, unsigned> counts;
    for (const auto &d : r.draws) {
        auto &limit = out.buffers[d.buffer].maxDraws[d.material];
        limit = std::max(limit, ++counts[{d.buffer, d.material, d.lod}]);
        auto index = read<U16>(mesh, remap + 2 * d.material);
        check(index < nn, "invalid draw remap");
        auto pos = ptr(mesh, names + 8 * index);
        auto name = reinterpret_cast<const char *>(mesh.data() + pos);
        check(*name && std::memchr(name, 0, mesh.size() - pos), "invalid draw name");
        auto [it, fresh] = out.slots.try_emplace(name);
        auto &slot = it->second;
        if (fresh) {
            slot.material = d.material;
            slot.bounds = {1e20f,1e20f,1e20f,-1e20f,-1e20f,-1e20f};
        }
        check(slot.material == d.material, "ambiguous mesh name");
        if (std::find(slot.buffers.begin(), slot.buffers.end(), d.buffer) == slot.buffers.end())
            slot.buffers.push_back(d.buffer);
        for (size_t t = 0; t < d.count; ++t) {
            const auto xyz = r.position(d, t);
            for (int k = 0; k < 3; ++k) {
                slot.bounds[k] = std::min(slot.bounds[k], xyz[k]);
                slot.bounds[k + 3] = std::max(slot.bounds[k + 3], xyz[k]);
            }
        }
    }
    return out;
}

bool needs_streaming(const Bytes &b) {
    header(b);
    auto at = read<U64>(b, 160);
    return at && read<U32>(b, at) != 0;
}

} // namespace avm_wilds
