#pragma once
#include "../Shared/Pak.hpp"
namespace avm_wilds {
Bytes read_asset(const std::filesystem::path &root, const std::string &relative);
}
