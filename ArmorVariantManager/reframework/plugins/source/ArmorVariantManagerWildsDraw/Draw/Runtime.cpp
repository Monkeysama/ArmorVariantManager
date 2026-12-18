#include "Pipeline.hpp"
#ifdef AVM_RISE_DRAW
#include "RiseMesh.hpp"
#include "../../Shared/GeneratedAssets.hpp"
#include <chrono>
#include "../../Shared/Pak.hpp"
#else
#include "../WildsAssets.hpp"
#endif
#include <algorithm>
#include <cmath>
#include <deque>
#include <filesystem>
#include <thread>
#include <unordered_map>
extern "C" {
#include <lauxlib.h>
#include <lua.h>
}
namespace avm_draw {
ComPtr<ID3D12Device2> device;
std::atomic_bool enabled{}, client{};
std::atomic<U> frame{}, watched[8192]{};
namespace {
namespace fs = std::filesystem;
using namespace avm_wilds;
struct Buffer {
    ComPtr<ID3D12Resource> resource;
    D3D12_VERTEX_BUFFER_VIEW view{};
};
Buffer upload(const void *bytes, size_t n, U stride) {
    D3D12_HEAP_PROPERTIES heap{D3D12_HEAP_TYPE_UPLOAD};
    heap.CreationNodeMask = heap.VisibleNodeMask = 1;
    D3D12_RESOURCE_DESC desc{D3D12_RESOURCE_DIMENSION_BUFFER, 0, n, 1, 1, 1, DXGI_FORMAT_UNKNOWN, {1, 0},
                             D3D12_TEXTURE_LAYOUT_ROW_MAJOR};
    Buffer b;
    if (!device || !n || n > (128u << 20) ||
        FAILED(device->CreateCommittedResource(&heap, D3D12_HEAP_FLAG_NONE, &desc,
                                               D3D12_RESOURCE_STATE_GENERIC_READ, nullptr,
                                               IID_PPV_ARGS(&b.resource))))
        throw std::runtime_error("cannot allocate vertex stream");
    void *p{};
    D3D12_RANGE empty{};
    if (FAILED(b.resource->Map(0, &empty, &p)))
        throw std::runtime_error("cannot upload vertex stream");
    memcpy(p, bytes, n);
    b.resource->Unmap(0, nullptr);
    b.view = {b.resource->GetGPUVirtualAddress(), U(n), stride};
    return b;
}
struct Model {
    std::string path, error;
    DrawMesh mesh;
    std::vector<Buffer> gpu;
    std::atomic<int> status{};
#ifdef AVM_RISE_DRAW
    U generation{};
    rise::FileStamp stamp;
    std::string digest;
    std::shared_ptr<Model> previous;
    bool reused{};
    // Forward-only slots have no depth pass to signal completeness. Remember
    // weak identities only, never revive an old draw, address or binding.
    std::map<U, std::vector<std::weak_ptr<Pipeline>>> forwardSets;
#endif
};
using ModelPtr = std::shared_ptr<Model>;
struct Pass {
    Plan plan;
    U seen;
#ifdef AVM_RISE_DRAW
    // Timestamp of a real draw with this linked pass, never the time of
    // a speculative request. Reset it after a culling gap.
    V readySince{};
#endif
};
struct Binding {
    std::vector<Pass> plans;
    U decisionFrame{};
    bool pending{};
    U changed{}, active{};
#ifdef AVM_RISE_DRAW
    bool forwardOnly{};
#endif
    std::string failure;
};
struct Subject {
    ModelPtr model;
    U touched{};
    std::map<U, V> addresses;
    std::map<U, Binding> slots;
#ifdef AVM_RISE_DRAW
    U instance{};
    bool registered{};
    std::string failure;
#endif
};
struct Effect {
    U uid{}, mappedAt{};
    std::shared_ptr<Subject> actor;
    std::string name;
    const DrawSlot *slot{};
    float hidden{};
    bool concealed{};
#ifdef AVM_RISE_DRAW
    bool outside{}, classified{}, awaitPasses{};
    U modifiedFrame{};
    V boundUs{};
    bool armed{};
#endif
    std::shared_ptr<Buffer> constants;
    std::array<float, 8> parameter{};
    U index{};
};
struct Release {
    U since;
    V value{};
    std::shared_ptr<void> held;
};
#ifdef AVM_RISE_DRAW
using Clock = std::chrono::steady_clock;
struct CachedModel {
    ModelPtr model;
    Clock::time_point until;
};
V micros() {
    return std::chrono::duration_cast<std::chrono::microseconds>(Clock::now().time_since_epoch()).count();
}
struct Stamp {
    V us{};
    U at{};
    void mark() { us = micros(); at = frame.load(); }
};
struct Timing {
    Stamp bind, checked, registered, mapped, armed, ready, write, hit;
};
#endif
struct Registry {
    std::mutex lock;
    std::map<U, std::shared_ptr<Subject>> actors;
    std::map<U, Effect> effects;
#ifdef AVM_RISE_DRAW
    std::map<U, U> instances; // render instance to live binding generation
    V conflicts{}, expired{}, layoutRejected{}, slotRejected{}, addressChanged{}, targetDraws{};
    V loads{}, readUs{}, parseUs{}, uploadUs{}, uploadedBytes{};
    V reads{}, readBytes{}, assetUs{};
    Timing action;
    std::deque<CachedModel> recent;
    V cachedBytes{}, modelHits{}, modelEvictions{}, staleModels{}, checkUs{};
    V unverified{}, offscreen{}, resumed{}, immediate{}, forwardMatches{}, returningHeld{}, mixed{};
#endif
    std::map<std::string, std::weak_ptr<Model>> models;
    std::map<std::array<float, 8>, std::weak_ptr<Buffer>> ramps;
    std::vector<Release> retired;
    std::vector<Plan> jobs;
    std::deque<ModelPtr> assets;
    bool loading{}, linking{};
    ComPtr<ID3D12Fence> fence;
    V signal{}, hits{}, suppressed{}, misses{}, compiled{}, rejected{}, commands{}, lastHit{};
    U serial{}, firstNew{}, lastNew{}, firstSubject{}, firstDraw{}, firstPipeline{}, firstHit{};
    V late{}, held{}, unseen{};
    U batches{}, firstBatch{}, firstReady{}, maxQueueFrames{};
    BuildStats times;
    ComPtr<ID3D12CommandQueue> queue;
};
Registry &db() {
    static auto *p = new Registry;
    return *p;
}
void release(std::shared_ptr<void> p) {
    if (p)
        db().retired.push_back({frame.load(), 0, std::move(p)});
}
#ifdef AVM_RISE_DRAW
// Subjects, pass histories and GPU addresses never enter the cache. The
// retired subject holds its own reference until the recording fence passes.
void trim(Registry &d) {
    auto now = Clock::now();
    while (!d.recent.empty() && (d.recent.front().until <= now ||
           d.cachedBytes > (32u << 20) || d.recent.size() > 8)) {
        d.cachedBytes -= d.recent.front().model->gpu.front().view.SizeInBytes;
        d.recent.pop_front();
        ++d.modelEvictions;
    }
}
void remember(Registry &d, const Subject &a) {
    const auto &m = a.model;
    if (!a.registered || !a.failure.empty() || a.addresses.empty() || !a.addresses.begin()->second ||
        m->status != 1 || (!m->stamp && m->digest.empty()))
        return;
    m->forwardSets.clear();
    for (const auto &[slot, b] : a.slots) {
        if (!b.forwardOnly || !b.failure.empty() || b.plans.empty())
            continue;
        auto &set = m->forwardSets[slot];
        for (const auto &pass : b.plans)
            set.push_back(pass.plan);
    }
    // Keep recently drawn armour through a short hunt or menu visit. Only
    // another confirmed use renews this lease. reset() still clears it.
    d.recent.push_back({m, Clock::now() + std::chrono::minutes(6)});
    d.cachedBytes += m->gpu.front().view.SizeInBytes;
    trim(d);
}
void reuse(Registry &d, Model &m) {
    trim(d);
    for (auto i = d.recent.begin(); i != d.recent.end(); ++i) {
        if (i->model->generation == m.generation && i->model->path == m.path) {
            d.cachedBytes -= i->model->gpu.front().view.SizeInBytes;
            m.previous = std::move(i->model);
            d.recent.erase(i);
            break;
        }
    }
}
#endif
void drop(U uid) {
    auto &d = db();
    auto i = d.actors.find(uid);
    if (i != d.actors.end()) {
        release(i->second);
#ifdef AVM_RISE_DRAW
        auto instance = i->second->instance;
        rise::traffic.watched[instance] = false;
        d.instances.erase(instance);
#else
        --watched[uid & 8191];
#endif
        d.actors.erase(i);
    }
}
void load(const ModelPtr &asset) try {
    auto root = fs::current_path();
#ifdef AVM_RISE_DRAW
    auto rel = "natives/stm/" + asset->path + ".2109148288";
    const auto start = Clock::now();
    auto prior = std::move(asset->previous);
    const auto file = root / fs::u8path(rel);
    asset->stamp = rise::stamp(file);
    bool hit = prior && asset->stamp && asset->stamp == prior->stamp;
    Bytes bytes;
    if (!hit) {
        auto readStart = Clock::now();
        bytes = ::read_asset(root, rel);
        const auto readTime = Clock::now() - readStart;
        {
            auto &d = db();
            std::lock_guard guard(d.lock);
            ++d.reads;
            d.readBytes += bytes.size();
            d.assetUs += std::chrono::duration_cast<std::chrono::microseconds>(readTime).count();
        }
        if (asset->stamp != rise::stamp(file))
            throw std::runtime_error("Rise mesh changed while loading");
        if (!asset->stamp) {
            // Packed assets and files without a reliable change stamp must
            // still resolve through the current override order.
            asset->digest = generated_assets::sha(bytes);
            hit = prior && prior->digest == asset->digest;
        }
    }
    using Us = std::chrono::microseconds;
    const auto parsed = Clock::now();
    if (hit) {
        // Position vectors were released after upload. Copy only metadata
        // and ComPtr references, never the old subject or mutable slot state.
        asset->reused = true;
        asset->mesh = prior->mesh;
        asset->forwardSets = prior->forwardSets;
        asset->gpu = prior->gpu;
        auto &d = db();
        std::lock_guard guard(d.lock);
        ++d.modelHits;
        d.checkUs += std::chrono::duration_cast<Us>(Clock::now() - start).count();
        if (!d.action.hit.us)
            d.action.checked.mark();
        asset->status = 1;
        return;
    }
    asset->mesh = rise::parse(bytes);
    const auto uploading = Clock::now();
#else
    auto rel = asset->path + ".241111606";
    auto mesh = avm_wilds::read_asset(root, "natives/stm/" + rel);
    auto stream =
        needs_streaming(mesh) ? avm_wilds::read_asset(root, "natives/stm/streaming/" + rel) : Bytes{};
    asset->mesh = read_draw_mesh(mesh, stream);
#endif
    for (auto &buffer : asset->mesh.buffers) {
        asset->gpu.push_back(upload(buffer.positions.data(), buffer.positions.size(), 12));
        Bytes{}.swap(buffer.positions);
    }
#ifdef AVM_RISE_DRAW
    auto done = Clock::now();
    auto &d = db();
    std::lock_guard guard(d.lock);
    ++d.loads;
    if (prior)
        ++d.staleModels;
    d.readUs += std::chrono::duration_cast<Us>(parsed - start).count();
    d.parseUs += std::chrono::duration_cast<Us>(uploading - parsed).count();
    d.uploadUs += std::chrono::duration_cast<Us>(done - uploading).count();
    d.uploadedBytes += asset->gpu.front().view.SizeInBytes;
    if (!d.action.hit.us)
        d.action.checked.mark();
#endif
    asset->status = 1;
} catch (const std::exception &e) {
    asset->error = e.what();
    asset->status = -1;
}
#ifdef AVM_RISE_DRAW
// Verify the private compiler once after two stable local equipment samples
// or on first demand. No speculative mesh reads or program generation.
void prepareCompiler(bool fresh = false) noexcept try {
    // A real request for a new component can arrive long after the initial
    // compiler expired. Overlap its startup with the background mesh read.
    // Never keep it alive with a timer or wake it for repeated cached edits.
    static std::atomic<V> next{};
    auto prior = next.load();
    auto now = micros();
    if (prior && (!fresh || now < prior))
        return;
    if (next.compare_exchange_strong(prior, now + 25000000)) {
        if (!prior)
            rise::traffic.prepareFrame = frame.load();
        std::thread(prestart).detach();
    }
} catch (...) {
    // A real request retries startup through the guarded build path.
}
#endif
void loadNext() {
    auto &d = db();
    for (;;) {
        ModelPtr m;
        {
            std::lock_guard g(d.lock);
            if (d.assets.empty()) {
                d.loading = false;
                return;
            }
            m = std::move(d.assets.front());
            d.assets.pop_front();
        }
        if (m.use_count() > 1) {
            load(m);
#ifndef AVM_RISE_DRAW
            static std::once_flag started;
            if (m->status == 1 && enabled)
                std::call_once(started, prestart);
#endif
        }
    }
}
void link(std::vector<Plan> jobs) {
    BuildStats t;
    auto began = frame.load();
#ifdef AVM_RISE_DRAW
    // Send expensive stages first so that worker lanes do not finish with
    // multiple large colour shaders queued behind small depth-only jobs.
    auto size = [](const Plan &p) { return p->vs->size() + (p->ps ? p->ps->size() : 0); };
    std::sort(jobs.begin(), jobs.end(), [&](auto &a, auto &b) { return size(a) > size(b); });
#endif
    build(jobs, t);
    auto &d = db();
    std::lock_guard g(d.lock);
    if (!d.batches++)
        d.firstBatch = began;
    for (auto &v : jobs) {
        d.maxQueueFrames = std::max(d.maxQueueFrames, began - v->requestedAt);
        if (v->status == 1) {
            if (!d.compiled++)
                d.firstReady = frame.load();
        } else
            ++d.rejected;
    }
    d.times.sessionsReused += t.sessionsReused;
    d.times.cachedStages += t.cachedStages;
    d.times.inputUs += t.inputUs;
    d.times.verifyUs += t.verifyUs;
    d.times.launchUs += t.launchUs;
    d.times.workerUs += t.workerUs;
    d.times.outputUs += t.outputUs;
    d.times.driverUs += t.driverUs;
    d.times.maxDriverUs = std::max(d.times.maxDriverUs, t.maxDriverUs);
    d.linking = false;
}
void collect(Registry &d, ID3D12CommandQueue *queue) {
    if (d.retired.empty())
        return;
    if (!d.fence && FAILED(device->CreateFence(0, D3D12_FENCE_FLAG_NONE, IID_PPV_ARGS(&d.fence))))
        return;
    auto done = d.fence->GetCompletedValue();
    std::erase_if(d.retired, [&](auto &r) { return r.value && done >= r.value; });
    // Allow outstanding recording lists to submit before the retirement fence.
    V fence{};
    for (auto &item : d.retired)
        if (!item.value && frame - item.since >= 8) {
            if (!fence) {
                if (FAILED(queue->Signal(d.fence.Get(), ++d.signal)))
                    return;
                fence = d.signal;
            }
            item.value = fence;
        }
}
const DrawSlot *locate(U token, Effect &e) {
    auto &d = db();
    auto it = d.actors.find(e.uid);
    if (it == d.actors.end() || it->second != e.actor)
        return nullptr;
    auto &a = *e.actor;
    a.touched = frame.load();
    if (a.model->status != 1)
        return nullptr;
    if (!e.slot) {
        auto &map = a.model->mesh.slots;
        auto s = map.find(e.name);
        if (s == map.end())
            return nullptr;
        e.slot = &s->second;
        e.mappedAt = frame.load();
#ifdef AVM_RISE_DRAW
        if (!d.action.hit.us)
            d.action.mapped.mark();
#endif
        a.slots[e.slot->material].active = token;
    }
    return e.slot;
}
} // namespace
void reset() {
    auto &d = db();
    std::lock_guard g(d.lock);
    enabled = false;
    for (auto &[id, e] : d.effects)
        release(e.constants);
    d.effects.clear();
    while (!d.actors.empty())
        drop(d.actors.begin()->first);
    for (auto &j : d.jobs)
        j->requested = false;
    d.jobs.clear();
    d.assets.clear();
#ifdef AVM_RISE_DRAW
    d.recent.clear();
    d.cachedBytes = 0;
#endif
    d.models.clear();
    d.ramps.clear();
}
void tick(ID3D12CommandQueue *queue) {
    auto &d = db();
    std::lock_guard g(d.lock);
    if (!d.queue)
        d.queue = queue;
    if (d.queue.Get() != queue) {
        enabled = false;
        return;
    }
    collect(d, queue);
#ifdef AVM_RISE_DRAW
    if (!d.recent.empty() && frame % 60 == 0)
        trim(d);
#endif
    // Finish jobs that were already queued when the last slot was released.
    if (!enabled && d.jobs.empty())
        return;
#ifdef AVM_RISE_DRAW
    for (auto &[id, actor] : d.actors)
        if (!actor->registered && actor->model->status == 1) {
            rise::traffic.watched[actor->instance] = true;
            actor->registered = true;
            if (!d.action.hit.us)
                d.action.registered.mark();
        }
#endif
    if (!d.loading && !d.assets.empty()) {
        std::thread(loadNext).detach();
        d.loading = true;
    }
    // Bound coalescing latency when a busy scene keeps discovering new draws.
#ifdef AVM_RISE_DRAW
    // The first mesh of a group can draw while its siblings are loading.
    // Give late registrants one recording pass, with a hard four-frame bound
    // for hidden, off-screen or unmatchable siblings.
    const bool flush = !d.jobs.empty() && (frame - d.firstNew >= 4 ||
        (!d.loading && frame - d.lastNew >= 1 && std::all_of(d.effects.begin(), d.effects.end(),
            [](const auto &item) {
                const auto &e = item.second;
                if (!e.slot)
                    return false;
                const auto &binding = e.actor->slots.at(e.slot->material);
                return !binding.plans.empty() || e.outside;
            })));
#else
    const bool flush = frame - d.lastNew >= 2 || frame - d.firstNew >= 5;
#endif
    if (!d.linking && !d.jobs.empty() && flush) {
        auto n = std::min<size_t>(d.jobs.size(), 128);
        std::vector<Plan> list(d.jobs.begin(), d.jobs.begin() + n);
        std::thread(link, std::move(list)).detach();
        d.linking = true;
        d.jobs.erase(d.jobs.begin(), d.jobs.begin() + n);
    }
    if (frame % 120 == 0) {
        for (auto it = d.actors.begin(); it != d.actors.end();) {
            auto &a = *it->second;
            auto uid = it++->first;
            if (frame - a.touched > 600)
                drop(uid);
        }
        std::erase_if(d.ramps, [](const auto &i) { return i.second.expired(); });
        std::erase_if(d.models, [](const auto &i) { return i.second.expired(); });
    }
}
bool select(const State &state, Override &out) noexcept try {
    if (!enabled)
        return false;
    auto &d = db();
    std::lock_guard guard(d.lock);
#ifdef AVM_RISE_DRAW
    const U slot = state.key >> 24, instance = state.key & 0xffffff;
    auto owner = d.instances.find(instance);
    auto it = owner == d.instances.end() ? d.actors.end() : d.actors.find(owner->second);
    if (it == d.actors.end() || !it->second->registered ||
        !rise::sameInstance(it->second->instance, state.key)) {
        ++d.expired;
        return false;
    }
    auto &a = *it->second;
    if (!a.failure.empty())
        return false;
    const auto &m = a.model->mesh;
    constexpr U index = 0;
    if (!rise::matches(m, state)) {
        a.failure = "Rise instance layout changed";
        ++d.layoutRejected;
        ++d.misses;
        return false;
    }
    if (!m.buffers.front().maxDraws.count(slot)) {
        ++d.slotRejected;
        return false;
    }
    if (a.addresses[index] && a.addresses[index] != state.ib.BufferLocation) {
        a.failure = "Rise instance index allocation changed";
        ++d.addressChanged;
        ++d.misses;
        return false;
    }
#else
    U uid = state.key & 0xffffff, slot = state.key >> 24;
    auto it = d.actors.find(uid);
    if (it == d.actors.end())
        return false;
    auto &a = *it->second;
    if (a.model->status != 1)
        return false;
    const auto &m = a.model->mesh;
    if (!state.ib.BufferLocation ||
        state.ib.Format != (m.indexWidth == 2 ? DXGI_FORMAT_R16_UINT : DXGI_FORMAT_R32_UINT))
        return false;
    U index = ~0u;
    for (U i = 0; i < m.buffers.size(); ++i)
        if (state.ib.SizeInBytes == m.buffers[i].indexBytes) {
            if (index != ~0u)
                return false;
            index = i;
        }
    if (index == ~0u)
        return false;
#endif
    const auto &limits = m.buffers[index].maxDraws;
    auto limit = limits.find(slot);
    if (limit == limits.end())
        return false;
    auto &b = a.slots[slot];
    // The high byte of the root constant identifies the material for the
    // entire indirect batch. Bound it by this LOD stream's submesh counts.
    if (state.drawCount > limit->second) {
        b.failure = "indirect count exceeds slot: " + std::to_string(state.drawCount) + "/" +
                    std::to_string(limit->second);
        ++d.misses;
        return false;
    }
    auto &address = a.addresses[index];
    if (address && address != state.ib.BufferLocation) {
        // Do not carry an active effect over to an unrelated allocation with
        // the same component index and byte count during a model replacement.
        if (b.active) {
            b.failure = "changed index buffer";
            ++d.misses;
            return false;
        }
        b.plans.clear();
        b.failure.clear();
    }
    address = state.ib.BufferLocation;
    Effect *fx{};
    if (b.active) {
        auto e = d.effects.find(b.active);
        if (e != d.effects.end() && e->second.actor == it->second)
            fx = &e->second;
    }
    bool cover = fx && fx->hidden >= 1.f;
    if (!d.commands)
        d.firstDraw = frame.load();
    ++d.commands;
    auto plan = pipeline(state.pso);
    if (!plan || plan->root.Get() != state.root || plan->targets != state.rt) {
        ++d.misses;
        b.failure = "unrecognized graphics pipeline";
        return cover;
    }
    auto f = frame.load();
    auto pass = std::find_if(b.plans.begin(), b.plans.end(), [&](const Pass &p) { return p.plan == plan; });
    if (pass == b.plans.end()) {
        if (b.plans.size() >= 64) {
            b.failure = "too many pipelines";
            return cover;
        }
        b.plans.push_back({plan, f});
        b.changed = f;
#ifdef AVM_RISE_DRAW
        pass = std::prev(b.plans.end());
#endif
    } else {
#ifdef AVM_RISE_DRAW
        if (f - pass->seen >= 8)
            pass->readySince = 0;
#endif
        pass->seen = f;
    }
#ifdef AVM_RISE_DRAW
    if (!pass->readySince && plan->status == 1)
        pass->readySince = micros();
    if (!fx)
        return false;
    ++d.targetDraws;
#endif
    if (!plan->requested.exchange(true)) {
        if (d.jobs.empty())
            d.firstNew = f;
        plan->requestedAt = f;
        if (!d.firstPipeline || plan->observedAt < d.firstPipeline)
            d.firstPipeline = plan->observedAt;
        d.jobs.push_back(plan);
        d.lastNew = f;
    }
    if (!fx || fx->hidden <= 0)
        return false;
    if (cover) {
        ++d.suppressed;
        return true;
    }
    // A new LOD or light can submit an unseen pass during playback. A missing
    // PSO is not a request to discard one draw. Keep the slot at its source
    // visibility until all recent passes are usable. Latch that decision for
    // the frame, even if the compiler finishes between depth and color.
    if (b.decisionFrame != f) {
        b.decisionFrame = f;
        b.pending = std::any_of(b.plans.begin(), b.plans.end(),
                                [&](const Pass &p) { return f - p.seen < 8 && p.plan->status != 1; });
    }
    if (plan->status != 1 || !fx->constants) {
        ++d.late;
        b.pending = true;
    }
#ifdef AVM_RISE_DRAW
    // After complete culling, discover the returning set as a unit. A
    // previously linked depth PSO must not get ahead of a new colour PSO.
    if (fx->awaitPasses) {
        ++d.returningHeld;
        b.pending = true;
    }
#endif
    if (b.pending) {
#ifdef AVM_RISE_DRAW
        if (fx->modifiedFrame == f)
            ++d.mixed;
#endif
        ++d.held;
        return fx->concealed;
    }
    auto &possible = fx->slot->buffers;
    if (std::find(possible.begin(), possible.end(), index) == possible.end()) {
        ++d.misses;
        b.failure = "slot does not reference active vertex stream";
        return fx->concealed;
    }
#ifdef AVM_RISE_DRAW
    fx->modifiedFrame = f;
    if (!d.action.hit.us)
        d.action.hit.mark();
#endif
    fx->concealed = false;
    out.pso = plan->derived.Get();
    out.slot = plan->slot;
    out.extra[0] = a.model->gpu[index].view;
    out.extra[1] = {fx->constants->view.BufferLocation + 32ull * fx->index, 32, 0};
    if (!d.hits)
        d.firstHit = f;
    ++d.hits;
    d.lastHit = f;
    return true;
} catch (...) {
    return false;
}

namespace {
std::shared_ptr<Subject> watch(U uid, const std::string &path, U instance, U generation) {
    if (!uid || uid > 0xffffff || path.empty() || path.size() > 512 || !path.ends_with(".mesh") ||
        path.find("..") != path.npos || path.find(':') != path.npos || path.front() == '/' ||
        path.front() == '\\')
        return {};
    auto &d = db();
    if (!d.firstSubject)
        d.firstSubject = frame.load();
#ifdef AVM_RISE_DRAW
    auto previous = d.instances.find(instance);
    if (!instance || instance >= 0xffff ||
        (previous != d.instances.end() && previous->second != uid)) {
        ++d.conflicts;
        if (previous != d.instances.end())
            d.actors.at(previous->second)->failure = "duplicate Rise instance";
        return {};
    }
#endif
    auto i = d.actors.find(uid);
    if (i != d.actors.end() && i->second->model->path == path) {
#ifdef AVM_RISE_DRAW
        if (i->second->instance != instance || i->second->model->generation != generation)
            return {};
#endif
        i->second->touched = frame.load();
        return i->second;
    }
    drop(uid);
    if (d.actors.size() >= 512)
        return {};
    auto a = std::make_shared<Subject>();
#ifdef AVM_RISE_DRAW
    a->instance = instance;
    d.instances.emplace(instance, uid);
    // A new logical component generation can refer to different bytes at the
    // same path. Never revive a retired model by filename on Rise.
    a->model = std::make_shared<Model>();
    a->model->path = path;
    a->model->generation = generation;
    reuse(d, *a->model);
    d.assets.push_back(a->model);
#else
    auto &weak = d.models[path];
    a->model = weak.lock();
    if (!a->model) {
        auto m = std::make_shared<Model>();
        m->path = path;
        weak = m;
        a->model = m;
        d.assets.push_back(m);
    }
    ++watched[uid & 8191];
#endif
    a->touched = frame.load();
    d.actors[uid] = a;
    enabled = true;
#ifdef AVM_RISE_DRAW
    // If the user acts before the stable local sample, overlap compiler
    // startup with the first mesh read. No programs are requested here.
    prepareCompiler(uid == generation && d.effects.empty());
    // The first binding still waits for the render hook. Subsequent requests
    // can verify the file generation without losing a Present to queueing.
    if (d.queue && !d.loading) {
        std::thread(loadNext).detach();
        d.loading = true;
    }
#endif
    return a;
}
int bind(lua_State *L) {
    U uid = U(luaL_checkinteger(L, 1));
    auto *path = luaL_checkstring(L, 2);
    auto *name = luaL_optstring(L, 3, nullptr);
#ifdef AVM_RISE_DRAW
    U instance = U(luaL_checkinteger(L, 4));
    U generation = U(luaL_checkinteger(L, 5));
    if (!generation)
        return 0;
#else
    U instance = 0, generation = 0;
#endif
    auto &d = db();
    std::lock_guard g(d.lock);
#ifdef AVM_RISE_DRAW
    if (d.effects.empty()) {
        d.action = {};
        d.action.bind.mark();
    }
#endif
    auto a = watch(uid, path, instance, generation);
    if (!a)
        return 0;
    if (!name) {
        lua_pushboolean(L, true);
        return 1;
    }
    auto token = ++d.serial;
    auto &e = d.effects[token];
    e.actor = a;
    e.name = name;
    e.uid = uid;
#ifdef AVM_RISE_DRAW
    e.boundUs = micros();
#endif
    lua_pushinteger(L, token);
    return 1;
}
int failure(lua_State *L, const std::string &why) {
    lua_pushstring(L, "failed");
    lua_pushstring(L, why.c_str());
    return 2;
}
#ifdef AVM_RISE_DRAW
bool sameForwardSet(const Model &m, U slot, const Binding &b, U now) {
    auto it = m.forwardSets.find(slot);
    if (it == m.forwardSets.end() || it->second.size() != b.plans.size())
        return false;
    // Reordering is allowed. All unique plans must still be live and have
    // been observed again in this frame, including any auxiliary passes.
    for (const auto &pass : b.plans) {
        if (pass.seen != now || pass.plan->status != 1 ||
            std::none_of(it->second.begin(), it->second.end(),
                [&](const auto &weak) { return weak.lock() == pass.plan; }))
            return false;
    }
    return true;
}
#endif
int poll(lua_State *L) {
    U token = U(luaL_checkinteger(L, 1));
    auto &d = db();
    std::lock_guard g(d.lock);
    auto it = d.effects.find(token);
    if (it == d.effects.end())
        return failure(L, "expired binding");
    auto &e = it->second;
    auto s = locate(token, e);
    auto &m = *e.actor->model;
    if (m.status == -1)
        return failure(L, m.error);
    if (m.status == 0) {
        lua_pushstring(L, "loading");
        return 1;
    }
    if (!s)
        return failure(L, "missing mesh slot or expired subject");
#ifdef AVM_RISE_DRAW
    if (!e.actor->failure.empty())
        return failure(L, e.actor->failure);
    if (!e.actor->registered) {
        rise::traffic.watched[e.actor->instance] = true;
        e.actor->registered = true;
        if (!d.action.hit.us)
            d.action.registered.mark();
    }
#endif
    auto &b = e.actor->slots[s->material];
    if (b.active != token)
        return failure(L, "slot ownership changed");
    if (!b.failure.empty())
        return failure(L, b.failure);
#ifdef AVM_RISE_DRAW
    // On a verified generation the current colour/depth submissions can
    // prove readiness without another Present. Never reuse old pass plans.
    bool anyPass = false, ready = true;
    V latest = 0;
    bool witnessed = !e.outside;
#else
    bool ready = frame - b.changed >= 3;
#endif
    bool color = false, forward = false, depth = false;
    auto now = frame.load();
    bool screen = false;
    for (const auto &pass : b.plans) {
        auto &p = pass.plan;
        auto seen = pass.seen;
        // Do not wait on a retired LOD or a sun shadow when the camera has
        // never submitted this part. Keep its binding for later discovery.
        if (now - seen >= 8)
            continue;
#ifdef AVM_RISE_DRAW
        anyPass = true;
        witnessed = witnessed && pass.readySince >= e.boundUs;
        latest = std::max(latest, pass.readySince);
#endif
        auto status = p->status.load();
        if (status < 0)
            return failure(L, p->failure);
        if ((status == 0 || !p->depthOnly) && (p->role == 1 || p->role == 2))
            screen = true;
        if (status != 1) {
            ready = false;
            continue;
        }
        if (p->depthOnly || p->role == 3) {
            if (p->depth != DXGI_FORMAT_D32_FLOAT)
                depth = true;
        } else if (p->role == 2)
            forward = true;
        else if (p->role == 1)
            color = true;
    }
    // Alpha-blended draws often have no depth pass. Shadow submission is
    // conditional on the light and can disappear while a mesh is occluded.
    // A hidden slot can only be discovered once Lua arms suppression and
    // enables submission. Let it see several presents before deciding the
    // current LOD has no screen draw. Lua chooses whether to retain it.
    bool unseen = !screen && now - e.mappedAt >= 8;
#ifdef AVM_RISE_DRAW
    // A matching sibling draw or a generation-checked model with a previous
    // full layout match identifies a temporarily occluded component. Neither
    // an unobserved new component nor a changed layout can use this path.
    const bool verified = m.reused || (!e.actor->addresses.empty() && e.actor->addresses.begin()->second);
    bool outside = unseen && verified;
    if (unseen && !verified) {
        ++d.unverified;
        ++d.unseen;
    }
    if (outside && !anyPass)
        e.awaitPasses = true;
    if (outside && !e.outside && ready) {
        ++d.offscreen;
        e.outside = true;
    }
    const bool matched = ready && now == b.changed && m.reused && forward && !color && !depth &&
                         sameForwardSet(m, s->material, b, now);
    if (now == b.changed && !(matched || (m.reused && depth && (forward || color))))
        ready = false;
    ready = ready && (outside || forward || (color && depth));
    // A light can see the mesh even while the camera remains occluded.
    if (ready && anyPass)
        e.awaitPasses = false;
    if (ready && screen)
        b.forwardOnly = forward && !depth && !color;
    if (ready && !e.classified) {
        if (matched)
            ++d.forwardMatches;
        if (now == b.changed && !outside)
            ++d.immediate;
        e.classified = true;
        if (!d.action.hit.us)
            d.action.ready.mark();
    }
    if (ready && screen && e.outside) {
        ++d.resumed;
        e.outside = false;
    }
    // A forward-only shader can still be fully opaque on Rise.
    forward = forward && !depth;
    lua_pushstring(L, ready ? (outside ? "offscreen" : "ready") :
                       unseen && !verified ? "unseen" : "mapped");
#else
    if (unseen)
        ++d.unseen;
    ready = ready && (forward || (color && depth));
    lua_pushstring(L, ready ? "ready" : unseen ? "unseen" : "mapped");
#endif
    for (auto v : s->bounds)
        lua_pushnumber(L, v);
    lua_pushboolean(L, forward && !color);
#ifdef AVM_RISE_DRAW
    // Only credit the time since the last actual, linked draw required
    // for this slot. Never advance past compilation or a missing pass.
    if (ready && !outside && witnessed && latest) {
        lua_pushinteger(L, static_cast<lua_Integer>(micros() - latest));
        return 9;
    }
#endif
    return 8;
}
int set(lua_State *L) {
    U token = U(luaL_checkinteger(L, 1));
    float hidden = float(luaL_checknumber(L, 2));
    int style = int(luaL_checkinteger(L, 3));
    if (!std::isfinite(hidden) || hidden < 0 || hidden > 1 || style < 1 || style > 3)
        return 0;
    std::array<float, 8> p{};
    if (hidden > 0 && hidden < 1) {
        for (int k = 0; k < 6; ++k) {
            p[k] = float(luaL_checknumber(L, 4 + k));
            if (!std::isfinite(p[k]))
                return 0;
        }
        float height = std::max(.00001f, p[4] - p[1]), scale = std::max({height, p[3] - p[0], p[5] - p[2]});
        p[6] = p[1];
        p[7] = 1 / height;
        for (int k = 0; k < 3; ++k)
            p[k] = (p[k] + p[k + 3]) * .5f;
        p[3] = 1 / scale;
        p[4] = float(style);
        p[5] = 0;
    }
    auto &d = db();
    std::lock_guard g(d.lock);
    auto it = d.effects.find(token);
    if (it == d.effects.end())
        return 0;
    auto &e = it->second;
    if (!locate(token, e))
        return 0;
    auto &binding = e.actor->slots[e.slot->material];
    if (binding.active != token || !binding.failure.empty())
        return 0;
    if (hidden > 0 && hidden < 1) {
        if (!e.constants || e.parameter != p) {
            // All members of a transition have the same reference box and style.
            // Use one immutable upload instead of allocating on every slot.
            auto &weak = d.ramps[p];
            auto buffer = weak.lock();
            if (!buffer) {
                std::vector<std::array<float, 8>> data(1025, p);
                for (size_t i = 0; i < data.size(); ++i)
                    data[i][5] = float(i) / 1024;
                buffer = std::make_shared<Buffer>(upload(data.data(), data.size() * 32, 0));
                weak = buffer;
            }
            release(e.constants);
            e.constants = std::move(buffer);
            e.parameter = p;
        }
#ifdef AVM_RISE_DRAW
        if (!d.action.write.us)
            d.action.write.mark();
#endif
        e.index = std::clamp(U((1 - hidden) * 1024 + .5f), 1u, 1023u);
    }
#ifdef AVM_RISE_DRAW
    if (!e.armed && !d.action.hit.us)
        d.action.armed.mark();
    e.armed = true;
#endif
    if (hidden == 0.f || hidden == 1.f)
        e.concealed = hidden == 1.f;
    e.hidden = hidden;
    lua_pushboolean(L, true);
    return 1;
}
int unbind(lua_State *L) {
    U token = U(luaL_checkinteger(L, 1));
    auto &d = db();
    std::lock_guard g(d.lock);
    auto it = d.effects.find(token);
    if (it != d.effects.end()) {
        auto &e = it->second;
        if (e.slot) {
            auto &b = e.actor->slots[e.slot->material];
            if (b.active == token)
                b.active = 0;
        }
        release(e.constants);
        d.effects.erase(it);
    }
    return 0;
}
#ifdef AVM_RISE_DRAW
int forget(lua_State *L) {
    auto uid = U(luaL_checkinteger(L, 1));
    auto &d = db();
    std::lock_guard g(d.lock);
    auto it = d.actors.find(uid);
    if (it != d.actors.end() && lua_toboolean(L, 2))
        remember(d, *it->second);
    drop(uid);
    if (d.actors.empty()) {
        enabled = false;
        d.ramps.clear();
        d.assets.clear();
    }
    return 0;
}
#endif
int stats(lua_State *L) {
    auto &d = db();
    std::lock_guard g(d.lock);
    lua_createtable(L, 0, 32);
    auto field = [&](const char *k, V value) {
        lua_pushinteger(L, value);
        lua_setfield(L, -2, k);
    };
    field("subjects", d.actors.size());
    field("effects", d.effects.size());
#ifdef AVM_RISE_DRAW
    field("indirect", rise::traffic.indirect);
    field("eligible", rise::traffic.eligible);
    field("candidates", rise::traffic.candidates);
    field("instanceConflicts", d.conflicts);
    field("expiredCandidates", d.expired);
    field("layoutRejected", d.layoutRejected);
    field("slotRejected", d.slotRejected);
    field("addressChanged", d.addressChanged);
    field("targetDraws", d.targetDraws);
    field("modelLoads", d.loads);
    field("assetReads", d.reads);
    field("assetBytes", d.readBytes);
    field("assetUs", d.assetUs);
    field("sampleUs", micros());
    auto mark = [&](const char *name, Stamp value) {
        field((std::string(name) + "Us").c_str(), value.us);
        field((std::string(name) + "Frame").c_str(), value.at);
    };
    mark("bind", d.action.bind);
    mark("checked", d.action.checked);
    mark("registered", d.action.registered);
    mark("mapped", d.action.mapped);
    mark("armed", d.action.armed);
    mark("groupReady", d.action.ready);
    mark("firstWrite", d.action.write);
    mark("replaced", d.action.hit);
    field("modelReadUs", d.readUs);
    field("modelParseUs", d.parseUs);
    field("modelUploadUs", d.uploadUs);
    field("uploadedBytes", d.uploadedBytes);
    field("prepareFrame", rise::traffic.prepareFrame);
    field("preparedFrame", rise::traffic.preparedFrame);
    field("prepareUs", rise::traffic.prepareUs);
    field("prestarts", rise::traffic.restarts);
    field("prestartUs", rise::traffic.restartUs);
    field("unverified", d.unverified);
    field("offscreen", d.offscreen);
    field("resumed", d.resumed);
    field("returningHeld", d.returningHeld);
    field("mixedPasses", d.mixed);
    field("immediate", d.immediate);
    field("forwardMatches", d.forwardMatches);
    field("modelHits", d.modelHits);
    field("modelCheckUs", d.checkUs);
    field("modelEvictions", d.modelEvictions);
    field("staleModels", d.staleModels);
    field("cachedBytes", d.cachedBytes);
    field("cachedModels", d.recent.size());
#endif
    field("commands", d.commands);
    field("ready", d.compiled);
    field("rejected", d.rejected);
    field("pending", d.jobs.size() + d.linking);
    field("hits", d.hits);
    field("suppressed", d.suppressed);
    field("misses", d.misses);
    field("late", d.late);
    field("held", d.held);
    field("unseen", d.unseen);
    field("lastHit", d.lastHit);
    field("firstSubject", d.firstSubject);
    field("firstPipeline", d.firstPipeline);
    field("firstDraw", d.firstDraw);
    field("firstHit", d.firstHit);
    field("batches", d.batches);
    field("firstBatch", d.firstBatch);
    field("firstBatchDone", d.firstReady);
    field("maxQueueFrames", d.maxQueueFrames);
    field("sessionsReused", d.times.sessionsReused);
    field("cachedStages", d.times.cachedStages);
    field("inputUs", d.times.inputUs);
    field("verifyUs", d.times.verifyUs);
    field("launchUs", d.times.launchUs);
    field("workerUs", d.times.workerUs);
    field("outputUs", d.times.outputUs);
    field("driverUs", d.times.driverUs);
    field("maxDriverUs", d.times.maxDriverUs);
    field("frame", frame.load());
    field("retired", d.retired.size());
    return 1;
}
template <int (*fn)(lua_State *)> int call(lua_State *L) noexcept {
    try {
        return fn(L);
    } catch (const std::exception &e) {
        warn(e.what());
    } catch (...) {
        warn("draw callback failed");
    }
    return 0;
}
} // namespace
#ifdef AVM_RISE_DRAW
extern "C" __declspec(dllexport) int luaopen_avm_rise_draw(lua_State *L) {
#else
extern "C" __declspec(dllexport) int luaopen_avm_wilds_draw(lua_State *L) {
#endif
    static const luaL_Reg api[] = {
#ifdef AVM_RISE_DRAW
                                   {"prepare", [](lua_State *) { prepareCompiler(); return 0; }},
                                   {"forget", call<forget>},
#endif
                                   {"bind", call<bind>},
                                   {"poll", call<poll>},
                                   {"apply", call<set>},
                                   {"release", call<unbind>},
                                   {"stats", call<stats>},
                                   {"clear",
                                    [](lua_State *) {
                                        reset();
                                        return 0;
                                    }},
                                   {nullptr, nullptr}};
    luaL_newlib(L, api);
#ifdef AVM_RISE_DRAW
    if (!rise::traffic.compatible) {
        lua_pushliteral(L, "Unsupported Rise executable or renderer (expected 16.0.2.0, DX12)");
        lua_setfield(L, -2, "layoutError");
    } else {
        lua_pushinteger(L, 1);
        lua_setfield(L, -2, "instanceABI");
    }
#endif
    client = true;
    return 1;
}
} // namespace avm_draw
