#pragma once
#include "../../ArmorVariantManagerRiseCutout/GeneratedAssets.hpp"
#include <array>
#include <stdexcept>
#include <string_view>
#include <unordered_map>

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
class Linker {
    Compiler &dx;
    Path cache;
    std::string abi;
    std::unordered_map<std::string, Bytes> stages;
    Bytes stage(const Bytes &source, std::string_view kind, unsigned reg);

  public:
    unsigned reused{};
    Linker(Compiler &dx, const Path &directory, const std::string &version)
        : dx(dx), cache(directory), abi(version) {}
    Result link(const Bytes &vs, const Bytes &ps, unsigned role);
};
} // namespace draw_link
