"""Generate Games/RE4/MaterialEffects.lua: which palette parameters have no effect when a texture slot is a null texture.

Source: the RE4 material library built offline from mmtr shaders (REE-Modding-Skill, library.json). Only what the
runtime needs is kept, in tools/re4/material_effects.json (committed); the Lua module is generated from that.

Usage (repository root):
  python tools/re4/gen_material_effects.py --import <library.json>   refresh material_effects.json, then generate
  python tools/re4/gen_material_effects.py                            generate from material_effects.json
  python tools/re4/gen_material_effects.py --check                    exit 1 when the Lua module is out of date
"""
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SRC = ROOT / "tools" / "re4" / "material_effects.json"
OUT = ROOT / "ArmorVariantManager" / "reframework" / "autorun" / "ArmorVariantManager_Core" / "Games" / "RE4" / "MaterialEffects.lua"


def import_library(path):
    lib = json.loads(Path(path).read_text(encoding="utf-8"))
    nulls = set(lib.get("nullTextures", {}))
    masters = []
    for mid, m in sorted(lib.get("masters", {}).items()):
        rules = []
        for r in m.get("ineffective", []):
            when = r.get("when", {})
            names = when.get("isNull", [])
            if not names or not r.get("param") or not when.get("texture"):
                continue
            nulls.update(n for n in names if n != "*")
            rules.append({"param": r["param"], "components": r.get("components", ""), "texture": when["texture"],
                          "nulls": ["*"] if "*" in names else sorted(names)})
        rules.sort(key=lambda r: (r["texture"], r["param"], r["components"]))
        masters.append({"id": mid, "aliases": sorted(m.get("aliases", [])),
                        "params": m["signature"]["paramCount"], "textures": sorted(m["signature"]["textures"]),
                        "rules": rules})
    data = {"source": "RE4 material library v%s (REE-Modding-Skill, library.json)" % lib.get("version"),
            "nulls": sorted(nulls), "masters": masters}
    SRC.write_text(json.dumps(data, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")


def q(s):
    return json.dumps(s, ensure_ascii=False)


def runtime_masters(masters):
    for m in masters:
        # The previous depth shader has the same path, but no cloth record inputs.
        if m["id"].endswith("/re4_liltoon2_transparentdepth.mmtr") and m["params"] == 122:
            added = {"RecordSys_rtt", "RecordSys_Fix", "RecordSys_Protect", "clothDamagemaskMap"}
            slots = [s for s in m["textures"] if s not in added]
            if len(slots) == 20:
                yield dict(m, params=116, textures=slots, rules=[r for r in m["rules"] if r["texture"] in slots])
        # Dissolve and AnimDissolve have identical signatures. W still controls glow
        # animation on the latter even when a constant noise texture disables scrolling.
        if m["id"].endswith(("/re4_liltoon2_dissolve.mmtr", "/re4_liltoon2_transparentdepth_dissolve.mmtr")):
            m = dict(m, rules=[dict(r, components="z") if r["param"] == "Dissolve_Misc"
                               and r["texture"] == "Dissolve_NoiseMap" and r["components"] == "zw" else r
                               for r in m["rules"]])
        yield m


def profile_masters(nulls):
    """Custom shaders are maintained with their palette, outside the vanilla library import."""
    for path in sorted((SRC.parent / "material_profiles").glob("*.json")):
        profile = json.loads(path.read_text(encoding="utf-8"))
        spec = profile.get("effects")
        if not spec:
            continue
        slots = [slot["texture"] for slot in profile["textures"]]
        params = {e["param"] for g in profile["groups"] for e in g["params"]}
        if len(set(slots)) != len(slots) or any(s not in slots for g in profile["groups"] for s in g.get("slots", [])):
            raise ValueError(f"{path.name}: duplicate or unknown texture")
        for rule in spec["rules"]:
            if (rule["param"] not in params or rule["texture"] not in slots
                    or not rule["components"] or not set(rule["components"]) <= set("xyzw")
                    or not rule["nulls"] or not set(rule["nulls"]) <= set(nulls)):
                raise ValueError(f"{path.name}: invalid null rule {rule}")
        if spec.get("path_required") and profile["match"].get("master") != spec["id"]:
            raise ValueError(f"{path.name}: mismatched master")
        yield dict(spec, textures=sorted(slots))


def render():
    data = json.loads(SRC.read_text(encoding="utf-8"))
    nulls = data["nulls"]
    index = {n: i + 1 for i, n in enumerate(nulls)}
    lines = [
        "-- 由 tools/re4/gen_material_effects.py 从 material_effects.json 和自定义材质映射生成,不要手改。",
        "-- 来源:" + data["source"] + "。",
        "-- 贴图槽绑定 null 贴图时哪些参数(分量)改了不生效:rule = { 参数名, 分量, 贴图槽, null 序号列表 | \"*\"(任意 null) }。",
        "-- 母材质按参数个数和贴图槽集合识别。标有 path_required 的同布局材质另核对 MDF 母材质文件名。",
        "return {",
        "    nulls = {",
    ]
    lines += ["        %s," % q(n) for n in nulls]
    lines += ["    },", "    masters = {"]
    for m in [*runtime_masters(data["masters"]), *profile_masters(nulls)]:
        lines.append("        {")
        lines.append("            id = %s," % q(m["id"]))
        lines.append("            params = %d," % m["params"])
        if m.get("path_required"):
            lines.append("            path_required = true,")
        lines.append("            textures = { %s }," % ", ".join(q(t) for t in m["textures"]))
        lines.append("            rules = {")
        for r in m["rules"]:
            ns = q("*") if r["nulls"] == ["*"] else "{ " + ", ".join(str(index[n]) for n in r["nulls"]) + " }"
            lines.append("                { %s, %s, %s, %s }," % (q(r["param"]), q(r["components"]), q(r["texture"]), ns))
        lines.append("            },")
        lines.append("        },")
    lines += ["    },", "}", ""]
    return "\n".join(lines)


def main(argv):
    if "--import" in argv:
        import_library(argv[argv.index("--import") + 1])
    text = render()
    if "--check" in argv:
        current = OUT.read_text(encoding="utf-8") if OUT.exists() else ""
        if current != text:
            print("MaterialEffects.lua is out of date; run python tools/re4/gen_material_effects.py")
            return 1
        return 0
    OUT.write_text(text, encoding="utf-8", newline="\n")
    print("wrote %s (%d bytes)" % (OUT.relative_to(ROOT), len(text.encode("utf-8"))))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
