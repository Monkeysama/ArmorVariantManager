"""Build the isolated native pipeline linker and its private lossless DXC bundle."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
import zipfile

from draw_inline import helper_body

HERE = Path(__file__).resolve().parent
DXC_SHA = "4e4cef12283f7875a3602b9f5dc04f153c77cfa216559f58881305f59f8f7e2f"
WORKER = "AVM_WildsDrawWorker.exe"
BUNDLE = "DxcRuntime.zst"


def digest(data):
    return hashlib.sha256(data).hexdigest()


def runtime(archive, stage):
    if digest(archive.read_bytes()) != DXC_SHA:
        raise ValueError("wrong DXC package")
    with zipfile.ZipFile(archive) as z:
        for name in ("dxcompiler.dll", "dxil.dll", "dxc.exe"):
            (stage / name).write_bytes(z.read("build/native/bin/x64/" + name))
        notices = [z.read(n) for n in ("LICENSE-MS.txt", "LICENCE-MIT.txt", "LICENSE-LLVM.txt", "distributable_files.txt")]
    (stage / "NOTICES.txt").write_bytes(b"\n\n".join(b"\n".join(line.rstrip() for line in x.splitlines()) for x in notices))
    compiler, validator = ((stage / n).read_bytes() for n in ("dxcompiler.dll", "dxil.dll"))
    # No paths or lengths from the archive are used to unpack at run time.
    import zstandard
    original = compiler + validator
    packed = zstandard.ZstdCompressor(level=22, write_checksum=True).compress(original)
    if zstandard.ZstdDecompressor().decompress(packed, max_output_size=len(original)) != original:
        raise ValueError("DXC lossless round trip failed")
    (stage / BUNDLE).write_bytes(packed)
    return (f'constexpr char bundle_sha[] = "{digest(packed)}";\n'
            f'constexpr char compiler_sha[] = "{digest(compiler)}";\n'
            f'constexpr char validator_sha[] = "{digest(validator)}";\n'
            f'constexpr size_t compiler_size = {len(compiler)}, validator_size = {len(validator)};\n')


def helper(kind, text):
    # Resolve the invariant DXIL instructions at build time. Only input ids
    # depend on the player's original shader. Share parsing with the oracle.
    lines, outputs = helper_body(text, 0)
    code = re.sub(r"(@dx.op.loadInput.f32\(i32 4, i32 )([012]),", r"\1$slot\2,", "\n".join(lines))
    if code.count("$slot") != code.count("@dx.op.loadInput"):
        raise ValueError("unrecognized draw helper input")
    declarations = [s.split(" #")[0] for s in re.findall(r"^declare .*", text, re.M)]
    chunks = "\n".join(json.dumps(code[i:i+8000]) for i in range(0, len(code), 8000))
    return (f"const Helper {kind}{{\n{chunks},\n"
            "{" + ", ".join(json.dumps(outputs[i]) for i in range(4)) + "},\n"
            "{" + ", ".join(map(json.dumps, declarations)) + "}};\n")


def helpers(stage):
    header = ""
    for kind in ("CUT", "EDGE", "SHADOW"):
        code, binary = stage / (kind + ".ll"), stage / (kind + ".dxil")
        target = "ps_6_5" if kind == "SHADOW" else "ps_6_0"
        subprocess.run([stage / "dxc.exe", "-T", target, "-E", "main", "-I", HERE.parent / "rise_material",
                        "-D", kind, "-Fo", binary, "-Fc", code, HERE / "Draw.hlsl"], check=True, cwd=stage)
        if kind == "SHADOW":
            header += "const Bytes SHADOW{" + ",".join(map(str, binary.read_bytes())) + "};\n"
        else:
            header += helper(kind, code.read_text(encoding="ascii"))
    return header


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ("dxc-package", "stage", "native-build", "output", "header"):
        parser.add_argument("--" + arg, type=Path, required=True)
    parser.add_argument("--cmake", default="cmake")
    parser.add_argument("--game", choices=("wilds", "rise"), default="wilds")
    args = parser.parse_args()
    stage, output, build = args.stage.resolve(), args.output.resolve(), args.native_build.resolve()
    if not (build / "CMakeCache.txt").is_file():
        raise ValueError("configure the draw CMake project first")
    stage.mkdir(parents=True, exist_ok=True)
    output.mkdir(parents=True, exist_ok=True)
    (build / "DrawRuntime.hpp").write_text(runtime(args.dxc_package, stage), encoding="ascii")
    (build / "DrawHelpers.hpp").write_text(helpers(stage), encoding="ascii")
    name = WORKER if args.game == "wilds" else "AVM_RiseDrawWorker.exe"
    subprocess.run([args.cmake, "--build", build, "--target", Path(name).stem, "--config", "Release"],
                   check=True)
    worker = build / name
    if not worker.is_file():
        worker = build / "Release" / name
    if args.game == "rise":
        shared = output.parents[2] / "Wilds/bin/Draw" / BUNDLE
        if shared.read_bytes() != (stage / BUNDLE).read_bytes():
            raise ValueError("Rise and Wilds must use the same verified DXC bundle")
    for source in ((worker,) if args.game == "rise" else (worker, stage / BUNDLE, stage / "NOTICES.txt")):
        shutil.copyfile(source, output / source.name)
    args.header.resolve().write_text(f'constexpr char worker_sha[] = "{digest(worker.read_bytes())}";\n',
                                     encoding="ascii")


if __name__ == "__main__":
    main()
