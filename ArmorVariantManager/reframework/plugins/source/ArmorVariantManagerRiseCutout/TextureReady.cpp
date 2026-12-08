#include "TextureReady.hpp"
#include <array>
#include <cstdint>
#include <cstring>
#include <string>
#include <string_view>
#include <windows.h>
extern "C" {
#include "lauxlib.h"
#include "lua.h"
}

namespace {
using View = std::string_view;

bool hex_field(View text, size_t limit) {
    if (text.empty() || text.size() > limit)
        return false;
    for (const char c : text)
        if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f')))
            return false;
    return true;
}

bool frame(View name, bool shared) {
    if (name == "order.tex")
        return true;
    const auto n = name.find('_');
    if (n == name.npos || name.size() != n + 7 || !name.ends_with(".tex"))
        return false;
    const auto kind = name.substr(0, n);
    if (kind != "edge" && kind != "deposit" && !(shared && (kind == "dye" || kind == "mask")))
        return false;
    const char a = name[n + 1], b = name[n + 2];
    if (a < '0' || a > '3' || b < '0' || b > '9')
        return false;
    const int i = 10 * (a - '0') + (b - '0');
    return shared ? i <= 32 : (i >= 1 && i <= 31);
}

bool own_texture(View raw, std::string &logical) {
    if (raw.size() > 192)
        return false;
    logical.assign(raw);
    for (char &c : logical) {
        if (c >= 'A' && c <= 'Z')
            c = char(c - 'A' + 'a');
        if (c == '\\')
            c = '/';
    }
    View path = logical;
    if (!path.starts_with("armorvariantmanager/rise/"))
        return false;
    path.remove_prefix(sizeof("armorvariantmanager/rise/") - 1);
    if (path.starts_with("cutouts/v2_")) {
        path.remove_prefix(sizeof("cutouts/v2_") - 1);
        const auto cut = path.find('_');
        return cut != path.npos && path.size() == cut + 13 && path.ends_with(".tex") &&
               hex_field(path.substr(0, cut), 16) && hex_field(path.substr(cut + 1, 8), 8);
    }
    const bool baked = path.starts_with("dissolve/");
    const bool generated = path.starts_with("sharedcache/g1_");
    const bool shared = baked || generated;
    if (!shared && !path.starts_with("surfacecache/s2_"))
        return false;
    path.remove_prefix(baked ? sizeof("dissolve/") - 1 : generated ? sizeof("sharedcache/g1_") - 1
                                                               : sizeof("surfacecache/s2_") - 1);
    const auto slash = path.find('/');
    if (slash == path.npos)
        return false;
    const auto group = path.substr(0, slash);
    if (shared ? !(group == "amber" || group == "silver" || group == "ink") : !hex_field(group, 16))
        return false;
    return frame(path.substr(slash + 1), shared);
}

// Resource readiness is absent from Rise's public TDB. This adapter implements
// only the Steam 16.0.2.0 phase contract verified by MHRS-Files-HotReload
// (docs/material-reload.md). All texture acquisition and reference counting
// go through REFramework's Lua SDK. No cache edits, parked keys or hot-reload
// transactions are involved.
uintptr_t phase_function() {
    wchar_t name[MAX_PATH]{};
    if (!GetModuleFileNameW(nullptr, name, MAX_PATH))
        return 0;
    const auto leaf = wcsrchr(name, L'\\');
    if (!leaf || _wcsicmp(leaf + 1, L"MonsterHunterRise.exe"))
        return 0;
    const auto base = reinterpret_cast<uintptr_t>(GetModuleHandleW(nullptr));
    const auto *dos = reinterpret_cast<const IMAGE_DOS_HEADER *>(base);
    const auto *nt = reinterpret_cast<const IMAGE_NT_HEADERS64 *>(base + dos->e_lfanew);
    if (nt->Signature != IMAGE_NT_SIGNATURE || nt->FileHeader.TimeDateStamp != 0x64ad4459 ||
        nt->OptionalHeader.SizeOfImage != 0x12e9d000)
        return 0;
    constexpr std::array<unsigned char, 9> acquire = {0x40, 0x53, 0x57, 0x41, 0x55, 0x48, 0x83, 0xec, 0x50};
    constexpr std::array<unsigned char, 10> release = {0x48, 0x8b, 0xd1, 0x48, 0x8b,
                                                       0x0d, 0x56, 0x3c, 0x4b, 0x0b};
    if (std::memcmp(reinterpret_cast<const void *>(base + 0x416ef40), acquire.data(), acquire.size()) ||
        std::memcmp(reinterpret_cast<const void *>(base + 0x416d9d0), release.data(), release.size()))
        return 0;
    MEMORY_BASIC_INFORMATION memory{};
    const auto address = base + 0x416db60;
    if (!VirtualQuery(reinterpret_cast<const void *>(address), &memory, sizeof(memory)) ||
        memory.AllocationBase != reinterpret_cast<void *>(base) || memory.State != MEM_COMMIT ||
        !(memory.Protect & (PAGE_EXECUTE_READ | PAGE_EXECUTE_READWRITE | PAGE_EXECUTE_WRITECOPY)))
        return 0;
    return address;
}

enum class Outcome { ready, pending, unavailable };

using Resource = unsigned char*;
template <typename T> T field(Resource base, size_t offset) {
    return *reinterpret_cast<const T*>(base + offset);
}
Outcome finish(Resource resource, uintptr_t function) {
    if (!resource || !resource[0x38])
        return Outcome::pending;
    if (resource[0x38] != 1 || resource[0x39] > 1)
        return Outcome::unavailable;
    if (!resource[0x39])
        reinterpret_cast<bool (*)(void*)>(function)(resource);
    return resource[0x39] == 1 ? Outcome::ready : Outcome::pending;
}
// Verified Rise 16.0.2.0 MeshMaterialResource layout. Complete child GPU
// resources before finalizing the parent, as in the game's normal mesh setter.
Outcome finish_material(Resource parent, uintptr_t function) {
    if (!parent[0x38])
        return Outcome::pending;
    if (parent[0x38] != 1)
        return Outcome::unavailable;
    auto data = field<Resource>(parent, 0x50), materials = field<Resource>(parent, 0x58);
    if (!data || !materials)
        return Outcome::pending;
    const auto count = field<uint16_t>(data, 6);
    if (field<uint32_t>(data, 0) != 0x0046444d || !count || count > 256)
        return Outcome::unavailable;
    for (unsigned i = 0; i < count; ++i) {
        auto slot = materials + i * 0x110, header = data + 16 + i * 80;
        if (field<Resource>(slot, 0x30) != header)
            return Outcome::unavailable;
        const auto master = finish(field<Resource>(slot, 0x38), function);
        if (master != Outcome::ready)
            return master;
        const auto textures = field<Resource>(slot, 0x40);
        const auto n = field<uint32_t>(slot, 0x48);
        if (n > 1024 || n != field<uint32_t>(header, 20))
            return Outcome::unavailable;
        if (n && !textures)
            return Outcome::pending;
        for (unsigned j = 0; j < n; ++j) {
            const auto image = finish(field<Resource>(textures, 16 * j + 8), function);
            if (image != Outcome::ready)
                return image;
        }
    }
    return finish(parent, function);
}

Outcome check_phase(uintptr_t address, uintptr_t function, const wchar_t *path, int length, bool material) {
    // The SDK supplies a counted REResource created by its own typed path
    // request. No caller-provided userdata or raw addresses are accepted.
    __try {
        auto *resource = reinterpret_cast<unsigned char *>(address);
        const auto name = *reinterpret_cast<const wchar_t *const *>(resource + 8);
        if (!name || wcsnlen_s(name, size_t(length) + 1) != size_t(length) ||
            CompareStringOrdinal(name, length, path, length, TRUE) != CSTR_EQUAL)
            return Outcome::unavailable;
        return material ? finish_material(resource, function) : finish(resource, function);
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return Outcome::unavailable;
    }
}

int status(lua_State *L, Outcome value, const char *reason = nullptr) {
    lua_pushboolean(L, value == Outcome::ready);
    lua_pushstring(L, value == Outcome::ready     ? "ready"
                      : value == Outcome::pending ? "pending"
                                                  : "unavailable");
    if (!reason)
        return 2;
    lua_pushstring(L, reason);
    return 3;
}
} // namespace

enum class ResourceKind { texture, material, mesh };
static int ready_resource(lua_State *L, ResourceKind kind) {
    size_t n;
    const char *raw = luaL_checklstring(L, 1, &n);
    std::string logical;
    const bool material = kind == ResourceKind::material;
    if (kind != ResourceKind::texture) {
        constexpr View direct = "armorvariantmanager/rise/directcache/d1_";
        constexpr View geometry = "armorvariantmanager/rise/stagecache/g2_";
        if (n > 192)
            return status(L, Outcome::unavailable, "invalid private model path");
        logical.assign(raw, n);
        for (auto& c : logical) {
            if (c >= 'A' && c <= 'Z') c += 'a' - 'A';
            if (c == '\\') c = '/';
        }
        const auto prefix = material ? direct : geometry;
        const View suffix = material ? ".mdf2" : ".mesh";
        if (!logical.starts_with(prefix) || logical.size() != prefix.size()+64+suffix.size() || !logical.ends_with(suffix) ||
            !hex_field(View(logical).substr(prefix.size(), 64), 64))
            return status(L, Outcome::unavailable, material ? "invalid private MDF path" : "invalid private mesh path");
    } else if (!own_texture(View(raw, n), logical))
        return status(L, Outcome::unavailable, "texture is outside AVM's generated paths");
    static const uintptr_t function = phase_function();
    if (!function)
        return status(L, Outcome::unavailable, "unsupported Rise resource initialization build");
    const std::wstring wide(logical.begin(), logical.end());
    lua_getglobal(L, "sdk");
    if (!lua_istable(L, -1))
        return status(L, Outcome::unavailable, "REFramework SDK unavailable");
    lua_getfield(L, -1, "create_resource");
    lua_pushstring(L, material ? "via.render.MeshMaterialResource" :
                      kind == ResourceKind::mesh ? "via.render.MeshResource" : "via.render.TextureResource");
    // Match the caller's spelling on its original path request.
    lua_pushlstring(L, raw, n);
    if (lua_pcall(L, 2, 1, 0) || !lua_isuserdata(L, -1))
        return status(L, Outcome::unavailable, "SDK resource acquisition failed");
    const int res = lua_gettop(L);
    lua_getfield(L, res, "get_address");
    lua_pushvalue(L, res);
    uintptr_t address{};
    if (!lua_pcall(L, 1, 1, 0) && lua_isinteger(L, -1))
        address = static_cast<uintptr_t>(lua_tointeger(L, -1));
    lua_pop(L, 1);
    const auto value =
        address ? check_phase(address, function, wide.c_str(), int(wide.size()), material) : Outcome::unavailable;
    lua_getfield(L, res, "release");
    lua_pushvalue(L, res);
    if (lua_pcall(L, 1, 0, 0))
        return status(L, Outcome::unavailable, "SDK resource reference release failed");
    return status(L, value,
                  value == Outcome::unavailable ? "resource identity or phase state changed" : nullptr);
}

int ready_texture(lua_State* L) { return ready_resource(L, ResourceKind::texture); }
int ready_material(lua_State* L) { return ready_resource(L, ResourceKind::material); }
int ready_mesh(lua_State* L) { return ready_resource(L, ResourceKind::mesh); }
