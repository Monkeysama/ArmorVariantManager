#pragma once
#include <cstdint>
#include <string>
#include <vector>
#include <array>
#include <map>
namespace avm_wilds {
using Bytes = std::vector<std::uint8_t>;
bool needs_streaming(const Bytes &mesh);
struct DrawBuffer {
    unsigned indexBytes;
    Bytes positions;
    std::map<unsigned, unsigned> maxDraws;
#ifdef AVM_RISE_DRAW
    unsigned vertexBytes{}, positionBytes{};
#endif
};
struct DrawSlot {
    unsigned material;
    std::array<float, 6> bounds;
    std::vector<unsigned> buffers;
};
struct DrawMesh {
    unsigned indexWidth;
    std::vector<DrawBuffer> buffers;
    std::map<std::string, DrawSlot> slots;
};
DrawMesh read_draw_mesh(const Bytes &, const Bytes &);
} // namespace avm_wilds
