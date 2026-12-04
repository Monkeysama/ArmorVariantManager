#include "GameFiles.hpp"
#include <windows.h>
#include <algorithm>
#include <cctype>
#include <cstdint>
#include <filesystem>
#include <fstream>

namespace avm_game_files {
namespace {
constexpr std::uintmax_t MAX_SIZE = 16u * 1024u * 1024u;
namespace fs = std::filesystem;

std::string lower(std::string_view s) {
    std::string out(s);
    std::transform(out.begin(), out.end(), out.begin(), [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
    return out;
}

// 游戏 exe 所在目录
fs::path game_dir() {
    std::wstring buffer(MAX_PATH, L'\0');
    for (;;) {
        const DWORD n = GetModuleFileNameW(nullptr, buffer.data(), static_cast<DWORD>(buffer.size()));
        if (n == 0) return {};
        if (n < buffer.size()) { buffer.resize(n); break; }
        buffer.resize(buffer.size() * 2);
    }
    return fs::path(buffer).parent_path();
}

std::wstring widen(std::string_view utf8) {
    if (utf8.empty()) return {};
    const int n = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, utf8.data(), static_cast<int>(utf8.size()), nullptr, 0);
    if (n <= 0) return {};
    std::wstring out(static_cast<size_t>(n), L'\0');
    MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, utf8.data(), static_cast<int>(utf8.size()), out.data(), n);
    return out;
}

// 允许的相对路径 → 绝对路径;不允许时返回空
fs::path resolve(std::string_view relative) {
    if (!allowed(relative)) return {};
    const auto base = game_dir();
    const std::wstring wide = widen(relative);
    if (base.empty() || wide.empty()) return {};
    return base / fs::path(wide);
}

fs::path backup_root() {
    const auto base = game_dir();
    if (base.empty()) return {};
    return base / L"reframework/data/ArmorVariantManager/backup/mdf2";
}

fs::path backup_path(std::string_view relative) {
    const auto base = backup_root();
    if (base.empty() || !allowed(relative)) return {};
    return base / fs::path(widen(relative));
}

bool write_file(const fs::path& path, std::string_view data, std::string& error) {
    if (data.size() > MAX_SIZE) { error = "data too large"; return false; }
    fs::path tmp = path;
    tmp += L".avm_tmp";
    {
        std::ofstream file(tmp, std::ios::binary | std::ios::trunc);
        if (!file) { error = "cannot create file"; return false; }
        if (!data.empty() && !file.write(data.data(), static_cast<std::streamsize>(data.size()))) {
            error = "write failed";
            file.close();
            std::error_code ec;
            fs::remove(tmp, ec);
            return false;
        }
        file.close();
        if (!file) {
            error = "write failed";
            std::error_code ec;
            fs::remove(tmp, ec);
            return false;
        }
    }
    if (!MoveFileExW(tmp.c_str(), path.c_str(), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
        error = "replace failed (Windows " + std::to_string(GetLastError()) + ")";
        std::error_code ec;
        fs::remove(tmp, ec);
        return false;
    }
    return true;
}
}

bool allowed(std::string_view relative) {
    if (relative.empty() || relative.size() > 512) return false;
    for (const char c : relative) {
        if (c == ':' || c == '\0') return false;   // 盘符、流名
    }
    if (relative.front() == '/' || relative.front() == '\\') return false;
    std::string path = lower(relative);
    std::replace(path.begin(), path.end(), '\\', '/');
    if (path.rfind("natives/", 0) != 0) return false;
    size_t start = 0;
    while (start <= path.size()) {
        const size_t end = path.find('/', start);
        const std::string_view part(path.data() + start, (end == std::string::npos ? path.size() : end) - start);
        if (part.empty() || part == "." || part == "..") return false;
        if (end == std::string::npos) break;
        start = end + 1;
    }
    const size_t at = path.rfind(".mdf2.");
    if (at == std::string::npos) return false;
    const std::string_view version(path.data() + at + 6, path.size() - at - 6);
    if (version.empty() || version.size() > 4) return false;
    return std::all_of(version.begin(), version.end(), [](unsigned char c) { return std::isdigit(c) != 0; });
}

static bool read_path(const fs::path& full, std::string& data, std::string& error) {
    data.clear();
    if (full.empty()) { error = "path not allowed"; return false; }
    std::error_code ec;
    if (!fs::is_regular_file(full, ec)) { error = "not found"; return false; }
    const auto size = fs::file_size(full, ec);
    if (ec) { error = "cannot stat file"; return false; }
    if (size > MAX_SIZE) { error = "file too large"; return false; }
    std::ifstream file(full, std::ios::binary);
    if (!file) { error = "cannot open file"; return false; }
    data.resize(static_cast<size_t>(size));
    if (size > 0 && !file.read(data.data(), static_cast<std::streamsize>(size))) {
        data.clear();
        error = "read failed";
        return false;
    }
    return true;
}

bool exists(std::string_view relative) {
    const auto full = resolve(relative);
    std::error_code ec;
    return !full.empty() && fs::is_regular_file(full, ec);
}

bool read(std::string_view relative, std::string& data, std::string& error) {
    return read_path(resolve(relative), data, error);
}

bool read_backup(std::string_view relative, std::string& data, std::string& error) {
    return read_path(backup_path(relative), data, error);
}

bool has_backups() {
    const auto root = backup_root();
    std::error_code ec;
    return !root.empty() && fs::is_directory(root, ec);
}

bool backup_changed(std::string_view relative) {
    const auto backup = backup_path(relative);
    std::error_code ec;
    if (backup.empty() || !fs::is_regular_file(backup, ec)) return false;
    std::string original, current, error;
    return read_path(backup, original, error) && read(relative, current, error) && original != current;
}

bool overwrite(std::string_view relative, std::string_view expected, std::string_view data,
               bool restore, std::string& error) {
    const auto full = resolve(relative);
    const auto backup = backup_path(relative);
    std::string current;
    if (full.empty() || backup.empty() || !read_path(full, current, error)) {
        if (error.empty()) error = "path not allowed";
        return false;
    }
    if (current != expected) { error = "MDF changed on disk"; return false; }

    std::error_code ec;
    if (restore) {
        std::string original;
        if (!read_path(backup, original, error)) return false;
        if (original != data) { error = "MDF backup changed on disk"; return false; }
    } else if (current != data) {
        const bool present = fs::exists(backup, ec);
        if (ec) { error = "cannot access MDF backup"; return false; }
        if (!present) {
            fs::create_directories(backup.parent_path(), ec);
            if (ec || !write_file(backup, current, error)) {
                if (ec) error = "cannot create MDF backup folder";
                return false;
            }
        } else if (!fs::is_regular_file(backup, ec)) {
            error = "invalid MDF backup";
            return false;
        }
    }
    return current == data || write_file(full, data, error);
}
}
