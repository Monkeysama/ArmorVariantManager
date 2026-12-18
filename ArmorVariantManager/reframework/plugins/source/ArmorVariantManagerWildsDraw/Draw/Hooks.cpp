#include "Pipeline.hpp"
#include <reframework/API.h>
#include "indices.hpp"
#include <cstring>
namespace avm_draw {
using Q = ID3D12CommandQueue;
const REFrameworkPluginInitializeParam *info{};
void warn(const std::string &msg) { info->functions->log_warn("[AVM Draw] %s", msg.c_str()); }
namespace {
template <class F> bool tap(void *obj, unsigned slot, F func, F &original) {
    auto loc = (*reinterpret_cast<void ***>(obj)) + slot;
    DWORD prot{};
    if (!*loc || original || !VirtualProtect(loc, sizeof(void *), PAGE_READWRITE, &prot))
        return false;
    original = reinterpret_cast<F>(*loc);
    void *prev = InterlockedCompareExchangePointer(loc, reinterpret_cast<void *>(func),
                                                   reinterpret_cast<void *>(original));
    DWORD old{};
    VirtualProtect(loc, sizeof(void *), prot, &old);
    if (prev == reinterpret_cast<void *>(original))
        return true;
    original = nullptr;
    return false;
}
void **table(void *ptr) { return *reinterpret_cast<void ***>(ptr); }
struct Entry {
    State state{};
    std::atomic<L *> self{};
    void *orig[60]{};
};
Entry commandData[4096]{};
std::atomic<unsigned> numTables{};
std::mutex tableLock;
Entry *entry(L *c) {
    const U hash = ((uintptr_t(c) >> 6) ^ (uintptr_t(c) >> 16)) & 4095;
    auto *e = &commandData[hash];
    while (e->self && e->self != c)
        e = &commandData[(e - commandData + 1) & 4095];
    return e;
}
#define FUNC(ret, name, ...)                                                                                 \
    using F##name = ret(STDMETHODCALLTYPE *)(__VA_ARGS__);                                                   \
    F##name prev##name{};                                                                                    \
    ret STDMETHODCALLTYPE obs##name(__VA_ARGS__)

State &st(L *c) { return entry(c)->state; }
FUNC(HRESULT, Reset, L *c, ID3D12CommandAllocator *a, PS *p) {
    auto hr = reinterpret_cast<FReset>(entry(c)->orig[idxReset])(c, a, p);
    if (SUCCEEDED(hr))
        st(c) = State{p};
    return hr;
}
FUNC(void, SetPipelineState, L *c, PS *p) {
    st(c).pso = p;
    reinterpret_cast<FSetPipelineState>(entry(c)->orig[idxSetPipelineState])(c, p);
}
FUNC(void, SetGraphicsRootSignature, L *c, Root *r) {
    {
        auto &s = st(c);
        if (r != s.root) {
            s.root = r;
            s.resource = s.constant = false;
        }
    }
    reinterpret_cast<FSetGraphicsRootSignature>(entry(c)->orig[idxSetGraphicsRootSignature])(c, r);
}
FUNC(void, IASetIndexBuffer, L *c, const D3D12_INDEX_BUFFER_VIEW *i) {
    st(c).ib = i ? *i : D3D12_INDEX_BUFFER_VIEW{};
    reinterpret_cast<FIASetIndexBuffer>(entry(c)->orig[idxIASetIndexBuffer])(c, i);
}
FUNC(void, IASetVertexBuffers, L *c, U slot, U n, const D3D12_VERTEX_BUFFER_VIEW *i) {
    for (U j = 0; j < n && slot + j < 32; ++j)
        st(c).vb[slot + j] = i ? i[j] : D3D12_VERTEX_BUFFER_VIEW{};
    reinterpret_cast<FIASetVertexBuffers>(entry(c)->orig[idxIASetVertexBuffers])(c, slot, n, i);
}
FUNC(void, IASetPrimitiveTopology, L *c, D3D12_PRIMITIVE_TOPOLOGY t) {
    st(c).top = t;
    reinterpret_cast<FIASetPrimitiveTopology>(entry(c)->orig[idxIASetPrimitiveTopology])(c, t);
}
FUNC(void, SetGraphicsRoot32BitConstant, L *c, U i, U v, U dst) {
    if (!i && !dst) {
        st(c).key = v;
        st(c).constant = true;
    };
    reinterpret_cast<FSetGraphicsRoot32BitConstant>(entry(c)->orig[idxSetGraphicsRoot32BitConstant])(c, i, v,
                                                                                                     dst);
}
FUNC(void, SetGraphicsRoot32BitConstants, L *c, U i, U n, const void *v, U dst) {
    if (!i && n && !dst && v) {
        memcpy(&st(c).key, v, 4);
        st(c).constant = true;
    }
    reinterpret_cast<FSetGraphicsRoot32BitConstants>(entry(c)->orig[idxSetGraphicsRoot32BitConstants])(
        c, i, n, v, dst);
}
FUNC(void, SetGraphicsRootConstantBufferView, L *c, U i, V v) {
    if (i == 1)
        st(c).resource = v != 0;
    reinterpret_cast<FSetGraphicsRootConstantBufferView>(
        entry(c)->orig[idxSetGraphicsRootConstantBufferView])(c, i, v);
}
FUNC(void, SetGraphicsRootShaderResourceView, L *c, U i, V v) {
    if (i == 1)
        st(c).resource = v != 0;
    reinterpret_cast<FSetGraphicsRootShaderResourceView>(
        entry(c)->orig[idxSetGraphicsRootShaderResourceView])(c, i, v);
}
FUNC(void, SetGraphicsRootDescriptorTable, L *c, U i, D3D12_GPU_DESCRIPTOR_HANDLE h) {
    if (i == 1)
        st(c).resource = h.ptr != 0;
    reinterpret_cast<FSetGraphicsRootDescriptorTable>(entry(c)->orig[idxSetGraphicsRootDescriptorTable])(c, i,
                                                                                                         h);
}
FUNC(void, OMSetRenderTargets, L *c, U n, const D3D12_CPU_DESCRIPTOR_HANDLE *h, BOOL flag,
     const D3D12_CPU_DESCRIPTOR_HANDLE *d) {
    st(c).rt = n;
    st(c).depth = d != nullptr;
    reinterpret_cast<FOMSetRenderTargets>(entry(c)->orig[idxOMSetRenderTargets])(c, n, h, flag, d);
}

thread_local bool nested{};
FUNC(void, ExecuteIndirect, L *c, ID3D12CommandSignature *sig, U n, ID3D12Resource *a, V off,
     ID3D12Resource *counts, V pos) {
    auto *e = entry(c);
    auto &s = e->state;
    auto draw = [&]() {
        reinterpret_cast<FExecuteIndirect>(e->orig[idxExecuteIndirect])(c, sig, n, a, off, counts, pos);
    };
    if (!nested && n > 0 && counts && s.constant && watched[s.key & 8191].load(std::memory_order_relaxed) &&
        s.root && s.pso && s.top == 4 && s.depth && s.resource && s.vb[0].StrideInBytes == 12 &&
        s.vb[1].StrideInBytes == 8) {
        s.drawCount = n;
        Override change{};
        if (select(s, change)) {
            if (!change.pso)
                return;
            auto ps = reinterpret_cast<FSetPipelineState>(e->orig[idxSetPipelineState]);
            auto vb = reinterpret_cast<FIASetVertexBuffers>(e->orig[idxIASetVertexBuffers]);
            nested = true;
            ps(c, change.pso);
            vb(c, change.slot, 2, change.extra);
            draw();
            vb(c, change.slot, 2, s.vb + change.slot);
            ps(c, s.pso);
            nested = false;
            return;
        }
    }
    draw();
}
void observe(L *c) {
    std::lock_guard guard(tableLock);
    auto **t = table(c);
    if ((uintptr_t(t) < uintptr_t(c)) || (uintptr_t(t) - uintptr_t(c) > 8192))
        return;
    auto *e = entry(c);
    if (e->self && t[idxExecuteIndirect] == reinterpret_cast<void *>(obsExecuteIndirect))
        return;
    if (e->self || numTables >= 1000)
        return;
    e->self = c;
    for (U i = 0; i < 60; ++i)
        e->orig[i] = t[i];
    ++numTables;
    InterlockedCompareExchangePointer(&t[idxReset], reinterpret_cast<void *>(obsReset), e->orig[idxReset]);
    InterlockedCompareExchangePointer(&t[idxSetPipelineState], reinterpret_cast<void *>(obsSetPipelineState),
                                      e->orig[idxSetPipelineState]);
    InterlockedCompareExchangePointer(&t[idxSetGraphicsRootSignature],
                                      reinterpret_cast<void *>(obsSetGraphicsRootSignature),
                                      e->orig[idxSetGraphicsRootSignature]);
    InterlockedCompareExchangePointer(&t[idxSetGraphicsRoot32BitConstant],
                                      reinterpret_cast<void *>(obsSetGraphicsRoot32BitConstant),
                                      e->orig[idxSetGraphicsRoot32BitConstant]);
    InterlockedCompareExchangePointer(&t[idxSetGraphicsRoot32BitConstants],
                                      reinterpret_cast<void *>(obsSetGraphicsRoot32BitConstants),
                                      e->orig[idxSetGraphicsRoot32BitConstants]);
    InterlockedCompareExchangePointer(&t[idxSetGraphicsRootConstantBufferView],
                                      reinterpret_cast<void *>(obsSetGraphicsRootConstantBufferView),
                                      e->orig[idxSetGraphicsRootConstantBufferView]);
    InterlockedCompareExchangePointer(&t[idxSetGraphicsRootDescriptorTable],
                                      reinterpret_cast<void *>(obsSetGraphicsRootDescriptorTable),
                                      e->orig[idxSetGraphicsRootDescriptorTable]);
    InterlockedCompareExchangePointer(&t[idxSetGraphicsRootShaderResourceView],
                                      reinterpret_cast<void *>(obsSetGraphicsRootShaderResourceView),
                                      e->orig[idxSetGraphicsRootShaderResourceView]);
    InterlockedCompareExchangePointer(&t[idxIASetVertexBuffers],
                                      reinterpret_cast<void *>(obsIASetVertexBuffers),
                                      e->orig[idxIASetVertexBuffers]);
    InterlockedCompareExchangePointer(&t[idxIASetIndexBuffer], reinterpret_cast<void *>(obsIASetIndexBuffer),
                                      e->orig[idxIASetIndexBuffer]);
    InterlockedCompareExchangePointer(&t[idxIASetPrimitiveTopology],
                                      reinterpret_cast<void *>(obsIASetPrimitiveTopology),
                                      e->orig[idxIASetPrimitiveTopology]);
    InterlockedCompareExchangePointer(&t[idxOMSetRenderTargets],
                                      reinterpret_cast<void *>(obsOMSetRenderTargets),
                                      e->orig[idxOMSetRenderTargets]);
    InterlockedCompareExchangePointer(&t[idxExecuteIndirect], reinterpret_cast<void *>(obsExecuteIndirect),
                                      e->orig[idxExecuteIndirect]);
}

FUNC(void, ExecuteCommandLists, Q *q, U n, ID3D12CommandList *const *lists) {
    if (enabled && lists)
        for (U i = 0; i < n; ++i) {
            if (!lists[i] || lists[i]->GetType() != D3D12_COMMAND_LIST_TYPE_DIRECT)
                continue;
            ComPtr<L> c;
            if (SUCCEEDED(lists[i]->QueryInterface(IID_PPV_ARGS(&c))) && lists[i] == c.Get())
                observe(c.Get());
        }
    prevExecuteCommandLists(q, n, lists);
}
FUNC(HRESULT, CreatePipelineState, ID3D12Device2 *d, const D3D12_PIPELINE_STATE_STREAM_DESC *src, REFIID iid,
     void **out) {
    auto hr = prevCreatePipelineState(d, src, iid, out);
    if (SUCCEEDED(hr) && out && iid == __uuidof(PS))
        observePipeline(static_cast<PS *>(*out), src);
    return hr;
}
FUNC(HRESULT, LoadPipeline, ID3D12PipelineLibrary1 *lib, LPCWSTR name,
     const D3D12_PIPELINE_STATE_STREAM_DESC *src, REFIID iid, void **out) {
    auto hr = prevLoadPipeline(lib, name, src, iid, out);
    if (SUCCEEDED(hr) && out && iid == __uuidof(PS))
        observePipeline(static_cast<PS *>(*out), src);
    return hr;
}
static_assert(idxCreatePipelineState == 47 && idxCreatePipelineState != idxEnqueueMakeResident);
void present() noexcept try {
    auto f = ++frame;
    if (f == 1)
        info->functions->log_info("[AVM Draw] first present");
    // A plugin discovered by REFramework can outlive or have no Lua consumer.
    // Observe graphics pipelines only after the manager opens this driver.
    static bool attempted{}, observing{}, queueAttempted{};
    if (!client && !observing)
        return;
    auto *renderer = info->renderer_data;
    auto *d = static_cast<ID3D12Device *>(renderer->device);
    auto *q = static_cast<Q *>(renderer->command_queue);
    if (!attempted && d) {
        attempted = true;
        if (FAILED(d->QueryInterface(IID_PPV_ARGS(&device))))
            return;
        ComPtr<ID3D12PipelineLibrary1> lib;
        if (FAILED(device->CreatePipelineLibrary(nullptr, 0, IID_PPV_ARGS(&lib))) ||
            !tap(lib.Get(), idxLoadPipeline, obsLoadPipeline, prevLoadPipeline) ||
            !tap(device.Get(), idxCreatePipelineState, obsCreatePipelineState, prevCreatePipelineState)) {
            warn("DX12 pipeline observation unavailable");
            return;
        }
        observing = true;
        info->functions->log_info("[AVM Draw] observing pipelines at present %u", f);
    }
    if (!observing || !q)
        return;
    if (f >= 240 && enabled && !queueAttempted) {
        queueAttempted = true;
        if (!tap(q, idxExecuteCommandLists, obsExecuteCommandLists, prevExecuteCommandLists)) {
            warn("DX12 queue unavailable");
            reset();
            return;
        }
        info->functions->log_info("[AVM Draw] observing submissions at present %u", f);
    }
    if (prevExecuteCommandLists)
        tick(q);
} catch (...) {
    reset();
}
void destroy(lua_State *) {
    client = false;
    reset();
}
} // namespace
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
    if (!p || !p->version || !p->version->game_name || strcmp(p->version->game_name, "MHWILDS") ||
        !p->renderer_data || p->renderer_data->renderer_type != REFRAMEWORK_RENDERER_D3D12)
        return false;
    HMODULE module{};
    if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_PIN,
                            reinterpret_cast<LPCWSTR>(&present), &module))
        return false;
    info = p;
    return p->functions->on_lua_state_destroyed(destroy) && p->functions->on_present(present);
} catch (...) {
    return false;
}
