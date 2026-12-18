#include "RiseMesh.hpp"
#include <algorithm>
#include <cmath>
#include <cstring>
#include <stdexcept>

namespace avm_draw::rise {
namespace {
void check(bool yes, const char *reason) {
    if (!yes)
        throw std::runtime_error(reason);
}
struct Reader {
    const Bytes &bytes;
    template<class T> T at(size_t off) const {
        check(off <= bytes.size() && bytes.size() - off >= sizeof(T), "truncated Rise mesh");
        T result;
        memcpy(&result, bytes.data() + off, sizeof(T));
        return result;
    }
    size_t ptr(size_t off) const {
        auto p = at<uint64_t>(off);
        check(p && p < bytes.size(), "invalid Rise mesh pointer");
        return p;
    }
    std::string label(size_t off) const {
        auto p = reinterpret_cast<const char *>(bytes.data() + off);
        auto end = static_cast<const char *>(memchr(p, 0, std::min<size_t>(4096, bytes.size() - off)));
        check(end && end != p, "invalid Rise mesh material name");
        return {p, end};
    }
};
} // namespace

// Preserve original vertex numbering across every LOD and submesh. GPU draws
// use mesh material IDs, which need not follow the order of the MDF.
avm_wilds::DrawMesh parse(const Bytes &bytes) {
    const Reader f{bytes};
    const auto version = f.at<U>(4);
    check(f.at<U>(0) == 0x4853454d && (version == 21061800 || version == 21091000 || version == 21041600),
          "unsupported Rise mesh");
    const auto main = f.ptr(24), buffer = f.ptr(80), remap = f.ptr(96), names = f.ptr(120);
    const U lods = f.at<uint8_t>(main), count = f.at<uint8_t>(main + 1), labels = f.at<uint16_t>(18);
    const auto elements = f.ptr(buffer), vb = f.ptr(buffer + 8), ib = f.ptr(buffer + 16);
    const U vbSize = f.at<U>(buffer + 32), ibSize = f.at<U>(buffer + 36), streams = f.at<uint16_t>(buffer + 42);
    check(lods && lods <= 16 && count && count <= labels && labels <= (bytes.size() - names) / 8 &&
          vbSize && vbSize <= bytes.size() - vb && ibSize && ibSize <= bytes.size() - ib &&
          streams && streams <= 64, "invalid Rise mesh buffers");
    U pos = vbSize, normal = vbSize, end = vbSize;
    for (U i = 0; i < streams; ++i) {
        auto e = elements + 8 * i;
        auto kind = f.at<uint16_t>(e), stride = f.at<uint16_t>(e + 2);
        U offset = f.at<U>(e + 4);
        check(offset < vbSize, "invalid vertex stream");
        if (kind == 0) {
            check(stride == 12 && pos == vbSize, "unsupported bind positions");
            pos = offset;
        } else {
            end = std::min(end, offset);
            if (kind == 1 && stride == 8)
                normal = offset;
        }
    }
    check(pos == 0 && normal == end && normal < vbSize && normal >= 12 && normal % 12 == 0 &&
          normal / 12 * 8 <= vbSize - normal, "unsupported Rise skinning layout");
    auto width = f.at<uint8_t>(main + 6) ? 4u : 2u;
    avm_wilds::DrawMesh mesh{width};
    mesh.buffers.push_back({ibSize, Bytes(bytes.begin() + vb, bytes.begin() + vb + normal)});
    auto &out = mesh.buffers.front();
    out.vertexBytes = vbSize;
    out.positionBytes = normal;
    size_t remaining = 16u << 20;
    for (U level = 0; level < lods; ++level) {
        std::array<U, 256> draws{};
        auto lod = f.ptr(main + 64 + 8 * level);
        for (U g = 0; g < f.at<uint8_t>(lod); ++g) {
            auto group = f.ptr(lod + 16 + 8 * g);
            for (U j = 0; j < f.at<uint8_t>(group + 1); ++j) {
                auto sub = group + 16 + 24 * j;
                U id = f.at<uint8_t>(sub), n = f.at<U>(sub + 4), first = f.at<U>(sub + 8), base = f.at<U>(sub + 12);
                if (!n)
                    continue;
                check(id < count && f.at<uint8_t>(sub + 1) == 0 && f.at<uint8_t>(sub + 2) == 0 &&
                      !(n % 3) && n <= remaining && V(first) + n <= ibSize / width, "invalid Rise submesh");
                remaining -= n;
                auto label = f.at<uint16_t>(remap + 2 * id);
                check(label < labels, "invalid Rise material remap");
                auto name = f.label(f.ptr(names + 8 * label));
                auto [it, fresh] = mesh.slots.try_emplace(name);
                auto &slot = it->second;
                if (fresh)
                    slot = {id, {1e20f,1e20f,1e20f,-1e20f,-1e20f,-1e20f}, {0}};
                check(slot.material == id, "ambiguous Rise mesh name");
                out.maxDraws[id] = std::max(out.maxDraws[id], ++draws[id]);
                for (U i = 0; i < n; ++i) {
                    auto at = ib + V(first + i) * width;
                    V v = V(base) + (width == 4 ? f.at<U>(at) : f.at<uint16_t>(at));
                    check(v < normal / 12, "invalid Rise vertex");
                    for (U axis = 0; axis < 3; ++axis) {
                        auto p = f.at<float>(vb + 12 * v + 4 * axis);
                        check(std::isfinite(p) && std::abs(p) < 1e8f, "invalid bind position");
                        slot.bounds[axis] = std::min(slot.bounds[axis], p);
                        slot.bounds[axis+3] = std::max(slot.bounds[axis+3], p);
                    }
                }
            }
        }
    }
    check(!mesh.slots.empty(), "empty Rise mesh");
    return mesh;
}

Traffic traffic;

FileStamp stamp(const std::filesystem::path &path) noexcept {
    HANDLE file = CreateFileW(path.c_str(), FILE_READ_ATTRIBUTES,
        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr,
        OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (file == INVALID_HANDLE_VALUE)
        return {};
    BY_HANDLE_FILE_INFORMATION id{};
    FILE_BASIC_INFO times{};
    bool ok = GetFileInformationByHandle(file, &id) &&
              GetFileInformationByHandleEx(file, FileBasicInfo, &times, sizeof times);
    CloseHandle(file);
    if (!ok)
        return {};
    return {id.dwVolumeSerialNumber, (V(id.nFileIndexHigh) << 32) | id.nFileIndexLow,
            (V(id.nFileSizeHigh) << 32) | id.nFileSizeLow,
            V(times.LastWriteTime.QuadPart), V(times.ChangeTime.QuadPart)};
}

bool matches(const avm_wilds::DrawMesh &mesh, const State &s) noexcept {
    const auto &b = mesh.buffers.front();
    if (!s.ib.BufferLocation || s.ib.SizeInBytes != b.indexBytes ||
        s.ib.Format != (mesh.indexWidth == 2 ? DXGI_FORMAT_R16_UINT : DXGI_FORMAT_R32_UINT) ||
        !s.vb[0].BufferLocation || s.vb[0].StrideInBytes != 12 || !(s.key & 0xffffff))
        return false;
    auto &x = s.vb[0], &y = s.vb[1], &z = s.vb[2];
    auto follows = [](const auto &a, const auto &b, U step) {
        return a.BufferLocation && a.BufferLocation + step == b.BufferLocation &&
               a.SizeInBytes >= step && a.SizeInBytes - step == b.SizeInBytes;
    };
    auto size = b.positionBytes;
    // VS skinning uses the asset's streams. Compute skinning ping-pongs
    // current/previous positions followed by one set of packed normals.
    if (y.StrideInBytes == 8)
        return x.SizeInBytes == b.vertexBytes && follows(x, y, size);
    if (y.StrideInBytes != 12 || z.StrideInBytes != 8 || z.SizeInBytes != size / 12 * 8)
        return false;
    return (follows(x, y, size) && follows(y, z, size)) ||
           (follows(y, x, size) && follows(x, z, size));
}
} // namespace avm_draw::rise
