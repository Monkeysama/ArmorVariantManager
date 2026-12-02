#pragma once
#include <filesystem>
#include <string>
#include <vector>

struct DirectSlot {
    unsigned index;
    bool hasHeight; // Silver needs a non-flat vertical extent.
};

// Only report slots that were actually extended in the published MDF.
std::string generate_direct(const std::filesystem::path& root, const std::string& mesh,
                            const std::string& mdf, std::vector<DirectSlot>& directSlots,
                            const std::string& requiredHash = {});
