#include "GeneratedAssets.hpp"
#include <windows.h>
#include <bcrypt.h>
#include <array>
#include <fstream>
#include <stdexcept>

namespace generated_assets {
namespace fs = std::filesystem;
static void check(bool ok, const char* message) {
    if (!ok)
        throw std::runtime_error(message);
}
Bytes read(const Path& p, size_t limit) {
    std::ifstream f(p, std::ios::binary | std::ios::ate);
    check(bool(f), "cannot open input");
    const auto size = f.tellg();
    check(size > 0 && uint64_t(size) <= limit, "unexpected source size");
    Bytes b(static_cast<size_t>(size));
    f.seekg(0);
    f.read(reinterpret_cast<char*>(b.data()), b.size());
    check(bool(f), "cannot read input");
    return b;
}
std::string sha(const Bytes& b) {
    BCRYPT_ALG_HANDLE a{};
    check(BCryptOpenAlgorithmProvider(&a, BCRYPT_SHA256_ALGORITHM, nullptr, 0) == 0, "hash adapter failed");
    std::array<unsigned char, 32> raw{};
    auto result = BCryptHash(a, nullptr, 0, const_cast<PUCHAR>(b.data()), static_cast<ULONG>(b.size()),
                             raw.data(), static_cast<ULONG>(raw.size()));
    BCryptCloseAlgorithmProvider(a, 0);
    check(result == 0, "hash failed");
    std::string s;
    for (auto value : raw) {
        s += "0123456789abcdef"[value >> 4];
        s += "0123456789abcdef"[value & 15];
    }
    return s;
}

bool on_disk(const Path& path, const std::string& expected, size_t limit) {
    try {
        return fs::is_regular_file(path) && sha(read(path, limit)) == expected;
    } catch (const std::exception&) {
        return false;
    }
}
Path staging_path(const Path& dest) {
    auto path = dest;
    path += L"." + std::to_wstring(GetCurrentProcessId()) + L"." + std::to_wstring(GetCurrentThreadId()) +
            L".tmp";
    return path;
}
bool touched_this_process(const Path& path) {
    // Two package.loadlib copies in a hot-reload session have separate C++
    // registries. A file used by the other copy can still have engine holders.
    FILETIME started{}, stop{}, kernel{}, user{};
    WIN32_FILE_ATTRIBUTE_DATA info{};
    return GetProcessTimes(GetCurrentProcess(), &started, &stop, &kernel, &user) &&
           GetFileAttributesExW(path.c_str(), GetFileExInfoStandard, &info) &&
           CompareFileTime(&info.ftLastWriteTime, &started) >= 0;
}
void publish(const Path& dest, const Bytes& bytes) {
    fs::create_directories(dest.parent_path());
    const auto temp = staging_path(dest);
    try {
        std::ofstream f(temp, std::ios::binary | std::ios::trunc);
        f.write(reinterpret_cast<const char*>(bytes.data()), bytes.size());
        f.close();
        check(bool(f), "generated resource write failed");
        if (!MoveFileExW(temp.c_str(), dest.c_str(), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
            // A concurrent reader/publisher may already hold the complete,
            // identical target. Never accept an incomplete winner by size.
            check(on_disk(dest, sha(bytes), bytes.size()), "generated resource publish failed");
            std::error_code ec;
            fs::remove(temp, ec);
        }
    } catch (...) {
        std::error_code ec;
        fs::remove(temp, ec);
        throw;
    }
}
bool is_digest(std::string_view value) {
    return value.size() == 64 && value.find_first_not_of("0123456789abcdef") == value.npos;
}
} // namespace generated_assets
