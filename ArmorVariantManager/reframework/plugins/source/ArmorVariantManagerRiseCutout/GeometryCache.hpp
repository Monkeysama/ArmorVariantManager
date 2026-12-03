#pragma once
#include <filesystem>
#include <memory>
#include <string>
#include <string_view>
#include <vector>

struct StageFiles;
using StageLease = std::shared_ptr<StageFiles>;
struct GeometryResult {
    std::vector<std::string> meshes;
    unsigned steps{}, sourceMeshSlot{}, sourceMdfSlot{};
    StageLease delivery;
    std::weak_ptr<StageFiles> playing;
};

void remember_geometry_source(const std::filesystem::path& root, const std::string& mesh,
                              const std::string& mdf, const std::string& direct,
                              const std::string& sourceHash);
GeometryResult generate_geometry(const std::filesystem::path& root, const std::string& mesh,
                                 const std::string& mdf, const std::string& slot, const std::string& style,
                                 unsigned steps);
bool direct_geometry_source(std::string_view path);
