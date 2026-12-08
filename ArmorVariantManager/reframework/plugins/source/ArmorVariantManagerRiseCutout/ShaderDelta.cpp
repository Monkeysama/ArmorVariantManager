#include "ShaderDelta.hpp"
#include <cstring>
#include <stdexcept>
#include <zstd.h>

namespace {
void check(bool value, const char* message) {
    if (!value)
        throw std::runtime_error(message);
}
uint32_t number(const uint8_t* data) {
    uint32_t value;
    std::memcpy(&value, data, sizeof(value));
    return value;
}
} // namespace

std::span<const uint8_t> ShaderDeltaBundle::operations(unsigned index) const {
    const auto& entry = entries.at(index);
    return std::span<const uint8_t>(instructions).subspan(entry.instructionOffset, entry.instructionSize);
}

ShaderDeltaBundle decode_shader_bundle(const Bytes& data) {
    constexpr size_t headerSize = 8 + 2 * 84;
    check(data.size() > headerSize && !std::memcmp(data.data(), "AVMSHB01", 8),
          "invalid direct shader bundle header");
    ShaderDeltaBundle result;
    size_t total = 0;
    for (size_t i = 0; i < result.entries.size(); ++i) {
        auto& entry = result.entries[i];
        std::memcpy(entry.header.data(), data.data() + 8 + 84 * i, entry.header.size());
        check(!std::memcmp(entry.header.data(), "AVMSHD02", 8), "invalid bundled shader entry");
        entry.sourceSize = number(entry.header.data() + 72);
        entry.targetSize = number(entry.header.data() + 76);
        entry.instructionSize = number(entry.header.data() + 80);
        check(entry.instructionSize > 0 && entry.instructionSize < 32u * 1024 * 1024,
              "invalid bundled shader dimensions");
        entry.instructionOffset = total;
        total += entry.instructionSize;
    }
    const auto* input = data.data() + headerSize;
    const auto inputSize = data.size() - headerSize;
    result.instructions.resize(total);
    check(ZSTD_findFrameCompressedSize(input, inputSize) == inputSize &&
              ZSTD_decompress(result.instructions.data(), total, input, inputSize) == total,
          "invalid direct shader bundle compression");
    return result;
}
