#include "Pipeline.hpp"
#include <algorithm>
#include <cstring>
#include <map>
#include <stdexcept>
#include <unordered_map>
namespace avm_draw {
namespace {
constexpr GUID pipelineTag = {0x3398714e, 0xd774, 0x459b, {0x89, 0x93, 0x5d, 0xdd, 0xbf, 0x67, 0x43, 0xdc}};
// Attach metadata to the real COM object. A new PSO reusing its address
// must not inherit any programs or root signatures from the previous one.
struct Tag final : IUnknown {
    std::atomic<ULONG> refs{1};
    Plan value;
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID id, void **result) override {
        if (!result)
            return E_POINTER;
        *result = nullptr;
        if (id != IID_IUnknown)
            return E_NOINTERFACE;
        *result = static_cast<IUnknown *>(this);
        AddRef();
        return S_OK;
    }
    ULONG STDMETHODCALLTYPE AddRef() override { return ++refs; }
    ULONG STDMETHODCALLTYPE Release() override {
        auto r = --refs;
        if (!r)
            delete this;
        return r;
    }
};
std::shared_ptr<const Bytes> intern(D3D12_SHADER_BYTECODE s) {
    if (!s.BytecodeLength)
        return {};
    if (!s.pShaderBytecode || s.BytecodeLength < 32 || s.BytecodeLength > 4u << 20)
        return {};
    auto *data = static_cast<const uint8_t *>(s.pShaderBytecode);
    if (memcmp(data, "DXBC", 4))
        return {};
    V hash{};
    memcpy(&hash, data + 4, 8);
    static auto *lock = new std::mutex;
    static auto *cache = new std::unordered_map<V, std::weak_ptr<const Bytes>>;
    std::lock_guard guard(*lock);
    auto &row = (*cache)[hash];
    auto orig = row.lock();
    if (orig && orig->size() == s.BytecodeLength && !memcmp(orig->data(), data, s.BytecodeLength))
        return orig;
    auto p = std::make_shared<Bytes>(data, data + s.BytecodeLength);
    row = p;
    return p;
}
} // namespace
Plan pipeline(PS *original) noexcept {
    if (!original)
        return {};
    Tag *p{};
    U bytes = sizeof(p);
    if (FAILED(original->GetPrivateData(pipelineTag, &bytes, &p)) || bytes != sizeof(p) || !p)
        return {};
    auto plan = p->value;
    p->Release();
    return plan;
}
void observePipeline(PS *original, const D3D12_PIPELINE_STATE_STREAM_DESC *src) noexcept try {
    if (!original || !src || !src->pPipelineStateSubobjectStream || !src->SizeInBytes ||
        src->SizeInBytes > 65536 || src->SizeInBytes % 8 || pipeline(original))
        return;
    auto *data = static_cast<const uint8_t *>(src->pPipelineStateSubobjectStream);
    size_t offsets[32]{};
    size_t sizes[32]{};
    using namespace std;
    for (size_t at = 0; at < src->SizeInBytes;) {
        U tag{};
        memcpy(&tag, data + at, 4);
        size_t size, alignment;
        if (tag >= std::size(offsets) || offsets[tag])
            return;
        switch (tag) {
#define FIELD(t, x)                                                                                          \
    case D3D12_PIPELINE_STATE_SUBOBJECT_TYPE_##t:                                                            \
        size = sizeof(x);                                                                                    \
        alignment = alignof(x);                                                                              \
        break
            FIELD(ROOT_SIGNATURE, Root *);
            FIELD(INPUT_LAYOUT, D3D12_INPUT_LAYOUT_DESC);
            FIELD(VS, D3D12_SHADER_BYTECODE);
            FIELD(PS, D3D12_SHADER_BYTECODE);
            FIELD(CS, D3D12_SHADER_BYTECODE);
            FIELD(AS, D3D12_SHADER_BYTECODE);
            FIELD(MS, D3D12_SHADER_BYTECODE);
            FIELD(GS, D3D12_SHADER_BYTECODE);
            FIELD(DS, D3D12_SHADER_BYTECODE);
            FIELD(HS, D3D12_SHADER_BYTECODE);
            FIELD(STREAM_OUTPUT, D3D12_STREAM_OUTPUT_DESC);
            FIELD(VIEW_INSTANCING, D3D12_VIEW_INSTANCING_DESC);
            FIELD(CACHED_PSO, D3D12_CACHED_PIPELINE_STATE);
            FIELD(BLEND, D3D12_BLEND_DESC);
            FIELD(SAMPLE_MASK, U);
            FIELD(RASTERIZER, D3D12_RASTERIZER_DESC);
            FIELD(RASTERIZER1, D3D12_RASTERIZER_DESC1);
            FIELD(RASTERIZER2, D3D12_RASTERIZER_DESC2);
            FIELD(DEPTH_STENCIL, D3D12_DEPTH_STENCIL_DESC);
            FIELD(DEPTH_STENCIL1, D3D12_DEPTH_STENCIL_DESC1);
            FIELD(DEPTH_STENCIL2, D3D12_DEPTH_STENCIL_DESC2);
            FIELD(IB_STRIP_CUT_VALUE, U);
            FIELD(PRIMITIVE_TOPOLOGY, U);
            FIELD(RENDER_TARGET_FORMATS, D3D12_RT_FORMAT_ARRAY);
            FIELD(DEPTH_STENCIL_FORMAT, DXGI_FORMAT);
            FIELD(SAMPLE_DESC, DXGI_SAMPLE_DESC);
            FIELD(NODE_MASK, U);
            FIELD(FLAGS, U);
#undef FIELD
        default:
            return;
        }
        at += alignment;
        if (at + size > src->SizeInBytes)
            return;
        offsets[tag] = at;
        sizes[tag] = size;
        at = (at + size + 7) & ~size_t(7);
    }
#define TYPE(tag) D3D12_PIPELINE_STATE_SUBOBJECT_TYPE_##tag
#define FETCH(t, x)                                                                                          \
    x{};                                                                                                     \
    if (offsets[TYPE(t)])                                                                                    \
    memcpy(&x, data + offsets[TYPE(t)], sizeof x)
    Root *FETCH(ROOT_SIGNATURE, root);
    D3D12_INPUT_LAYOUT_DESC FETCH(INPUT_LAYOUT, ia);
    D3D12_RT_FORMAT_ARRAY FETCH(RENDER_TARGET_FORMATS, rt);
    DXGI_FORMAT FETCH(DEPTH_STENCIL_FORMAT, dsv);
    D3D12_SHADER_BYTECODE FETCH(VS, vs);
    D3D12_SHADER_BYTECODE FETCH(PS, ps);
    D3D12_STREAM_OUTPUT_DESC FETCH(STREAM_OUTPUT, so);
    D3D12_VIEW_INSTANCING_DESC FETCH(VIEW_INSTANCING, views);
    U FETCH(PRIMITIVE_TOPOLOGY, topology);
#undef FETCH
    if (!root || !vs.BytecodeLength || !offsets[TYPE(PS)] || !ia.NumElements || !ia.pInputElementDescs ||
        ia.NumElements > 29 || topology != D3D12_PRIMITIVE_TOPOLOGY_TYPE_TRIANGLE || so.NumEntries ||
        so.NumStrides || views.ViewInstanceCount ||
        (dsv != DXGI_FORMAT_D32_FLOAT_S8X24_UINT && dsv != DXGI_FORMAT_D32_FLOAT))
        return;
    U role{};
#ifdef AVM_RISE_DRAW
    // The main Rise forward pass writes RT0. A draw with targets bound can
    // still be depth/stencil only. The linker verifies its output signature.
    if (rt.NumRenderTargets == 1 || rt.NumRenderTargets == 2)
        role = ps.BytecodeLength ? 2 : 0;
    else if (rt.NumRenderTargets == 4)
        role = ps.BytecodeLength ? 1 : 0;
    else if (rt.NumRenderTargets != 0)
        return;
#else
    switch (rt.NumRenderTargets) {
    case 0:
        break;
    case 5:
        role = 1;
        break;
    case 4:
        role = 2;
        break;
    case 3:
        role = 3;
        break;
    default:
        return;
    }
    if (role && !ps.BytecodeLength)
        return;
#endif
    for (U t : {TYPE(CS), TYPE(AS), TYPE(MS), TYPE(HS), TYPE(DS), TYPE(GS)})
        if (offsets[t]) {
            D3D12_SHADER_BYTECODE stage;
            memcpy(&stage, data + offsets[t], sizeof stage);
            if (stage.BytecodeLength)
                return;
        }
    bool slots[32]{}, position = false;
    for (U i = 0; i < ia.NumElements; i++) {
        auto &e = ia.pInputElementDescs[i];
        if (!e.SemanticName || e.InputSlot >= 32)
            return;
        if (!_strnicmp(e.SemanticName, "AVM", 3))
            return;
        if (!_stricmp(e.SemanticName, "POSITION") && e.SemanticIndex == 0 && e.InputSlot == 0 &&
            e.Format == DXGI_FORMAT_R32G32B32_FLOAT)
            position = true;
        slots[e.InputSlot] = true;
    }
    if (!position)
        return;
#ifdef AVM_RISE_DRAW
    if (!slots[1] || !slots[2])
        return;
#endif
    int slot = 30;
    while (slot >= 0 && (slots[slot] || slots[slot + 1]))
        slot--;
    if (slot < 0)
        return;
    auto p = std::make_shared<Pipeline>();
    p->vs = intern(vs);
    p->ps = intern(ps);
    if (!p->vs || (ps.BytecodeLength && !p->ps))
        return;
    p->root = root;
    p->role = role;
    p->observedAt = frame.load();
    p->slot = slot;
    p->targets = rt.NumRenderTargets;
    p->depth = dsv;
    p->stream.resize(src->SizeInBytes / 8);
    auto *base = reinterpret_cast<uint8_t *>(p->stream.data());
    memcpy(base, data, src->SizeInBytes);
    p->vpos = offsets[TYPE(VS)];
    p->ppos = offsets[TYPE(PS)];
    for (U t : {TYPE(VS), TYPE(PS), TYPE(CS), TYPE(AS), TYPE(MS), TYPE(HS), TYPE(DS), TYPE(GS),
                TYPE(CACHED_PSO), TYPE(VIEW_INSTANCING), TYPE(STREAM_OUTPUT)})
        if (offsets[t])
            memset(base + offsets[t], 0, sizes[t]);
    p->names.resize(ia.NumElements);
    p->elements.assign(ia.pInputElementDescs, ia.pInputElementDescs + ia.NumElements);
    for (U i = 0; i < ia.NumElements; i++) {
        p->names[i] = p->elements[i].SemanticName;
        p->elements[i].SemanticName = p->names[i].c_str();
    }
    p->elements.push_back({"AVMPOS", 0, DXGI_FORMAT_R32G32B32_FLOAT, U(slot), 0,
                           D3D12_INPUT_CLASSIFICATION_PER_VERTEX_DATA, 0});
    p->elements.push_back({"AVMLIMITS", 0, DXGI_FORMAT_R32G32B32A32_FLOAT, U(slot + 1), 0,
                           D3D12_INPUT_CLASSIFICATION_PER_VERTEX_DATA, 0});
    p->elements.push_back({"AVMSTYLE", 0, DXGI_FORMAT_R32G32B32A32_FLOAT, U(slot + 1), 16,
                           D3D12_INPUT_CLASSIFICATION_PER_VERTEX_DATA, 0});
    D3D12_INPUT_LAYOUT_DESC layout{p->elements.data(), U(p->elements.size())};
    memcpy(base + offsets[TYPE(INPUT_LAYOUT)], &layout, sizeof layout);
#undef TYPE
    auto *tag = new Tag;
    tag->value = std::move(p);
    auto hr = original->SetPrivateDataInterface(pipelineTag, tag);
    tag->Release();
    if (FAILED(hr))
        warn("pipeline metadata unavailable");
} catch (...) {
}
} // namespace avm_draw
