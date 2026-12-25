#ifdef NDEBUG
#undef NDEBUG
#endif
#include <windows.h>
#include <cassert>
#include <cstdio>
#include <filesystem>
#include <fstream>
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
int player, mesh, other, root, go, list, second;
bool pairMode, reference, late, treeFailure, loading;
int child, nested, accessory;
String looseNode(L"CH001_00_01");
bool replace, duplicate, invalid, fail, missing, warn;
REFLuaStateCreatedCb attach;
int reads, materialCount;
bool failCount;
void logWarning(const char*, ...) { warn = true; }
int invoke(REFrameworkMethodHandle m, void* self, void** args, unsigned bytes, void* out, unsigned size) {
    assert(self && size >= 129);
    std::string_view name(reinterpret_cast<const char*>(m));
    auto ptr = [out](void* v) { memcpy(out, &v, sizeof(v)); };
    auto number = [out](int n) { memcpy(out, &n, sizeof(n)); };
    if (name == "get_Valid" || name == "get_CharacterValid") number(!invalid);
    else if (name == "get_MaterialNum") {
        if (failCount) return REFRAMEWORK_ERROR_EXCEPTION;
        number(materialCount);
    }
    else if (name == "get_MeshReady") number(!loading || self != &accessory);
    else if (name == "get_Child") {
        if (treeFailure) return REFRAMEWORK_ERROR_EXCEPTION;
        ptr(self == &child ? &nested : &child);
    }
    else if (name == "get_Next") ptr(nullptr);
    else if (name == "get_GameObject" && (self == &child || self == &nested)) ptr(self);
    else if (name == "get_Name" && self == &nested) ptr(&looseNode);
    else if (name == "getComponent(System.Type)" && (self == &child || self == &nested))
        ptr(late && self == &nested ? &accessory : replace ? &other : &mesh);
    else if (name.starts_with("getGameObjectData")) {
        ++reads;
        assert(bytes == 8);
        if (fail) return REFRAMEWORK_ERROR_EXCEPTION;
        if (reinterpret_cast<uintptr_t>(*args) == 0) ptr(&player);
    } else if (name == "get_Mesh") ptr(replace ? &other : &mesh);
    else if (name == "get_ResourcePath") ptr(&path);
    else if (name.starts_with("findComponents")) ptr(&list);
    else if (name == "get_Length") number(2);
    else if (name == "GetValue(System.Int32)") ptr(pairMode && *args ? &second : &player);
    else if (name == "get_GameObject") ptr(self == &root ? &root : self == &second ? &second : &go);
    else if (name == "createRefId(via.GameObject)") {
        if (reference) {
            number(*args == &second ? 22 : 11);
            static_cast<unsigned char*>(out)[15] = 0xff;
        }
    }
    else if (name == "findGameObject(System.Guid)") {
        auto data = static_cast<unsigned char*>(*args);
        assert(data[15] == 0xff);
        ptr(data[0] == 22 ? &second : &go);
    }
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
    assert(argc == 3);
    namespace fs = std::filesystem;
    const auto fixture = fs::temp_directory_path() / ("avm-presets-" + std::to_string(GetCurrentProcessId()));
    assert(fs::create_directory(fixture));
    const auto framework = fixture / "reframework";
    const auto presets = framework / "data" / "ArmorVariantManagerOnimusha" / "presets";
    const auto plugin = framework / "plugins" / fs::path(argv[1]).filename();
    fs::create_directories(plugin.parent_path());
    fs::copy_file(argv[1], plugin);
    auto dll = LoadLibraryW(plugin.c_str());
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
        if (i == 0) {
            run(L, "assert(#avm_native.preset_files()==0)");
            fs::create_directories(presets.parent_path());
            std::ofstream(presets) << "not a directory";
            run(L, "local files,err=avm_native.preset_files(); assert(files==nil and err)");
            assert(fs::remove(presets));
            fs::create_directories(presets / "nested");
            std::ofstream(presets / "nested" / "wrong.json") << "{}";
            std::ofstream(presets / "wrong.txt") << "{}";
            std::ofstream(presets / "ShinanoObsidian.json") << "{}";
            std::ofstream(framework / "data" / "unrelated.json") << "{}";
        }
        reads = 0;
        run(L, R"lua(
            a=avm_native
            assert(a.version==1 and a.now()<=a.now())
            assert(a.tree({Body="body"})==nil)
            ids={0,1,2,3,4,5,6,7,8}
            assert(a.player(ids)[1]=="art/ch001_00_00.mesh")
            assert(a.player(ids)==true and not a.player({}))
            assert(a.roots(false)[1]=="Body")
            local roots=a.roots(true)
            assert(#roots==1 and roots[1]=="Pl000_00")
        )lua");
        assert(reads == 18);
        materialCount = 8;
        run(L, R"lua(
            counts={0,99}
            local same,out=a.player(ids,false,counts)
            assert(same and out==counts and counts[1]==8 and counts[2]==nil)
        )lua");
        materialCount = 0;
        run(L, "local same,out=a.player(ids,false,counts); assert(same and out[1]==0)");
        failCount = true;
        run(L, "local same,out=a.player(ids,false,counts); assert(same and not out)");
        failCount = false;
        run(L, "assert(a.tree({Body='body'})==true)");
        late = true;
        run(L, "assert(a.tree({Body='body'})==false and a.tree({})==true)");
        loading = true;
        run(L, "assert(a.tree({Body='body'})==true)");
        loading = late = false;
        treeFailure = true;
        run(L, "assert(a.tree({Body='body'})==nil)");
        treeFailure = false;
        replace = !replace;
        run(L, "local paths,out=a.player(ids,false,counts); assert(type(paths)=='table' and out==nil)");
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
        assert(luaL_loadfile(L, argv[2]) == LUA_OK);
        lua_call(L, 0, 1);
        lua_setglobal(L, "adapter");
        run(L, R"lua(
            log={warn=function(s) assert(s:find("slot mismatch")) end}
            adapter.init({native=false})
            assert(adapter.preset_files()==nil)
            assert(adapter.init({})==a.now)
            local files=adapter.preset_files()
            assert(#files==1 and files[1]=="ShinanoObsidian.json")
            local list=a.preset_files
            a.preset_files=nil
            assert(adapter.preset_files()==nil)
            a.preset_files=list
            local order={"body","head","hair","cloak","gauntlet","amulet","oni_body","oni_head","oni_hair"}
            assert(adapter.player(ids,order,{body="art/ch001_00_00.mesh"}))
            assert(adapter.player(ids,order))
            assert(adapter.tree({Body="body"})==true)
            assert(not adapter.player(ids,order,{body="another.mesh"}))
            local fake={call=function(_,key) return key=="get_Name" and "Pl000_00" or true end,
                get_address=function() return 1 end}
            local scene={call=function(_,method,name)
                assert(method=="findGameObject(System.String)" and name=="Pl000_00")
                return fake
            end}
            assert(adapter.roots(scene,true)[1]==fake)
        )lua");
        duplicate = pairMode = reference = true;
        run(L, R"lua(
            local entries = a.locate(false)
            assert(#entries==2 and entries[1].name==entries[2].name)
            assert(#entries[1].guid==16 and entries[1].guid~=entries[2].guid)
            sdk={find_type_definition=function(name) assert(name=="System.Guid"); return name end,
                typeof=function(kind) return kind end}
            ValueType={new=function() return {write_dword=function(self,offset,v) self[offset]=v end} end}
            function makeGO(id)
                return {get_address=function() return id end,call=function(_,key)
                    if key=="get_Name" then return "Body" end
                    return key=="get_Valid"
                end}
            end
            objects={makeGO(11), makeGO(22)}
            local scene={call=function(_,key,guid)
                assert(key=="findGameObject(System.Guid)" and guid[12]==0xff000000)
                return objects[guid[0]//11]
            end}
            local roots=adapter.roots(scene,false)
            assert(#roots==2 and roots[1]==objects[1] and roots[2]==objects[2])
        )lua");
        reference = false;
        run(L, R"lua(
            local entries=a.locate(false)
            assert(#entries==2 and not entries[1].guid and not entries[1].named and entries[2].index==1)
            local array={call=function(_,method,i)
                if method=="get_Length" then return 2 end
                return {call=function() return objects[i+1] end}
            end}
            local scene={call=function(_,key,kind)
                assert(key=="findComponents(System.Type)" and kind=="app.CharacterTimelineEventActorPlayer")
                return array
            end}
            local roots=adapter.roots(scene,false)
            assert(#roots==2 and roots[1]==objects[1] and roots[2]==objects[2])
        )lua");
        duplicate = pairMode = false;
        lua_close(L);
    }
    assert(FreeLibrary(dll));
    fs::remove_all(fixture);
}
