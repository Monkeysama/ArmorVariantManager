"""Inline the shared dissolve field in the original DXIL pixel entry."""
import re


def helper_body(lib, coords):
    code = ["  br label %av0", "av0:"]
    body = lib.split("define void @main() {")[1].split("\n}")[0]
    outputs = {}
    for line in body.splitlines():
        m = re.match(r"; <label>:(\d+)", line)
        if m:
            code.append("av" + m[1] + ":")
            continue
        row = re.sub(r"%(\d+)", r"%av\1", line.split(";")[0].strip())
        row = re.sub(r", ![\w.]+ !\d+", "", row)
        if not row or row == "ret void":
            continue
        if "@dx.op.loadInput" in row:
            d, i, c = re.match(r"(%av\d+) = .*?i32 4, i32 (\d+), i32 0, i8 (\d+)", row).groups()
            row = f"{d} = call float @dx.op.loadInput.f32(i32 4, i32 {coords + int(i)}, i32 0, i8 {c}, i32 undef)"
        if "@dx.op.storeOutput" in row:
            c, v = re.search(r"i8 (\d), float ([^)]+)", row).groups()
            outputs[int(c)] = v
        else:
            code.append("  " + row)
    assert len(outputs) == 4
    return code, outputs


def inline(src, lib, at, cut, coords, target=1, lit=False):
    a, b = src[:at], src[at:]
    old = (["0"] + re.findall(r"^; <label>:(\d+)", a, re.MULTILINE))[-1]
    code, outputs = helper_body(lib, coords)
    if cut:
        code.append(f"  %avk = fcmp ogt float {outputs[0]}, 0.000000e+00")
        code.append("  call void @dx.op.discard(i32 82, i1 %avk)")
    else:
        if lit:
            # Forward output is lit, potentially pre-exposed and premultiplied.
            # Tint using its own light level. Leave opacity and revealage intact.
            colors = dict(re.findall(
                r"@dx.op.storeOutput.f32\(i32 5, i32 0, i32 0, i8 ([012]), float (%[\w.]+|-?\d+\.\d+e[+-]\d+|0x[\da-fA-F]+)\)", b
            ))
            r, g, blue = (colors[str(i)] for i in range(3))
            code += [
                f"  %avrg = call float @dx.op.binary.f32(i32 35, float {r}, float {g})",
                f"  %avpeak = call float @dx.op.binary.f32(i32 35, float %avrg, float {blue})",
                "  %avlit = fmul fast float %avpeak, 1.500000e+00",
                "  %avgain = call float @dx.op.binary.f32(i32 36, float %avlit, float 6.451200e+04)",
            ]
            for i in range(3):
                code.append(f"  %avtint{i} = fmul fast float {outputs[i]}, %avgain")
                outputs[i] = f"%avtint{i}"
        for i in range(3):
            p = rf"(@dx.op.storeOutput.f32\(i32 5, i32 {target}, i32 0, i8 " + str(i) + r", float )(%[\w.]+|-?\d+\.\d+e[+-]\d+|0x[\da-fA-F]+)\)"
            x = re.findall(p, b)
            assert len(x) == 1, (i, x)
            orig = x[0][1]
            # Author shaders may finish green/blue between output stores.
            # Read each component only at its own original write.
            blend = (
                f"  %avd{i} = fsub fast float {outputs[i]}, {orig}\n"
                f"  %avm{i} = fmul fast float %avd{i}, {outputs[3]}\n"
                f"  %avf{i} = fadd fast float %avm{i}, {orig}\n"
            )
            b = re.sub("  call void " + p, blend + r"  call void \1%avf" + str(i) + ")", b)
    code += ["  br label %avend", "avend:"]
    b = "\n".join(
        (line.replace(", %" + old + " ]", ", %avend ]") if " = phi " in line else line)
        for line in b.split("\n")
    )
    merged = a + "\n" + "\n".join(code) + "\n" + b
    if cut and "declare void @dx.op.discard(" not in merged:
        merged = merged.replace("\n}\n", "\n}\ndeclare void @dx.op.discard(i32, i1)\n", 1)
    # Helpers are compiled by DXC, only pure DXIL operations are carried across.
    for d in re.findall(r"^declare .*", lib, re.MULTILINE):
        name = d.split("@")[1].split("(")[0]
        if "@" + name + "(" not in src and "@" + name + "(" in merged:
            merged = merged.replace("\n}\n", "\n}\n" + d.split(" #")[0] + "\n", 1)
    return merged
