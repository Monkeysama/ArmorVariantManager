#include "DirectMaterial.hpp"
#include "SurfaceMesh.hpp"
#include <windows.h>
#include <bcrypt.h>
#include <zlib.h>
#include <algorithm>
#include <array>
#include <cmath>
#include <cstring>
#include <fstream>
#include <map>
#include <set>
#include <stdexcept>
#include <string_view>

namespace {
namespace fs = std::filesystem;
using Name = std::u16string;
using Path = std::filesystem::path;
void check(bool ok, const char* message) {
    if (!ok)
        throw std::runtime_error(message);
}
void range(const Bytes& b, size_t at, size_t n) {
    check(at <= b.size() && n <= b.size() - at, "invalid source byte range");
}
template <class T> T get(const Bytes& b, size_t at) {
    range(b, at, sizeof(T));
    T v;
    std::memcpy(&v, b.data() + at, sizeof(T));
    return v;
}
template <class T> void set(Bytes& b, size_t at, T v) {
    range(b, at, sizeof(T));
    std::memcpy(b.data() + at, &v, sizeof(T));
}
size_t pointer(const Bytes& b, size_t at) {
    const auto p = get<uint64_t>(b, at);
    range(b, size_t(p), 0);
    return size_t(p);
}
Name name_at(const Bytes& b, size_t pos) {
    Name result;
    for (unsigned i = 0; i < 2048; i++, pos += 2) {
        const auto c = get<char16_t>(b, pos);
        if (!c)
            return result;
        result.push_back(c);
    }
    throw std::runtime_error("unterminated UTF-16 material name");
}
Name name(const Bytes& b, size_t at) { return name_at(b, pointer(b, at)); }
size_t append_name(Bytes& b, const Name& n) {
    b.resize((b.size() + 1) & ~size_t(1));
    const auto p = b.size();
    const auto* first = reinterpret_cast<const unsigned char*>(n.c_str());
    b.insert(b.end(), first, first + 2 * (n.size() + 1));
    return p;
}
void pad(Bytes& b, unsigned n) { b.resize((b.size() + n - 1) & ~size_t(n - 1)); }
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

struct Template {
    const char* path;
    const char* patch;
    const char* sourceSHA;
    const char* targetSHA;
    const char* layoutSHA;
    uint32_t targetBytes;
    uint32_t blockSize;
    uint32_t fields;
};
constexpr Template templates[]{
    {"mastermaterial/master/obj/npc/pl_npc_mmtrv/pl_default.mmtr", "PL_Default.avmdelta",
     "a3f1d8541ee795f3183b860e0ec2c90a7dd56c16667f7249b35f0efc64df95cc",
     "88d08a512c5c898dea6dc26fe5befd0626ac65c84f1dae7544f89663286005fe",
     "8bea8ff5df8df9fc4e02aeb48fa59c9b75538eed1467b1df75c5985e9c3e7f1e", 9984082, 160, 29},
    {"player/mod/moon/moon_mmtrv/moon_matcap.mmtr", "Moon_MatCap.avmdelta",
     "fd29f4c9550af0384c6e4db54f241ee5958c59ba835c8da7fd5486bb262c2a03",
     "63e4102d7dd41fead523175b65bbf79acee6b17987cf74d9bae4c4421cc7b6ad",
     "ca3d3c6a251c6b0497d08c7463060ced45b5cbaf5fd6f951f59111be398a9630", 10243582, 176, 30}};
constexpr char cache[] = "ArmorVariantManager/Rise/DirectCache/";
std::string utf8(const Name& n) {
    if (n.empty())
        return {};
    const auto wide = reinterpret_cast<const wchar_t*>(n.data());
    int len =
        WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, wide, int(n.size()), nullptr, 0, nullptr, nullptr);
    check(len > 0, "invalid MDF material name");
    std::string out(len, '\0');
    WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, wide, int(n.size()), out.data(), len, nullptr,
                        nullptr);
    return out;
}
std::string normalized(Name n) {
    for (auto& c : n) {
        if (c >= u'A' && c <= u'Z')
            c += u'a' - u'A';
        if (c == u'\\')
            c = u'/';
    }
    return utf8(n);
}
bool on_disk(const Path& path, const std::string& expected, size_t limit) {
    try {
        return fs::is_regular_file(path) && sha(read(path, limit)) == expected;
    } catch (const std::exception&) {
        return false;
    }
}
void publish(const Path& dest, const Bytes& bytes) {
    fs::create_directories(dest.parent_path());
    auto temp = dest;
    temp += L"." + std::to_wstring(GetCurrentProcessId()) + L".tmp";
    try {
        std::ofstream f(temp, std::ios::binary | std::ios::trunc);
        f.write(reinterpret_cast<const char*>(bytes.data()), bytes.size());
        f.close();
        check(bool(f) &&
                  MoveFileExW(temp.c_str(), dest.c_str(), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH),
              "private material publish failed");
    } catch (...) {
        std::error_code ec;
        fs::remove(temp, ec);
        throw;
    }
}
bool is_digest(std::string_view value) {
    return value.size() == 64 && value.find_first_not_of("0123456789abcdef") == value.npos;
}
// The current process may still have GPU references to any file it has opened.
// Only prune the previous process's oldest content-addressed MDFs, once at startup.
void prune_previous_run(const Path& dir) {
    static std::set<Path> pruned;
    if (!pruned.insert(dir).second || !fs::is_directory(dir))
        return;
    std::vector<fs::directory_entry> entries;
    for (const auto& item : fs::directory_iterator(dir)) {
        const auto n = item.path().filename().string();
        if (item.is_regular_file() && n.starts_with("d1_") && n.ends_with(".mdf2.23") &&
            is_digest(std::string_view(n).substr(3, n.size() - 11)))
            entries.push_back(item);
    }
    std::sort(entries.begin(), entries.end(),
              [](const auto& a, const auto& b) { return a.last_write_time() > b.last_write_time(); });
    uint64_t bytes{};
    for (size_t i = 0; i < entries.size(); ++i) {
        bytes += entries[i].file_size();
        if (i >= 512 || bytes > 128ull * 1024 * 1024) {
            std::error_code ec;
            fs::remove(entries[i].path(), ec);
        }
    }
}
Bytes reconstruct(const Bytes& patch, const Bytes& original, const Template& type) {
    range(patch, 0, 84);
    check(!std::memcmp(patch.data(), "AVMSHD01", 8), "invalid direct shader patch header");
    const auto sourceSize = get<uint32_t>(patch, 72), targetSize = get<uint32_t>(patch, 76),
               instructionSize = get<uint32_t>(patch, 80);
    check(sourceSize == original.size() && targetSize == type.targetBytes && instructionSize > 0 &&
              instructionSize < 32u * 1024 * 1024,
          "invalid direct shader patch dimensions");
    auto hash_matches = [&](size_t start, const char* wanted) {
        constexpr char hex[] = "0123456789abcdef";
        for (unsigned i = 0; i < 32; ++i) {
            const uint8_t v = patch[start + i];
            if (hex[v >> 4] != wanted[2 * i] || hex[v & 15] != wanted[2 * i + 1])
                return false;
        }
        return true;
    };
    check(hash_matches(8, type.sourceSHA) && hash_matches(40, type.targetSHA),
          "unrecognized direct shader patch version");
    Bytes ops(instructionSize);
    z_stream stream{};
    stream.next_in = const_cast<Bytef*>(patch.data() + 84);
    stream.avail_in = uInt(patch.size() - 84);
    stream.next_out = ops.data();
    stream.avail_out = instructionSize;
    check(inflateInit(&stream) == Z_OK, "cannot initialize direct shader patch decoder");
    const auto resultCode = inflate(&stream, Z_FINISH);
    inflateEnd(&stream);
    check(resultCode == Z_STREAM_END && stream.total_out == ops.size() && !stream.avail_in,
          "invalid direct shader patch compression");
    Bytes result;
    result.reserve(targetSize);
    for (size_t i = 0; i < ops.size();) {
        const uint8_t op = ops[i++];
        check(op <= 1, "unknown shader patch operation");
        const auto& input = op == 0 ? original : ops;
        size_t offset = 0;
        if (op == 0) {
            offset = get<uint32_t>(ops, i);
            i += 4;
        }
        const auto count = get<uint32_t>(ops, i);
        i += 4;
        if (op == 1)
            offset = i;
        check(count && count <= targetSize - result.size(), "invalid shader patch copy length");
        range(input, offset, count);
        result.insert(result.end(), input.begin() + offset, input.begin() + offset + count);
        if (op == 1)
            i += count;
    }
    check(result.size() == targetSize && sha(result) == type.targetSHA,
          "reconstructed shader does not match supported target");
    return result;
}
std::string ensure_direct_master(const Path& root, const Template& type) {
    const auto source = read_asset(root, std::string("natives/stm/") + type.path + ".220427553");
    if (sha(source) != type.sourceSHA)
        throw std::runtime_error(std::string("effective shader differs from supported original: ") +
                                 type.path);
    const std::string logical = std::string(cache) + "m1_" + type.targetSHA + ".mmtr";
    const auto dest = root / "natives/STM" / (logical + ".220427553");
    if (!on_disk(dest, type.targetSHA, type.targetBytes)) {
        const auto patch =
            read(root / "reframework/autorun/ArmorVariantManager_Core/Games/Rise/bin" / type.patch, 8u << 20);
        publish(dest, reconstruct(patch, source, type));
    }
    return logical;
}
struct Slot {
    unsigned index;
    size_t header, block, descriptors;
    std::string material;
    const Template* type;
};
std::vector<Slot> eligible(const Bytes& data) {
    check(get<uint32_t>(data, 0) == 0x0046444d && get<uint16_t>(data, 4) == 1, "invalid Rise MDF2.23");
    const auto count = get<uint16_t>(data, 6);
    check(count && count <= 256, "invalid MDF slot count");
    range(data, 16, 80 * count);
    std::vector<Slot> slots;
    for (unsigned i = 0; i < count; ++i) {
        const size_t h = 16 + 80 * i;
        const auto path = normalized(name(data, h + 72));
        const auto* type = std::find_if(std::begin(templates), std::end(templates),
                                        [&](const Template& t) { return path == t.path; });
        if (type == std::end(templates) || get<uint32_t>(data, h + 12) != type->blockSize ||
            get<uint32_t>(data, h + 16) != type->fields)
            continue;
        Slot s{i, h, pointer(data, h + 64), pointer(data, h + 40), utf8(name(data, h)), type};
        range(data, s.block, type->blockSize);
        range(data, s.descriptors, 24 * type->fields);
        // Compare property names, byte offsets and component counts to the compiled interface.
        // Property metadata order and the live source's flags and hashes are retained.
        std::vector<Bytes> signature;
        for (unsigned j = 0; j < type->fields; ++j) {
            size_t at = s.descriptors + 24 * j;
            const auto key = name(data, at);
            const uint8_t* str = reinterpret_cast<const uint8_t*>(key.c_str());
            Bytes item(str, str + 2 * (key.size() + 1));
            item.insert(item.end(), data.begin() + at + 16, data.begin() + at + 22);
            signature.push_back(std::move(item));
        }
        std::sort(signature.begin(), signature.end());
        Bytes combined;
        for (const auto& item : signature)
            combined.insert(combined.end(), item.begin(), item.end());
        if (sha(combined) == type->layoutSHA)
            slots.push_back(std::move(s));
    }
    return slots;
}
void append_property(Bytes& out, Bytes& table, const Name& key, uint32_t wide, uint32_t narrow,
                     uint32_t offset) {
    size_t r = table.size();
    table.resize(r + 24);
    set<uint64_t>(table, r, append_name(out, key));
    set<uint32_t>(table, r + 8, wide);
    set<uint32_t>(table, r + 12, narrow);
    set<uint32_t>(table, r + 16, offset);
    set<uint16_t>(table, r + 20, 4);
}
void extend_slot(Bytes& out, const Slot& slot, const MaterialExtent& box, size_t master,
                 std::vector<DirectSlot>& directSlots) {
    const auto& lo = box.low;
    const auto& hi = box.high;
    const float span = std::max({hi[0] - lo[0], hi[1] - lo[1], hi[2] - lo[2]});
    if (!std::isfinite(span) || span <= 1e-6f)
        return;
    const float height = hi[1] - lo[1];
    const bool hasHeight = height > 1e-6f;
    const auto end = slot.type->blockSize;
    Bytes values(out.begin() + slot.block, out.begin() + slot.block + end);
    Bytes descriptors(out.begin() + slot.descriptors,
                      out.begin() + slot.descriptors + 24 * slot.type->fields);
    values.resize(end + 32);
    for (unsigned i = 0; i < 3; ++i)
        set<float>(values, end + 4 * i, lo[i] + .5f * (hi[i] - lo[i]));
    set<float>(values, end + 12, 1.f / span);
    set<float>(values, end + 24, lo[1]);
    set<float>(values, end + 28, hasHeight ? 1.f / height : 0.f);
    append_property(out, descriptors, u"AVM_Bounds", 0x1b6205d7, 0xcb1c701a, end);
    append_property(out, descriptors, u"AVM_Effect", 0x512e248e, 0xd33efd3d, end + 16);
    pad(out, 16);
    const size_t table = out.size();
    out.insert(out.end(), descriptors.begin(), descriptors.end());
    pad(out, 16);
    const size_t block = out.size();
    out.insert(out.end(), values.begin(), values.end());
    set<uint32_t>(out, slot.header + 12, end + 32);
    set<uint32_t>(out, slot.header + 16, slot.type->fields + 2);
    set<uint64_t>(out, slot.header + 40, table);
    set<uint64_t>(out, slot.header + 64, block);
    set<uint64_t>(out, slot.header + 72, master);
    directSlots.push_back({slot.index, hasHeight});
}
} // namespace
std::string generate_direct(const std::filesystem::path& root, const std::string& mesh,
                            const std::string& mdf, std::vector<DirectSlot>& directSlots) {
    auto data = read_asset(root, "natives/stm/" + mdf + ".23");
    check(data.size() <= 8u * 1024 * 1024, "MDF too large for direct adaptation");
    const auto slots = eligible(data);
    check(!slots.empty(), "no compatible direct material layout");
    const std::string asset = "natives/stm/" + mesh + ".2109148288";
    auto geometry = read_asset(root, asset);
    if (is_dummy_mesh(geometry) &&
        std::none_of(slots.begin(), slots.end(), [](const Slot& s) { return s.material == "dummy"; }))
        geometry = read_packed_asset(root, asset);
    const auto bounds = material_extents(geometry);
    std::map<const Template*, size_t> masters;
    std::string lastError = "no supported material slots matched active mesh geometry";
    for (const auto& type : templates) {
        if (std::none_of(slots.begin(), slots.end(),
                         [&](const Slot& s) { return s.type == &type && bounds.contains(s.material); }))
            continue;
        try {
            const auto master = ensure_direct_master(root, type);
            masters.emplace(&type, append_name(data, Name(master.begin(), master.end())));
        } catch (const std::runtime_error& error) {
            // A missing or edited optional master only affects its own slots.
            lastError = error.what();
        }
    }
    for (const auto& s : slots) {
        const auto master = masters.find(s.type);
        const auto box = bounds.find(s.material);
        if (master != masters.end() && box != bounds.end())
            extend_slot(data, s, box->second, master->second, directSlots);
    }
    if (directSlots.empty())
        throw std::runtime_error(lastError);
    const auto id = sha(data);
    const auto logical = std::string(cache) + "d1_" + id + ".mdf2";
    const auto file = root / "natives/STM" / (logical + ".23");
    std::error_code ec;
    try {
        prune_previous_run(file.parent_path());
    } catch (const fs::filesystem_error&) {
    }
    if (!on_disk(file, id, data.size()))
        publish(file, data);
    fs::last_write_time(file, fs::file_time_type::clock::now(), ec);
    return logical;
}
