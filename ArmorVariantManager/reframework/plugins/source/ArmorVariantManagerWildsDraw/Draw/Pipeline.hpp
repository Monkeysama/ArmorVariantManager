#pragma once
#include "DrawMesh.hpp"
#include <windows.h>
#include <d3d12.h>
#include <wrl/client.h>
#include <atomic>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

namespace avm_draw {
using Microsoft::WRL::ComPtr;
using U = UINT;
using V = UINT64;
using PS = ID3D12PipelineState;
using Root = ID3D12RootSignature;
using L = ID3D12GraphicsCommandList;
using avm_wilds::Bytes;
struct State {
    PS *pso{};
    Root *root{};
    D3D12_INDEX_BUFFER_VIEW ib{};
    D3D12_VERTEX_BUFFER_VIEW vb[32]{};
    U key{}, top{}, rt{}, drawCount{};
    bool constant{}, resource{}, depth{};
};
struct Pipeline {
    std::vector<V> stream;
    std::vector<D3D12_INPUT_ELEMENT_DESC> elements;
    std::vector<std::string> names;
    ComPtr<Root> root;
    std::shared_ptr<const Bytes> vs, ps;
    size_t vpos{}, ppos{};
    U slot{}, role{}, targets{}, depth{}, observedAt{}, requestedAt{};
    std::atomic_bool requested{};
    std::atomic<int> status{};
    bool depthOnly{};
    ComPtr<PS> derived;
    std::string failure;
};
using Plan = std::shared_ptr<Pipeline>;
struct Override {
    PS *pso{};
    U slot{};
    D3D12_VERTEX_BUFFER_VIEW extra[2]{};
};
extern ComPtr<ID3D12Device2> device;
extern std::atomic_bool enabled, client;
extern std::atomic<U> frame;
extern std::atomic<U> watched[8192];
void observePipeline(PS *, const D3D12_PIPELINE_STATE_STREAM_DESC *) noexcept;
Plan pipeline(PS *) noexcept;
struct BuildStats {
    V sessionsReused{}, cachedStages{};
    V inputUs{}, verifyUs{}, launchUs{}, workerUs{}, outputUs{}, driverUs{}, maxDriverUs{};
};
void prestart() noexcept;
void build(std::vector<Plan> &, BuildStats &);
bool select(const State &, Override &) noexcept;
void tick(ID3D12CommandQueue *);
void reset();
void warn(const std::string &);
} // namespace avm_draw
