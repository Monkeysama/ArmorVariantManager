#ifdef NDEBUG
#undef NDEBUG
#endif
#include <windows.h>
#include <cassert>
#include <cstdio>
#include <cstring>
#include <string_view>
#include "reframework/API.h"
extern "C" {
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
}

namespace {
struct String {
    char header[16]{};
    int length = 0;
    wchar_t data[100]{};
    explicit String(const wchar_t* text) {
        length = static_cast<int>(wcslen(text));
        wcscpy_s(data, text);
    }
};
String path(L"ART\\ch001_00_00.mesh"), rootName(L"Pl000_00"), node(L"Body");
int player, mesh, other, root, go, list;
bool replace, duplicate, invalid, fail, missing, warn;
REFLuaStateCreatedCb attach;
int reads;
void logWarning(const char*, ...) { warn = true; }
int invoke(REFrameworkMethodHandle m, void* self, void** args, unsigned bytes, void* out, unsigned size) {
    assert(self && size >= 129);
    std::string_view name(reinterpret_cast<const char*>(m));
    auto ptr = [out](void* v) { memcpy(out, &v, sizeof(v)); };
    auto number = [out](int n) { memcpy(out, &n, sizeof(n)); };
    if (name == "get_Valid" || name == "get_CharacterValid") number(!invalid);
    else if (name == "get_MeshReady") number(1);
    else if (name.starts_with("getGameObjectData")) {
        ++reads;
        assert(bytes == 8);
        if (fail) return REFRAMEWORK_ERROR_EXCEPTION;
        if (reinterpret_cast<uintptr_t>(*args) == 0) ptr(&player);
    } else if (name == "get_Mesh") ptr(replace ? &other : &mesh);
    else if (name == "get_ResourcePath") ptr(&path);
    else if (name.starts_with("findComponents")) ptr(&list);
    else if (name == "get_Length") number(2);
    else if (name == "get_GameObject") ptr(self == &root ? &root : &go);
    else if (name == "get_Name") ptr(self == &root ? &rootName : &node);
    else if (name == "get_Parent") ptr(&root);
    else if (name.starts_with("findGameObject")) ptr(duplicate ? nullptr : *args == &rootName ? &root : &go);
    else ptr(&player);
    return REFRAMEWORK_ERROR_NONE;
}
void run(lua_State* L, const char* code) {
    if (luaL_dostring(L, code) != LUA_OK) {
        fprintf(stderr, "%s\n", lua_tostring(L, -1));
        abort();
    }
}
}

int main(int argc, char** argv) {
    assert(argc == 2);
    auto dll = LoadLibraryA(argv[1]);
    assert(dll);
    auto init = reinterpret_cast<REFPluginInitializeFn>(GetProcAddress(dll, "reframework_plugin_initialize"));
    auto required = reinterpret_cast<REFPluginRequiredVersionFn>(GetProcAddress(dll, "reframework_plugin_required_version"));
    assert(init && required);
    REFrameworkPluginVersion version{};
    required(&version);
    assert(version.major == 1 && !version.game_name);
    REFrameworkPluginFunctions functions{};
    functions.on_lua_state_created = [](REFLuaStateCreatedCb cb) { attach = cb; return true; };
    functions.log_warn = logWarning;
    REFrameworkSDKFunctions access{};
    access.get_tdb = [] { return REFrameworkTDBHandle{}; };
    access.get_managed_singleton = [](const char*) { return reinterpret_cast<REFrameworkManagedObjectHandle>(&player); };
    access.get_native_singleton = [](const char*) { return static_cast<void*>(&player); };
    access.typeof_ = access.get_managed_singleton;
    REFrameworkTDB db{};
    db.find_method = [](REFrameworkTDBHandle, const char*, const char* name) {
        return reinterpret_cast<REFrameworkMethodHandle>(const_cast<char*>(name));
    };
    REFrameworkTDBMethod methods{};
    methods.invoke = invoke;
    REFrameworkManagedObject objects{};
    objects.is_managed_object = [](void* p) { return p && !missing; };
    objects.get_vm_obj_type = [](REFrameworkManagedObjectHandle p) {
        return static_cast<void*>(p) == &list ? 2u : 3u;
    };
    REFrameworkSDKData sdk{};
    sdk.functions = &access;
    sdk.method = &methods;
    sdk.tdb = &db;
    sdk.managed_object = &objects;
    REFrameworkPluginInitializeParam params{nullptr, &version, &functions, nullptr, &sdk};
    version.game_name = "RE4";
    assert(init(&params) && !attach && !warn);
    version.game_name = "ONIMUSHA_WOTS";
    assert(init(&params) && !attach && warn);
    params.reframework_module = GetModuleHandleW(nullptr);
    assert(init(&params) && attach);
    for (int i = 0; i < 2; ++i) {
        auto L = luaL_newstate();
        luaL_openlibs(L);
        attach(L);
        reads = 0;
        run(L, R"(
            a=avm_native
            assert(a.version==1 and a.now()<=a.now())
            ids={0,1,2,3,4,5,6,7,8}
            assert(a.player(ids)[1]=="art/ch001_00_00.mesh")
            assert(a.player(ids)==true and not a.player({}))
            assert(a.roots(false)[1]=="Body")
            local roots=a.roots(true)
            assert(#roots==1 and roots[1]=="Pl000_00")
        )");
        assert(reads == 18);
        replace = !replace;
        run(L, "assert(type(a.player(ids))=='table')");
        path.data[11] = L'1';
        run(L, "assert(type(a.player(ids))=='table')");
        path.data[11] = L'0';
        invalid = true;
        run(L, "assert(a.player(ids)==nil)");
        invalid = false;
        fail = duplicate = true;
        run(L, "assert(not a.player(ids) and not a.roots(true))");
        fail = duplicate = false;
        missing = true;
        run(L, "assert(not a.player(ids) and not a.roots(false))");
        missing = false;
        lua_close(L);
    }
    FreeLibrary(dll);
}
