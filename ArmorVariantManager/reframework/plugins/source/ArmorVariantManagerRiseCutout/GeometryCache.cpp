#include "GeometryCache.hpp"
#include "GeneratedAssets.hpp"
#include "GeometryFallback.hpp"
#include "SurfaceMesh.hpp"
#include "DirectMaterial.hpp"
#include <windows.h>
#include <algorithm>
#include <chrono>
#include <map>
#include <set>
#include <stdexcept>

namespace fs = std::filesystem;
namespace {
using namespace generated_assets;
constexpr std::string_view directPrefix = "armorvariantmanager/rise/directcache/d1_";
constexpr char folder[] = "ArmorVariantManager/Rise/GeometryCache/";
constexpr uint64_t maxBytes = 1024ull << 20;
constexpr uint64_t maxFile = 192ull << 20;

Bytes encoded(std::string_view text) { return Bytes(text.begin(), text.end()); }
fs::path provenance(const fs::path& root, const std::string& mesh, const std::string& direct) {
    // Identical derived MDF bytes can be bound to different model paths.
    return root / "natives/STM" / folder / "Origins" / (sha(encoded(mesh + "|" + direct)) + ".src");
}

Bytes original_mdf(const fs::path& root, const std::string& mesh, const std::string& mdf) {
    if (!direct_geometry_source(mdf))
        return read_asset(root, "natives/stm/" + mdf + ".23");
    const auto marker = provenance(root, mesh, mdf);
    const auto header = marker.stem().string() + "\n";
    auto read_record = [&]() -> std::string {
        if (!fs::is_regular_file(marker))
            return {};
        const auto bytes = read(marker, 1300);
        const std::string text(bytes.begin(), bytes.end());
        return text.starts_with(header) ? text.substr(header.size()) : "";
    };
    auto record = read_record();
    if (record.empty()) {
        // Pre-provenance installations can supply only their live private
        // resource path. Try the matching model stem strictly as a candidate.
        // A changed model, different MDF, master or adapter must reproduce the
        // full 256-bit content identity before any origin may be registered.
        const std::string requiredHash = mdf.substr(directPrefix.size(), 64);
        if (!on_disk(root / "natives/STM" / (mdf + ".23"), requiredHash, 16u << 20))
            throw std::runtime_error("orphan private MDF content could not be verified");
        std::vector<DirectSlot> slots;
        const auto candidate = mesh.substr(0, mesh.size() - 5) + ".mdf2";
        generate_direct(root, mesh, candidate, slots, requiredHash);
        record = read_record();
        if (record.empty())
            throw std::runtime_error("verified private MDF origin could not be recorded");
    }
    const auto split = record.find('\n');
    if (split != 64 || !is_digest(std::string_view(record).substr(0, split)))
        throw std::runtime_error("invalid original MDF record");
    const auto path = record.substr(split + 1);
    if (path.empty() || path[0] == '/' || path.find_first_of("\\:\r\n") != path.npos ||
        path.find('\0') != path.npos || path.find("..") != path.npos ||
        path.starts_with("armorvariantmanager/rise/") || !path.ends_with(".mdf2"))
        throw std::runtime_error("invalid original MDF path in provenance");
    auto data = read_asset(root, "natives/stm/" + path + ".23");
    if (sha(data) != record.substr(0, split))
        throw std::runtime_error("original MDF changed since private material was derived");
    return data;
}

} // namespace

bool direct_geometry_source(std::string_view path) {
    return path.size() == directPrefix.size() + 64 + 5 && path.starts_with(directPrefix) &&
           path.ends_with(".mdf2") && generated_assets::is_digest(path.substr(directPrefix.size(), 64));
}

void remember_geometry_source(const fs::path& root, const std::string& mesh, const std::string& mdf,
                              const std::string& direct, const std::string& sourceHash) {
    std::string normalized = direct;
    for (auto& c : normalized)
        if (c >= 'A' && c <= 'Z')
            c += 'a' - 'A';
    const auto file = provenance(root, mesh, normalized);
    const auto text = encoded(file.stem().string() + "\n" + sourceHash + "\n" + mdf);
    if (!generated_assets::on_disk(file, generated_assets::sha(text), text.size()))
        generated_assets::publish(file, text);
}

struct StageFiles {
    std::vector<HANDLE> handles;
    ~StageFiles() {
        for (auto h : handles)
            CloseHandle(h);
    }
};
namespace {
using namespace generated_assets;
constexpr char stagesFolder[] = "ArmorVariantManager/Rise/StageCache/";
constexpr char suffix[] = ".mesh.2109148288";

void reserve_stages(const fs::path& dir, const std::map<fs::path, unsigned>& stages, size_t fileBytes) {
    // No file reads, writes or GPU work run in the Lua caller. A returned
    // product retains non-delete file handles through its Lua lease.
    uint64_t total = 0, required = uint64_t(stages.size()) * fileBytes;
    const auto mib = [](uint64_t bytes) { return std::to_string((bytes + (1ull << 20) - 1) >> 20) + " MiB"; };
    if (required > maxBytes)
        throw std::runtime_error("requested stage meshes need " + mib(required) + ", exceeding the 1 GiB cache budget");
    std::vector<fs::directory_entry> older;
    for (const auto& entry : fs::directory_iterator(dir)) {
        const auto name = entry.path().filename().string();
        if (!entry.is_regular_file() || entry.is_symlink() || !name.starts_with("g2_") ||
            !name.ends_with(suffix) || name.size() != 3 + 64 + sizeof(suffix) - 1 ||
            !is_digest(std::string_view(name).substr(3, 64)))
            continue;
        // All the target files are charged at exactly their final sizes.
        if (!stages.contains(entry.path())) {
            total += entry.file_size();
            older.push_back(entry);
        }
    }
    if (total + required > maxBytes) {
        std::sort(older.begin(), older.end(),
                  [](const auto& a, const auto& b) { return a.last_write_time() < b.last_write_time(); });
        for (const auto& item : older) {
            if (total + required <= maxBytes)
                break;
            std::error_code ec;
            const auto size = item.file_size();
            if (fs::remove(item.path(), ec))
                total -= size;
        }
    }
    if (total + required > maxBytes)
        throw std::runtime_error("stage cache held by active geometry: " + mib(total) + " retained, " +
                                 mib(required) + " needed, 1 GiB limit");
}
} // namespace

GeometryResult generate_geometry(const fs::path& root, const std::string& meshPath,
                                 const std::string& mdfPath, const std::string& slot,
                                 const std::string& style, unsigned steps) {
    using namespace generated_assets;
    auto mesh = read_slot_mesh(root, "natives/stm/" + meshPath + ".2109148288", slot);
    auto mdf = original_mdf(root, meshPath, mdfPath);
    if (mesh.size() > maxFile || mdf.size() > (8ull << 20))
        throw std::runtime_error("source too large for geometry fallback");
    const unsigned styleId = style == "amber" ? 0 : style == "silver" ? 1 : 2;
    const auto plan = avm_geometry::prepare_stages(std::move(mesh), mdf, slot, styleId, steps);
    GeometryResult result;
    result.sourceMeshSlot = plan.source_mesh_slot;
    result.sourceMdfSlot = plan.source_mdf_slot;
    result.steps = steps;
    const auto base = root / "natives/STM";
    const auto dir = base / stagesFolder;
    fs::create_directories(dir);
    std::map<fs::path, unsigned> unique;
    // Hash each phase before committing disk space. Identical phases share one
    // file. Never keep all stage meshes resident and never emit either endpoint.
    for (unsigned i = 1; i < steps; ++i) {
        const auto phase = avm_geometry::stage_mesh(plan, i);
        if (phase.size() != plan.mesh.size())
            throw std::runtime_error("geometry stage changed original mesh layout");
        const auto logical = std::string(stagesFolder) + "g2_" + sha(phase) + ".mesh";
        result.meshes.push_back(logical);
        unique.try_emplace(base / (logical + ".2109148288"), i);
    }
    reserve_stages(dir, unique, plan.mesh.size());
    auto held = std::make_shared<StageFiles>();
    held->handles.reserve(unique.size());
    for (const auto& [file, phase] : unique) {
        const auto expected = file.filename().string().substr(3, 64);
        if (!on_disk(file, expected, plan.mesh.size()))
            publish(file, avm_geometry::stage_mesh(plan, phase));
        std::error_code ec;
        fs::last_write_time(file, fs::file_time_type::clock::now(), ec);
        HANDLE handle = CreateFileW(file.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr,
                                    OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
        if (handle == INVALID_HANDLE_VALUE)
            throw std::runtime_error("could not retain a generated mesh stage");
        held->handles.push_back(handle);
    }
    result.delivery = held;
    result.playing = held;
    return result;
}
