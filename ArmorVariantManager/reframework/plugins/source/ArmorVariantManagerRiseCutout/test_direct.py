"""Verify the actual Rise Lua DLL against locally extracted stock and mod files, without starting the game."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile
from compression import zstd
from test_cutouts import archive


STOCK = "mastermaterial/master/obj/npc/pl_npc_mmtrv/pl_default.mmtr"
SOURCE_SHA = "a3f1d8541ee795f3183b860e0ec2c90a7dd56c16667f7249b35f0efc64df95cc"
TARGET_SHA = "88d08a512c5c898dea6dc26fe5befd0626ac65c84f1dae7544f89663286005fe"
MOON = "player/mod/moon/moon_mmtrv/moon_matcap.mmtr"
MOON_SHA = "fd29f4c9550af0384c6e4db54f241ee5958c59ba835c8da7fd5486bb262c2a03"
MOON_TARGET = "63e4102d7dd41fead523175b65bbf79acee6b17987cf74d9bae4c4421cc7b6ad"
EXPECTED_V1_FOX = "d1_1e88e659371829cc12890c790b56b1abe3d9513e3f9d657b03a459332219e3a6.mdf2"
CASES = [("player/mod/f/pl265/f_body265", 2), ("player/mod/f/pl279/f_helm279", 12)]
PATCH = Path("reframework/autorun/ArmorVariantManager_Core/Games/Rise/bin/DissolveMaterials.avmdelta")


def sha(data):
    return hashlib.sha256(data).hexdigest()


def utf16(data, off):
    p, = struct.unpack_from("<Q", data, off)
    end = p
    while data[end:end+2] != b"\0\0":
        assert end + 2 <= len(data)
        end += 2
    return data[p:end].decode("utf-16-le")


def slots(data):
    for i in range(struct.unpack_from("<H", data, 6)[0]):
        header = 16 + 80*i
        size, fields, textures = struct.unpack_from("<3I", data, header+12)
        properties, images, _, block = struct.unpack_from("<4Q", data, header+40)
        yield (header, utf16(data, header), utf16(data, header+72), block, size, fields,
               data[properties:properties+fields*24], data[images:images+textures*32])


def verify(old, new, label):
    old_slots, new_slots = list(slots(old)), list(slots(new))
    assert len(old_slots) == len(new_slots)
    changed = []
    for a, b in zip(old_slots, new_slots):
        header, name, template, block, size, fields, descriptors, images = a
        assert a[:2] == b[:2] and images == b[7]
        if b[2] == template:
            assert old[header:header+80] == new[header:header+80]
            continue
        assert template.lower() in (STOCK, MOON)
        target = TARGET_SHA if template.lower()==STOCK else MOON_TARGET
        assert b[2].endswith("/m1_"+target+".mmtr")
        assert fields == (29 if template.lower()==STOCK else 30)
        assert b[5] == fields+2 and b[4] == size+32
        assert new[b[3]:b[3]+size] == old[block:block+size]
        assert descriptors == b[6][:24*fields]
        table, = struct.unpack_from("<Q",new,header+40)
        assert [utf16(new,table+24*j) for j in (fields,fields+1)] == ["AVM_Bounds","AVM_Effect"]
        vectors = struct.unpack_from("<8f", new, b[3]+size)
        assert vectors[3] > 0 and vectors[4:6] == (0,0) and vectors[7] >= 0
        if name == "f_body265_01":
            expected = (0,.18846565485,-.003927764893,.70050045978,0,0,-.06405505657,1.98003560652)
            assert all(abs(x-y)<1e-5 for x,y in zip(vectors,expected))
        changed.append(name)
    return {"part":label,"total":len(new_slots),"extended":changed}


def run(args, root):
    native = root/"natives/STM"
    src = args.fixture.resolve()
    def copy(rel):
        dest = root/rel
        dest.parent.mkdir(exist_ok=True,parents=True)
        shutil.copyfile(src/rel,dest)
    for part,_ in CASES:
        for suffix in (".mdf2.23",".mesh.2109148288"):
            copy(Path("natives/STM")/(part+suffix))
    copy(Path("natives/STM")/(STOCK+".220427553"))
    copy(PATCH)
    copy(Path("natives/STM")/(MOON+".220427553"))
    script = root/"direct.lua"
    script.write_text('''
local api = assert(package.loadlib(arg[1],"luaopen_avm_rise_cutout"))()
local part = arg[2]
local started = os.clock()
local p,s,e,coverage
repeat
    p,s,e,coverage = api.request_direct(part..".mesh",part..".mdf2",arg[3])
    if s=="pending" then assert(p==nil and e==nil and coverage==nil) end
until s ~= "pending" or os.clock()-started > 20
local matched={}
if p then
    assert(s=="ready" and e==nil and type(coverage)=="table" and next(coverage)~=nil)
    for index,tall in pairs(coverage) do
        assert(math.type(index)=="integer" and index>=0 and type(tall)=="boolean")
        matched[#matched+1]=index.."="..(tall and "1" or "0")
    end
    -- A caller may discard or mutate the returned table after reading it.
    local first=next(coverage)
    coverage[first]=nil
    local cached,again,reason,copy=api.request_direct(part..".mesh",part..".mdf2",arg[3])
    assert(cached==p and again==s and reason==nil and copy[first]~=nil)
    local ok,state,why=api.ready_material(p)
    assert(not ok and state=="unavailable" and why:find("unsupported Rise"))
else
    assert(s=="unavailable" and type(e)=="string" and coverage==nil)
end
local ok,state,why=api.ready_material("player/mod/f/pl265/f_body265.mdf2")
assert(not ok and state=="unavailable" and why:find("private MDF"))
local rejected,status=api.request_direct("../else.mesh",part..".mdf2","")
assert(not rejected and status=="unavailable")
print(s,p or "-",e or "-",#matched>0 and table.concat(matched,",") or "-")
''',encoding="utf8")
    def request(part):
        proc = subprocess.run([str(args.lua.resolve()),str(script),str(args.dll.resolve()),part,"generation-a"],
                              cwd=root,check=True,capture_output=True,text=True)
        status, path, error, coverage = proc.stdout.strip().split("\t")
        if status=="ready":
            result = (native/(path+".23")).read_bytes()
            actual = {int(i):value=="1" for i,value in (entry.split("=") for entry in coverage.split(","))}
            expected = {i:struct.unpack_from("<f",result,slot[3]+slot[4]-4)[0]>0
                        for i,slot in enumerate(slots(result)) if "/m1_" in slot[2]}
            assert actual==expected, (actual,expected)
        return status,path,error
    reports = []
    for part, expected in CASES:
        status, logical, why = request(part)
        assert status == "ready",why
        out = native/(logical+".23")
        data = out.read_bytes()
        assert sha(data) in out.name
        report = verify((native/(part+".mdf2.23")).read_bytes(),data,part)
        assert len(report["extended"]) == expected
        reports.append(report)
    cache = native/"ArmorVariantManager/Rise/DirectCache"
    assert EXPECTED_V1_FOX not in logical
    moon_master = cache/("m1_"+MOON_TARGET+".mmtr.220427553")
    assert sha(moon_master.read_bytes()) == MOON_TARGET
    master = cache/("m1_"+TARGET_SHA+".mmtr.220427553")
    assert sha(master.read_bytes()) == TARGET_SHA
    master.write_bytes(b"truncated")
    out.write_bytes(b"truncated")
    assert request(part)[1] == logical and sha(master.read_bytes()) == TARGET_SHA
    assert sha(out.read_bytes()) in out.name
    # A resource whose property table has the correct length but different offsets remains original.
    mdf = native/(part+".mdf2.23")
    original = mdf.read_bytes()
    revised = bytearray(original)
    first = next(s for s in slots(revised) if s[2].lower()==STOCK)
    descriptor, = struct.unpack_from("<Q",revised,first[0]+40)
    struct.pack_into("<I",revised,descriptor+16,8)
    mdf.write_bytes(revised)
    status, new_logical, _ = request(part)
    assert status=="ready" and new_logical!=logical
    changed = verify(revised,(native/(new_logical+".23")).read_bytes(),part)
    assert len(changed["extended"])==expected-1 and first[1] not in changed["extended"]
    mdf.write_bytes(original)
    # Bind-space normalization never depends on UV0/UV1. Remove the declared
    # UV streams while preserving the actual indexed stock/MOD geometry.
    model = native/(part+".mesh.2109148288")
    raw_mesh = model.read_bytes()
    edited = bytearray(raw_mesh)
    buffer, = struct.unpack_from("<Q", edited, 80)
    elements, = struct.unpack_from("<Q", edited, buffer)
    element_count, = struct.unpack_from("<H",edited,buffer+42)
    for i in range(element_count):
        at = elements+i*8
        if struct.unpack_from("<H",edited,at)[0] in (2,3):
            struct.pack_into("<H",edited,at,0xffff)
    model.write_bytes(edited)
    assert request(part)[1]==logical
    # A horizontal mesh is direct for amber and ink; Silver uses its texture path.
    flattened = bytearray(raw_mesh)
    vb, = struct.unpack_from("<Q",flattened,buffer+8)
    streams = [struct.unpack_from("<HHI",flattened,elements+8*i) for i in range(element_count)]
    pos = next(offset for kind,stride,offset in streams if kind==0 and stride==12)
    end = min(offset for _,_,offset in streams if offset>pos)
    for i in range((end-pos)//12):
        struct.pack_into("<f",flattened,vb+pos+i*12+4,0.)
    model.write_bytes(flattened)
    status, flat_path, _ = request(part)
    assert status=="ready" and flat_path!=logical
    flat_mdf = (native/(flat_path+".23")).read_bytes()
    assert all(struct.unpack_from("<f",flat_mdf,s[3]+s[4]-4)[0]==0 for s in slots(flat_mdf) if "/m1_" in s[2])
    model.write_bytes(raw_mesh)
    # The same authored material can come from a numbered active game patch
    # instead of a loose mod. Loose overrides must always take precedence.
    rel = "natives/stm/"+part+".mdf2.23"
    archive(root/"re_chunk_000.pak", rel, revised)
    archive(root/"re_chunk_000.pak.patch_002.pak", rel, original)
    mdf.unlink()
    assert request(part)[1]==logical
    mdf.write_bytes(revised)
    assert request(part)[1]==new_logical
    mdf.write_bytes(original)
    # The two template checks are independent. An optional mod absent or
    # replaced at the source path must leave its authored slots unchanged.
    moon_file = native/(MOON+".220427553")
    real_moon = moon_file.read_bytes()
    assert sha(real_moon)==MOON_SHA
    moon_file.unlink()
    status, legacy, _ = request(part)
    assert status=="ready" and legacy!=logical
    assert len(verify(original,(native/(legacy+".23")).read_bytes(),part)["extended"])==9
    moon_file.write_bytes(real_moon+b"another mod revision")
    assert request(part)[1]==legacy
    moon_file.write_bytes(real_moon)
    assert request(part)[1]==logical
    src_master = native/(STOCK+".220427553")
    orig_master = src_master.read_bytes()
    assert sha(orig_master)==SOURCE_SHA
    src_master.write_bytes(orig_master+b"new generation")
    status, moon_only, _ = request(part)
    assert status=="ready"
    assert len(verify(original,(native/(moon_only+".23")).read_bytes(),part)["extended"])==3
    stock_part = CASES[0][0]
    status, _, reason = request(stock_part)
    assert status=="unavailable" and "effective shader differs" in reason
    src_master.write_bytes(orig_master)
    # Malformed operation, trailing compressed input, and incorrect reconstructed content.
    patch = (root/PATCH).read_bytes()
    instructions = zstd.decompress(patch[176:])
    stock_size, = struct.unpack_from("<I", patch, 88)
    def bad_operations(ops):
        header = bytearray(patch[:176])
        struct.pack_into("<I", header, 88, len(ops))
        return header + zstd.compress(ops + instructions[stock_size:])
    master.unlink()
    for bad in (patch+b"x",
                bad_operations(b"\x7f"),
                bad_operations(struct.pack("<BII",0,0xffffffff,4))):
        (root/PATCH).write_bytes(bad)
        assert request(stock_part)[0]=="unavailable" and not master.exists()
    (root/PATCH).write_bytes(patch)
    assert request(part)[0]=="ready"
    return reports


if __name__ == "__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lua", type=Path, required=True, help="Lua 5.4 interpreter")
    parser.add_argument("--dll", type=Path, required=True, help="built AVM_RiseCutout.dll")
    parser.add_argument("--temp", type=Path, required=True, help="existing directory for the isolated test game tree")
    parser.add_argument("--fixture", type=Path, required=True,
                        help="extracted game tree with f_body265 and Fox f_helm279 meshes/MDFs, PL_Default and Moon_MatCap MMTRs "
                             "under natives/STM, and both release shader deltas under reframework/autorun")
    args=parser.parse_args()
    with tempfile.TemporaryDirectory(dir=args.temp) as temp:
        print(json.dumps(run(args,Path(temp)),indent=2))
