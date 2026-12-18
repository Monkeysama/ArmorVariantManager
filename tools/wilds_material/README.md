# Rise and Wilds DX12 draw programs

## Wilds

Build on Windows x64 with MSVC 2022, Windows SDK, CMake, CPython 3.12, zstandard 0.25.0 and the Microsoft.Direct3D.DXC 1.9.2602.24 NuGet package. Run in an x64 developer shell. Use absolute paths for the archive, a dedicated scratch directory and the CMake build directory. From the repository root run

```powershell
$native = Resolve-Path ArmorVariantManager/reframework/plugins/source/ArmorVariantManagerWildsDraw
$bin = Resolve-Path ArmorVariantManager/reframework/autorun/ArmorVariantManager_Core/Games/Wilds/bin/Draw
cmake -S $native -B $build -G Ninja -DCMAKE_BUILD_TYPE=Release
python tools/wilds_material/build_draw.py --dxc-package $archive --stage $scratch --native-build $build --output $bin --header "$native/Draw/DrawBuild.hpp"
cmake --build $build --target AVM_WildsDraw
python tools/wilds_material/test_draw_programs.py --compiler "$scratch/dxc.exe" --runtime $scratch --worker "$bin/AVM_WildsDrawWorker.exe"
Copy-Item "$build/AVM_WildsDraw.dll" ArmorVariantManager/reframework/plugins/
```

## Rise

Use the same toolchain with separate build and scratch directories. The source checkout keeps the pinned compiler bundle in the Wilds directory. The Rise build verifies its contents and emits only the Rise worker and its digest header.

```powershell
$native = Resolve-Path ArmorVariantManager/reframework/plugins/source/ArmorVariantManagerRiseDraw
$bin = Resolve-Path ArmorVariantManager/reframework/autorun/ArmorVariantManager_Core/Games/Rise/bin/Draw
cmake -S $native -B $build -G Ninja -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=ON
python tools/wilds_material/build_draw.py --game rise --dxc-package $archive --stage $scratch --native-build $build --output $bin --header "$native/RiseBuild.hpp"
cmake --build $build
ctest --test-dir $build --output-on-failure
python tools/wilds_material/test_draw_programs.py --compiler "$scratch/dxc.exe" --runtime $scratch --worker "$bin/AVM_RiseDrawWorker.exe"
Copy-Item "$build/AVM_RiseDraw.dll" ArmorVariantManager/reframework/plugins/
```

For optional read-only checks pass the game root and one or more relative asset names to `AVM_RiseMeshTests.exe`. For example, `& "$build/AVM_RiseMeshTests.exe" $gameRoot player/mod/f/pl001/f_body001.mesh` lists the vertex and index sizes and mesh slot IDs. The synthetic tests require no game files.

## Shared worker

`Worker/Link.cpp` consumes the actual vertex and pixel bytecode. It needs no master table, MDF layout or material paths. The build converts the three HLSL helpers into a C++ header and checks the Zstandard round trip of the unmodified DXC files. Ship the worker, DxcRuntime.zst, NOTICES.txt and the rebuilt plugin together. The release script verifies the embedded SHA-256 chain. The worker checks both DLLs in the build-specific DrawCache directory before loading them. If either is missing or damaged it verifies the bundle and reconstructs the pair using fixed sizes and hashes. No SDK, Python, download or replacement of game DLLs is needed on the player's PC.

The plugin starts the isolated worker on the mesh loader thread after validating a character mesh. Each session has a private staging directory and two auto-reset events. The worker reads a new batch only after the start event and signals completion after closing the outputs. A batch may wait up to 15 seconds, with a 1 GiB job limit. An idle worker exits after 30 seconds. Single-directory invocation remains available for offline verification. The diagnostic fields ending in `Us` are cumulative microseconds, except for `maxDriverUs`. `cachedStages` counts validated stage hits, not pipelines or draw calls.

For offline comparisons, `draw_programs.py` provides the reference implementation. Create `DrawPrograms(dx, helpers(dx, compiler, temp), cache)` once per batch. Pass original stage bytes to `link(vs, ps, role)`. Supply the role from verified draw state. Deferred albedo uses `deferred`, lit forward RGB uses `forward`, depth and shadow use `cut`, and the three-output auxiliary pass uses `prepass`. The latter preserves all outputs and adds coverage only. For a depth or shadow draw with no pixel shader, the helper reads its three inputs after all existing vertex exports, including clip distances. Never substitute that helper for a mismatched nonempty pixel program. An unsupported interface raises an error. Do not swap any pass of a group until every affected draw has a valid derived PSO.

The caller supplies a float3 bind-pose vertex stream (AVMPOS) and two constant float4 inputs (AVMLIMITS and AVMSTYLE). Restore the original PSO and vertex streams immediately after drawing. Use the original pipeline at full coverage. Cache keys distinguish source bytes, stage role, varying location, linker source and helper programs. Keep the cache private to a single worker and DXC build. The tests generate synthetic shaders locally and require no game resources.

The game may bind G-buffer targets even during stencil or depth draws. The worker checks the actual pixel output signature before selecting coverage-only code. For multi-draw indirect commands the native filter uses the component, mesh material index and submesh counts for that stream. When testing, check both `stats().hits` and `stats().failures` against frame captures. A completed UI transition alone does not establish that the draw was intercepted.
The source shader can use ForceEarlyDepthStencil when it covers its entire surface. The linked pixel shader introduces discard, so its entry flags must allow killed fragments to leave depth and stencil untouched. Keep every other shader flag. Check actual pixels on opaque bodies as well as thin alpha-tested fabrics. An unseen slot stays registered with the group's bounds and progress after eight presents without a screen draw. A shader still being built is a separate case.
