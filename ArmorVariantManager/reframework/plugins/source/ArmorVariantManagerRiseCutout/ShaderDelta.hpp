#pragma once
#include "Pak.hpp"
#include <array>
#include <span>

struct ShaderDeltaEntry {
    std::array<uint8_t, 84> header;
    uint32_t sourceSize{}, targetSize{}, instructionSize{};
    size_t instructionOffset{};
};

struct ShaderDeltaBundle {
    std::array<ShaderDeltaEntry, 2> entries;
    Bytes instructions;
    std::span<const uint8_t> operations(unsigned index) const;
};

ShaderDeltaBundle decode_shader_bundle(const Bytes& data);
