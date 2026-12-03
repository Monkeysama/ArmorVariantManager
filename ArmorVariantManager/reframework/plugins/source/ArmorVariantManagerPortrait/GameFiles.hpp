#pragma once
#include <string>
#include <string_view>

namespace avm_game_files {
bool allowed(std::string_view relative);
bool read(std::string_view relative, std::string& data, std::string& error);
bool exists(std::string_view relative);
bool read_backup(std::string_view relative, std::string& data, std::string& error);
bool has_backups();
bool backup_changed(std::string_view relative);
// Only replace an existing loose MDF that still matches the bytes the caller parsed.
bool overwrite(std::string_view relative, std::string_view expected, std::string_view data,
               bool restore, std::string& error);
}
