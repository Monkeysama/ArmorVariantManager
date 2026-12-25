#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <array>
#include <new>
#include <filesystem>
#include <cstdint>
#include <cstring>
#include <string_view>
#include "reframework/API.h"
extern "C" {
#include "lua.h"
#include "lauxlib.h"
}

extern "C" IMAGE_DOS_HEADER __ImageBase;

namespace {
static_assert(sizeof(void*) == 8 && std::string_view(LUA_RELEASE) == "Lua 5.4.3");
const REFrameworkSDKData* api;
using Method = REFrameworkMethodHandle;
using Object = REFrameworkManagedObjectHandle;

// The plugin statically links Lua. Do not attach its C API to a different host build.
bool compatible(HMODULE host) {
    if (!host) return false;
    const auto* base = reinterpret_cast<const char*>(host);
    const auto* dos = reinterpret_cast<const IMAGE_DOS_HEADER*>(base);
    const auto* pe = reinterpret_cast<const IMAGE_NT_HEADERS*>(base + dos->e_lfanew);
    const char* end = base + pe->OptionalHeader.SizeOfImage;
    for (auto p = base; p < end;) {
        MEMORY_BASIC_INFORMATION info{};
        if (!VirtualQuery(p, &info, sizeof(info))) return false;
        auto next = static_cast<const char*>(info.BaseAddress) + info.RegionSize;
        if (next > end) next = end;
        if (info.State == MEM_COMMIT && !(info.Protect & (PAGE_GUARD | PAGE_NOACCESS)) &&
            (info.Protect & (PAGE_READONLY | PAGE_READWRITE | PAGE_EXECUTE_READ | PAGE_EXECUTE_READWRITE |
                             PAGE_WRITECOPY | PAGE_EXECUTE_WRITECOPY))) {
            if (std::string_view(p, next - p).find("$LuaVersion: " LUA_RELEASE " ") != std::string_view::npos)
                return true;
        }
        p = next;
    }
    return false;
}

Method method(const char* type, const char* name) {
    return api->tdb->find_method(api->functions->get_tdb(), type, name);
}
struct Result {
    union { unsigned char data[128]; void* ptr; int32_t number; unsigned char flag; };
    bool exception;
};
static_assert(offsetof(Result, exception) == 128);

struct Reader {
    const char* error = nullptr;
    Result call(Method m, void* self, void* arg = nullptr, bool hasArg = false) {
        Result r{};
        if (error) return r;
        if (!m || !self) error = "missing method or receiver";
        else if (api->method->invoke(m, self, hasArg ? &arg : nullptr, hasArg ? sizeof(arg) : 0,
                                    &r, sizeof(r)) != REFRAMEWORK_ERROR_NONE || r.exception)
            error = "SDK invocation failed";
        if (error) return {};
        return r;
    }
    void* object(Method m, void* self, void* arg = nullptr, bool hasArg = false) {
        auto p = call(m, self, arg, hasArg).ptr;
        if (p && !api->managed_object->is_managed_object(p)) {
            error = "invalid managed result";
            return nullptr;
        }
        return p;
    }
    std::wstring_view text(void* value) {
        if (!value || api->managed_object->get_vm_obj_type(static_cast<Object>(value)) != REFRAMEWORK_VM_OBJ_TYPE_STRING) {
            error = "invalid string";
            return {};
        }
        // REFramework x64 System.String, length in UTF-16 code units.
        auto bytes = static_cast<const char*>(value);
        int32_t size;
        std::memcpy(&size, bytes + 16, sizeof(size));
        if (size < 0 || size > 4096) { error = "unexpected string length"; return {}; }
        return {reinterpret_cast<const wchar_t*>(bytes + 20), static_cast<size_t>(size)};
    }
};
int failed(lua_State* L, const char* reason) {
    lua_pushnil(L);
    lua_pushstring(L, reason ? reason : "unavailable");
    return 2;
}
struct Common {
    Method owner = method("via.Component", "get_GameObject");
    Method valid = method("via.GameObject", "get_Valid");
    Method ready = method("via.render.Mesh", "get_MeshReady");
    Method resource = method("via.render.Mesh", "getMesh");
    Method path = method("via.ResourceHolder", "get_ResourcePath");
};
struct Player : Common {
    Method info = method("app.PlayerManager", "getControllingPlayer");
    Method validInfo = method("app.cPlayerManageInfo", "get_CharacterValid");
    Method entity = method("app.cPlayerManageInfo", "get_CharacterEntity");
    Method supporter = method("app.cPlayerCharacterEntity", "get_GameObjectSupporter");
    Method part = method("app.cPlayerGameObjectSupporter",
        "getGameObjectData(app.cPlayerGameObjectSupporter.PLAYER_GAME_OBJECT)");
    Method setting = method("app.cPlayerGameObjectSupporter.cGameObjectData", "get_MeshSetting");
    Method mesh = method("ace.MeshSettingCore", "get_Mesh");
    Method materials = method("via.render.Mesh", "get_MaterialNum");
};

// Only compare numeric identities. Never dereference a value from a previous frame.
// The snapshot belongs to this Lua closure, including across independent Lua states.
struct Slot {
    uintptr_t mesh, owner;
    int id;
    char path[512];
    bool operator==(const Slot&) const = default;
};
using Snapshot = std::array<Slot, 9>;
int player(lua_State* L) {
    auto& previous = *static_cast<Snapshot*>(lua_touserdata(L, lua_upvalueindex(1)));
    if (!lua_istable(L, 1) || lua_rawlen(L, 1) != previous.size()) return failed(L, "expected nine slots");
    static const Player m;
    Reader read;
    auto manager = api->functions->get_managed_singleton("app.PlayerManager");
    void* info = read.object(m.info, manager);
    if (!info || !read.call(m.validInfo, info).flag) return failed(L, "player not ready");
    auto owner = read.object(m.supporter, read.object(m.entity, info));
    if (!owner) return failed(L, read.error);
    // Optional output for the current frame. A failed count must never invalidate
    // a good player binding or publish a partially updated layout to Lua.
    bool counts = m.materials && lua_istable(L, 3) && !lua_toboolean(L, 2);
    std::array<int, 9> sizes{};
    Snapshot current{};
    for (size_t i = 0; i < current.size(); ++i) {
        lua_rawgeti(L, 1, i + 1);
        auto id = lua_tointeger(L, -1);
        bool valid = lua_isinteger(L, -1) && id >= 0 && id < 256;
        lua_pop(L, 1);
        if (!valid) return failed(L, "invalid slot");
        auto& part = current[i];
        part.id = static_cast<int>(id);
        auto data = read.object(m.part, owner, reinterpret_cast<void*>(id), true);
        if (read.error) return failed(L, read.error);
        if (!data) continue;
        auto setting = read.object(m.setting, data);
        if (read.error) return failed(L, read.error);
        if (!setting) continue;
        auto mesh = read.object(m.mesh, setting);
        if (read.error) return failed(L, read.error);
        if (!mesh) continue;
        auto go = read.object(m.owner, mesh);
        if (!go || !read.call(m.valid, go).flag || !read.call(m.ready, mesh).flag)
            return failed(L, "part not ready");
        auto path = read.text(read.object(m.path, read.object(m.resource, mesh)));
        if (path.empty() || path.size() >= sizeof(part.path)) return failed(L, "unsupported resource path");
        for (size_t k = 0; k < path.size(); ++k) {
            wchar_t c = path[k];
            if (!c || c > 127) return failed(L, "non-ASCII resource path");
            part.path[k] = static_cast<char>(c == L'\\' ? L'/' : c >= L'A' && c <= L'Z' ? c + 32 : c);
        }
        part.mesh = reinterpret_cast<uintptr_t>(mesh);
        part.owner = reinterpret_cast<uintptr_t>(go);
        if (counts) {
            Reader query;
            sizes[i] = query.call(m.materials, mesh).number;
            if (query.error || sizes[i] < 0) counts = false;
        }
    }
    if (!current[0].mesh) return failed(L, "no body");
    if (!lua_toboolean(L, 2) && current == previous) {
        lua_pushboolean(L, 1);
        if (!counts) return 1;
        for (size_t i = 0; i < current.size(); ++i) {
            if (current[i].mesh) lua_pushinteger(L, sizes[i]);
            else lua_pushnil(L);
            lua_rawseti(L, 3, i + 1);
        }
        lua_pushvalue(L, 3);
        return 2;
    }
    previous = current;
    lua_createtable(L, static_cast<int>(current.size()), 0);
    for (size_t i = 0; i < current.size(); ++i) {
        if (!current[i].mesh) continue;
        lua_pushstring(L, current[i].path);
        lua_rawseti(L, -2, i + 1);
    }
    return 1;
}

// Walk the same two levels as Targets.children. A possible loose-file node is
// deliberately over-inclusive. Lua decides whether an unfamiliar mesh is relevant.
struct Tree : Common {
    Method info = method("app.PlayerManager", "getControllingPlayer");
    Method object = method("app.cPlayerManageInfo", "get_Object");
    Method transform = method("via.GameObject", "get_Transform");
    Method child = method("via.Transform", "get_Child");
    Method next = method("via.Transform", "get_Next");
    Method name = method("via.GameObject", "get_Name");
    Method component = method("via.GameObject", "getComponent(System.Type)");
};

bool candidate(lua_State* L, std::wstring_view name) {
    if (name.size() >= 6 && (name[0] == L'c' || name[0] == L'C') &&
        (name[1] == L'h' || name[1] == L'H') && name.substr(2, 4) == L"001_") return true;
    // The slot keys passed by Targets.lua are short ASCII strings.
    char key[32];
    if (name.empty() || name.size() > sizeof(key)) return false;
    for (size_t i = 0; i < name.size(); ++i) {
        if (name[i] > 127) return false;
        key[i] = static_cast<char>(name[i]);
    }
    lua_pushlstring(L, key, name.size());
    bool found = lua_rawget(L, 1) != LUA_TNIL;
    lua_pop(L, 1);
    return found;
}

int tree(lua_State* L) {
    const auto& slots = *static_cast<const Snapshot*>(lua_touserdata(L, lua_upvalueindex(1)));
    if (!lua_istable(L, 1) || !slots[0].mesh) return failed(L, "missing player snapshot");
    static const Tree m;
    Reader read;
    auto info = read.object(m.info, api->functions->get_managed_singleton("app.PlayerManager"));
    auto go = read.object(m.object, info);
    if (!read.call(m.valid, go).flag) return failed(L, "missing player object");
    auto root = read.object(m.transform, go);
    auto meshType = api->functions->typeof_("via.render.Mesh");
    if (!root || !meshType) return failed(L, "missing player transform or mesh type");
    unsigned visited = 0;
    auto walk = [&](auto& self, void* parent, bool nested) -> bool {
        for (auto tr = read.object(m.child, parent); tr; tr = read.object(m.next, tr)) {
            if (++visited > 512) {
                read.error = "unexpected player hierarchy";
                return false;
            }
            auto node = read.object(m.owner, tr);
            if (!node || !read.call(m.valid, node).flag) continue;
            if (!candidate(L, read.text(read.object(m.name, node)))) continue;
            auto mesh = read.object(m.component, node, meshType, true);
            if (mesh) {
                bool known = false;
                for (const auto& slot : slots) {
                    if (slot.mesh == reinterpret_cast<uintptr_t>(mesh)) { known = true; break; }
                }
                if (!known && read.call(m.ready, mesh).flag) return false;
            }
            if (!nested && !self(self, tr, true)) return false;
        }
        return !read.error;
    };
    bool unchanged = walk(walk, root, false);
    if (read.error) return failed(L, read.error);
    lua_pushboolean(L, unchanged);
    return 1;
}

struct Scene : Common {
    Method current = method("via.SceneManager", "get_CurrentScene");
    Method find = method("via.Scene", "findComponents(System.Type)");
    Method named = method("via.Scene", "findGameObject(System.String)");
    Method reference = method("via.Scene", "createRefId(via.GameObject)");
    Method byId = method("via.Scene", "findGameObject(System.Guid)");
    Method count = method("System.Array", "get_Length");
    Method item = method("System.Array", "GetValue(System.Int32)");
    Method name = method("via.GameObject", "get_Name");
    Method transform = method("via.GameObject", "get_Transform");
    Method parent = method("via.Transform", "get_Parent");
    Method component = method("via.GameObject", "getComponent(System.Type)");
};

// The Guid is a 16-byte value type. Only expose it after a round trip to the
// exact instance. Some transient actors have no scene reference at all.
bool pushGuid(lua_State* L, const Scene& m, void* scene, void* go) {
    if (!m.reference || !m.byId) return false;
    Reader probe;
    auto id = probe.call(m.reference, scene, go, true);
    constexpr unsigned char empty[16]{};
    if (probe.error || !std::memcmp(id.data, empty, sizeof(empty))) return false;
    if (probe.object(m.byId, scene, id.data, true) != go) return false;
    lua_pushlstring(L, reinterpret_cast<const char*>(id.data), sizeof(empty));
    lua_setfield(L, -2, "guid");
    return true;
}

// Keep roots() for older adapters. locate() returns frame-local descriptors.
// No object address or SDK handle leaves this call.
int enumerate(lua_State* L, bool descriptors) {
    static const Scene m;
    const bool motion = lua_toboolean(L, 1) != 0;
    Reader read;
    auto manager = api->functions->get_native_singleton("via.SceneManager");
    auto scene = read.call(m.current, manager).ptr;
    auto type = api->functions->typeof_(motion ? "via.motion.Motion" : "app.CharacterTimelineEventActorPlayer");
    auto meshType = motion ? api->functions->typeof_("via.render.Mesh") : nullptr;
    if (!scene || !type || (motion && !meshType)) return failed(L, "scene unavailable");
    auto array = read.object(m.find, scene, type, true);
    if (!array || api->managed_object->get_vm_obj_type(static_cast<Object>(array)) != REFRAMEWORK_VM_OBJ_TYPE_ARRAY)
        return failed(L, "invalid component array");
    auto count = read.call(m.count, array).number;
    if (read.error || count < 0 || count > 2048) return failed(L, "unbounded component list");
    std::array<void*, 32> seen{};
    size_t n = 0;
    lua_newtable(L);
    for (int32_t i = 0; i < count; ++i) {
        auto component = read.object(m.item, array, reinterpret_cast<void*>(static_cast<uintptr_t>(i)), true);
        if (read.error) return failed(L, read.error);
        if (!component) continue;
        auto go = read.object(m.owner, component);
        if (read.error) return failed(L, read.error);
        if (!go || !read.call(m.valid, go).flag) continue;
        char resource[2048];
        int resourceBytes = 0;
        if (motion) {
            auto name = read.text(read.object(m.name, go));
            if (read.error) return failed(L, read.error);
            if (!name.starts_with(L"ch001_") && name != L"Body" && name != L"Head" &&
                name != L"OniBody" && name != L"OniHead") continue;
            auto mesh = read.object(m.component, go, meshType, true);
            if (read.error) return failed(L, read.error);
            if (!mesh || !read.call(m.ready, mesh).flag) continue;
            auto path = read.text(read.object(m.path, read.object(m.resource, mesh)));
            if (read.error) return failed(L, read.error);
            if (path.find(L"ch001_") == path.npos && path.find(L"CH001_") == path.npos) {
                return failed(L, "custom mesh needs Lua resource matching");
            }
            if (descriptors) {
                resourceBytes = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, path.data(),
                    static_cast<int>(path.size()), resource, sizeof(resource), nullptr, nullptr);
                if (!resourceBytes) return failed(L, "invalid Motion path");
            }
            auto parent = read.object(m.parent, read.object(m.transform, go));
            if (read.error) return failed(L, read.error);
            if (!parent) continue;
            go = read.object(m.owner, parent);
            if (!go || !read.call(m.valid, go).flag) return failed(L, "invalid parent");
        }
        bool duplicate = false;
        for (size_t j = 0; j < n; ++j) if (seen[j] == go) duplicate = true;
        if (duplicate) continue;
        if (n == seen.size()) return failed(L, "too many roots");
        auto key = read.object(m.name, go);
        auto name = read.text(key);
        if (read.error) return failed(L, read.error);
        char utf8[1024];
        auto bytes = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, name.data(), static_cast<int>(name.size()),
                                        utf8, sizeof(utf8), nullptr, nullptr);
        if ((!bytes && !name.empty()) || std::memchr(utf8, 0, bytes)) return failed(L, "invalid root name");
        seen[n++] = go;
        if (descriptors) {
            lua_createtable(L, 0, 5);
            lua_pushlstring(L, utf8, bytes);
            lua_setfield(L, -2, "name");
            lua_pushinteger(L, i);
            lua_setfield(L, -2, "index");
            lua_pushinteger(L, count);
            lua_setfield(L, -2, "count");
            if (motion) {
                lua_pushlstring(L, resource, resourceBytes);
                lua_setfield(L, -2, "path");
            }
            if (!pushGuid(L, m, scene, go) && bytes) {
                Reader probe;
                lua_pushboolean(L, probe.object(m.named, scene, key, true) == go);
                lua_setfield(L, -2, "named");
            }
        } else {
            if (!bytes || read.object(m.named, scene, key, true) != go) return failed(L, "ambiguous root");
            lua_pushlstring(L, utf8, bytes);
        }
        lua_rawseti(L, -2, n);
    }
    if (read.error) return failed(L, read.error);
    return 1;
}

int roots(lua_State* L) { return enumerate(L, false); }
int locate(lua_State* L) { return enumerate(L, true); }

// PluginLoader and json.load_file use the same REFramework persistent root,
// including installations redirected to AppData. Never accept a path from Lua.
int presetFiles(lua_State* L) {
    namespace fs = std::filesystem;
    wchar_t path[1024];
    const auto length = GetModuleFileNameW(reinterpret_cast<HMODULE>(&__ImageBase), path, 1024);
    if (!length || length >= 1024) return failed(L, "plugin path unavailable");
    try {
        const auto plugins = fs::path(path).parent_path();
        const auto root = plugins.parent_path();
        if (_wcsicmp(plugins.filename().c_str(), L"plugins") ||
            _wcsicmp(root.filename().c_str(), L"reframework"))
            return failed(L, "unknown plugin directory");
        const auto dir = root / L"data" / L"ArmorVariantManagerOnimusha" / L"presets";
        lua_newtable(L);
        if (!fs::exists(dir)) return 1;
        lua_Integer count = 0;
        for (const auto& entry : fs::directory_iterator(dir)) {
            if (entry.path().extension() != L".json" || !entry.is_regular_file()) continue;
            // Match the narrow path encoding used by REFramework's fs.glob and JSON bindings.
            const auto name = entry.path().filename().string();
            lua_pushlstring(L, name.data(), name.size());
            lua_rawseti(L, -2, ++count);
        }
        return 1;
    } catch (const std::exception&) {
        return failed(L, "cannot enumerate preset files");
    }
}

int now(lua_State* L) {
    static const double unit = [] { LARGE_INTEGER f; QueryPerformanceFrequency(&f); return 1.0 / f.QuadPart; }();
    LARGE_INTEGER value;
    QueryPerformanceCounter(&value);
    lua_pushnumber(L, value.QuadPart * unit);
    return 1;
}
void attach(lua_State* L) {
    lua_createtable(L, 0, 7);
    lua_pushcfunction(L, presetFiles);
    lua_setfield(L, -2, "preset_files");
    lua_pushinteger(L, 1);
    lua_setfield(L, -2, "version");
    lua_pushcfunction(L, now);
    lua_setfield(L, -2, "now");
    new (lua_newuserdatauv(L, sizeof(Snapshot), 0)) Snapshot{};
    lua_pushvalue(L, -1);
    lua_pushcclosure(L, tree, 1);
    lua_setfield(L, -3, "tree");
    lua_pushcclosure(L, player, 1);
    lua_setfield(L, -2, "player");
    lua_pushcfunction(L, roots);
    lua_setfield(L, -2, "roots");
    lua_pushcfunction(L, locate);
    lua_setfield(L, -2, "locate");
    lua_setglobal(L, "avm_native");
}
}

extern "C" __declspec(dllexport) void reframework_plugin_required_version(REFrameworkPluginVersion* v) {
    *v = {REFRAMEWORK_PLUGIN_VERSION_MAJOR, REFRAMEWORK_PLUGIN_VERSION_MINOR,
          REFRAMEWORK_PLUGIN_VERSION_PATCH, nullptr};
}
extern "C" __declspec(dllexport) bool reframework_plugin_initialize(const REFrameworkPluginInitializeParam* p) {
    if (!p || !p->version || !p->version->game_name || !p->functions) return false;
    if (_stricmp(p->version->game_name, "ONIMUSHA_WOTS") != 0) return true;
    if (!compatible(static_cast<HMODULE>(p->reframework_module))) {
        if (p->functions->log_warn) p->functions->log_warn("[AVM Native] incompatible Lua host, using Lua fallback");
        return true;
    }
    api = p->sdk;
    if (!api || !api->functions || !api->tdb || !api->managed_object || !api->method ||
        !api->functions->get_tdb || !api->functions->get_managed_singleton ||
        !api->functions->get_native_singleton || !api->functions->typeof_ || !api->tdb->find_method ||
        !api->method->invoke || !api->managed_object->is_managed_object ||
        !api->managed_object->get_vm_obj_type || !p->functions->on_lua_state_created) return false;
    return p->functions->on_lua_state_created(attach);
}
