#include "SurfaceFrames.hpp"
#include "WorldField.hpp"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <stdexcept>

namespace {
using Pixel = std::array<uint8_t, 4>;
unsigned octet(float value) {
    return unsigned(std::lround(255 * std::clamp(value, 0.f, 1.f)));
}
template <class T> void put(Bytes& bytes, size_t offset, T v) {
    std::memcpy(bytes.data() + offset, &v, sizeof(v));
}
worldfield::Prepared prep(unsigned style, const BindPoint& p) {
    if (style == 1) {
        worldfield::Prepared field{};
        field.style = 1;
        field.h = p.h;
        field.u = 1.32f * p.x + .78f * p.z + .11f * p.h;
        field.threshold = p.silverThreshold;
        return field;
    }
    return worldfield::prepare(style, p.x, p.y, p.z, p.h);
}
unsigned rgb565(Pixel c) {
    return ((c[0] >> 3) << 11) | ((c[1] >> 2) << 5) | (c[2] >> 3);
}
Pixel unpack(unsigned c) {
    unsigned r = c >> 11, g = (c >> 5) & 63, b = c & 31;
    return {uint8_t((r << 3) | (r >> 2)), uint8_t((g << 2) | (g >> 4)), uint8_t((b << 3) | (b >> 2)), 255};
}
void compress_rgb(const Pixel (&block)[16], uint8_t* out) {
    unsigned lo = 0, hi = 0, axis = 0;
    Pixel mn = block[0], mx = block[0];
    for (auto p : block)
        for (unsigned k = 0; k < 3; k++) {
            mn[k] = std::min(mn[k], p[k]);
            mx[k] = std::max(mx[k], p[k]);
        }
    if (!(mx[0] | mx[1] | mx[2])) {
        std::memset(out, 0, 8);
        return;
    }
    for (unsigned k = 1; k < 3; k++)
        if (mx[k] - mn[k] > mx[axis] - mn[axis])
            axis = k;
    for (unsigned i = 0; i < 16; i++) {
        if (block[i][axis] < block[lo][axis])
            lo = i;
        if (block[i][axis] > block[hi][axis])
            hi = i;
    }
    uint16_t c0 = uint16_t(rgb565(block[hi])), c1 = uint16_t(rgb565(block[lo]));
    if (c0 < c1)
        std::swap(c0, c1);
    auto a = unpack(c0), b = unpack(c1);
    Pixel pal[4] = {a, b, {}, {}};
    for (int k = 0; k < 3; k++) {
        pal[2][k] = uint8_t((2 * a[k] + b[k]) / 3);
        pal[3][k] = uint8_t((a[k] + 2 * b[k]) / 3);
    }
    uint32_t indices = 0;
    if (c0 != c1)
        for (unsigned i = 0; i < 16; i++) {
            int best = 0, dist = INT_MAX;
            for (int j = 0; j < 4; j++) {
                int r = int(block[i][0]) - pal[j][0], g = int(block[i][1]) - pal[j][1],
                    b0 = int(block[i][2]) - pal[j][2];
                int err = r * r + g * g + b0 * b0;
                if (err < dist) {
                    dist = err;
                    best = j;
                }
            }
            indices |= unsigned(best) << (2 * i);
        }
    std::memcpy(out, &c0, 2);
    std::memcpy(out + 2, &c1, 2);
    std::memcpy(out + 4, &indices, 4);
}
void compress_scalar(const Pixel (&block)[16], uint8_t* out) {
    uint8_t lo = 255, hi = 0;
    for (auto p : block) {
        lo = std::min(lo, p[0]);
        hi = std::max(hi, p[0]);
    }
    out[0] = hi;
    out[1] = lo;
    uint64_t bits = 0;
    if (lo != hi)
        for (unsigned i = 0; i < 16; i++) {
            int step = ((int(hi) - block[i][0]) * 7 + (hi - lo) / 2) / (hi - lo);
            int code = step == 0 ? 0 : step == 7 ? 1 : step + 1;
            bits |= uint64_t(code) << (3 * i);
        }
    std::memcpy(out + 2, &bits, 6);
}
Bytes encode(std::vector<Pixel> image, unsigned size, unsigned fmt, bool dye = false) {
    unsigned levels = 1;
    for (unsigned n = size; n > 1; n /= 2)
        levels++;
    Bytes out(40 + 16 * levels);
    std::memcpy(out.data(), "TEX\0", 4);
    put(out, 4, uint32_t(28));
    put(out, 8, uint16_t(size));
    put(out, 10, uint16_t(size));
    put(out, 12, uint16_t(1));
    out[14] = 1;
    out[15] = uint8_t(16 * levels);
    put(out, 16, fmt);
    put(out, 20, 0xffffffffu);
    for (unsigned l = 0; l < levels; l++) {
        auto start = out.size();
        unsigned blocks = (size + 3) / 4, pitch = fmt == 61 ? size : blocks * 8,
                 bytes = pitch * (fmt == 61 ? size : blocks);
        out.resize(start + bytes);
        put(out, 40 + 16 * l, uint64_t(start));
        put(out, 48 + 16 * l, pitch);
        put(out, 52 + 16 * l, bytes);
        auto* dst = out.data() + start;
        if (fmt == 61)
            for (size_t i = 0; i < image.size(); i++)
                dst[i] = image[i][0];
        else
            for (unsigned y = 0; y < blocks; y++)
                for (unsigned x = 0; x < blocks; x++) {
                    Pixel block[16];
                    for (unsigned j = 0; j < 4; j++)
                        for (unsigned i = 0; i < 4; i++)
                            block[j * 4 + i] =
                                image[std::min(size - 1, 4 * y + j) * size + std::min(size - 1, 4 * x + i)];
                    auto* outBlock = dst + y * pitch + 8 * x;
                    if (fmt == 80)
                        compress_scalar(block, outBlock);
                    else
                        compress_rgb(block, outBlock);
                }
        if (size == 1)
            break;
        unsigned half = size / 2;
        for (unsigned y = 0; y < half; y++)
            for (unsigned x = 0; x < half; x++) {
                auto a = image[2 * y * size + 2 * x], b = image[2 * y * size + 2 * x + 1],
                     c = image[(2 * y + 1) * size + 2 * x], d = image[(2 * y + 1) * size + 2 * x + 1];
                for (unsigned k = 0; k < 3; k++)
                    image[y * half + x][k] = uint8_t((a[k] + b[k] + c[k] + d[k] + 2) / 4);
                if (dye) {
                    // Stock dye composites G over R. Average effective channel
                    // contributions so distant mips keep the true garment weight.
                    int coverage = 1020 - a[1] - b[1] - c[1] - d[1];
                    int red =
                        a[0] * (255 - a[1]) + b[0] * (255 - b[1]) + c[0] * (255 - c[1]) + d[0] * (255 - d[1]);
                    image[y * half + x][0] = coverage ? uint8_t((red + coverage / 2) / coverage) : 0;
                }
            }
        image.resize(half * half);
        size = half;
    }
    return out;
}
void save(const std::filesystem::path& directory, const char* channel, unsigned frame, const Bytes& bytes) {
    char name[64];
    std::snprintf(name, sizeof(name), "%s_%02u.tex.28", channel, frame);
    std::ofstream out(directory / name, std::ios::binary);
    out.write(reinterpret_cast<const char*>(bytes.data()), bytes.size());
    out.close();
    if (!out)
        throw std::runtime_error("could not publish surface frame");
}
} // namespace
Bytes surface_order(const SurfaceAtlas& atlas, unsigned style, bool reserve_zero) {
    std::vector<Pixel> image(atlas.points.size());
    for (unsigned i = 0; i < image.size(); i++)
        if (atlas.valid[i] == 1) {
            const auto rank = worldfield::sat(1 - prep(style, atlas.points[i]).threshold);
            image[i][0] = uint8_t(reserve_zero ? 1 + std::lround(253 * rank) : octet(rank));
        }
    for (unsigned i = 0; i < image.size(); i++)
        if (atlas.valid[i] == 2)
            image[i] = image[atlas.nearest[i]];
    return encode(std::move(image), atlas.size, 61);
}
void surface_frames(const SurfaceAtlas& atlas, unsigned style, const std::string& kind,
                    const std::filesystem::path& directory) {
    if (kind == "none" && style != 2)
        return;
    const auto size = atlas.size, total = size * size;
    std::vector<worldfield::Prepared> field(total);
    std::vector<unsigned> active, padding;
    for (unsigned i = 0; i < total; i++) {
        if (atlas.valid[i] == 1) {
            active.push_back(i);
            field[i] = prep(style, atlas.points[i]);
        } else {
            auto k = atlas.nearest[i];
            unsigned dx = std::abs(int(i % size) - int(k % size)),
                     dy = std::abs(int(i / size) - int(k / size));
            if (std::min(dx, size - dx) + std::min(dy, size - dy) <= 8)
                padding.push_back(i);
        }
    }
    std::vector<float> pixel(total), pixelU(total);
    for (unsigned i : active) {
        auto dx = atlas.nearest[(i / size) * size + (i % size + 1) % size],
             dy = atlas.nearest[(i + size) % total];
        const auto& p = field[i];
        auto metric = [&](const worldfield::Prepared& v) { return style == 0 ? v.seam : v.threshold; };
        pixel[i] = std::clamp(
            std::abs(metric(field[dx]) - metric(p)) + std::abs(metric(field[dy]) - metric(p)), .0025f, .018f);
        pixelU[i] = std::clamp(std::abs(field[dx].u - p.u) + std::abs(field[dy].u - p.u), .0025f, .018f);
    }
    for (unsigned i = 1; i < 32; i++) {
        std::vector<Pixel> edge(kind == "none" ? 0 : total), deposit(style == 2 ? total : 0);
        for (auto k : active) {
            auto s = worldfield::sample(field[k], float(i) / 32, pixel[k], pixelU[k]);
            if (kind == "dye") {
                auto w = worldfield::dye(s, style);
                edge[k] = {uint8_t(octet(w.r)), uint8_t(octet(w.g)), 0, 255};
            } else if (kind == "emissive") {
                edge[k] = {uint8_t(octet(s.r * s.opacity)), uint8_t(octet(s.g * s.opacity)),
                           uint8_t(octet(s.b * s.opacity)), 255};
            }
            if (!deposit.empty())
                deposit[k][0] = uint8_t(octet(s.deposit));
        }
        for (auto k : padding) {
            if (!edge.empty())
                edge[k] = edge[atlas.nearest[k]];
            if (!deposit.empty())
                deposit[k] = deposit[atlas.nearest[k]];
        }
        if (!edge.empty())
            save(directory, "edge", i, encode(std::move(edge), size, 71, kind == "dye"));
        if (!deposit.empty())
            save(directory, "deposit", i, encode(std::move(deposit), size, 80));
    }
}
