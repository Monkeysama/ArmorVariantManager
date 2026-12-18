#include "RiseMesh.hpp"
#include <reframework/API.h>
#include "indices.hpp"
#include <cstring>
#include <winver.h>

namespace avm_draw {
namespace {
const REFrameworkPluginInitializeParam *info{};
// A future game build may reuse the same component size for other fields.
// Only enable the measured layout for an executable with this file version.
bool knownLayout() {
    wchar_t exe[32768];
    auto n = GetModuleFileNameW(nullptr, exe, DWORD(std::size(exe)));
    if (!n || n >= std::size(exe))
        return false;
    DWORD ignored{};
    auto size = GetFileVersionInfoSizeW(exe, &ignored);
    if (!size || size > (4u << 20))
        return false;
    std::vector<BYTE> data(size);
    void *value{};
    UINT length{};
    if (!GetFileVersionInfoW(exe, 0, size, data.data()) ||
        !VerQueryValueW(data.data(), L"\\", &value, &length) || length < sizeof(VS_FIXEDFILEINFO))
        return false;
    const auto &v = *static_cast<const VS_FIXEDFILEINFO *>(value);
    return v.dwSignature == VS_FFI_SIGNATURE && v.dwFileVersionMS == MAKELONG(0,16) &&
           v.dwFileVersionLS == MAKELONG(0,2);
}
using Queue = ID3D12CommandQueue;
template <class F> bool tap(void *obj, unsigned slot, F replacement, F &original) {
    auto loc = *reinterpret_cast<void ***>(obj) + slot;
    DWORD saved{}, old{};
    if (!*loc || original || !VirtualProtect(loc, sizeof(void *), PAGE_READWRITE, &saved))
        return false;
    original = reinterpret_cast<F>(*loc);
    auto prior = InterlockedCompareExchangePointer(loc, reinterpret_cast<void *>(replacement),
                                                 reinterpret_cast<void *>(original));
    VirtualProtect(loc, sizeof(void *), saved, &old);
    return prior == reinterpret_cast<void *>(original);
}

// Rise's direct command lists share a table, including lists created by
// overlays. Track state only after a successful Reset on a direct list.
// D3D12 serializes recording per list, not per thread.
struct Entry {
    std::atomic<L *> list{};
    State state{};
};
Entry entries[4096];
State *lookup(L *list, bool add = false) {
    auto hash = (uintptr_t(list) >> 6) ^ (uintptr_t(list) >> 16);
    for (unsigned i = 0; i < 32; ++i) {
        auto &e = entries[(hash + i) & 4095];
        auto prior = e.list.load(std::memory_order_relaxed);
        if (!prior && !add)
            return nullptr;
        if (!prior && e.list.compare_exchange_strong(prior, list))
            return &e.state;
        if (prior == list)
            return &e.state;
    }
    return nullptr;
}
#define OBS(ret, name, ...) \
    using F##name = ret(STDMETHODCALLTYPE *)(__VA_ARGS__); \
    F##name prev##name{}; \
    ret STDMETHODCALLTYPE obs##name(__VA_ARGS__)

OBS(HRESULT, Reset, L *c, ID3D12CommandAllocator *a, PS *p) {
    auto hr = prevReset(c, a, p);
    if (SUCCEEDED(hr) && c->GetType() == D3D12_COMMAND_LIST_TYPE_DIRECT)
        if (auto *s = lookup(c, true))
            *s = State{p};
    return hr;
}
OBS(void, SetPipelineState, L *c, PS *p) {
    if (auto *s = lookup(c))
        s->pso = p;
    prevSetPipelineState(c, p);
}
OBS(void, SetGraphicsRootSignature, L *c, Root *root) {
    if (auto *s = lookup(c); s && s->root != root) {
        s->root = root;
        s->constant = false;
    }
    prevSetGraphicsRootSignature(c, root);
}
OBS(void, SetGraphicsRoot32BitConstant, L *c, U i, U v, U dst) {
    if (!i && !dst)
        if (auto *s = lookup(c)) {
            s->constant = true;
            s->key = v;
        }
    prevSetGraphicsRoot32BitConstant(c, i, v, dst);
}
OBS(void, SetGraphicsRoot32BitConstants, L *c, U i, U n, const void *v, U dst) {
    if (!i && !dst && n && v)
        if (auto *s = lookup(c)) {
            s->constant = true;
            memcpy(&s->key, v, 4);
        }
    prevSetGraphicsRoot32BitConstants(c, i, n, v, dst);
}
OBS(void, IASetVertexBuffers, L *c, U slot, U n, const D3D12_VERTEX_BUFFER_VIEW *views) {
    if (auto *s = lookup(c))
        for (U i = 0; i < n && slot + i < 32; ++i)
            s->vb[slot + i] = views ? views[i] : D3D12_VERTEX_BUFFER_VIEW{};
    prevIASetVertexBuffers(c, slot, n, views);
}
OBS(void, IASetIndexBuffer, L *c, const D3D12_INDEX_BUFFER_VIEW *view) {
    if (auto *s = lookup(c))
        s->ib = view ? *view : D3D12_INDEX_BUFFER_VIEW{};
    prevIASetIndexBuffer(c, view);
}
OBS(void, IASetPrimitiveTopology, L *c, D3D12_PRIMITIVE_TOPOLOGY top) {
    if (auto *s = lookup(c))
        s->top = top;
    prevIASetPrimitiveTopology(c, top);
}
OBS(void, OMSetRenderTargets, L *c, U n, const D3D12_CPU_DESCRIPTOR_HANDLE *rt, BOOL single,
    const D3D12_CPU_DESCRIPTOR_HANDLE *depth) {
    if (auto *s = lookup(c)) {
        s->rt = n;
        s->depth = depth != nullptr;
    }
    prevOMSetRenderTargets(c, n, rt, single, depth);
}
OBS(void, ExecuteIndirect, L *c, ID3D12CommandSignature *sig, U n, ID3D12Resource *args, V offset,
    ID3D12Resource *counts, V pos) {
    auto draw = [&] { prevExecuteIndirect(c, sig, n, args, offset, counts, pos); };
    // Shadow maps and the depth-equal auxiliary pass may omit the count buffer.
    if (!enabled.load(std::memory_order_relaxed)) {
        draw();
        return;
    }
    auto &traffic = rise::traffic;
    traffic.indirect.fetch_add(1, std::memory_order_relaxed);
    auto *s = n && args ? lookup(c) : nullptr;
    if (s && s->constant && s->pso && s->root && s->depth && s->top == D3D_PRIMITIVE_TOPOLOGY_TRIANGLELIST) {
        traffic.eligible.fetch_add(1, std::memory_order_relaxed);
        const U id = s->key & 0xffffff;
        if (id >= 0xffff || !traffic.watched[id].load(std::memory_order_relaxed)) {
            draw();
            return;
        }
        traffic.candidates.fetch_add(1, std::memory_order_relaxed);
        s->drawCount = n;
        Override change{};
        if (select(*s, change)) {
            if (change.pso) {
                prevSetPipelineState(c, change.pso);
                prevIASetVertexBuffers(c, change.slot, 2, change.extra);
                draw();
                prevIASetVertexBuffers(c, change.slot, 2, s->vb + change.slot);
                prevSetPipelineState(c, s->pso);
            }
            return;
        }
    }
    draw();
}
OBS(HRESULT, CreatePipelineState, ID3D12Device2 *d, const D3D12_PIPELINE_STATE_STREAM_DESC *src,
    REFIID iid, void **out) {
    auto hr = prevCreatePipelineState(d, src, iid, out);
    if (SUCCEEDED(hr) && out && iid == __uuidof(PS))
        observePipeline(static_cast<PS *>(*out), src);
    return hr;
}
OBS(HRESULT, LoadPipeline, ID3D12PipelineLibrary1 *lib, LPCWSTR name,
    const D3D12_PIPELINE_STATE_STREAM_DESC *src, REFIID iid, void **out) {
    auto hr = prevLoadPipeline(lib, name, src, iid, out);
    if (SUCCEEDED(hr) && out && iid == __uuidof(PS))
        observePipeline(static_cast<PS *>(*out), src);
    return hr;
}
#undef OBS
#define TAP(object, name) tap(object, idx##name, obs##name, prev##name)
bool pipelines(ID3D12Device *d) {
    ComPtr<ID3D12PipelineLibrary1> lib;
    return SUCCEEDED(d->QueryInterface(IID_PPV_ARGS(&device))) &&
           SUCCEEDED(device->CreatePipelineLibrary(nullptr, 0, IID_PPV_ARGS(&lib))) &&
           TAP(lib.Get(), LoadPipeline) && TAP(device.Get(), CreatePipelineState);
}
bool commands() {
    ComPtr<ID3D12CommandAllocator> alloc;
    ComPtr<L> a, b;
    auto direct = D3D12_COMMAND_LIST_TYPE_DIRECT;
    if (FAILED(device->CreateCommandAllocator(direct, IID_PPV_ARGS(&alloc))) ||
        FAILED(device->CreateCommandList(0, direct, alloc.Get(), nullptr, IID_PPV_ARGS(&a))) ||
        FAILED(a->Close()) ||
        FAILED(device->CreateCommandList(0, direct, alloc.Get(), nullptr, IID_PPV_ARGS(&b))) ||
        FAILED(b->Close()) || *reinterpret_cast<void ***>(a.Get()) != *reinterpret_cast<void ***>(b.Get()))
        return false;
    auto *c = a.Get();
    return TAP(c, Reset) && TAP(c, SetPipelineState) && TAP(c, SetGraphicsRootSignature) &&
           TAP(c, IASetIndexBuffer) && TAP(c, IASetVertexBuffers) && TAP(c, IASetPrimitiveTopology) &&
           TAP(c, OMSetRenderTargets) && TAP(c, SetGraphicsRoot32BitConstant) &&
           TAP(c, SetGraphicsRoot32BitConstants) && TAP(c, ExecuteIndirect);
}
#undef TAP
void present() noexcept try {
    ++frame;
    static bool initialized{}, failed{}, hooked{};
    if (failed || (!client && !hooked))
        return;
    auto *renderer = info->renderer_data;
    if (!initialized && renderer->device) {
        initialized = pipelines(static_cast<ID3D12Device *>(renderer->device));
        if (!initialized) {
            failed = true;
            warn("DX12 pipeline observation unavailable");
            return;
        }
    }
    if (!initialized || !renderer->command_queue)
        return;
    if (!hooked && enabled && frame >= 120) {
        hooked = commands();
        if (!hooked) {
            warn("unsupported command list layout");
            failed = true;
            reset();
            return;
        }
    }
    if (hooked)
        tick(static_cast<Queue *>(renderer->command_queue));
} catch (...) {
    reset();
}
void destroy(lua_State *) {
    client = false;
    reset();
}
} // namespace
void warn(const std::string &msg) {
    if (info)
        info->functions->log_warn("[AVM Rise Draw] %s", msg.c_str());
}
} // namespace avm_draw

extern "C" __declspec(dllexport) void reframework_plugin_required_version(REFrameworkPluginVersion *v) {
    v->major = REFRAMEWORK_PLUGIN_VERSION_MAJOR;
    v->minor = REFRAMEWORK_PLUGIN_VERSION_MINOR;
    v->patch = REFRAMEWORK_PLUGIN_VERSION_PATCH;
    v->game_name = nullptr;
}
extern "C" __declspec(dllexport) bool
reframework_plugin_initialize(const REFrameworkPluginInitializeParam *p) try {
    using namespace avm_draw;
    if (!p || !p->version || !p->version->game_name || _stricmp(p->version->game_name, "MHRISE") ||
        !p->renderer_data || p->renderer_data->renderer_type != REFRAMEWORK_RENDERER_D3D12)
        return false;
    if (!knownLayout()) {
        p->functions->log_warn("[AVM Rise Draw] Unknown executable version. Expected 16.0.2.0. Using final visibility.");
        return false;
    }
    HMODULE mod{};
    if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_PIN,
                            reinterpret_cast<LPCWSTR>(&present), &mod))
        return false;
    info = p;
    if (!p->functions->on_lua_state_destroyed(destroy) || !p->functions->on_present(present))
        return false;
    rise::traffic.compatible = true;
    return true;
} catch (...) {
    return false;
}
