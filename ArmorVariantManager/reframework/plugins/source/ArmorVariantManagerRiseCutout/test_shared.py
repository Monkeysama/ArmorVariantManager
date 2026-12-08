"""Compare generated shared frames with the prior release's baked TEX data."""
import argparse
import json
import os
from pathlib import Path
import struct
import subprocess
import tempfile
import time
from zipfile import ZipFile
import numpy as np


def levels(data):
    channels = {28: 4, 49: 2, 61: 1}[struct.unpack_from("<I", data, 16)[0]]
    width, height = struct.unpack_from("<HH", data, 8)
    for level in range(data[15] // 16):
        start, pitch, count = struct.unpack_from("<QII", data, 40 + 16 * level)
        assert pitch == width * channels and count == width * height * channels
        yield np.frombuffer(data[start:start + count], dtype=np.uint8).reshape(height, width, channels)
        width, height = max(1, width // 2), max(1, height // 2)


def run(args, root):
    script = root / "shared.lua"
    script.write_text("""
local api=assert(package.loadlib(arg[1],"luaopen_avm_rise_cutout"))()
local outside,status=api.request_shared("unknown")
assert(not outside and status=="unavailable")
local started=os.clock()
local path,status,why
repeat
    path,status,why=api.request_shared(arg[2])
    assert(os.clock()-started<30,"shared generation timeout")
until status~="pending"
assert(path,why)
assert(api.request_shared(arg[2])==path)
local ready,state,reason=api.ready_texture(path.."dye_16.tex")
assert(not ready and state=="unavailable" and reason:find("unsupported Rise"))
print(path)
""", encoding="utf-8")
    reports = []
    with ZipFile(args.reference) as reference:
        for style, count in (("amber", 66), ("silver", 66), ("ink", 99)):
            parent = root / "natives/STM/ArmorVariantManager/Rise/SharedCache"
            abandoned = parent / f"g1_{style}.4294967295.1.tmp"
            active = parent / f"g1_{style}.{os.getpid()}.1.tmp"
            for directory in (abandoned, active):
                directory.mkdir(parents=True)
                (directory / "edge_00.tex.28").write_bytes(b"partial")
            def request():
                return subprocess.check_output(
                    [str(args.lua.resolve()), str(script), str(args.dll.resolve()), style],
                    cwd=root, text=True).strip()
            started = time.perf_counter()
            prefix = request()
            elapsed = time.perf_counter() - started
            directory = root / "natives/STM" / prefix
            assert len(list(directory.glob("*.tex.28"))) == count
            assert not abandoned.exists() and active.is_dir()
            largest = 0
            changed = total = 0
            for file in directory.glob("*.tex.28"):
                original = reference.read(f"natives/STM/ArmorVariantManager/Rise/Dissolve/{style}/{file.name}")
                actual = file.read_bytes()
                assert original[:40] == actual[:40]
                for before, after in zip(levels(original), levels(actual), strict=True):
                    delta = np.abs(before.astype(np.int16) - after)
                    assert int(delta.max()) <= 1, (style, file.name, int(delta.max()))
                    largest = max(largest, int(delta.max()))
                    changed += int((delta > 1).sum())
                    total += delta.size
                if style != "ink":
                    assert original == actual, (style, file.name)
            saved = directory / "edge_16.tex.28"
            baseline = saved.read_bytes()
            stamp = saved.stat().st_mtime_ns
            assert request() == prefix and saved.stat().st_mtime_ns == stamp
            saved.write_bytes(b"incomplete")
            assert request() == prefix and saved.read_bytes() == baseline
            reports.append(dict(style=style, cold_seconds=round(elapsed, 3), files=count,
                                max_error=largest, over_one=changed, values=total))
    return reports


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lua", type=Path, required=True)
    parser.add_argument("--dll", type=Path, required=True)
    parser.add_argument("--reference", type=Path, required=True)
    parser.add_argument("--temp", type=Path, required=True)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(dir=args.temp) as temp:
        print(json.dumps(run(args, Path(temp)), indent=2))
