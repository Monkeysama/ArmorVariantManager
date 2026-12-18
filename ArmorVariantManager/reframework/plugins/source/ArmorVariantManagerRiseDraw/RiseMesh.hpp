#pragma once
#include "Pipeline.hpp"
#include <filesystem>

namespace avm_draw::rise {
avm_wilds::DrawMesh parse(const Bytes &);
bool matches(const avm_wilds::DrawMesh &, const State &) noexcept;
// A Rise Mesh contains two adjacent indices. Only the low word is the
// submitting instance. The complete 24-bit root key must agree with it.
inline bool sameInstance(U expected, U key) noexcept {
    return expected && expected < 0xffff && (key & 0xffffff) == expected;
}
struct Traffic {
    std::atomic_bool compatible{};
    std::atomic<V> indirect{}, eligible{}, candidates{};
    std::atomic<U> prepareFrame{}, preparedFrame{};
    std::atomic<V> prepareUs{}, restarts{}, restartUs{};
    std::atomic_bool watched[65536]{};
};
extern Traffic traffic;

// Do not trust the pathname, length or last write time alone. ChangeTime
// changes even when an editor preserves the original last write time.
struct FileStamp {
    V volume{}, index{}, bytes{}, written{}, changed{};
    bool operator==(const FileStamp &) const = default;
    explicit operator bool() const { return index && bytes && changed; }
};
FileStamp stamp(const std::filesystem::path &path) noexcept;
} // namespace avm_draw::rise
