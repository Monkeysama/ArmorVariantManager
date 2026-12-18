#pragma once
#include "Pipeline.hpp"

namespace avm_draw::rise {
avm_wilds::DrawMesh parse(const Bytes &);
bool matches(const avm_wilds::DrawMesh &, const State &) noexcept;
// A Rise Mesh contains two adjacent indices. Only the low word is the
// submitting instance. The complete 24-bit root key must agree with it.
inline bool sameInstance(U expected, U key) noexcept {
    return expected && expected < 0xffff && (key & 0xffffff) == expected;
}
struct Traffic {
    std::atomic<V> indirect{}, eligible{}, candidates{};
    std::atomic_bool watched[65536]{};
};
extern Traffic traffic;
} // namespace avm_draw::rise
