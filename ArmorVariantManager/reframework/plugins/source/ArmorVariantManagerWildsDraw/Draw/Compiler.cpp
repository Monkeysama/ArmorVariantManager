#include "Pipeline.hpp"
#ifdef AVM_RISE_DRAW
#include "RiseMesh.hpp"
#endif
#include "../../Shared/GeneratedAssets.hpp"
#include <filesystem>
#include <sstream>
#include <chrono>
#include <bcrypt.h>
#include <fstream>

namespace avm_draw {
namespace {
#ifdef AVM_RISE_DRAW
#include "RiseBuild.hpp"
constexpr auto cachePath = "reframework/data/ArmorVariantManager/Rise/DrawCache";
constexpr auto workerPath = "reframework/autorun/ArmorVariantManager_Core/Games/Rise/bin/Draw/AVM_RiseDrawWorker.exe";
#else
#include "DrawBuild.hpp"
constexpr auto cachePath = "reframework/data/ArmorVariantManager/Wilds/DrawCache";
constexpr auto workerPath = "reframework/autorun/ArmorVariantManager_Core/Games/Wilds/bin/Draw/AVM_WildsDrawWorker.exe";
#endif
namespace fs = std::filesystem;
using namespace generated_assets;
void require(bool ok, const char *why) {
    if (!ok)
        throw std::runtime_error(why);
}
struct Handle {
    HANDLE value{};
    explicit Handle(HANDLE h = nullptr) : value(h) {}
    Handle(const Handle &) = delete;
    Handle &operator=(const Handle &) = delete;
    ~Handle() {
        if (value)
            CloseHandle(value);
    }
};
struct Stage {
    fs::path path;
    ~Stage() {
        if (path.empty())
            return;
        std::error_code ec;
        for (auto &file : fs::directory_iterator(path, ec))
            fs::remove(file.path(), ec);
        fs::remove(path, ec);
    }
};
using Clock = std::chrono::steady_clock;
V elapsed(Clock::time_point start) {
    return std::chrono::duration_cast<std::chrono::microseconds>(Clock::now() - start).count();
}
// Only background mesh/compile jobs touch this session. The child receives
// one fixed directory, no shell, arbitrary path requests or inherited handles.
struct Worker {
    Handle job, process, startEvent, doneEvent;
#ifdef AVM_RISE_DRAW
    Handle readyEvent;
#endif
    fs::path path;
    Clock::time_point touched{};
};
struct Pool {
    std::mutex lock;
    std::unique_ptr<Worker> worker;
    BuildStats startup;
};
Pool &pool() {
    static auto *p = new Pool;
    return *p;
}
Worker &acquire(Pool &pool, const fs::path &root, BuildStats &stats) {
    auto &worker = pool.worker;
    if (worker && Clock::now() - worker->touched < std::chrono::seconds(25) &&
        WaitForSingleObject(worker->process.value, 0) == WAIT_TIMEOUT) {
        ++stats.sessionsReused;
        return *worker;
    }
    worker.reset();
    auto w = std::make_unique<Worker>();
    V id{};
    require(BCryptGenRandom(nullptr, reinterpret_cast<PUCHAR>(&id), sizeof id,
                            BCRYPT_USE_SYSTEM_PREFERRED_RNG) == 0,
            "cannot allocate session id");
    auto name = L"AVM.Draw." + std::to_wstring(id);
    w->path = root / cachePath / worker_sha / name;
    auto event = [&](const wchar_t *suffix, Handle &h) {
        h.value = CreateEventW(nullptr, FALSE, FALSE, (name + suffix).c_str());
        require(h.value && GetLastError() != ERROR_ALREADY_EXISTS, "cannot allocate worker event");
    };
#ifdef AVM_RISE_DRAW
    event(L".ready", w->readyEvent);
#endif
    event(L".start", w->startEvent);
    event(L".done", w->doneEvent);
    auto start = Clock::now();
    auto exe = root / workerPath;
    auto bin = exe.parent_path();
    // The pinned worker verifies its packed DXC and both private DLLs before loading.
    require(on_disk(exe, worker_sha, 32u << 20),
            "missing or mismatched draw worker");
    stats.verifyUs = elapsed(start);
    start = Clock::now();
    auto command = L"\"" + exe.wstring() + L"\" \"" + w->path.wstring() + L"\" " + name;
    auto &job = w->job;
    job.value = CreateJobObjectW(nullptr, nullptr);
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits{};
    limits.BasicLimitInformation.LimitFlags =
        JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE | JOB_OBJECT_LIMIT_JOB_MEMORY;
    limits.JobMemoryLimit = 1024u << 20;
    require(job.value && SetInformationJobObject(job.value, JobObjectExtendedLimitInformation, &limits,
                                                 sizeof(limits)),
            "cannot bound draw worker process");
    STARTUPINFOW si{sizeof(si)};
    PROCESS_INFORMATION pi{};
    require(CreateProcessW(exe.c_str(), command.data(), nullptr, nullptr, FALSE,
                           CREATE_NO_WINDOW | CREATE_SUSPENDED | BELOW_NORMAL_PRIORITY_CLASS, nullptr,
                           bin.c_str(), &si, &pi),
            "cannot start draw worker");
    w->process.value = pi.hProcess;
    Handle thread{pi.hThread};
    if (!AssignProcessToJobObject(job.value, pi.hProcess)) {
        TerminateProcess(pi.hProcess, 1); // Our suspended worker, never the host.
        throw std::runtime_error("cannot assign draw worker job");
    }
    require(ResumeThread(pi.hThread) != DWORD(-1), "cannot start draw worker");
    stats.launchUs = elapsed(start);
    w->touched = Clock::now();
    worker = std::move(w);
    return *worker;
}

void dispatch(Pool &pool, BuildStats &stats) {
    auto &w = *pool.worker;
    auto start = Clock::now();
    HANDLE handles[]{w.doneEvent.value, w.process.value};
    if (!SetEvent(w.startEvent.value) || WaitForMultipleObjects(2, handles, FALSE, 15000) != WAIT_OBJECT_0) {
        pool.worker.reset();
        throw std::runtime_error("draw worker exited or timed out");
    }
    w.touched = Clock::now();
    stats.workerUs = elapsed(start);
}

void fail(Pipeline &v, const std::string &message) {
    std::ostringstream desc;
    desc << message << " (targets=" << v.targets << ", depth=" << v.depth << ", VS=";
    auto signature = [&](const auto &bytes) {
        V tag{};
        if (bytes && bytes->size() >= 12)
            memcpy(&tag, bytes->data() + 4, 8);
        desc << std::hex << tag;
    };
    signature(v.vs);
    desc << ", PS=";
    signature(v.ps);
    desc << ")";
    v.failure = desc.str();
    v.status = -1;
    warn(v.failure);
}
void create(Pipeline &v, const Bytes &vs, const Bytes &ps) {
    auto data = v.stream;
    auto *base = reinterpret_cast<unsigned char *>(data.data());
    D3D12_SHADER_BYTECODE vv{vs.data(), vs.size()}, pp{ps.data(), ps.size()};
    memcpy(base + v.vpos, &vv, sizeof vv);
    memcpy(base + v.ppos, &pp, sizeof pp);
    D3D12_PIPELINE_STATE_STREAM_DESC desc{data.size() * 8, data.data()};
    auto hr = device->CreatePipelineState(&desc, IID_PPV_ARGS(&v.derived));
    if (FAILED(hr)) {
        fail(v, "driver rejected PSO: " + std::to_string(hr));
        return;
    }
    v.status = 1;
}
} // namespace
void prestart() noexcept try {
    auto &p = pool();
#ifdef AVM_RISE_DRAW
    Handle ready;
    auto start = Clock::now();
    {
        std::lock_guard guard(p.lock);
        if (p.worker && Clock::now() - p.worker->touched < std::chrono::seconds(25) &&
            WaitForSingleObject(p.worker->process.value, 0) == WAIT_TIMEOUT)
            return;
        auto &w = acquire(p, fs::current_path(), p.startup);
        std::swap(ready.value, w.readyEvent.value);
    }
    // The start event is latched even before the worker opens it. Release
    // the session lock so build() can prepare input during DXC startup.
    if (WaitForSingleObject(ready.value, 15000) == WAIT_OBJECT_0) {
        const auto us = elapsed(start);
        if (!rise::traffic.preparedFrame) {
            rise::traffic.prepareUs = us;
            rise::traffic.preparedFrame = frame.load();
        } else {
            ++rise::traffic.restarts;
            rise::traffic.restartUs += us;
        }
    }
#else
    std::lock_guard guard(p.lock);
    if (!p.worker)
        acquire(p, fs::current_path(), p.startup);
#endif
} catch (...) {
    // Real requests perform the same checks and report errors to their own slots.
}
void build(std::vector<Plan> &list, BuildStats &stats) try {
    using namespace generated_assets;
    auto &p = pool();
    std::lock_guard guard(p.lock);
    stats = p.startup;
    p.startup = {};
    auto job = acquire(p, fs::current_path(), stats).path;
    auto start = Clock::now();
    fs::create_directories(job.parent_path());
    require(fs::create_directory(job), "cannot open pipeline workspace");
    Stage cleanup{job};
#ifdef AVM_RISE_DRAW
    // Nothing reads the unique, private job directory until the start event.
    // Avoid flushing an atomic rename per scratch file. Persistent programs
    // and the private runtime still use the verified publication path.
    auto input = [](const fs::path &path, const Bytes &bytes) {
        std::ofstream file(path, std::ios::binary | std::ios::trunc);
        if (!bytes.empty())
            file.write(reinterpret_cast<const char *>(bytes.data()), bytes.size());
        file.close();
        require(bool(file), "cannot write pipeline input");
    };
#else
    auto input = publish;
#endif
    Bytes roles;
    auto path = [&](size_t i, const char *suffix) { return job / (std::to_string(i) + suffix); };
    for (size_t i = 0; i < list.size(); ++i) {
        auto &p = *list[i];
        roles.push_back(uint8_t(p.role));
        input(path(i, ".vin"), *p.vs);
        if (p.ps)
            input(path(i, ".pin"), *p.ps);
        else {
            std::ofstream file(path(i, ".pin"), std::ios::binary);
            require(bool(file), "empty shadow stage");
        }
    }
    input(job / "roles", roles);
    stats.inputUs = elapsed(start);
    dispatch(p, stats);
    std::ifstream(job / "reused") >> stats.cachedStages;
    for (size_t i = 0; i < list.size(); ++i) {
        auto &p = *list[i];
        try {
            start = Clock::now();
            if (fs::is_regular_file(path(i, ".err"))) {
                auto reason = read(path(i, ".err"), 1024);
                fail(p, std::string(reason.begin(), reason.end()));
                continue;
            }
            auto report = read(path(i, ".ok"), 512);
            std::istringstream in(std::string(report.begin(), report.end()));
            std::string vsrc, psrc, vout, pout;
            unsigned role, effective;
            in >> role >> effective >> vsrc >> psrc >> vout >> pout;
            require(in && role == p.role && (effective == role || (!effective && p.ps)) &&
                        vsrc == sha(*p.vs) && psrc == (p.ps ? sha(*p.ps) : sha({})),
                    "mismatched pipeline source");
            auto vs = read(path(i, ".vs"), 4 << 20), ps = read(path(i, ".ps"), 4 << 20);
            require(vout == sha(vs) && pout == sha(ps), "incomplete linked shader");
            p.depthOnly = effective == 0;
            stats.outputUs += elapsed(start);
            start = Clock::now();
            create(p, vs, ps);
            auto dt = elapsed(start);
            stats.driverUs += dt;
            stats.maxDriverUs = std::max(stats.maxDriverUs, dt);
        } catch (const std::exception &e) {
            fail(p, e.what());
        }
    }
} catch (const std::exception &e) {
    for (auto &p : list)
        if (p->status == 0)
            fail(*p, e.what());
}
} // namespace avm_draw
