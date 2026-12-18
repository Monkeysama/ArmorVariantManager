// Runs in the bounded, short-lived process created by Draw/Compiler.cpp.
// DXC never enters the game process. Its two files are private to this build.
#include "Link.hpp"
#include <windows.h>
#include <unknwn.h>
#include <dxcapi.h>
#include <wrl/client.h>
#include <zstd.h>
#include <algorithm>
#include <fstream>
#include <iostream>
#ifdef AVM_RISE_DRAW
#include <atomic>
#include <thread>
#endif

namespace draw_link {
namespace {
using Microsoft::WRL::ComPtr;
#include "DrawRuntime.hpp"

Path runtime(const Path &bin, const Path &cache) {
    const auto dir = cache / "dxc";
    const auto compiler = dir / "dxcompiler.dll", validator = dir / "dxil.dll";
    auto intact = [&] {
        return on_disk(compiler, compiler_sha, compiler_size) &&
               on_disk(validator, validator_sha, validator_size);
    };
    if (intact())
        return dir;
    auto bundle = bin / "DxcRuntime.zst";
#ifdef AVM_RISE_DRAW
    // The universal package carries one pinned copy for both executables.
    if (!std::filesystem::exists(bundle))
        bundle = bin.parent_path().parent_path().parent_path() / "Wilds/bin/Draw/DxcRuntime.zst";
#endif
    auto packed = read(bundle, compiler_size + validator_size);
    require(sha(packed) == bundle_sha, "unexpected private DXC bundle");
    Bytes raw(compiler_size + validator_size);
    require(ZSTD_getFrameContentSize(packed.data(), packed.size()) == raw.size() &&
                ZSTD_decompress(raw.data(), raw.size(), packed.data(), packed.size()) == raw.size(),
            "cannot unpack private DXC");
#ifdef AVM_RISE_DRAW
    // Keep the 17 MiB compiler in the decompression allocation. Only the
    // small validator needs to be split off before checking both hashes.
    Bytes second(raw.begin() + compiler_size, raw.end());
    raw.resize(compiler_size);
    auto &first = raw;
#else
    Bytes first(raw.begin(), raw.begin() + compiler_size), second(raw.begin() + compiler_size, raw.end());
#endif
    require(sha(first) == compiler_sha && sha(second) == validator_sha, "corrupt DXC files");
    publish(compiler, first);
    publish(validator, second);
    require(intact(), "cannot verify installed private DXC");
    return dir;
}

struct Module {
    HMODULE handle;
    explicit Module(const Path &file)
        : handle(LoadLibraryExW(file.c_str(), nullptr,
                                LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32)) {
        require(handle, "cannot load private DXC");
    }
    ~Module() { FreeLibrary(handle); }
};

class Dxc final : public Compiler {
    Module validatorDll, compilerDll;
    ComPtr<IDxcLibrary> library;
    ComPtr<IDxcCompiler> compiler;
    ComPtr<IDxcAssembler> assembler;
    ComPtr<IDxcValidator> validator;

    ComPtr<IDxcBlobEncoding> pin(const void *buffer, size_t size) {
        ComPtr<IDxcBlobEncoding> blob;
        require(size <= UINT32_MAX && SUCCEEDED(library->CreateBlobWithEncodingFromPinned(
                                          const_cast<void *>(buffer), UINT32(size), CP_UTF8, &blob)),
                "DXC source rejected");
        return blob;
    }
    static Bytes result(IDxcOperationResult *operation) {
        HRESULT status{};
        ComPtr<IDxcBlob> blob;
        if (!operation || FAILED(operation->GetStatus(&status)) || FAILED(status) ||
            FAILED(operation->GetResult(&blob)) || !blob) {
            ComPtr<IDxcBlobEncoding> errors;
            if (operation && SUCCEEDED(operation->GetErrorBuffer(&errors)) && errors)
                throw std::runtime_error(std::string(static_cast<char *>(errors->GetBufferPointer()),
                                                     std::min<size_t>(errors->GetBufferSize(), 256)));
            throw std::runtime_error("DXC operation failed");
        }
        auto first = static_cast<const uint8_t *>(blob->GetBufferPointer());
        require(blob->GetBufferSize() <= (4u << 20), "oversized program");
        return Bytes(first, first + blob->GetBufferSize());
    }

  public:
    explicit Dxc(const Path &dir) : validatorDll(dir / "dxil.dll"), compilerDll(dir / "dxcompiler.dll") {
        auto create =
            reinterpret_cast<DxcCreateInstanceProc>(GetProcAddress(compilerDll.handle, "DxcCreateInstance"));
        require(create && SUCCEEDED(create(CLSID_DxcLibrary, IID_PPV_ARGS(&library))) &&
                    SUCCEEDED(create(CLSID_DxcCompiler, IID_PPV_ARGS(&compiler))) &&
                    SUCCEEDED(create(CLSID_DxcAssembler, IID_PPV_ARGS(&assembler))) &&
                    SUCCEEDED(create(CLSID_DxcValidator, IID_PPV_ARGS(&validator))),
                "cannot initialize DXC");
    }
    Bytes validate(const Bytes &data) override {
        auto blob = pin(data.data(), data.size());
        ComPtr<IDxcOperationResult> op;
        require(SUCCEEDED(validator->Validate(blob.Get(), 0, &op)), "DXC validation failed");
        return result(op.Get());
    }
    std::string disassemble(const Bytes &data) override {
        auto blob = pin(data.data(), data.size());
        ComPtr<IDxcBlobEncoding> code;
        require(SUCCEEDED(compiler->Disassemble(blob.Get(), &code)) && code, "cannot disassemble DXIL");
        std::string text(static_cast<char *>(code->GetBufferPointer()), code->GetBufferSize());
        while (!text.empty() && !text.back())
            text.pop_back();
        return text;
    }
    Bytes assemble(const std::string &text) override {
        auto blob = pin(text.data(), text.size());
        ComPtr<IDxcOperationResult> op;
        require(SUCCEEDED(assembler->AssembleToContainer(blob.Get(), &op)), "cannot assemble DXIL");
        auto data = validate(result(op.Get()));
        require(data.size() >= 32 && !memcmp(data.data(), "DXBC", 4) &&
                    std::any_of(data.begin() + 4, data.begin() + 20, [](auto c) { return c != 0; }),
                "unsigned result");
        return data;
    }
};

template <class T> void write(const Path &path, const T &data) {
    std::ofstream f(path, std::ios::binary);
    f.write(reinterpret_cast<const char *>(data.data()), data.size());
    f.close();
    require(bool(f), "cannot write report");
}
void run(Compiler &dx, const Path &dir, const Path &job, const std::string &abi) {
    auto roles = read(job / "roles", 128);
    auto process = [&](Linker &linker, size_t i) {
        auto file = [&](const char *ext) { return job / (std::to_string(i) + ext); };
        try {
            auto vs = read(file(".vin"), 4u << 20);
            auto ps = std::filesystem::file_size(file(".pin")) ? read(file(".pin"), 4u << 20) : Bytes{};
            auto out = linker.link(vs, ps, roles[i]);
            write(file(".vs"), out.vs);
            write(file(".ps"), out.ps);
            write(file(".ok"), std::to_string(roles[i]) + " " + std::to_string(out.role) + " " + sha(vs) +
                                   " " + sha(ps) + " " + sha(out.vs) + " " + sha(out.ps));
        } catch (const std::exception &error) {
            write(file(".err"), std::string(error.what()).substr(0, 256));
        }
    };
    auto cache = job.parent_path() / "programs";
#ifdef AVM_RISE_DRAW
    StageBatch batch;
    std::atomic<size_t> next{};
    std::atomic<unsigned> reused{};
    auto consume = [&](Compiler &local) {
        Linker linker(local, cache, abi, batch);
        for (;;) {
            auto i = next.fetch_add(1);
            if (i >= roles.size())
                break;
            process(linker, i);
        }
        reused += linker.reused;
    };
    {
        // Keep DXC objects thread-local. Limit parallelism inside the existing
        // low-priority, memory-bounded child. The main lane always participates.
        auto lanes = std::min<size_t>({4, roles.size(), std::max(1u, std::thread::hardware_concurrency()/3)});
        std::vector<std::jthread> pool;
        for (size_t i = 1; i < lanes; ++i) {
            try {
                pool.emplace_back([&] {
                    try {
                        Dxc local(dir);
                        consume(local);
                    } catch (...) {
                        // Other lanes continue. Missing reports fail validation.
                    }
                });
            } catch (const std::system_error &) {
                break;
            }
        }
        consume(dx);
    }
    write(job / "reused", std::to_string(reused.load()));
#else
    Linker linker(dx, cache, abi);
    for (size_t i = 0; i < roles.size(); ++i)
        process(linker, i);
    write(job / "reused", std::to_string(linker.reused));
#endif
}
struct Event {
    HANDLE handle;
    Event(const std::wstring &name, DWORD access) : handle(OpenEventW(access, FALSE, name.c_str())) {
        require(handle, "cannot open worker event");
    }
    ~Event() { CloseHandle(handle); }
};
} // namespace
} // namespace draw_link

int wmain(int argc, wchar_t **argv) try {
    using namespace draw_link;
    require(argc == 2 || argc == 3, "expected job directory and optional session id");
    wchar_t path[32768];
    auto n = GetModuleFileNameW(nullptr, path, DWORD(std::size(path)));
    require(n && n < std::size(path), "missing worker path");
    auto job = std::filesystem::absolute(argv[1]);
    // Include the version in the key without adding a second long directory name.
    auto abi = sha(read(path, 32u << 20));
    auto dir = runtime(Path(path).parent_path(), job.parent_path());
    Dxc compiler(dir);
    if (argc == 2) {
        // Unlike game sessions, standalone jobs can share a directory across builds.
        run(compiler, dir, job, abi);
        return 0;
    }
    std::wstring token(argv[2]);
    Event start(token + L".start", SYNCHRONIZE), done(token + L".done", EVENT_MODIFY_STATE);
#ifdef AVM_RISE_DRAW
    Event ready(token + L".ready", EVENT_MODIFY_STATE);
    require(SetEvent(ready.handle), "cannot signal worker startup");
#endif
    for (;;) {
        auto status = WaitForSingleObject(start.handle, 30000);
        if (status == WAIT_TIMEOUT)
            return 0;
        require(status == WAIT_OBJECT_0, "cannot wait for work");
        run(compiler, dir, job, abi);
        require(SetEvent(done.handle), "cannot signal completion");
    }
} catch (const std::exception &error) {
    std::cerr << error.what() << '\n';
    return 1;
}
