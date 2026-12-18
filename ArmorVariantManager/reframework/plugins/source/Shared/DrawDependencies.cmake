include(FetchContent)
if(NOT TARGET avm_lua)
    include(../Shared/LuaDependencies.cmake)
endif()
set(ZSTD_BUILD_PROGRAMS OFF CACHE BOOL "" FORCE)
set(ZSTD_BUILD_SHARED OFF CACHE BOOL "" FORCE)
set(ZSTD_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(ZLIB_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
FetchContent_Declare(zstd URL https://codeload.github.com/facebook/zstd/zip/refs/tags/v1.5.7 SOURCE_SUBDIR build/cmake
    URL_HASH SHA256=7897bc5d620580d9b7cd3539c44b59d78f3657d33663fe97a145e07b4ebd69a4)
FetchContent_Declare(zlib URL https://codeload.github.com/madler/zlib/zip/refs/tags/v1.3.1
    URL_HASH SHA256=50b24b47bf19e1f35d2a21ff36d2a366638cdf958219a66f30ce0861201760e6)
FetchContent_MakeAvailable(zstd zlib)
