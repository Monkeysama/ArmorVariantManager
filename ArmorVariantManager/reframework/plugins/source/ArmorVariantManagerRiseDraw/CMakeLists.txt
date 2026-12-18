cmake_minimum_required(VERSION 3.25)
project(AVM_RiseDraw LANGUAGES C CXX)
include(../Shared/DrawDependencies.cmake)
set(common ../ArmorVariantManagerWildsDraw)

# Track generated inputs explicitly even when localized MSVC /showIncludes
# messages cannot be parsed by Ninja in an incremental build.
set_property(SOURCE ${common}/Draw/Compiler.cpp APPEND PROPERTY OBJECT_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/RiseBuild.hpp")
set_property(SOURCE ${common}/Worker/Main.cpp APPEND PROPERTY OBJECT_DEPENDS "${CMAKE_CURRENT_BINARY_DIR}/DrawRuntime.hpp")
set_property(SOURCE ${common}/Worker/Link.cpp APPEND PROPERTY OBJECT_DEPENDS "${CMAKE_CURRENT_BINARY_DIR}/DrawHelpers.hpp")

# build_draw.py supplies the two generated input headers for this optional target.
add_executable(AVM_RiseDrawWorker EXCLUDE_FROM_ALL ${common}/Worker/Main.cpp ${common}/Worker/Link.cpp ../Shared/GeneratedAssets.cpp)
target_compile_features(AVM_RiseDrawWorker PRIVATE cxx_std_20)
target_compile_definitions(AVM_RiseDrawWorker PRIVATE AVM_RISE_DRAW NOMINMAX WIN32_LEAN_AND_MEAN)
target_compile_options(AVM_RiseDrawWorker PRIVATE /utf-8)
target_include_directories(AVM_RiseDrawWorker PRIVATE . ${common}/Draw ${CMAKE_CURRENT_BINARY_DIR} ${zstd_SOURCE_DIR}/lib)
target_link_libraries(AVM_RiseDrawWorker PRIVATE libzstd_static bcrypt)

add_executable(AVM_DrawIndices ${common}/Draw/Indices.cpp)
add_custom_command(OUTPUT ${CMAKE_CURRENT_BINARY_DIR}/indices.hpp
    COMMAND AVM_DrawIndices ${CMAKE_CURRENT_BINARY_DIR}/indices.hpp DEPENDS AVM_DrawIndices VERBATIM)
add_library(AVM_RiseDraw SHARED ${common}/Draw/Runtime.cpp Hooks.cpp ${common}/Draw/Pipeline.cpp ${common}/Draw/Compiler.cpp
    ${CMAKE_CURRENT_BINARY_DIR}/indices.hpp RiseMesh.cpp ../Shared/GeneratedAssets.cpp ../Shared/Pak.cpp)
target_compile_features(AVM_RiseDraw PRIVATE cxx_std_20)
target_compile_definitions(AVM_RiseDraw PRIVATE AVM_RISE_DRAW NOMINMAX WIN32_LEAN_AND_MEAN)
target_compile_options(AVM_RiseDraw PRIVATE /utf-8)
target_include_directories(AVM_RiseDraw PRIVATE . ${common}/Draw ${CMAKE_CURRENT_BINARY_DIR} ../Shared/reframework/include
    ${zstd_SOURCE_DIR}/lib ${zlib_SOURCE_DIR} ${zlib_BINARY_DIR})
target_link_libraries(AVM_RiseDraw PRIVATE avm_lua zlibstatic libzstd_static bcrypt user32 d3d12 dxgi version)
include(CTest)
if(BUILD_TESTING)
    add_executable(AVM_RiseMeshTests tests/Mesh.cpp RiseMesh.cpp ../Shared/Pak.cpp)
    target_compile_features(AVM_RiseMeshTests PRIVATE cxx_std_20)
    target_compile_definitions(AVM_RiseMeshTests PRIVATE NOMINMAX WIN32_LEAN_AND_MEAN AVM_RISE_DRAW)
    target_compile_options(AVM_RiseMeshTests PRIVATE /utf-8)
    target_include_directories(AVM_RiseMeshTests PRIVATE . ${common}/Draw ${zstd_SOURCE_DIR}/lib
        ${zlib_SOURCE_DIR} ${zlib_BINARY_DIR})
    target_link_libraries(AVM_RiseMeshTests PRIVATE libzstd_static zlibstatic bcrypt)
    add_test(NAME rise_mesh COMMAND AVM_RiseMeshTests)
endif()
