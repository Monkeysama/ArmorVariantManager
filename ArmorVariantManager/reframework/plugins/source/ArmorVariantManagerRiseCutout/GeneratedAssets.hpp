#pragma once
#include "Pak.hpp"
#include <string_view>

namespace generated_assets {
using Path = std::filesystem::path;
Bytes read(const Path& path, size_t limit);
std::string sha(const Bytes& bytes);
bool on_disk(const Path& path, const std::string& expected, size_t limit);
Path staging_path(const Path& destination);
bool touched_this_process(const Path& path);
void publish(const Path& destination, const Bytes& bytes);
bool is_digest(std::string_view text);
} // namespace generated_assets
