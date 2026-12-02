#pragma once
#include <cstdint>
#include <string>
#include <vector>

namespace avm_geometry {
using Bytes = std::vector<std::uint8_t>;

struct StageSpan {
    std::size_t offset{};
    std::vector<std::uint8_t> bins;
};
struct Stages {
    Bytes mesh;
    unsigned source_mesh_slot{}, source_mdf_slot{}, steps{}, index_width{};
    std::vector<StageSpan> spans;
};
// Keep the immutable original with its plan. The caller may move the source into the builder.
Stages prepare_stages(Bytes mesh, const Bytes &mdf, const std::string &slot, unsigned style, unsigned steps);
// phase 0 hides all target triangles. phase==steps is byte-identical to the original.
Bytes stage_mesh(const Stages &stages, unsigned phase);
} // namespace avm_geometry
