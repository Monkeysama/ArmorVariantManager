#pragma once
#include "../../Shared/GeneratedAssets.hpp"
#include <array>
#include <stdexcept>
#include <string_view>
#include <unordered_map>
#ifdef AVM_RISE_DRAW
#include <mutex>
#endif

namespace draw_link {
using namespace generated_assets;
inline void require(bool ok, const char *why) {
    if (!ok)
        throw std::runtime_error(why);
}
struct Compiler {
    virtual Bytes validate(const Bytes &data) = 0;
    virtual std::string disassemble(const Bytes &data) = 0;
    virtual Bytes assemble(const std::string &text) = 0;
};
struct Result {
    Bytes vs, ps;
    unsigned role;
};
#ifdef AVM_RISE_DRAW
// References survive a rehash. Each source stage is validated and linked at
// most once per batch, including when two PSOs share a vertex program.
struct StageBatch {
    struct Entry {
        std::once_flag once;
        Bytes bytes;
    };
    std::mutex lock;
    std::unordered_map<std::string, Entry> entries;
    Entry &get(const std::string &key) {
        std::lock_guard guard(lock);
        return entries[key];
    }
};
#endif
class Linker {
    Compiler &dx;
    Path cache;
    std::string abi;
#ifdef AVM_RISE_DRAW
    StageBatch &batch;
#else
    std::unordered_map<std::string, Bytes> stages;
#endif
    Bytes resolve(const Bytes &, std::string_view, unsigned, const std::string &key);
    Bytes stage(const Bytes &source, std::string_view kind, unsigned reg);

  public:
    unsigned reused{};
#ifdef AVM_RISE_DRAW
    Linker(Compiler &dx, const Path &directory, const std::string &version, StageBatch &batch)
        : dx(dx), cache(directory), abi(version), batch(batch) {}
#else
    Linker(Compiler &dx, const Path &directory, const std::string &version)
        : dx(dx), cache(directory), abi(version) {}
#endif
    Result link(const Bytes &vs, const Bytes &ps, unsigned role);
};
} // namespace draw_link
