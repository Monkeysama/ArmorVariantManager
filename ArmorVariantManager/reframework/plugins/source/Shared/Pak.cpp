#include "Pak.hpp"
#include <windows.h>
#include <bcrypt.h>
#include <zlib.h>
#include <zstd.h>
#include <algorithm>
#include <array>
#include <bit>
#include <cstring>
#include <fstream>
#include <map>
#include <mutex>
#include <regex>
#include <stdexcept>
#include <unordered_map>

namespace fs = std::filesystem;
namespace {
constexpr size_t max_asset = 256u << 20;
template <class T> T number(const uint8_t* p) {
    T value;
    std::memcpy(&value, p, sizeof(T));
    return value;
}
void check(bool ok, const char* msg) {
    if (!ok)
        throw std::runtime_error(msg);
}
Bytes read(std::ifstream& in, size_t n) {
    Bytes data(n);
    check(in.read(reinterpret_cast<char*>(data.data()), n).good(), "asset read failed");
    return data;
}
// RE Engine's two TOC hashes are MurmurHash3 x86_32 over UTF-16 LE.
uint32_t hash(const std::wstring& path) {
    auto* p = reinterpret_cast<const uint8_t*>(path.data());
    const size_t size = path.size() * 2;
    uint32_t h = 0xffffffff;
    auto mix = [](uint32_t k) { return std::rotl(k * 0xcc9e2d51u, 15) * 0x1b873593u; };
    for (size_t i = 0; i + 4 <= size; i += 4)
        h = std::rotl(h ^ mix(number<uint32_t>(p + i)), 13) * 5 + 0xe6546b64;
    if (size % 4)
        h ^= mix(number<uint16_t>(p + size - 2));
    h ^= static_cast<uint32_t>(size);
    h ^= h >> 16;
    h *= 0x85ebca6b;
    h ^= h >> 13;
    h *= 0xc2b2ae35;
    return h ^ (h >> 16);
}
uint64_t path_key(const std::string& path) {
    auto lower = fs::u8path(path).generic_wstring(), upper = lower;
    CharLowerBuffW(lower.data(), static_cast<DWORD>(lower.size()));
    CharUpperBuffW(upper.data(), static_cast<DWORD>(upper.size()));
    return uint64_t(hash(upper)) << 32 | hash(lower);
}
// Rise v4 PAKs store a 1024-bit RSA public-key transform after the encrypted TOC.
// This is the known file-format modulus, stored big endian for Windows CNG.
void unmask(Bytes& table, Bytes key) {
    static constexpr char modulus[] =
        "e36b2d353ecf71c61e23f31b95c491b06545cdd3e8e08b35a8b9afe69a59e3ec072074fc26d6624bd2d62db6c4ba7b1c9d44"
        "40c471eaad908bb78ced23ac2b0696671706dfe8eb653613938cc0a23ea1a55d89216d01b63950ae8add7b29e7891cd9daee"
        "2cabfc2677ba9334d17cf97110d82133d21675d43bfd237cc1f80b7d";
    const BCRYPT_RSAKEY_BLOB header{BCRYPT_RSAPUBLIC_MAGIC, 1024, 3, 128, 0, 0};
    Bytes blob(sizeof(header) + 3 + 128);
    std::memcpy(blob.data(), &header, sizeof(header));
    blob[sizeof(header)] = 1;
    blob[sizeof(header) + 2] = 1;
    for (int i = 0; i < 128; i++) {
        char digits[]{modulus[2 * i], modulus[2 * i + 1], 0};
        blob[sizeof(header) + 3 + i] = static_cast<uint8_t>(std::strtoul(digits, nullptr, 16));
    }
    std::reverse(key.begin(), key.end());
    BCRYPT_ALG_HANDLE alg{};
    BCRYPT_KEY_HANDLE rsa{};
    Bytes plain(128);
    ULONG size = 0;
    auto status = BCryptOpenAlgorithmProvider(&alg, BCRYPT_RSA_ALGORITHM, nullptr, 0);
    if (status >= 0)
        status = BCryptImportKeyPair(alg, nullptr, BCRYPT_RSAPUBLIC_BLOB, &rsa, blob.data(),
                                     static_cast<ULONG>(blob.size()), 0);
    if (status >= 0)
        status = BCryptEncrypt(rsa, key.data(), 128, nullptr, nullptr, 0, plain.data(), 128, &size,
                               BCRYPT_PAD_NONE);
    if (rsa)
        BCryptDestroyKey(rsa);
    if (alg)
        BCryptCloseAlgorithmProvider(alg, 0);
    check(status >= 0 && size == 128, "unsupported PAK index");
    std::reverse(plain.begin(), plain.end());
    for (size_t i = 0; i < table.size(); i++)
        table[i] ^= uint8_t(i + plain[i % 32] * plain[i % 29]);
}
struct Entry {
    uint64_t offset, packed, size, flags;
};
using Index = std::unordered_map<uint64_t, Entry>;
Index index_pak(const fs::path& pak) {
    std::ifstream in(pak, std::ios::binary);
    auto hdr = read(in, 16);
    check(!std::memcmp(hdr.data(), "KPKA", 4) && hdr[4] == 4 && hdr[5] <= 2, "unsupported PAK version");
    const auto flags = number<uint16_t>(&hdr[6]);
    const auto count = number<uint32_t>(&hdr[8]);
    check(!(flags & ~56) && count <= 2000000, "unsupported PAK index");
    auto table = read(in, size_t(count) * 48);
    if (flags & 16) read(in,4);
    if (flags & 8)
        unmask(table, read(in, 128));
    Bytes remap;
    if (flags & 32) {
        auto header = read(in,8);
        auto entries = number<uint32_t>(&header[4]);
        check(number<uint16_t>(&header[2]) == 8 && entries <= 10000000, "unsupported PAK remap");
        remap = read(in,size_t(entries)*8);
    }
    Index index;
    for (size_t off = 0; off < table.size(); off += 48) {
        auto* e = &table[off];
        if (!number<uint32_t>(e)) continue;
        Entry entry{number<uint64_t>(e+8),number<uint64_t>(e+16),number<uint64_t>(e+24),number<uint64_t>(e+32)};
        if ((entry.flags >> 24) & 255) {
            check(entry.offset < remap.size()/8, "invalid PAK remap entry");
            entry.offset = number<uint32_t>(&remap[size_t(entry.offset)*8]);
            entry.flags &= ~uint64_t(0xff000000);
        }
        index.emplace(number<uint64_t>(e),entry);
    }
    return index;
}
Bytes content(const fs::path& file, const Entry& e) {
    check(e.size > 0 && e.size <= max_asset && e.packed > 0 && e.packed <= max_asset &&
              (e.flags & 0xffff0000) == 0,
          "unsupported packed asset");
    std::ifstream in(file, std::ios::binary);
    in.seekg(e.offset);
    auto data = read(in, size_t(e.packed));
    auto format = e.flags & 15;
    if (format == 0) {
        // Wilds stores packed TEX mips in their native container. The PAK entry
        // can report the post-GDeflate allocation rather than the container length.
        if (data.size() != e.size) {
            const bool wildsTex=data.size()>=64 && number<uint32_t>(data.data())==0x584554 &&
                number<uint32_t>(data.data()+4)==241106027;
            if (!wildsTex) throw std::runtime_error("invalid stored asset in "+file.filename().string()+
                " (stored="+std::to_string(data.size())+", declared="+std::to_string(e.size)+
                ", signature="+std::to_string(data.size()>=4?number<uint32_t>(data.data()):0)+")");
        }
        return data;
    }
    Bytes out(size_t(e.size));
    if (format == 1) {
        z_stream z{};
        z.next_in = data.data();
        z.avail_in = static_cast<uInt>(data.size());
        z.next_out = out.data();
        z.avail_out = static_cast<uInt>(out.size());
        check(inflateInit2(&z, -15) == Z_OK, "deflate init failed");
        auto rc = inflate(&z, Z_FINISH);
        inflateEnd(&z);
        check(rc == Z_STREAM_END && z.total_out == out.size(), "invalid deflated asset");
    } else if (format == 2) {
        check(ZSTD_decompress(out.data(), out.size(), data.data(), data.size()) == out.size(),
              "invalid zstd asset");
    } else
        throw std::runtime_error("unsupported PAK compression");
    return out;
}
} // namespace
Bytes read_asset(const fs::path& root, const std::string& relative) {
    auto loose = root / fs::u8path(relative);
    if (fs::is_regular_file(loose)) {
        auto n = fs::file_size(loose);
        check(n > 0 && n <= max_asset, "invalid loose asset size");
        std::ifstream in(loose, std::ios::binary);
        return read(in, size_t(n));
    }
    return read_packed_asset(root, relative);
}
Bytes read_packed_asset(const fs::path& root, const std::string& relative) {
    return read_numbered_asset(root,relative,false);
}
Bytes read_numbered_asset(const fs::path& root, const std::string& relative, bool wilds) {
    // Later numbered patches override the base. Ignore invalidated hash entries
    // left by a mod manager. An unreadable higher-priority archive fails closed.
    // Other loaders can mount arbitrary PAKs without exposing their mount order.
    for (const auto& plugdir : {root / "reframework" / "pak_mods", root / "pak_mods"}) {
        if (!fs::is_directory(plugdir))
            continue;
        for (const auto& e : fs::recursive_directory_iterator(plugdir))
            if (e.is_regular_file() && e.path().extension() == ".pak")
                throw std::runtime_error("external PAK mount order unavailable");
    }
    std::vector<fs::path> paks;
    for (const auto& e : fs::directory_iterator(root)) {
        const auto s = e.path().filename().string();
        constexpr std::string_view prefix = "re_chunk_000.pak.patch_";
        const bool patch = s.size() == prefix.size() + 7 && s.starts_with(prefix) && s.ends_with(".pak") &&
                           std::all_of(s.begin() + prefix.size(), s.end() - 4,
                                       [](char ch) { return ch >= '0' && ch <= '9'; });
        static const std::regex sub(R"(^re_chunk_000\.pak\.sub_[0-9]{3}\.pak(\.patch_[0-9]{3}\.pak)?$)");
        if (s == "re_chunk_000.pak" || patch || (wilds && std::regex_match(s, sub)))
            paks.push_back(e.path());
    }
    auto priority = [](const fs::path& path) {
        auto name = path.filename().string();
        auto pos = name.rfind(".patch_");
        return std::pair{pos == name.npos ? 0 : std::stoi(name.substr(pos+7,3)), name};
    };
    std::sort(paks.begin(),paks.end(),[&](const auto& a,const auto& b){return priority(a)>priority(b);});
    static std::mutex index_mutex;
    std::lock_guard guard(index_mutex);
    struct Saved {
        fs::file_time_type modified{};
        Index index;
    };
    static std::map<fs::path, Saved> indices;
    const auto key = path_key(relative);
    for (const auto& p : paks) {
        auto& s = indices[p];
        auto t = fs::last_write_time(p);
        if (s.modified != t) {
            s.index = index_pak(p);
            s.modified = t;
        }
        if (auto it = s.index.find(key); it != s.index.end())
            return content(p, it->second);
    }
    throw std::runtime_error("asset missing");
}
