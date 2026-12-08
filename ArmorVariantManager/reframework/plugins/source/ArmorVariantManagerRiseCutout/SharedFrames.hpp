#pragma once
#include "Pak.hpp"

std::vector<std::string> shared_frame_files(const std::string& style);
void shared_frames(const std::filesystem::path& directory, const std::string& style);
