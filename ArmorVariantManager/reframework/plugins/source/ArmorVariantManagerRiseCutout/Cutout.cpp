#include "Pak.hpp"
#include "DirectMaterial.hpp"
#include "GeometryCache.hpp"
#include "GeneratedAssets.hpp"
#include "SurfaceFrames.hpp"
#include "SharedFrames.hpp"
#include "TextureReady.hpp"
#include <windows.h>
#include <algorithm>
#include <array>
#include <bit>
#include <chrono>
#include <cmath>
#include <cstring>
#include <deque>
#include <fstream>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <sstream>
#include <stdexcept>
#include <zlib.h>
#define BCDEC_IMPLEMENTATION
#include "bcdec.h"
extern "C" {
#include "lua.h"
#include "lauxlib.h"
}

namespace fs = std::filesystem;
namespace {
using Clock = std::chrono::steady_clock;
template <class T> T number(const uint8_t* p) {
    T value;
    std::memcpy(&value, p, sizeof(T));
    return value;
}
template <class T> void put(Bytes& out, size_t pos, T v) {
    std::memcpy(out.data() + pos, &v, sizeof(T));
}
void check(bool ok, const char* reason) {
    if (!ok)
        throw std::runtime_error(reason);
}

struct Mip {
    unsigned w, h, pitch;
    const uint8_t* data;
};
struct Tex {
    unsigned format;
    std::vector<Mip> levels;
    explicit Tex(const Bytes& b) {
        check(b.size() >= 56 && !std::memcmp(b.data(), "TEX\0", 4) && number<uint32_t>(&b[4]) == 28,
              "invalid Rise TEX");
        unsigned w = number<uint16_t>(&b[8]), h = number<uint16_t>(&b[10]);
        check(w && h && w <= 8192 && h <= 8192 && number<uint16_t>(&b[12]) == 1 && b[14] == 1 &&
                  b[15] % 16 == 0,
              "unsupported texture dimensions");
        unsigned count = b[15] / 16;
        format = number<uint32_t>(&b[16]);
        check(count > 0 && count <= 15 && b.size() >= 40 + 16 * count, "invalid mip table");
        const bool bc = (format >= 71 && format <= 84) || format == 98 || format == 99;
        const unsigned unit = bc ? ((format == 71 || format == 72 || format == 80) ? 8 : 16)
                                 : (format == 61 ? 1 : (format == 49 ? 2 : 4));
        check(format == 28 || format == 29 || format == 49 || format == 61 || format == 87 || format == 91 ||
                  format == 71 || format == 72 || format == 74 || format == 75 || format == 77 ||
                  format == 78 || format == 80 || format == 83 || format == 98 || format == 99,
              "unsupported texture format");
        for (unsigned i = 0; i < count; i++) {
            const auto* t = b.data() + 40 + i * 16;
            auto off = number<uint64_t>(t);
            unsigned pitch = number<uint32_t>(t + 8), size = number<uint32_t>(t + 12);
            unsigned rows = bc ? (h + 3) / 4 : h, cols = bc ? (w + 3) / 4 : w;
            check(off >= 40 + 16 * count && off <= b.size() && size <= b.size() - off &&
                      pitch >= cols * unit && uint64_t(pitch) * rows <= size,
                  "invalid TEX mip bounds");
            levels.push_back({w, h, pitch, b.data() + off});
            w = std::max(1u, w / 2);
            h = std::max(1u, h / 2);
        }
    }
    bool srgb() const {
        return format == 29 || format == 72 || format == 75 || format == 78 || format == 91 || format == 99;
    }
};

// The original shader samples in linear space, including an sRGB-to-linear
// conversion on an sRGB R channel. Alpha remains linear for all formats.
unsigned first_visible(float nuki, bool srgb) {
    for (unsigned i = 0; i <= 255; i++) {
        float v = i / 255.f;
        if (srgb)
            v = v <= 0.04045f ? v / 12.92f : std::pow((v + .055f) / 1.055f, 2.4f);
        if (v >= nuki)
            return i;
    }
    return 256;
}
template <class Put> void pixels(const Mip& m, unsigned fmt, Put store) {
    if (fmt == 28 || fmt == 29 || fmt == 87 || fmt == 91 || fmt == 49 || fmt == 61) {
        unsigned n = fmt == 61 ? 1 : fmt == 49 ? 2 : 4;
        for (unsigned y = 0; y < m.h; y++)
            for (unsigned x = 0; x < m.w; x++) {
                const auto* p = m.data + size_t(y) * m.pitch + x * n;
                bool bgr = fmt == 87 || fmt == 91;
                store(x, y, p[bgr ? 2 : 0], n >= 2 ? p[1] : 0, n == 4 ? p[bgr ? 0 : 2] : 0,
                      n == 4 ? p[3] : 255);
            }
        return;
    }
    alignas(16) uint8_t rgba[64]{};
    // Authored alpha masks frequently reuse identical black/white BC7 blocks.
    // Key by all 128 compressed bits. Collisions only cause a normal decode.
    struct Block {
        uint64_t lo{}, hi{};
        bool valid{};
        alignas(16) uint8_t color[64]{};
    };
    std::array<Block, 32> repeated{};
    const unsigned channels = fmt == 80 ? 1 : fmt == 83 ? 2 : 4;
    const unsigned bytes = (fmt == 71 || fmt == 72 || fmt == 80) ? 8 : 16;
    for (unsigned y = 0; y < m.h; y += 4)
        for (unsigned x = 0; x < m.w; x += 4) {
            const auto* block = m.data + size_t(y / 4) * m.pitch + (x / 4) * bytes;
            const uint8_t* decoded = rgba;
            switch (fmt) {
            case 71:
            case 72:
                bcdec_bc1(block, rgba, 16);
                break;
            case 74:
            case 75:
                bcdec_bc2(block, rgba, 16);
                break;
            case 77:
            case 78:
                bcdec_bc3(block, rgba, 16);
                break;
            case 80:
                bcdec_bc4(block, rgba, 4);
                break;
            case 83:
                bcdec_bc5(block, rgba, 8);
                break;
            case 98:
            case 99: {
                const uint64_t lo = number<uint64_t>(block), hi = number<uint64_t>(block + 8);
                auto& hit = repeated[((lo ^ std::rotl(hi, 21)) * 11400714819323198485ull) >> 59];
                if (!hit.valid || hit.lo != lo || hit.hi != hi) {
                    bcdec_bc7(block, hit.color, 16);
                    hit.valid = true;
                    hit.lo = lo;
                    hit.hi = hi;
                }
                decoded = hit.color;
                break;
            }
            default:
                throw std::runtime_error("unsupported block format");
            }
            for (unsigned j = 0; j < 4 && y + j < m.h; j++)
                for (unsigned i = 0; i < 4 && x + i < m.w; i++) {
                    const auto* p = decoded + (4 * j + i) * channels;
                    store(x + i, y + j, p[0], channels > 1 ? p[1] : 0, channels == 4 ? p[2] : 0,
                          channels == 4 ? p[3] : 255);
                }
        }
}

struct Job {
    std::string source, style;
    bool alpha;
    float nuki;
    std::string mesh, material, edge;
    unsigned cutUv{}, edgeUv{};
    bool white{}, direct{}, shared{};
    unsigned steps{};
    bool active{};
    std::string orderKey;
};
struct State {
    std::mutex mutex;
    std::deque<std::pair<std::string, Job>> queue;
    struct Result {
        std::string path, error;
        std::vector<DirectSlot> directSlots;
        GeometryResult geometry;
        uint64_t textureBytes{};
        Clock::time_point retry{}, used = Clock::now(), verified = Clock::now();
    };
    std::map<std::string, Result> results;
    std::map<std::string, std::weak_ptr<char>> leases;
    bool working = false;
    unsigned activeRun{}, orderRun{};
};
State& state() {
    static auto* instance = new State;
    return *instance;
}
uint64_t digest(const void* data, size_t len, uint64_t h = 14695981039346656037ull) {
    const auto* p = static_cast<const uint8_t*>(data);
    for (size_t i = 0; i < len; i++)
        h = (h ^ p[i]) * 1099511628211ull;
    return h;
}
struct Sample {
    unsigned a, b;
    float t;
};
std::vector<Sample> coords(unsigned size, unsigned from) {
    std::vector<Sample> table(size);
    for (unsigned i = 0; i < size; i++) {
        float at = (i + .5f) * from / size - .5f;
        int a = static_cast<int>(std::floor(at));
        table[i] = {unsigned((a + int(from)) % int(from)), unsigned((a + 1) % int(from)), at - a};
    }
    return table;
}
Bytes combine(const Tex& source, const Tex& order, const Job& job) {
    const auto& src = source.levels.front();
    check(order.format == 61, "expected R8 order field");
    const unsigned n = job.alpha ? 4 : 1;
    check(size_t(src.w) * src.h * n <= 128u << 20, "cutout exceeds supported size");
    const unsigned gate = first_visible(job.nuki, !job.alpha && source.srgb());
    Bytes out(40 + 16 * source.levels.size());
    std::memcpy(out.data(), "TEX\0", 4);
    put(out, 4, uint32_t(28));
    put(out, 8, uint16_t(src.w));
    put(out, 10, uint16_t(src.h));
    put(out, 12, uint16_t(1));
    out[14] = 1;
    out[15] = uint8_t(16 * source.levels.size());
    put(out, 16, uint32_t(job.alpha ? (source.srgb() ? 29 : 28) : 61));
    put(out, 20, 0xffffffffu);
    for (size_t l = 0; l < source.levels.size(); l++) {
        const auto& m = source.levels[l];
        // Keep the source's authored cutouts and mip chain. Match the order
        // field's UV footprint to each mip, including rectangular original maps.
        size_t ol = 0;
        while (ol + 1 < order.levels.size() && order.levels[ol + 1].w >= m.w && order.levels[ol + 1].h >= m.h)
            ++ol;
        const auto& f = order.levels[ol];
        auto xs = coords(m.w, f.w), ys = coords(m.h, f.h);
        // A 4K authored map commonly samples a 256px field. Reuse horizontal
        // interpolation along its rows, preserving the original two lerps.
        std::vector<float> rows;
        if (f.h < m.h && size_t(m.w) * f.h <= 2 * 1024 * 1024) {
            rows.resize(size_t(m.w) * f.h);
            for (unsigned y = 0; y < f.h; ++y) {
                const auto* row = f.data + size_t(y) * f.pitch;
                for (unsigned x = 0; x < m.w; ++x) {
                    const auto X = xs[x];
                    rows[size_t(y) * m.w + x] = std::lerp(float(row[X.a]), float(row[X.b]), X.t);
                }
            }
        }
        size_t start = out.size();
        const uint32_t pitch = m.w * n, size = m.h * pitch;
        put(out, 40 + l * 16, uint64_t(start));
        put(out, 48 + l * 16, pitch);
        put(out, 52 + l * 16, size);
        out.resize(start + size);
        pixels(m, source.format, [&](unsigned x, unsigned y, uint8_t r, uint8_t g, uint8_t b, uint8_t a) {
            uint8_t rank = 0;
            if ((job.alpha ? a : r) >= gate) {
                const auto Y = ys[y];
                float v;
                if (!rows.empty()) {
                    v = std::lerp(rows[size_t(Y.a) * m.w + x], rows[size_t(Y.b) * m.w + x], Y.t);
                } else {
                    const auto X = xs[x];
                    const auto* row = f.data + size_t(Y.a) * f.pitch;
                    const auto* next = f.data + size_t(Y.b) * f.pitch;
                    v = std::lerp(std::lerp(float(row[X.a]), float(row[X.b]), X.t),
                                  std::lerp(float(next[X.a]), float(next[X.b]), X.t), Y.t);
                }
                // v is nonnegative. Promoting the float before adding 0.5
                // exactly matches lroundf, including values just below a tie.
                rank=uint8_t(1+int(double(v*(253.f/255.f))+.5));
            }
            auto* d = &out[start + size_t(y) * pitch + x * n];
            if (job.alpha) {
                d[0] = r;
                d[1] = g;
                d[2] = b;
                d[3] = rank;
            } else
                *d = rank;
        });
    }
    return out;
}
fs::path game_root() {
    wchar_t text[32768]{};
    const auto n = GetModuleFileNameW(nullptr, text, 32768);
    check(n && n < 32768, "unknown host path");
    fs::path exe(std::wstring(text, n));
    return _wcsicmp(exe.filename().c_str(), L"MonsterHunterRise.exe") == 0 ? exe.parent_path()
                                                                           : fs::current_path();
}
Bytes source_bytes(const fs::path& root, const Job& job) {
    auto base = read_asset(root, "natives/stm/" + job.source + ".28");
    const Tex low(base);
    if (!(base[28] & 1))
        return base;
    auto full = read_asset(root, "natives/stm/streaming/" + job.source + ".28");
    const Tex high(full);
    const auto& top = low.levels.front();
    for (const auto& mip : high.levels)
        if (mip.w == top.w && mip.h == top.h && high.format == low.format && mip.pitch == top.pitch) {
            const bool block = (low.format >= 71 && low.format <= 84) || low.format == 98 || low.format == 99;
            const unsigned rows = block ? (top.h + 3) / 4 : top.h;
            check(std::memcmp(mip.data, top.data, size_t(top.pitch) * rows) == 0,
                  "stream and base texture disagree");
            return full;
        }
    throw std::runtime_error("incomplete streaming texture pair");
}
void trim_cache(const fs::path& keep) {
    struct Item {
        fs::file_time_type time;
        fs::path path;
        uintmax_t size;
    };
    std::vector<Item> items;
    uintmax_t total = 0;
    for (const auto& e : fs::directory_iterator(keep.parent_path())) {
        auto name = e.path().filename().string();
        if (!e.is_regular_file() || !(name.starts_with("v1_") || name.starts_with("v2_")) ||
            !name.ends_with(".tex.28"))
            continue;
        auto size = e.file_size();
        total += size;
        if (e.path() != keep)
            items.push_back({e.last_write_time(), e.path(), size});
    }
    std::sort(items.begin(), items.end(), [](const auto& a, const auto& b) { return a.time < b.time; });
    size_t count = items.size() + 1;
    for (const auto& i : items) {
        if (total <= (512ull << 20) && count <= 256)
            break;
        std::error_code ec;
        if (fs::remove(i.path, ec)) {
            total -= i.size;
            --count;
            auto removed = "ArmorVariantManager/Rise/Cutouts/" + i.path.stem().string();
            auto& s = state();
            std::lock_guard lock(s.mutex);
            std::erase_if(s.results, [&](const auto& it) { return it.second.path == removed; });
        }
    }
}
std::string crc_tag(uint32_t value) {
    char text[9];
    std::snprintf(text, sizeof(text), "%08x", unsigned(value));
    return text;
}
fs::path verified_cache(const fs::path& directory, const std::string& prefix) {
    std::array<uint8_t, 65536> buf;
    for (const auto& e : fs::directory_iterator(directory)) {
        const auto name = e.path().filename().string();
        if (!e.is_regular_file() || name.size() != prefix.size() + 15 || !name.starts_with(prefix) ||
            !name.ends_with(".tex.28"))
            continue;
        std::ifstream f(e.path(), std::ios::binary);
        uint32_t crc = 0;
        while (f.read(reinterpret_cast<char*>(buf.data()), buf.size()) || f.gcount())
            crc = crc32_z(crc, buf.data(), static_cast<size_t>(f.gcount()));
        if (f.eof() && name.substr(prefix.size(), 8) == crc_tag(crc))
            return e.path();
        std::error_code ec;
        fs::remove(e.path(), ec);
    }
    return {};
}
std::vector<std::string> frame_files(const Job& job) {
    std::vector<std::string> names{"order.tex.28"};
    if (job.edge == "order")
        return names;
    for (unsigned i = 1; i < 32; i++) {
        char n[32];
        if (job.edge != "none") {
            std::snprintf(n, sizeof(n), "edge_%02u.tex.28", i);
            names.emplace_back(n);
        }
        if (job.style == "ink") {
            std::snprintf(n, sizeof(n), "deposit_%02u.tex.28", i);
            names.emplace_back(n);
        }
    }
    return names;
}
bool manifest(const fs::path& directory, const std::vector<std::string>& files, bool write,
              bool firstLayers = false) {
    std::ifstream saved;
    std::ofstream index;
    if (write) {
        index.open(directory / "files.dat", std::ios::binary);
    } else {
        saved.open(directory / "files.dat", std::ios::binary);
        if (!saved)
            return false;
    }
    std::array<uint8_t, 65536> buffer;
    for (const auto& name : files) {
        auto path = directory / name;
        std::ifstream in(path, std::ios::binary);
        if (!in)
            return false;
        uint32_t crc = 0;
        while (in.read(reinterpret_cast<char*>(buffer.data()), buffer.size()) || in.gcount())
            crc = crc32_z(crc, buffer.data(), size_t(in.gcount()));
        if (!in.eof())
            return false;
        if (write)
            index.write(reinterpret_cast<const char*>(&crc), sizeof(crc));
        else {
            uint32_t expected;
            if (!saved.read(reinterpret_cast<char*>(&expected), sizeof(expected)) || expected != crc)
                return false;
        }
    }
    if (write) {
        index.close();
        return bool(index);
    }
    return firstLayers || saved.peek() == std::char_traits<char>::eof();
}
void remove_set(const fs::path& base, const fs::path& dir) {
    if (!fs::is_directory(dir) || fs::is_symlink(dir) ||
        fs::weakly_canonical(dir).parent_path() != fs::weakly_canonical(base))
        return;
    for (const auto& e : fs::directory_iterator(dir)) {
        auto n = e.path().filename().string();
        if (e.is_regular_file() && !e.is_symlink() &&
            (n == "files.dat" || n == "order.tex.28" ||
             ((n.starts_with("edge_") || n.starts_with("dye_") || n.starts_with("deposit_")) && n.ends_with(".tex.28")))) {
            std::error_code ec;
            fs::remove(e.path(), ec);
        }
    }
    std::error_code ec;
    fs::remove(dir, ec);
}
bool abandoned_build(std::string_view name) {
    const auto dot = name.find('.');
    if (dot == name.npos || !(name.starts_with("s1_") || name.starts_with("s2_") || name.starts_with("g1_")) ||
        !name.ends_with(".tmp") || dot + 5 >= name.size())
        return false;
    auto id = name.substr(dot + 1, name.size() - dot - 5);
    if (const auto separator = id.find('.'); separator != id.npos) {
        const auto tid = std::string_view(id).substr(separator+1);
        if (tid.empty() || tid.size()>10 || tid.find_first_not_of("0123456789")!=tid.npos)
            return false;
        id=id.substr(0,separator);
    }
    DWORD pid = 0;
    if (id.size() > 10)
        return false;
    for (auto c : id) {
        if (c < '0' || c > '9')
            return false;
        auto digit = unsigned(c - '0');
        if (pid > (MAXDWORD - digit) / 10)
            return false;
        pid = pid * 10 + digit;
    }
    if (!pid || pid == GetCurrentProcessId())
        return false;
    HANDLE process = OpenProcess(SYNCHRONIZE, FALSE, pid);
    if (!process)
        return GetLastError() == ERROR_INVALID_PARAMETER;
    const auto result = WaitForSingleObject(process, 0);
    CloseHandle(process);
    return result == WAIT_OBJECT_0;
}
void trim_sets(const fs::path& keep) {
    struct Item {
        fs::file_time_type time;
        fs::path path;
        uintmax_t bytes;
    };
    std::vector<Item> rows;
    uintmax_t total = 0;
    for (const auto& folder : fs::directory_iterator(keep.parent_path())) {
        auto name = folder.path().filename().string();
        if (!folder.is_directory() || folder.is_symlink())
            continue;
        if (abandoned_build(name)) {
            remove_set(keep.parent_path(), folder.path());
            continue;
        }
        if (!(name.starts_with("s1_") || name.starts_with("s2_")) || name.find('.') != name.npos)
            continue;
        uintmax_t bytes = 0;
        for (const auto& file : fs::directory_iterator(folder.path()))
            if (file.is_regular_file())
                bytes += file.file_size();
        total += bytes;
        if (folder.path() != keep)
            rows.push_back({folder.last_write_time(), folder.path(), bytes});
    }
    std::sort(rows.begin(), rows.end(), [](const auto& a, const auto& b) { return a.time < b.time; });
    size_t count = rows.size() + 1;
    for (const auto& e : rows) {
        if (count <= 96 && total <= (768ull << 20))
            break;
        const auto prefix = "ArmorVariantManager/Rise/SurfaceCache/" + e.path.filename().string() + "/";
        auto& s = state();
        {
            std::lock_guard lock(s.mutex);
            auto pin = s.leases.find(prefix);
            bool leased = (pin != s.leases.end() && !pin->second.expired()) ||
                          std::any_of(s.results.begin(), s.results.end(), [&](const auto& item) {
                              return item.second.path == prefix &&
                                     Clock::now() - item.second.used < std::chrono::seconds(15);
                          });
            if (leased)
                continue;
            std::erase_if(s.results, [&](const auto& item) { return item.second.path == prefix; });
        }
        remove_set(keep.parent_path(), e.path);
        total -= e.bytes;
        count--;
    }
}
std::string surface_name(const Job& j, uint64_t sourceHash, const std::string& kind, unsigned edgeUv) {
    // Keep existing full-set names stable. Order-only fields never sample edge UV.
    const auto options = j.material + "|" + j.style + "|" + kind + "|" + std::to_string(j.cutUv) + "|" +
                         std::to_string(edgeUv) + "|" + std::to_string(j.alpha) + "|" +
                         std::to_string(std::bit_cast<uint32_t>(j.nuki));
    std::ostringstream name;
    name << "s2_" << std::hex << digest(options.data(), options.size(), sourceHash);
    return name.str();
}
void commit_surface(const fs::path& dir, const fs::path& temp, const std::vector<std::string>& files) {
    check(manifest(temp, files, true), "incomplete geometry asset set");
    if (fs::exists(dir)) {
        if (manifest(dir, files, false)) {
            remove_set(dir.parent_path(), temp);
            return;
        }
        remove_set(dir.parent_path(), dir);
    }
    std::error_code ec;
    fs::rename(temp, dir, ec);
    if (ec) {
        if (!manifest(dir, files, false))
            throw fs::filesystem_error("surface cache publish", temp, dir, ec);
        remove_set(dir.parent_path(), temp);
    }
}
void share_order_file(const fs::path& original, const fs::path& target) {
    std::error_code ec;
    fs::create_hard_link(original, target, ec);
    if (ec)
        fs::copy_file(original, target);
}
std::string generate_shared(const fs::path& root, const std::string& style) {
    const std::string logical = "ArmorVariantManager/Rise/SharedCache/g1_" + style;
    const auto dir = root / "natives/STM" / logical;
    const auto files = shared_frame_files(style);
    fs::create_directories(dir.parent_path());
    for (const auto& entry : fs::directory_iterator(dir.parent_path()))
        if (entry.is_directory() && abandoned_build(entry.path().filename().string()))
            remove_set(dir.parent_path(), entry.path());
    if (!manifest(dir, files, false)) {
        const auto temp = generated_assets::staging_path(dir);
        remove_set(dir.parent_path(), temp);
        try {
            shared_frames(temp, style);
            commit_surface(dir, temp, files);
        } catch (...) {
            remove_set(dir.parent_path(), temp);
            throw;
        }
    }
    return logical + "/";
}
fs::path existing_order(const fs::path& base, const Job& job, uint64_t sourceHash) {
    // Earlier releases stored the same coverage first in their full set
    // manifest. Verify its CRC before reusing it, independent of edge UV.
    for (unsigned uv : {0u, 1u}) {
        for (const auto* layer : {"dye", "emissive", "none"}) {
            const auto full = base / surface_name(job, sourceHash, layer, uv);
            if (manifest(full, {"order.tex.28"}, false, true))
                return full / "order.tex.28";
        }
    }
    return {};
}
void announce_order(const Job& j, const fs::path& original, const fs::path& dir) {
    const std::vector<std::string> files{"order.tex.28"};
    if (!manifest(dir, files, false)) {
        const auto temp = generated_assets::staging_path(dir);
        remove_set(dir.parent_path(), temp);
        fs::create_directory(temp);
        try {
            share_order_file(original, temp / files.front());
            commit_surface(dir, temp, files);
        } catch (...) {
            remove_set(dir.parent_path(), temp);
            throw;
        }
    }
    State::Result result;
    result.path = "ArmorVariantManager/Rise/SurfaceCache/" + dir.filename().string() + "/";
    result.textureBytes = fs::file_size(dir / files.front());
    auto& s = state();
    std::lock_guard lock(s.mutex);
    if (s.results.contains(j.orderKey) || s.results.size() < 512) {
        s.results[j.orderKey] = std::move(result);
        std::erase_if(s.queue, [&](const auto& row) { return row.first == j.orderKey; });
    }
}
void offer_order(const Job& j, const fs::path& original, const fs::path& dir) {
    try {
        announce_order(j, original, dir);
    } catch (const std::exception&) {
        // Publishing this separate early resource is optional. Leave its
        // pending request in the queue and finish the original full set.
    }
}
std::string generate_surface(const fs::path& root, const Job& job, uint64_t& textureBytes) {
    const auto relative = "natives/stm/" + job.mesh + ".2109148288";
    auto bytes = read_slot_mesh(root, relative, job.material);
    Bytes source;
    if (!job.white)
        source = source_bytes(root, job);
    auto h = digest(bytes.data(), bytes.size());
    h = digest(source.data(), source.size(), h);
    constexpr unsigned surfaceFieldRevision = 5;
    h = digest(&surfaceFieldRevision, sizeof(surfaceFieldRevision), h);
    const bool orderOnly = job.edge == "order";
    const auto base = root / "natives/STM/ArmorVariantManager/Rise/SurfaceCache";
    const auto name = surface_name(job, h, job.edge, job.edgeUv);
    const auto dir = base / name, orderDir = base / surface_name(job, h, "order", 0);
    auto files = frame_files(job);
    fs::create_directories(base);
    if (!manifest(dir, files, false)) {
        const auto tmp = generated_assets::staging_path(dir);
        remove_set(base, tmp);
        fs::create_directory(tmp);
        try {
            const unsigned style = job.style == "silver" ? 1 : job.style == "ink" ? 2 : 0;
            std::optional<SurfaceAtlas> atlas;
            const auto prior = orderOnly                                     ? existing_order(base, job, h)
                               : manifest(orderDir, {"order.tex.28"}, false) ? orderDir / "order.tex.28"
                                                                             : fs::path{};
            if (!prior.empty()) {
                share_order_file(prior, tmp / "order.tex.28");
            } else {
                atlas = mesh_atlas(bytes, job.material, job.cutUv);
                auto order = surface_order(*atlas, style, job.white);
                if (!job.white)
                    order = combine(Tex(source), Tex(order), job);
                std::ofstream out(tmp / "order.tex.28", std::ios::binary);
                out.write(reinterpret_cast<const char*>(order.data()), order.size());
                out.close();
                check(bool(out), "surface order write failed");
            }
            if (!orderOnly) {
                // Publish just the verified coverage before the expensive colour
                // frames. A same-slot foreground request can use it immediately.
                offer_order(job, tmp / "order.tex.28", orderDir);
                if (job.edge != "none" || style == 2) {
                    if (!atlas || job.cutUv != job.edgeUv)
                        atlas = mesh_atlas(bytes, job.material, job.edgeUv);
                    surface_frames(*atlas, style, job.edge, tmp);
                }
            }
            commit_surface(dir, tmp, files);
        } catch (...) {
            remove_set(base, tmp);
            throw;
        }
    } else if (!orderOnly) {
        offer_order(job, dir / "order.tex.28", orderDir);
    }
    for (const auto& file : files)
        textureBytes += fs::file_size(dir / file);
    std::error_code ec;
    fs::last_write_time(dir, fs::file_time_type::clock::now(), ec);
    try {trim_sets(dir);} catch (const fs::filesystem_error&) {}
    return "ArmorVariantManager/Rise/SurfaceCache/"+name+"/";
}
std::string generate(const fs::path& root, const Job& job) {
    auto bytes = source_bytes(root, job);
    auto field =
        read_asset(root, "natives/stm/ArmorVariantManager/Rise/Dissolve/" + job.style + "/order.tex.28");
    uint64_t h = digest(bytes.data(), bytes.size());
    h = digest(field.data(), field.size(), h);
    h = digest(&job.nuki, sizeof(job.nuki), h);
    h = digest(&job.alpha, sizeof(job.alpha), h);
    std::ostringstream key;
    key << "v2_" << std::hex << h << "_";
    auto directory = root / "natives" / "STM" / "ArmorVariantManager" / "Rise" / "Cutouts";
    fs::create_directories(directory);
    auto dest = verified_cache(directory, key.str());
    if (dest.empty()) {
        auto out = combine(Tex(bytes), Tex(field), job);
        dest = directory / (key.str() + crc_tag(crc32_z(0, out.data(), out.size())) + ".tex.28");
        generated_assets::publish(dest, out);
    } else {
        std::error_code ec;
        fs::last_write_time(dest, fs::file_time_type::clock::now(), ec);
    }
    try {
        trim_cache(dest);
    } catch (const fs::filesystem_error&) {
    }
    return "ArmorVariantManager/Rise/Cutouts/" + dest.stem().string();
}
// Lua resets reuse the pinned worker in a given DLL. Explicitly loading a
// second copy produces a different queue. Serialize disk mutations on the
// background threads of all copies operating on this game tree.
class CacheWriter {
    HANDLE handle{};

  public:
    explicit CacheWriter(const fs::path& root) {
        const auto dir = fs::weakly_canonical(root).native();
        const auto name = L"Local\\AVM_Rise_CacheWriter_" +
                          std::to_wstring(digest(dir.data(), dir.size() * sizeof(wchar_t)));
        handle = CreateMutexW(nullptr, FALSE, name.c_str());
        check(handle != nullptr, "cache writer synchronization unavailable");
        const DWORD wait = WaitForSingleObject(handle, 30000);
        if (wait != WAIT_OBJECT_0 && wait != WAIT_ABANDONED) {
            CloseHandle(handle);
            throw std::runtime_error("another cache writer is busy");
        }
    }
    CacheWriter(const CacheWriter&) = delete;
    ~CacheWriter() {
        ReleaseMutex(handle);
        CloseHandle(handle);
    }
};
auto next_job(State& s) {
    auto order=s.queue.end(), full=s.queue.end(), warm=s.queue.end();
    for (auto it=s.queue.begin();it!=s.queue.end();++it) {
        auto& first=!it->second.active ? warm : it->second.edge=="order" ? order : full;
        if (first==s.queue.end()) first=it;
    }
    // FIFO within each class. Give an older warm job one turn after eight
    // active jobs, and an active full set one turn after four early fields.
    if (warm!=s.queue.end() && (s.activeRun>=8 || (order==s.queue.end() && full==s.queue.end()))) {
        s.activeRun=0;
        return warm;
    }
    s.activeRun=std::min(8u,s.activeRun+1);
    if (full!=s.queue.end() && (s.orderRun>=4 || order==s.queue.end())) {
        s.orderRun=0;
        return full;
    }
    s.orderRun=std::min(4u,s.orderRun+1);
    return order;
}
DWORD WINAPI worker(void*) noexcept {
    auto& s = state();
    for (;;) {
        std::pair<std::string, Job> work;
        {
            std::lock_guard lock(s.mutex);
            if (s.queue.empty()) {
                s.working = false;
                return 0;
            }
            // Drop abandoned delivery holds on the worker, not a render frame.
            // Lua products still playing retain independently shared file leases.
            const auto now = Clock::now();
            for (auto& [_, entry] : s.results)
                if (entry.geometry.delivery && now - entry.used > std::chrono::seconds(5))
                    entry.geometry.delivery.reset();
            auto next = next_job(s);
            work = std::move(*next);
            s.queue.erase(next);
        }
        State::Result result;
        try {
            const auto root = game_root();
            const CacheWriter exclusive(root);
            if (work.second.steps) {
                const auto& j = work.second;
                result.geometry = generate_geometry(root, j.mesh, j.source, j.material, j.style, j.steps);
                result.path = result.geometry.meshes.front();
            } else if (work.second.shared)
                result.path = generate_shared(root, work.second.style);
            else if (work.second.direct)
                result.path = generate_direct(root, work.second.mesh, work.second.source, result.directSlots);
            else if (work.second.mesh.empty())
                result.path = generate(root, work.second);
            else
                result.path = generate_surface(root, work.second, result.textureBytes);
        } catch (const std::exception& e) {
            result.error = e.what();
            result.retry = Clock::now() + std::chrono::seconds(5);
        } catch (...) {
            result.error = "unknown texture failure";
            result.retry = Clock::now() + std::chrono::seconds(5);
        }
        std::lock_guard lock(s.mutex);
        s.results[work.first] = std::move(result);
    }
}
bool valid_source(std::string& path, bool mesh = false, bool mdf = false, bool knownDirect = false) {
    std::replace(path.begin(), path.end(), '\\', '/');
    if (path.empty() || path.size() > 1024 || path.front() == '/' || path.find(':') != path.npos ||
        path.find("..") != path.npos || path.find('\0') != path.npos)
        return false;
    for (auto& c : path)
        if (c >= 'A' && c <= 'Z')
            c = char(c + 32);
    if (path.starts_with("natives/stm/"))
        path.erase(0, 12);
    if (path.starts_with("armorvariantmanager/rise/geometrycache/") || path.starts_with("armorvariantmanager/rise/stagecache/"))
        return false;
    if (mdf) {
        if (path.ends_with(".mdf2.23"))
            path.resize(path.size() - 3);
        return path.ends_with(".mdf2") && (!path.starts_with("armorvariantmanager/rise/directcache/") ||
                                           (knownDirect && direct_geometry_source(path)));
    }
    if (mesh) {
        if (path.ends_with(".mesh.2109148288"))
            path.resize(path.size() - 11);
        return path.ends_with(".mesh");
    }
    if (path.ends_with(".tex.28"))
        path.resize(path.size() - 3);
    return path.ends_with(".tex");
}
int reply(lua_State* L, const std::string& resource, const char* status, const char* reason = nullptr) {
    if (resource.empty())
        lua_pushnil(L);
    else
        lua_pushlstring(L, resource.data(), resource.size());
    lua_pushstring(L, status);
    if (reason) {
        lua_pushstring(L, reason);
        return 3;
    }
    return 2;
}
constexpr char stagesLeaseType[] = "AVM.Rise.StageCache.Lease";
int release_stages(lua_State* L) {
    if (auto* held = static_cast<StageLease*>(luaL_testudata(L, 1, stagesLeaseType))) {
        held->~StageLease();
        lua_pushnil(L);
        lua_setmetatable(L, 1);
    }
    return 0;
}
int geometry_reply(lua_State* L, const GeometryResult& g, StageLease held) {
    lua_createtable(L, 0, 6);
    lua_pushliteral(L, "stages");
    lua_setfield(L, -2, "mode");
    auto num = [&](const char* name, unsigned value) {
        lua_pushinteger(L, value);
        lua_setfield(L, -2, name);
    };
    num("steps", g.steps);
    num("source_mesh_slot", g.sourceMeshSlot);
    num("source_mdf_slot", g.sourceMdfSlot);
    lua_createtable(L, int(g.meshes.size()), 0);
    for (size_t i = 0; i < g.meshes.size(); ++i) {
        lua_pushlstring(L, g.meshes[i].data(), g.meshes[i].size());
        lua_rawseti(L, -2, i + 1);
    }
    lua_setfield(L, -2, "meshes");
    new (lua_newuserdatauv(L, sizeof(StageLease), 0)) StageLease(std::move(held));
    luaL_setmetatable(L, stagesLeaseType);
    lua_setfield(L, -2, "lease");
    lua_pushliteral(L, "ready");
    return 2;
}
int enqueue(lua_State* L, const std::string& key, const Job& job) {
    auto& s = state();
    std::lock_guard lock(s.mutex);
    if (auto it = s.results.find(key); it != s.results.end()) {
        auto& r = it->second;
        r.used = Clock::now();
        if (!r.path.empty()) {
            if (Clock::now() - r.verified <
                (job.direct ? std::chrono::seconds(20) : std::chrono::minutes(5))) {
                if (job.steps) {
                    if (auto held = r.geometry.playing.lock())
                        return geometry_reply(L, r.geometry, std::move(held));
                } else {
                    const auto count = reply(L, r.path, "ready");
                    if (!job.direct)
                        return count;
                    lua_pushnil(L); // The third return is reserved for errors.
                    lua_createtable(L, 0, static_cast<int>(r.directSlots.size()));
                    for (const auto& slot : r.directSlots) {
                        lua_pushboolean(L, slot.hasHeight);
                        lua_rawseti(L, -2, slot.index);
                    }
                    return 4;
                }
            }
        } else if (r.error.empty()) {
            if (job.active) {
                auto queued = std::find_if(s.queue.begin(), s.queue.end(),
                                           [&](const auto& row) { return row.first == key; });
                if (queued != s.queue.end())
                    queued->second.active = true;
            }
            return reply(L, {}, "pending");
        }
        if (Clock::now() < r.retry)
            return reply(L, {}, "unavailable", r.error.c_str());
    }
    // Keep admission headroom for real selections when prewarming has filled
    // its ordinary queue. An existing key above is always promotable.
    if (s.queue.size() >= (job.active ? 160u : 128u))
        return reply(L, {}, "pending");
    if (s.results.size() >= 512) {
        auto oldest = s.results.end();
        for (auto it = s.results.begin(); it != s.results.end(); ++it) {
            if (it->second.path.empty() && it->second.error.empty())
                continue;
            if (oldest == s.results.end() || it->second.used < oldest->second.used)
                oldest = it;
        }
        if (oldest != s.results.end())
            s.results.erase(oldest);
    }
    s.results[key] = {};
    s.queue.emplace_back(key, job);
    if (!s.working) {
        s.working = true;
        // REFramework can collect package.loadlib handles on Lua reset.
        // Keep the image resident while the worker and its caches exist.
        HMODULE self{};
        if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_PIN,
                                reinterpret_cast<LPCWSTR>(&worker), &self) ||
            !QueueUserWorkItem(worker, nullptr, WT_EXECUTELONGFUNCTION)) {
            s.working = false;
            s.queue.pop_back();
            auto& r = s.results[key];
            r.error = "worker unavailable";
            r.retry = Clock::now() + std::chrono::seconds(5);
            return reply(L, {}, "unavailable", r.error.c_str());
        }
    }
    return reply(L, {}, "pending");
}
int request_impl(lua_State* L, bool geometry) {
    size_t len;
    auto* raw = luaL_checklstring(L, geometry ? 5 : 1, &len);
    std::string path(raw, len);
    std::string style = luaL_checkstring(L, geometry ? 4 : 2);
    const auto f = luaL_checknumber(L, geometry ? 6 : 3);
    std::string ch = luaL_optstring(L, geometry ? 7 : 4, "red");
    const bool white = geometry && ch == "white";
    if ((!white && !valid_source(path)) ||
        (style != "plain" && style != "ink" && style != "amber" && style != "silver") || !std::isfinite(f) ||
        (ch != "red" && ch != "alpha" && !white))
        return reply(L, {}, "unavailable", "invalid cutout request");
    try {
        const bool alpha = ch == "alpha";
        const float gate = alpha ? std::fma(.9998f, float(f), .0001f) : std::clamp(float(f), .0001f, .9999f);
        Job job{path, style, alpha, gate};
        // A newly loaded source holder may refer to a new generation at the same
        // path. The optional generation tag avoids handing back the old cache.
        auto key = path + "|" + style + "|" + ch + "|" + std::to_string(std::bit_cast<uint32_t>(job.nuki)) +
                   "|" + luaL_optstring(L, geometry ? 9 : 5, "");
        if (geometry) {
            job.white = white;
            job.mesh = luaL_checkstring(L, 1);
            job.material = luaL_checkstring(L, 2);
            job.cutUv = unsigned(luaL_checkinteger(L, 3));
            job.edgeUv = unsigned(luaL_optinteger(L, 10, 0));
            job.edge = luaL_checkstring(L, 8);
            job.active=lua_isboolean(L,11) && lua_toboolean(L,11);
            if (!valid_source(job.mesh, true) || job.cutUv > 1 || job.edgeUv > 1 || job.material.empty() ||
                job.material.size() > 4096 ||
                (job.edge != "emissive" && job.edge != "dye" && job.edge != "none" && job.edge != "order") || style == "plain")
                return reply(L, {}, "unavailable", "invalid surface request");
            const auto prefix="surface|" + job.mesh + "|" + job.material + "|" + std::to_string(job.cutUv) + "|";
            job.orderKey=prefix+"0|order|"+key;
            if (job.edge=="order") job.edgeUv=0;
            key=prefix+std::to_string(job.edgeUv)+"|"+job.edge+"|"+key;
        }
        return enqueue(L, key, job);
    } catch (const std::exception& e) {
        return reply(L, {}, "unavailable", e.what());
    }
}
int request_direct(lua_State* L) {
    size_t m, f, g;
    const auto* mesh = luaL_checklstring(L, 1, &m);
    const auto* mdf = luaL_checklstring(L, 2, &f);
    const auto* generation = luaL_optlstring(L, 3, "", &g);
    if (m > 1024 || f > 1024 || g > 4096)
        return reply(L, {}, "unavailable", "invalid direct request length");
    try {
        Job job{};
        job.direct = true;
        job.source.assign(mdf, f);
        job.mesh.assign(mesh, m);
        if (!valid_source(job.mesh, true) || !valid_source(job.source, false, true))
            return reply(L, {}, "unavailable", "invalid source mesh or MDF path");
        std::string key = "direct|" + job.mesh + "|" + job.source + "|" + std::string(generation, g);
        return enqueue(L, key, job);
    } catch (const std::exception& e) {
        return reply(L, {}, "unavailable", e.what());
    }
}
int request_geometry(lua_State* L) {
    size_t meshLen, mdfLen, nameLen, generationLen;
    const auto* mesh = luaL_checklstring(L,1,&meshLen);
    const auto* mdf = luaL_checklstring(L,2,&mdfLen);
    const auto* name = luaL_checklstring(L, 3, &nameLen);
    const std::string_view style = luaL_checkstring(L, 4);
    const auto steps = luaL_optinteger(L, 5, 16);
    const std::string_view mode = luaL_optstring(L, 6, "stages");
    const auto* generation = luaL_optlstring(L, 7, "", &generationLen);
    if (meshLen > 1024 || mdfLen > 1024 || !nameLen || nameLen > 4096 || generationLen > 4096 || steps < 12 ||
        steps > 24 || (style != "amber" && style != "silver" && style != "ink") ||
        mode != "stages")
        return reply(L, {}, "unavailable", "invalid geometry request");
    try {
        Job job{};
        job.mesh.assign(mesh, meshLen);
        job.source.assign(mdf, mdfLen);
        job.material.assign(name, nameLen);
        job.style = style;
        job.steps = static_cast<unsigned>(steps);
        if (!valid_source(job.mesh, true) || !valid_source(job.source, false, true, true) ||
            job.material.find('\0') != job.material.npos)
            return reply(L, {}, "unavailable", "invalid geometry source");
        // The name is user-authored. Delimit each field by NUL so paths or
        // material names containing a pipe cannot alias another request.
        std::string key = "geometry";
        for (const auto& field :
             {job.mesh, job.source, job.material, job.style, std::to_string(steps)}) {
            key.push_back('\0');
            key += field;
        }
        key.push_back('\0');
        key.append(generation, generationLen);
        return enqueue(L, key, job);
    } catch (const std::exception& e) {
        return reply(L, {}, "unavailable", e.what());
    }
}
int request(lua_State* L) { return request_impl(L, false); }
int request_set(lua_State* L) { return request_impl(L, true); }
int request_shared(lua_State* L) {
    const std::string style = luaL_checkstring(L, 1);
    if (style != "amber" && style != "silver" && style != "ink")
        return reply(L, {}, "unavailable", "invalid shared dissolve style");
    Job job{};
    job.style = style;
    job.shared = true;
    return enqueue(L, "shared|" + style, job);
}
using Lease = std::shared_ptr<char>;
constexpr auto lease_type = "AVM.Rise.SurfaceCache.Lease";
int release_lease(lua_State* L) {
    if (auto* token = static_cast<Lease*>(luaL_testudata(L, 1, lease_type))) {
        token->~Lease();
        lua_pushnil(L);
        lua_setmetatable(L, 1);
    }
    return 0;
}
int lease_set(lua_State* L) {
    size_t n;
    auto* p = luaL_checklstring(L, 1, &n);
    std::string path(p, n);
    constexpr std::string_view start = "ArmorVariantManager/Rise/SurfaceCache/s2_";
    if (!path.starts_with(start) || path.size() <= start.size() + 1 || path.size() > start.size() + 17 ||
        path.back() != '/')
        return 0;
    if (!std::all_of(path.begin() + start.size(), path.end() - 1,
                     [](char c) { return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'); }))
        return 0;
    auto* token = new (lua_newuserdatauv(L, sizeof(Lease), 0)) Lease;
    luaL_setmetatable(L, lease_type);
    auto& s = state();
    std::lock_guard lock(s.mutex);
    const auto verified = std::find_if(s.results.begin(), s.results.end(), [&](const auto& result) {
        return result.second.path == path && result.second.textureBytes != 0;
    });
    if (verified == s.results.end())
        return 0;
    if (s.leases.size() > 256)
        std::erase_if(s.leases, [](const auto& it) { return it.second.expired(); });
    auto& entry = s.leases[path];
    *token = entry.lock();
    if (!*token) {
        *token = std::make_shared<char>();
        entry = *token;
    }
    lua_pushinteger(L, static_cast<lua_Integer>(verified->second.textureBytes));
    return 2;
}
} // namespace
extern "C" __declspec(dllexport) int luaopen_avm_rise_cutout(lua_State* L) {
    lua_newtable(L);
    lua_pushcfunction(L, request);
    lua_setfield(L, -2, "request");
    lua_pushcfunction(L, request_set);
    lua_setfield(L, -2, "request_set");
    lua_pushcfunction(L, request_shared);
    lua_setfield(L, -2, "request_shared");
    lua_pushcfunction(L, request_direct);
    lua_setfield(L, -2, "request_direct");
    lua_pushcfunction(L, request_geometry);
    lua_setfield(L, -2, "request_geometry");
    lua_pushcfunction(L, ready_mesh);
    lua_setfield(L, -2, "ready_mesh");
    lua_pushcfunction(L, ready_material);
    lua_setfield(L, -2, "ready_material");
    lua_pushcfunction(L, ready_texture);
    lua_setfield(L, -2, "ready_texture");
    if (luaL_newmetatable(L, stagesLeaseType)) {
        lua_pushcfunction(L,release_stages);
        lua_setfield(L,-2,"__gc");
    }
    lua_pop(L,1);
    if (luaL_newmetatable(L, lease_type)) {
        lua_pushcfunction(L, release_lease);
        lua_setfield(L, -2, "__gc");
    }
    lua_pop(L, 1);
    lua_pushcfunction(L, lease_set);
    lua_setfield(L, -2, "lease_set");
    lua_pushcfunction(L, release_lease);
    lua_setfield(L, -2, "release_set");
    return 1;
}
