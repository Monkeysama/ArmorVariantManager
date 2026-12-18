#include "WildsAssets.hpp"
#include <algorithm>
#include <stdexcept>

namespace avm_wilds {
Bytes read_asset(const std::filesystem::path &root, const std::string &relative) {
    std::filesystem::path p = std::filesystem::u8path(relative);
    if (relative.empty() || p.has_root_path() || relative.find(':') != std::string::npos ||
        std::find(p.begin(), p.end(), std::filesystem::path("..")) != p.end())
        throw std::invalid_argument("invalid Wilds asset path");
    if (std::filesystem::is_regular_file(root / p))
        return ::read_asset(root, relative);
    return read_numbered_asset(root, relative, true);
}
} // namespace avm_wilds
