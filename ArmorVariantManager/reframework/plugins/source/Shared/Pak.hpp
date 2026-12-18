#pragma once
#include <cstdint>
#include <filesystem>
#include <string>
#include <vector>

using Bytes = std::vector<uint8_t>;
// Called only by the serial background worker.
Bytes read_asset(const std::filesystem::path& root, const std::string& relative);
Bytes read_packed_asset(const std::filesystem::path& root, const std::string& relative);
Bytes read_numbered_asset(const std::filesystem::path& root, const std::string& relative, bool wilds);
