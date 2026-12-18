"""Linker for observed Wilds DX12 graphics stages.

The caller supplies the actual VS/PS pair and a verified pass role. It owns
PSO state, draw identity and lifetime. No MDF or MMTR is opened here.
"""
import re
import struct
import subprocess
import tempfile
from pathlib import Path

from draw_inline import inline
from programs import Programs, digest


HERE = Path(__file__).resolve().parent
ATTRIBUTES = ("AVMPOS", "AVMLIMITS", "AVMSTYLE")
VARYINGS = ("AVMLOCAL", "AVMBOX", "AVMEFFECT")
RASTER_INPUTS = {"SV_ISFRONTFACE", "SV_PRIMITIVEID", "SV_SAMPLEINDEX", "SV_COVERAGE"}


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def signature(blob, tag=b"OSG1"):
    """Read stream, semantic, type and register masks from a signed DXIL container."""
    def word(data, offset):
        require(0 <= offset <= len(data) - 4, "truncated DXIL")
        return struct.unpack_from("<I", data, offset)[0]

    require(32 <= len(blob) <= 4 << 20 and blob[:4] == b"DXBC" and word(blob, 24) == len(blob),
            "invalid shader container")
    count = word(blob, 28)
    require(0 < count <= 128, "invalid chunk count")
    for i in range(count):
        base = word(blob, 32 + 4 * i)
        if blob[base:base + 4] != tag:
            continue
        size = word(blob, base + 4)
        require(base + 8 + size <= len(blob), "truncated signature")
        data = blob[base + 8:base + 8 + size]
        length, start = word(data, 0), word(data, 4)
        require(length <= 128 and 8 <= start <= size - length * 32, "invalid signature length")
        result = []
        for k in range(length):
            stream, name, index, system, kind, reg, mask, _, _, precision = struct.unpack_from(
                "<6IBBHI", data, start + 32 * k)
            end = data.find(b"\0", name)
            require(start + length * 32 <= name < end and stream == 0, "invalid semantic")
            result.append((data[name:end].decode("ascii").upper(), index, system, kind, reg, mask, precision))
        return tuple(result)
    raise ValueError(f"missing {tag!r} signature")


def classify(role, ps):
    # Wilds may leave the G-buffer bound during alpha-tested Z/stencil
    # writes. A PS with an empty output signature only needs coverage.
    if role in (1, 2, 3) and ps and not signature(ps):
        return 0
    return role


def check_pair(outputs, inputs):
    source = {(name, i): (kind, reg, mask) for name, i, _, kind, reg, mask, _ in outputs}
    require(len(source) == len(outputs), "ambiguous vertex outputs")
    for name, i, _, kind, reg, mask, _ in inputs:
        if name in RASTER_INPUTS:
            continue
        expect = source.get((name, i))
        require(expect and expect[:2] == (kind, reg) and expect[2] & mask == mask,
                f"unmatched pixel input {name}{i}")


def metadata(text, stage):
    rows = dict(re.findall(r"^!(\d+) = !\{(.*)\}", text, re.M))
    entry = re.search(r"!dx.entryPoints = !\{!(\d+)\}", text)
    model = re.search(r"!dx.shaderModel = !\{!(\d+)\}", text)
    require(model and rows[model[1]].startswith(f'!"{stage}", i32 6,'), "wrong shader stage")
    require(entry and text.count("  ret void") >= 1, "unsupported entry points")
    sig = re.search(r'!"[^"]+", !(\d+),', rows[entry[1]])
    require(sig, "missing stage signature")
    return rows, rows[sig[1]].split(", ")[:2]


def extend(text, rows, key, labels, register=None):
    """Append contiguous inputs/outputs. Keep flat state separate from the interpolated position."""
    require(key.startswith("!"), "absent signature table")
    old = rows[key[1:]]
    items = old.split(", ")
    fields = [rows[item[1:]].split(", ") for item in items]
    end = max(int(f[8][4:]) + int(f[6][4:]) for f in fields)
    # The rasterizer can supply FrontFace in the first free row after the VS.
    # Keep this system semantic last when expanding the paired interface.
    tail = []
    if register is not None and register < end:
        face = fields[-1]
        require(end == register + 1 and face[1] == '!"SV_IsFrontFace"' and
                face[8:10] == [f"i32 {register}", "i8 0"] and register + 3 < 32, "signature collision")
        tail.append(items.pop())
        before = rows[tail[0][1:]]
        n = len(items)
        require(face[0] == f"i32 {n}", "unexpected FrontFace signature id")
        face[0], face[8] = f"i32 {n + 3}", f"i32 {register + 3}"
        text = text.replace(tail[0] + " = !{" + before + "}", tail[0] + " = !{" + ", ".join(face) + "}")
        text = text.replace(f"@dx.op.loadInput.i32(i32 4, i32 {n},", f"@dx.op.loadInput.i32(i32 4, i32 {n+3},")
    reg = end if register is None else register
    require(0 <= reg <= 29, "no room for draw parameters")
    ident = max(map(int, re.findall(r"^!(\d+) = ", text, re.M))) + 1
    first = len(items)
    for i, label in enumerate(labels):
        mode = 0 if labels == ATTRIBUTES else (2 if i == 0 else 1)
        width = 3 if label == "AVMPOS" else 4
        items.append(f"!{ident}")
        text += (f'\n!{ident} = !{{i32 {first+i}, !"{label}", i8 9, i8 0, !{ident+1}, i8 {mode}, '
                 f'i32 1, i8 {width}, i32 {reg+i}, i8 0, !{ident+2}}}\n'
                 f'!{ident+1} = !{{i32 0}}\n!{ident+2} = !{{i32 3, i32 {(1<<width)-1}}}\n')
        ident += 3
    text = text.replace(key + " = !{" + old + "}", key + " = !{" + ", ".join(items + tail) + "}")
    return text, first


def vertex(text, reg):
    rows, (inputs, outputs) = metadata(text, "vs")
    require(text.count("  ret void") == 1, "ambiguous vertex return")
    text, src = extend(text, rows, inputs, ATTRIBUTES)
    text, dst = extend(text, rows, outputs, VARYINGS, reg)
    code = []
    for i in range(3):
        for c in range(4):
            value = f"%pass{i}_{c}"
            if i == 0 and c == 3:
                value = "1.000000e+00"
            else:
                code.append(f"  {value} = call float @dx.op.loadInput.f32(i32 4, i32 {src+i}, i32 0, i8 {c}, i32 undef)")
            code.append(f"  call void @dx.op.storeOutput.f32(i32 5, i32 {dst+i}, i32 0, i8 {c}, float {value})")
    return text.replace("  ret void", "\n".join(code) + "\n  ret void")


def depth_interface(text, reg):
    # Only used when the original draw has NO pixel program. A shadow VS
    # can already export clip distances or other values. Leave them intact
    # and move just the coverage helper's three inputs past those outputs.
    rows, (inputs, _) = metadata(text, "ps")
    items = rows[inputs[1:]].split(", ")
    require(len(items) == 4, "invalid depth helper layout")
    for i, name in enumerate(VARYINGS, 1):
        key = items[i]
        fields = rows[key[1:]].split(", ")
        require(fields[1] == f'!"{name}"' and fields[8:10] == [f"i32 {i}", "i8 0"],
                "invalid depth helper input")
        fields[8] = f"i32 {reg+i-1}"
        text = text.replace(key + " = !{" + rows[key[1:]] + "}", key + " = !{" + ", ".join(fields) + "}")
    return text


def allow_discard(text, rows):
    # ForceEarlyDepthStencil commits depth/stencil even for discarded pixels.
    # Keep the source program untouched, but let the derived pixel stage kill
    # coverage first. Modify only shader flags in this entry's property list.
    entry = re.search(r"!dx.entryPoints = !\{!(\d+)\}", text)[1]
    props = rows[entry].rsplit(", ", 1)[1]
    if props == "null":
        return text
    require(props.startswith("!") and props[1:] in rows, "invalid entry properties")
    old = rows[props[1:]]
    items = old.split(", ")
    require(len(items) % 2 == 0, "invalid shader properties")
    for i in range(0, len(items), 2):
        if items[i] == "i32 0":
            require(items[i+1].startswith("i64 "), "invalid shader flags")
            items[i+1] = f"i64 {int(items[i+1][4:]) & ~8}"
    return text.replace(props + " = !{" + old + "}", props + " = !{" + ", ".join(items) + "}")


def pixel(text, role, reg, libs):
    rows, (inputs, _) = metadata(text, "ps")
    text = allow_discard(text, rows)
    text, coords = extend(text, rows, inputs, VARYINGS, reg)
    if role in ("cut", "prepass"):
        # Clip before all original branches, including early returns. Keep all
        # prepass writes intact, even if the entry point is named PS_Forward.
        entry = re.search(r"define void @\w+\(\) \{\n", text)
        require(entry, "unsupported depth function")
        return inline(text, libs["CUT"], entry.end(), True, coords)

    require(text.count("  ret void") == 1, "ambiguous pixel return")
    rt = 1 if role == "deferred" else 0
    sem = re.search(rf'!\{{i32 (\d+), !"SV_Target", i8 9, i8 16, !(\d+), i8 0, i32 1, i8 [34], i32 {rt},', text)
    require(sem and f"!{sem[2]} = !{{i32 {rt}}}" in text, "unexpected color output")
    target = int(sem[1])
    starts = []
    for c in range(3):
        marker = f"  call void @dx.op.storeOutput.f32(i32 5, i32 {target}, i32 0, i8 {c}, float "
        # Some RE shaders zero the MRT before a conditional return. Only
        # touch the final RGB stores, leaving those clear writes intact.
        first, last = text.find(marker), text.rfind(marker)
        require(first >= 0 and (first == last or (
            text.count(marker) == 2 and text.startswith(marker + "0.000000e+00)", first))),
            f"ambiguous color write {c} ({text.count(marker)})")
        starts.append(last)
    if "  br " in text[min(starts):max(starts)]:
        # Preserve computations and non-RGB stores. The validator checks dominance.
        tail = text.index("  ret void")
        require(max(starts) < tail, "unreachable color output")
        rgb = ""
        for pos in starts:
            line = text[pos:text.index(")", pos) + 1]
            require(text.find(line.split("float ")[0]) == pos, "conditional RGB overwrite")
            rgb += line + "\n"
            text = text[:pos] + " " * len(line) + text[pos+len(line):]
        text = text[:tail] + rgb + text[tail:]
        starts = [tail]
    return inline(text, libs["EDGE"], min(starts), False, coords, target, lit=role == "forward")


def helpers(dx, compiler, temp):
    result = {}
    with tempfile.TemporaryDirectory(dir=temp) as work:
        dest = Path(work) / "draw.dxil"
        for kind in ("CUT", "EDGE", "SHADOW"):
            profile = "ps_6_5" if kind == "SHADOW" else "ps_6_0"
            subprocess.run([compiler, "-E", "main", "-T", profile, "-D", kind, "-I", HERE.parent / "rise_material",
                            "-Fo", dest, HERE / "Draw.hlsl"], check=True)
            result[kind] = dest.read_bytes() if kind == "SHADOW" else dx.disassemble(dest.read_bytes())
    return result


class DrawPrograms:
    """One instance per worker. A PS can be shared only at the same varying registers."""
    def __init__(self, dx, libs, cache=None):
        self.dx = dx
        self.libs = libs
        self.cache = Programs(cache=cache)
        self.memory = {}
        source = b"".join(
            (HERE / name).read_bytes() for name in ("draw_programs.py", "draw_inline.py", "dxil.py"))
        self.abi = digest(source + libs["CUT"].encode() + libs["EDGE"].encode() + libs["SHADOW"])

    def stage(self, raw, role, reg):
        key = digest(f"{self.abi}/{role}/{reg}/{digest(raw)}".encode())
        if key not in self.memory:
            result = self.cache.lookup(key, self.dx)
            if result is None:
                require(self.dx.invoke(3, raw) == raw, "unsigned or invalid stage")
                src = self.dx.disassemble(raw)
                if role == "vs":
                    text = vertex(src, reg)
                elif role == "depth_helper":
                    text = depth_interface(src, reg)
                else:
                    text = pixel(src, role, reg, self.libs)
                result = self.dx.assemble(text)
                self.cache.save(key, result)
            self.memory[key] = result
        return self.memory[key]

    def link(self, vs, ps, role):
        require(role in ("deferred", "forward", "cut", "prepass"), "unknown draw role")
        vin, vout = signature(vs, b"ISG1"), signature(vs)
        require(vin and vout and any(s[0] == "SV_POSITION" for s in vout), "missing vertex position")
        pin, pout = (signature(ps, b"ISG1"), signature(ps)) if ps else ((), ())
        require(not any(s[0] in ATTRIBUTES + VARYINGS for s in vin + vout + pin), "already adapted")
        check_pair(vout, pin)
        reg = max(s[4] for s in vout) + 1
        require(reg <= 29, "vertex output exhausted")
        if role == "cut":
            require(not pout, "color or custom depth writes in a depth pass")
        elif role == "prepass":
            require(pout == tuple(("SV_TARGET", i, 64, 3, i, 15, 0) for i in range(3)),
                    "unexpected prepass targets")
        else:
            require(ps and any(s[0] == "SV_TARGET" and s[1] == int(role == "deferred") and s[5] & 7 == 7
                               for s in pout), f"missing {role} color target: {pout!r}")
        if not ps:
            require(role == "cut" and ("SV_POSITION", 0, 1, 3, 0, 15, 0) in vout,
                    "unsupported depth position")
        try:
            linked_vs = self.stage(vs, "vs", reg)
            if ps:
                linked_ps = self.stage(ps, role, reg)
            else:
                linked_ps = self.libs["SHADOW"]
                if reg != 1:
                    linked_ps = self.stage(linked_ps, "depth_helper", reg)
        except (AssertionError, AttributeError, IndexError, KeyError, StopIteration) as exc:
            raise ValueError("unsupported DXIL instruction or metadata") from exc

        added_in, added_out = signature(linked_vs, b"ISG1"), signature(linked_vs)
        linked_in = signature(linked_ps, b"ISG1")
        require(added_in[:-3] == vin and added_out[:-3] == vout and signature(linked_ps) == pout,
                "original interface changed")
        require(tuple(s[0] for s in added_in[-3:]) == ATTRIBUTES and
                tuple(s[0] for s in added_out[-3:]) == VARYINGS and
                tuple(s for s in linked_in if s[0] in VARYINGS) == added_out[-3:], "draw interface mismatch")
        check_pair(added_out, linked_in)
        return linked_vs, linked_ps
