"""Write Games/Wilds/MaterialProfiles.lua from tools/wilds/material_profiles/*.json.

The JSON files are material profiles (format 1) shared with RE Mesh Editor. wilds_common.json is written by
RE Mesh Editor's tools/gen_wilds_common.py; copy it here unchanged and run:

    python tools/wilds/gen_material_profiles.py
"""
from __future__ import annotations

import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SOURCE = Path(__file__).resolve().parent / "material_profiles"
OUTPUT = ROOT / "ArmorVariantManager/reframework/autorun/ArmorVariantManager_Core/Games/Wilds/MaterialProfiles.lua"
# Only the fields the in-game palette reads; texture slots and other RE Mesh Editor fields are left out.
PROFILE_KEYS = ("format", "id", "label", "priority", "addon", "dictionary", "match", "sections", "groups", "enums")


def lua(value, indent=0):
    pad = "    " * indent
    if value is None:
        return "nil"
    if value is True or value is False:
        return "true" if value else "false"
    if isinstance(value, (int, float)):
        return repr(value)
    if isinstance(value, str):
        escaped = value.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n").replace("\r", "\\r")
        return '"' + escaped + '"'
    if isinstance(value, list):
        if not value:
            return "{}"
        items = [lua(item, indent + 1) for item in value]
        if all(not isinstance(item, (dict, list)) for item in value):
            return "{ " + ", ".join(items) + " }"
        return "{\n" + "".join(pad + "    " + item + ",\n" for item in items) + pad + "}"
    if isinstance(value, dict):
        if not value:
            return "{}"
        parts = []
        for key, item in value.items():
            name = key if key.isidentifier() and key not in ("end", "and", "or", "not", "nil") else "[" + lua(key) + "]"
            parts.append(name + " = " + lua(item, indent + 1))
        if len(parts) <= 3 and all(not isinstance(item, (dict, list)) for item in value.values()):
            return "{ " + ", ".join(parts) + " }"
        return "{\n" + "".join(pad + "    " + part + ",\n" for part in parts) + pad + "}"
    raise TypeError(type(value))


def main():
    profiles = []
    for path in sorted(SOURCE.glob("*.json")):
        data = json.loads(path.read_text(encoding="utf-8"))
        profiles.append({key: data[key] for key in PROFILE_KEYS if key in data})
    header = ("-- 由 tools/wilds/gen_material_profiles.py 从 tools/wilds/material_profiles/*.json 生成，不要手改。\n"
              "-- 内置材质映射；用户的映射放在 reframework/data/ArmorVariantManager/material_profiles/*.json，同 id 时替换内置。\n")
    OUTPUT.write_text(header + "return " + lua(profiles) + "\n", encoding="utf-8", newline="\n")
    print("wrote", OUTPUT.relative_to(ROOT), len(profiles), "profiles")


if __name__ == "__main__":
    main()
