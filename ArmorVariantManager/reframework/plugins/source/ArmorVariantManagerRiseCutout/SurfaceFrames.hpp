#pragma once
#include "SurfaceMesh.hpp"

// R8 order stores the unreserved order value expected by the original-mask compositor.
Bytes surface_order(const SurfaceAtlas& atlas, unsigned style, bool reserve_zero);
void surface_frames(const SurfaceAtlas& atlas, unsigned style, const std::string& kind,
                    const std::filesystem::path& directory);
