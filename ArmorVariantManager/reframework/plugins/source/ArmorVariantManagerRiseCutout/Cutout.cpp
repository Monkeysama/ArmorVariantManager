#include "Pak.hpp"
#include "DirectMaterial.hpp"
#include "SurfaceFrames.hpp"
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
    const unsigned channels = fmt == 80 ? 1 : fmt == 83 ? 2 : 4;
    const unsigned bytes = (fmt == 71 || fmt == 72 || fmt == 80) ? 8 : 16;
    for (unsigned y = 0; y < m.h; y += 4)
        for (unsigned x = 0; x < m.w; x += 4) {
            const auto* block = m.data + size_t(y / 4) * m.pitch + (x / 4) * bytes;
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
            case 99:
                bcdec_bc7(block, rgba, 16);
                break;
            default:
                throw std::runtime_error("unsupported block format");
            }
            for (unsigned j = 0; j < 4 && y + j < m.h; j++)
                for (unsigned i = 0; i < 4 && x + i < m.w; i++) {
                    const auto* p = rgba + (4 * j + i) * channels;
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
    bool white{}, direct{};
};
struct State {
    std::mutex mutex;
    std::deque<std::pair<std::string, Job>> queue;
    struct Result {
        std::string path, error;
        std::vector<DirectSlot> directSlots;
        uint64_t textureBytes{};
        Clock::time_point retry{}, used = Clock::now(), verified = Clock::now();
    };
    std::map<std::string, Result> results;
    std::map<std::string, std::weak_ptr<char>> leases;
    bool working = false;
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
        size_t start = out.size();
        const uint32_t pitch = m.w * n, size = m.h * pitch;
        put(out, 40 + l * 16, uint64_t(start));
        put(out, 48 + l * 16, pitch);
        put(out, 52 + l * 16, size);
        out.resize(start + size);
        pixels(m, source.format, [&](unsigned x, unsigned y, uint8_t r, uint8_t g, uint8_t b, uint8_t a) {
            uint8_t rank = 0;
            if ((job.alpha ? a : r) >= gate) {
                auto X = xs[x], Y = ys[y];
                const auto* row = f.data + Y.a * f.pitch;
                const auto* next = f.data + Y.b * f.pitch;
                const float v = std::lerp(std::lerp(float(row[X.a]), float(row[X.b]), X.t),
                                          std::lerp(float(next[X.a]), float(next[X.b]), X.t), Y.t);
                rank = static_cast<uint8_t>(1 + std::lround(v * (253.f / 255.f)));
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
bool manifest(const fs::path& directory, const std::vector<std::string>& files, bool write) {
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
    return saved.peek() == std::char_traits<char>::eof();
}
void remove_set(const fs::path& base, const fs::path& dir) {
    if (!fs::is_directory(dir) || fs::is_symlink(dir) ||
        fs::weakly_canonical(dir).parent_path() != fs::weakly_canonical(base))
        return;
    for (const auto& e : fs::directory_iterator(dir)) {
        auto n = e.path().filename().string();
        if (e.is_regular_file() && !e.is_symlink() &&
            (n == "files.dat" || n == "order.tex.28" ||
             ((n.starts_with("edge_") || n.starts_with("deposit_")) && n.ends_with(".tex.28")))) {
            std::error_code ec;
            fs::remove(e.path(), ec);
        }
    }
    std::error_code ec;
    fs::remove(dir, ec);
}
bool abandoned_build(std::string_view name) {
    const auto dot = name.find('.');
    if (dot == name.npos || !(name.starts_with("s1_") || name.starts_with("s2_")) ||
        !name.ends_with(".tmp") || dot + 5 >= name.size())
        return false;
    auto id = name.substr(dot + 1, name.size() - dot - 5);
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
std::string generate_surface(const fs::path& root, const Job& job, uint64_t& textureBytes) {
    const auto relative = "natives/stm/" + job.mesh + ".2109148288";
    auto bytes = read_asset(root, relative);
    if (job.material != "dummy" && is_dummy_mesh(bytes) && fs::is_regular_file(root / fs::u8path(relative)))
        bytes = read_packed_asset(root, relative);
    Bytes source;
    if (!job.white)
        source = source_bytes(root, job);
    auto h = digest(bytes.data(), bytes.size());
    h = digest(source.data(), source.size(), h);
    constexpr unsigned surfaceFieldRevision = 5; // World vertex packing, Silver interpolation and UV chart ownership.
    h = digest(&surfaceFieldRevision, sizeof(surfaceFieldRevision), h);
    auto options = job.material + "|" + job.style + "|" + job.edge + "|" + std::to_string(job.cutUv) + "|" +
                   std::to_string(job.edgeUv) + "|" + std::to_string(job.alpha) + "|" +
                   std::to_string(std::bit_cast<uint32_t>(job.nuki));
    h = digest(options.data(), options.size(), h);
    // Change this material mapping/colour/encoding revision whenever an
    // already-built set ceases to describe the current surface contract.
    std::ostringstream name;
    name << "s2_" << std::hex << h;
    auto base = root / "natives" / "STM" / "ArmorVariantManager" / "Rise" / "SurfaceCache";
    fs::create_directories(base);
    auto dir = base / name.str(),
         tmp = base / (name.str() + "." + std::to_string(GetCurrentProcessId()) + ".tmp");
    auto files = frame_files(job);
    if (!manifest(dir, files, false)) {
        remove_set(base, tmp);
        fs::create_directory(tmp);
        try {
            unsigned style = job.style == "silver" ? 1 : job.style == "ink" ? 2 : 0;
            auto atlas = mesh_atlas(bytes, job.material, job.cutUv);
            auto order = surface_order(atlas, style, job.white);
            if (!job.white) {
                auto composite = combine(Tex(source), Tex(order), job);
                order = std::move(composite);
            }
            std::ofstream out(tmp / "order.tex.28", std::ios::binary);
            out.write(reinterpret_cast<const char*>(order.data()), order.size());
            out.close();
            check(bool(out), "surface order write failed");
            if (job.edgeUv != job.cutUv && (job.edge != "none" || style == 2))
                atlas = mesh_atlas(bytes, job.material, job.edgeUv);
            surface_frames(atlas, style, job.edge, tmp);
            check(manifest(tmp, files, true), "incomplete geometry asset set");
            if (fs::exists(dir)) {
                if (manifest(dir, files, false))
                    remove_set(base, tmp);
                else {
                    remove_set(base, dir);
                    fs::rename(tmp, dir);
                }
            } else
                fs::rename(tmp, dir);
        } catch (...) {
            remove_set(base, tmp);
            throw;
        }
    }
    for (const auto& file : files)
        textureBytes += fs::file_size(dir / file);
    std::error_code ec;
    fs::last_write_time(dir, fs::file_time_type::clock::now(), ec);
    try {
        trim_sets(dir);
    } catch (const fs::filesystem_error&) {
    }
    return "ArmorVariantManager/Rise/SurfaceCache/" + name.str() + "/";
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
        auto temp = dest;
        temp += L"." + std::to_wstring(GetCurrentProcessId()) + L".tmp";
        try {
            {
                std::ofstream file(temp, std::ios::binary | std::ios::trunc);
                file.write(reinterpret_cast<const char*>(out.data()), out.size());
                file.close();
                check(bool(file), "cache write failed");
            }
            check(MoveFileExW(temp.c_str(), dest.c_str(), MOVEFILE_REPLACE_EXISTING) != 0,
                  "cache publish failed");
        } catch (...) {
            std::error_code ec;
            fs::remove(temp, ec);
            throw;
        }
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
            work = std::move(s.queue.front());
            s.queue.pop_front();
        }
        State::Result result;
        try {
            if (work.second.direct)
                result.path = generate_direct(game_root(), work.second.mesh, work.second.source, result.directSlots);
            else if (work.second.mesh.empty())
                result.path = generate(game_root(), work.second);
            else
                result.path = generate_surface(game_root(), work.second, result.textureBytes);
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
bool valid_source(std::string& path, bool mesh = false, bool mdf = false) {
    std::replace(path.begin(), path.end(), '\\', '/');
    if (path.empty() || path.size() > 1024 || path.front() == '/' || path.find(':') != path.npos ||
        path.find("..") != path.npos || path.find('\0') != path.npos)
        return false;
    for (auto& c : path)
        if (c >= 'A' && c <= 'Z')
            c = char(c + 32);
    if (path.starts_with("natives/stm/"))
        path.erase(0, 12);
    if (mdf) {
        if (path.ends_with(".mdf2.23"))
            path.resize(path.size() - 3);
        return path.ends_with(".mdf2") && !path.starts_with("armorvariantmanager/rise/directcache/");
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
int enqueue(lua_State* L, const std::string& key, const Job& job) {
    auto& s = state();
    std::lock_guard lock(s.mutex);
    if (auto it = s.results.find(key); it != s.results.end()) {
        auto& r = it->second;
        r.used = Clock::now();
        if (!r.path.empty()) {
            if (Clock::now() - r.verified < (job.direct ? std::chrono::seconds(20) : std::chrono::minutes(5))) {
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
        } else if (r.error.empty())
            return reply(L, {}, "pending");
        if (Clock::now() < r.retry)
            return reply(L, {}, "unavailable", r.error.c_str());
    }
    if (s.queue.size() >= 128)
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
            if (!valid_source(job.mesh, true) || job.cutUv > 1 || job.edgeUv > 1 || job.material.empty() ||
                job.material.size() > 4096 ||
                (job.edge != "emissive" && job.edge != "dye" && job.edge != "none") || style == "plain")
                return reply(L, {}, "unavailable", "invalid surface request");
            key = "surface|" + job.mesh + "|" + job.material + "|" + std::to_string(job.cutUv) + "|" +
                  std::to_string(job.edgeUv) + "|" + job.edge + "|" + key;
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
int request(lua_State* L) {
    return request_impl(L, false);
}
int request_set(lua_State* L) {
    return request_impl(L, true);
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
    lua_pushcfunction(L, request_direct);
    lua_setfield(L, -2, "request_direct");
    lua_pushcfunction(L, ready_material);
    lua_setfield(L, -2, "ready_material");
    lua_pushcfunction(L, ready_texture);
    lua_setfield(L, -2, "ready_texture");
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
