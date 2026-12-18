#pragma once
#include "Pipeline.hpp"

namespace avm_draw::rise {
avm_wilds::DrawMesh parse(const Bytes &);
bool matches(const avm_wilds::DrawMesh &, const State &) noexcept;
unsigned bucket(unsigned indexBytes) noexcept;
} // namespace avm_draw::rise
