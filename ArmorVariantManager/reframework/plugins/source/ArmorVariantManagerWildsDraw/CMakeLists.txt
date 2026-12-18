cmake_minimum_required(VERSION 3.25)
project(AVM_WildsDraw LANGUAGES C CXX)
include(../Shared/DrawDependencies.cmake)

# build_draw.py supplies the two generated input headers for this optional target.
add_executable(AVM_WildsDrawWorker EXCLUDE_FROM_ALL Worker/Main.cpp Worker/Link.cpp ../Shared/GeneratedAssets.cpp)
target_compile_features(AVM_WildsDrawWorker PRIVATE cxx_std_20)
target_compile_definitions(AVM_WildsDrawWorker PRIVATE NOMINMAX WIN32_LEAN_AND_MEAN)
target_compile_options(AVM_WildsDrawWorker PRIVATE /utf-8)
target_include_directories(AVM_WildsDrawWorker PRIVATE ${CMAKE_CURRENT_BINARY_DIR} ${zstd_SOURCE_DIR}/lib)
target_link_libraries(AVM_WildsDrawWorker PRIVATE libzstd_static bcrypt)

add_executable(AVM_DrawIndices Draw/Indices.cpp)
add_custom_command(OUTPUT ${CMAKE_CURRENT_BINARY_DIR}/indices.hpp
    COMMAND AVM_DrawIndices ${CMAKE_CURRENT_BINARY_DIR}/indices.hpp DEPENDS AVM_DrawIndices VERBATIM)
add_library(AVM_WildsDraw SHARED Draw/Runtime.cpp Draw/Hooks.cpp Draw/Pipeline.cpp Draw/Compiler.cpp
    ${CMAKE_CURRENT_BINARY_DIR}/indices.hpp WildsAssets.cpp WildsMesh.cpp ../Shared/GeneratedAssets.cpp ../Shared/Pak.cpp)
target_compile_features(AVM_WildsDraw PRIVATE cxx_std_20)
target_compile_definitions(AVM_WildsDraw PRIVATE NOMINMAX WIN32_LEAN_AND_MEAN)
target_compile_options(AVM_WildsDraw PRIVATE /utf-8)
target_include_directories(AVM_WildsDraw PRIVATE ${CMAKE_CURRENT_BINARY_DIR} ../Shared/reframework/include
    ${zstd_SOURCE_DIR}/lib ${zlib_SOURCE_DIR} ${zlib_BINARY_DIR})
target_link_libraries(AVM_WildsDraw PRIVATE avm_lua zlibstatic libzstd_static bcrypt user32 d3d12 dxgi)
