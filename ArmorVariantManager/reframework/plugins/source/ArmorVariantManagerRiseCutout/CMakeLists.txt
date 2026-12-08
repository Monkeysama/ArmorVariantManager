cmake_minimum_required(VERSION 3.25)
project(AVM_RiseCutout LANGUAGES C CXX)
include(FetchContent)
if(NOT TARGET avm_lua)
    include(../Shared/LuaDependencies.cmake)
endif()
set(ZSTD_BUILD_PROGRAMS OFF CACHE BOOL "" FORCE)
set(ZSTD_BUILD_SHARED OFF CACHE BOOL "" FORCE)
set(ZSTD_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(ZLIB_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
FetchContent_Declare(bcdec URL https://codeload.github.com/iOrange/bcdec/zip/80859ed3b7afb1c527a2a99d70c61457bea72d0c
    URL_HASH SHA256=90a7a9bdabc22b34b23045a1750d31a77b597c65104f46278fa7aadb4b0c80ff)
FetchContent_Declare(zstd URL https://codeload.github.com/facebook/zstd/zip/refs/tags/v1.5.7 SOURCE_SUBDIR build/cmake
    URL_HASH SHA256=7897bc5d620580d9b7cd3539c44b59d78f3657d33663fe97a145e07b4ebd69a4)
FetchContent_Declare(zlib URL https://codeload.github.com/madler/zlib/zip/refs/tags/v1.3.1
    URL_HASH SHA256=50b24b47bf19e1f35d2a21ff36d2a366638cdf958219a66f30ce0861201760e6)
FetchContent_MakeAvailable(bcdec zstd zlib)
add_library(AVM_RiseCutout SHARED Cutout.cpp Pak.cpp SurfaceMesh.cpp SurfaceFrames.cpp TextureReady.cpp
    DirectMaterial.cpp GeneratedAssets.cpp GeometryCache.cpp GeometryFallback.cpp SharedFrames.cpp)
target_compile_features(AVM_RiseCutout PRIVATE cxx_std_20)
target_compile_definitions(AVM_RiseCutout PRIVATE NOMINMAX WIN32_LEAN_AND_MEAN)
target_compile_options(AVM_RiseCutout PRIVATE /utf-8)
target_include_directories(AVM_RiseCutout PRIVATE ${bcdec_SOURCE_DIR} ${zstd_SOURCE_DIR}/lib ${zlib_SOURCE_DIR} ${zlib_BINARY_DIR})
target_link_libraries(AVM_RiseCutout PRIVATE avm_lua zlibstatic libzstd_static bcrypt user32)
