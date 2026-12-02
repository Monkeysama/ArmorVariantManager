"""Exercise the shipped module using Lua 5.4 in an isolated temporary directory."""
import argparse
from pathlib import Path
import struct
import subprocess
import tempfile
import zlib


def tex(w, h, fmt, pixels, streaming=False):
    header = bytearray(struct.pack("<4sIHHHBBII16x", b"TEX\0", 28, w, h, 1, 1, 16, fmt, 0xFFFFFFFF))
    header[28] = int(streaming)
    return header + struct.pack("<QII", 56, len(pixels) // h, len(pixels)) + pixels


def murmur_u16(value):
    data = value.encode("utf-16-le")
    mask = (1 << 32) - 1
    rot = lambda n, r: ((n << r) | (n >> (32 - r))) & mask
    h = mask
    for pos in range(0, len(data), 4):
        raw = data[pos:pos + 4]
        k = (int.from_bytes(raw, "little") * 0xCC9E2D51) & mask
        h ^= (rot(k, 15) * 0x1B873593) & mask
        if len(raw) == 4:
            h = (rot(h, 13) * 5 + 0xE6546B64) & mask
    h ^= len(data)
    h = ((h ^ (h >> 16)) * 0x85EBCA6B) & mask
    h = ((h ^ (h >> 13)) * 0xC2B2AE35) & mask
    return h ^ (h >> 16)


def archive(path, name, raw):
    payload = zlib.compress(raw, wbits=-15)
    path.write_bytes(struct.pack("<4sBBHII", b"KPKA", 4, 0, 0, 1, 0)
                     + struct.pack("<IIQQQQQ", murmur_u16(name.lower()), murmur_u16(name.upper()),
                                   64, len(payload), len(raw), 1, 0)
                     + payload)


def run(lua, dll, folder):
    directory = folder / "natives/stm"
    order = directory / "ArmorVariantManager/Rise/Dissolve/ink/order.tex.28"
    order.parent.mkdir(parents=True)
    rank = bytes([16, 128, 192, 240] * 4)
    order.write_bytes(tex(4, 4, 61, rank))
    # An active patch supplies an RGBA sRGB card. The base archive contains a
    # different opaque white texture at exactly the same path.
    name = "natives/stm/player/test/Card.tex.28"
    rgb = [10, 180, 190, 255]
    image = bytes(v for i in range(16) for v in (rgb[i % 4], 36, 204, 0 if i % 3 == 0 else 255))
    archive(folder / "re_chunk_000.pak", name, tex(4, 4, 29, bytes([255] * 64)))
    archive(folder / "re_chunk_000.pak.patch_002.pak", name, tex(4, 4, 29, image))
    # A physical file at another game path exercises an authored red threshold.
    loose = directory / "player/test/alt.tex.28"
    loose.parent.mkdir(parents=True)
    loose.write_bytes(tex(4, 4, 61, bytes([0, 127, 128, 255] * 4)))
    script = r"""
local load = assert(package.loadlib(arg[1], "luaopen_avm_rise_cutout"))
local api = load()
local function await(path, gate, channel)
    local output, status, reason, start = nil, nil, nil, os.clock()
    repeat
        output, status, reason = api.request(path, "ink", gate, channel, "source-1")
        assert(os.clock()-start < 10)
    until status ~= "pending"
    assert(status=="ready", reason)
    print(output)
end
await("player/test/Card.tex", .5, "red")
await("player/test/Card.tex", 0, "alpha")
await("player/test/alt.tex", .5, "red")
local v, status = api.request("../outside.tex","ink",.5,"red")
assert(v==nil and status=="unavailable")
"""
    probe = folder / "check.lua"
    probe.write_text(script, encoding="utf-8")
    result = subprocess.run([str(lua), str(probe), str(dll)], cwd=folder, check=True,
                            text=True, capture_output=True)
    files = [directory / (line + ".28") for line in result.stdout.splitlines()]
    red, alpha, linear = [f.read_bytes() for f in files]
    assert [struct.unpack_from("<I", x, 16)[0] for x in (red, alpha, linear)] == [61, 29, 61]
    encoded = [1 + round(v * 253 / 255) for v in rank]
    assert list(red[56:]) == [v if rgb[i % 4] >= 188 else 0 for i, v in enumerate(encoded)]
    assert list(linear[56:]) == [v if i % 4 >= 2 else 0 for i, v in enumerate(encoded)]
    packed = alpha[56:]
    for i, v in enumerate(encoded):
        assert packed[4*i:4*i+3] == image[4*i:4*i+3]
        assert packed[4*i+3] == (0 if i % 3 == 0 else v)

    # Existing size and header alone cannot establish a valid disk cache hit.
    # The new process has no live holders, so this exercises disk validation.
    files[1].write_bytes(alpha[:-1] + bytes([alpha[-1] ^ 1]))
    reopened = subprocess.run([str(lua), str(probe), str(dll)], cwd=folder, check=True,
                              text=True, capture_output=True)
    assert reopened.stdout == result.stdout and files[1].read_bytes() == alpha

    # Physical overlays take precedence over every numbered patch.
    card = directory / "player/test/card.tex.28"
    card.write_bytes(tex(4, 4, 29, bytes([255] * 64)))
    physical = subprocess.run([str(lua), str(probe), str(dll)], cwd=folder, check=True,
                              text=True, capture_output=True)
    path = directory / (physical.stdout.splitlines()[0] + ".28")
    assert list(path.read_bytes()[56:]) == encoded

    # Repeated BC7 words must behave identically to their decoded RGBA even
    # when a smaller order map is expanded over a rectangular source.
    w,h=32,16
    black=bytes.fromhex("10000000c0ff03000000000000000000")
    white=bytes.fromhex("10ffffffffff03000000000000000000")
    def lit(x,y):
        return (x//4+3*(y//4))%5>=2
    blocks=b"".join(white if lit(x,y) else black for y in range(0,h,4) for x in range(0,w,4))
    bc7=tex(w,h,98,blocks)
    struct.pack_into("<I",bc7,48,(w//4)*16)
    (loose.parent/"bc7.tex.28").write_bytes(bc7)
    rgba=b"".join(bytes([255 if lit(x,y) else 0])*3+b"\xff" for y in range(h) for x in range(w))
    (loose.parent/"rgba.tex.28").write_bytes(tex(w,h,28,rgba))
    probe.write_text(script[:script.index('await("player/test/Card.tex"')]+'''
for _,ch in ipairs({"red","alpha"}) do
    await("player/test/bc7.tex",.5,ch)
    await("player/test/rgba.tex",.5,ch)
end
''',encoding="utf-8")
    compare=subprocess.check_output([str(lua),str(probe),str(dll)],cwd=folder,text=True).splitlines()
    images=[(directory/(p+".28")).read_bytes() for p in compare]
    assert images[0]==images[1] and images[2]==images[3]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lua", type=Path, required=True)
    parser.add_argument("--dll", type=Path, required=True)
    parser.add_argument("--temp", type=Path, required=True)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(dir=args.temp) as tmp:
        run(args.lua.resolve(), args.dll.resolve(), Path(tmp))
    print("PASS: loose and active patch precedence, sRGB red, packed hair alpha, original holes and disk repair")
