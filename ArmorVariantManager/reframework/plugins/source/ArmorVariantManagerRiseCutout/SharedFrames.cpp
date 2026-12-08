#include "SharedFrames.hpp"
#include "WorldField.hpp"
#include <array>
#include <cmath>
#include <cstring>
#include <fstream>
#include <stdexcept>

namespace {
using Pixel = std::array<uint8_t, 4>;
constexpr unsigned size = 512, outputSize = 256;
constexpr double referencePixels = 192.;

unsigned octet(double value) {
    return unsigned(std::nearbyint(255. * std::clamp(value, 0., 1.)));
}
double derivative(const std::vector<double>& field, unsigned x, unsigned y) {
    const unsigned left = x ? x - 1 : x, right = std::min(size - 1, x + 1);
    const unsigned top = y ? y - 1 : y, bottom = std::min(size - 1, y + 1);
    const double dx = (field[y * size + right] - field[y * size + left]) / (right - left);
    const double dy = (field[bottom * size + x] - field[top * size + x]) / (bottom - top);
    return std::max((std::abs(dx) + std::abs(dy)) * size / referencePixels, .0001);
}
std::vector<Pixel> half(const std::vector<Pixel>& image, unsigned width, bool dye) {
    const unsigned next = width / 2;
    std::vector<Pixel> out(next * next);
    for (unsigned y = 0; y < next; ++y)
        for (unsigned x = 0; x < next; ++x) {
            const auto a = image[2 * y * width + 2 * x], b = image[2 * y * width + 2 * x + 1],
                       c = image[(2 * y + 1) * width + 2 * x], d = image[(2 * y + 1) * width + 2 * x + 1];
            auto& pixel = out[y * next + x];
            for (unsigned k = 0; k < 4; ++k)
                pixel[k] = uint8_t((((a[k] + b[k] + 1) / 2) + ((c[k] + d[k] + 1) / 2) + 1) / 2);
            if (dye) {
                // NumPy's original dye mip filter evaluates these weights in float32.
                const float ga = a[1] / 255.f, gb = b[1] / 255.f, gc = c[1] / 255.f, gd = d[1] / 255.f;
                const float green = ((ga + gb) + (gc + gd)) * .25f;
                const float red = ((a[0] / 255.f * (1 - ga) + b[0] / 255.f * (1 - gb)) +
                                   (c[0] / 255.f * (1 - gc) + d[0] / 255.f * (1 - gd))) * .25f;
                const float weight = green < 1 ? red / (1 - green) : 0;
                pixel[0] = uint8_t(std::nearbyint(255.f * std::clamp(weight, 0.f, 1.f)));
                pixel[1] = uint8_t(std::nearbyint(255.f * std::clamp(green, 0.f, 1.f)));
            }
        }
    return out;
}
template <class T> void put(Bytes& bytes, size_t at, T value) {
    std::memcpy(bytes.data() + at, &value, sizeof(value));
}
void save(const std::filesystem::path& directory, const std::string& name,
          std::vector<Pixel> image, unsigned channels) {
    // Match the shared UV baker's linear RGBA8/RG8/R8 and independently filtered channels.
    image = half(image, size, channels == 2);
    constexpr unsigned levels = 9;
    Bytes bytes(40 + 16 * levels);
    std::memcpy(bytes.data(), "TEX\0", 4);
    put(bytes, 4, uint32_t(28));
    put(bytes, 8, uint16_t(outputSize));
    put(bytes, 10, uint16_t(outputSize));
    put(bytes, 12, uint16_t(1));
    bytes[14] = 1;
    bytes[15] = levels * 16;
    put(bytes, 16, uint32_t(channels == 4 ? 28 : channels == 2 ? 49 : 61));
    put(bytes, 20, uint32_t(0xffffffff));
    unsigned width = outputSize;
    for (unsigned level = 0; level < levels; ++level) {
        const auto start = bytes.size();
        put(bytes, 40 + 16 * level, uint64_t(start));
        put(bytes, 48 + 16 * level, uint32_t(width * channels));
        put(bytes, 52 + 16 * level, uint32_t(width * width * channels));
        for (const auto& pixel : image)
            bytes.insert(bytes.end(), pixel.begin(), pixel.begin() + channels);
        if (width > 1)
            image = half(image, width, channels == 2);
        width = std::max(1u, width / 2);
    }
    std::ofstream out(directory / name, std::ios::binary);
    out.write(reinterpret_cast<const char*>(bytes.data()), bytes.size());
    out.close();
    if (!out)
        throw std::runtime_error("shared dissolve texture write failed");
}
std::string filename(const char* channel, unsigned frame) {
    return std::string(channel) + "_" + (frame < 10 ? "0" : "") + std::to_string(frame) + ".tex.28";
}
} // namespace

std::vector<std::string> shared_frame_files(const std::string& style) {
    std::vector<std::string> files;
    for (unsigned frame = 0; frame <= 32; ++frame) {
        files.push_back(filename("edge", frame));
        files.push_back(filename("dye", frame));
        if (style == "ink")
            files.push_back(filename("deposit", frame));
    }
    return files;
}

void shared_frames(const std::filesystem::path& directory, const std::string& name) {
    const unsigned style = name == "silver" ? 1 : name == "ink" ? 2 : 0;
    const unsigned count = size * size;
    std::vector<worldfield::PreparedValue<double>> fields(count);
    std::vector<double> distances(count), pixels(count), us(count), pixelU(count), bow(count);
    for (unsigned y = 0; y < size; ++y)
        for (unsigned x = 0; x < size; ++x) {
            const auto i = y * size + x;
            const double px = (x + .5) / size - .5, py = .5 - (y + .5) / size;
            fields[i] = worldfield::prepare(style, px, py, 0., .5 + py);
            distances[i] = style == 0 ? fields[i].seam : fields[i].threshold;
            us[i] = fields[i].u;
        }
    for (unsigned y = 0; y < size; ++y)
        for (unsigned x = 0; x < size; ++x) {
            pixels[y * size + x] = derivative(distances, x, y);
            pixelU[y * size + x] = derivative(us, x, y);
        }
    std::filesystem::create_directories(directory);
    for (unsigned frame = 0; frame <= 32; ++frame) {
        const double t = frame / 32.;
        if (style == 1)
            for (unsigned i = 0; i < count; ++i) {
                const auto& p = fields[i];
                const double lobe = .5 + .5 * std::cos(6.8 * p.u + 2.8 * p.h - 4.6 * t + .8);
                bow[i] = t - p.threshold - (std::min(7.4 * pixels[i], .086) * .26 + .165 * lobe * lobe);
            }
        std::vector<Pixel> edge(count), dye(count), deposit(style == 2 ? count : 0);
        for (unsigned y = 0; y < size; ++y)
            for (unsigned x = 0; x < size; ++x) {
                const auto i = y * size + x;
                const auto s = worldfield::sample(fields[i], t, pixels[i], pixelU[i],
                                                  style == 1 ? derivative(bow, x, y) : 0);
                const auto weights = worldfield::dye(s, style);
                edge[i] = {uint8_t(octet(s.r * s.opacity)), uint8_t(octet(s.g * s.opacity)),
                           uint8_t(octet(s.b * s.opacity)), 255};
                dye[i] = {uint8_t(octet(weights.r)), uint8_t(octet(weights.g)), 0, 255};
                if (!deposit.empty())
                    deposit[i][0] = uint8_t(octet(s.deposit));
            }
        save(directory, filename("edge", frame), std::move(edge), 4);
        save(directory, filename("dye", frame), std::move(dye), 2);
        if (!deposit.empty())
            save(directory, filename("deposit", frame), std::move(deposit), 1);
    }
}
