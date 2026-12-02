"""Exercise the actual Lua worker with locally owned Rise model/MDF pairs."""
import argparse
from hashlib import sha256
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile

from test_cutouts import archive
from test_direct import PATCH, STOCK, slots


HARNESS = '''
local api=assert(package.loadlib(arg[1],"luaopen_avm_rise_cutout"))()
local model,mdf,slot,mode=arg[2],arg[3],arg[4],arg[5]
local started=os.clock()
local obj,status,reason
repeat
    if mode=="direct" then obj,status,reason=api.request_direct(model,mdf,"generation")
    else obj,status,reason=api.request_geometry(model,mdf,slot,"silver",16,mode,"generation") end
until status~="pending" or os.clock()-started>15
if status~="ready" then print(status,reason or "timed out");return end
if mode=="direct" then print(status,obj);return end
assert(#obj.meshes==15 and obj.steps==16 and obj.mode=="stages" and type(obj.lease)=="userdata")
assert(obj.mdf==nil and obj.aliases==nil and obj.source_mesh_slot>=0 and obj.source_mdf_slot>=0)
local again=assert(api.request_geometry(model,mdf,slot,"silver",16,"stages","generation"))
obj.meshes[1]="changed";assert(again.meshes[1]~="changed")
local ok,phase,why=api.ready_mesh(again.meshes[1])
assert(not ok and phase=="unavailable" and why:find("unsupported Rise"))
local obsolete="ArmorVariantManager/Rise/GeometryCache/g1_"..string.rep("a",64)
assert(select(3,api.ready_mesh(obsolete..".mesh")):find("invalid private mesh"))
assert(select(3,api.ready_material(obsolete..".mdf2")):find("invalid private MDF"))
assert(select(2,api.request_geometry(again.meshes[1],mdf,slot,"silver",16,"stages"))=="unavailable")
assert(select(2,api.request_geometry(model,mdf,slot,"silver",4000,"stages"))=="unavailable")
print(status,obj.source_mesh_slot,obj.source_mdf_slot,table.unpack(again.meshes))
'''


def run(args, root):
    part = "player/mod/f/pl265/f_body265"
    native = root / "natives/STM"
    model = part + ".mesh"
    mdf = part + ".mdf2"
    harness = root / "geometry.lua"
    harness.write_text(HARNESS, encoding="utf-8")
    for rel in (Path("natives/STM") / (model + ".2109148288"), Path("natives/STM") / (mdf + ".23"),
                Path("natives/STM") / (STOCK + ".220427553"), PATCH):
        dst = root / rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(args.fixture / rel, dst)
    def request(mode, source=mdf, name="f_body265_01"):
        proc = subprocess.run([str(args.lua), str(harness), str(args.dll),model,source,name,mode],
                              cwd=root, capture_output=True, text=True, check=True)
        return proc.stdout.strip().split("\t")
    raw = native / (mdf + ".23")
    original = raw.read_bytes()
    old_names = [row[1] for row in slots(original)]
    result=request("stages")
    assert result[0]=="ready",result
    source_mesh,source_mdf=map(int,result[1:3])
    assert 0<=source_mesh<len(old_names) and old_names[source_mdf]=="f_body265_01"
    stage_paths=result[3:]
    assert len(stage_paths)==15 and len(set(stage_paths))>1
    original_mesh=(native/(model+".2109148288")).read_bytes()
    layout=struct.unpack_from("<Q",original_mesh,80)[0]
    index_start=struct.unpack_from("<Q",original_mesh,layout+16)[0]
    index_size=struct.unpack_from("<I",original_mesh,layout+36)[0]
    last=0
    for logical in stage_paths:
        mesh_data=(native/(logical+".2109148288")).read_bytes()
        assert len(mesh_data)==len(original_mesh) and sha256(mesh_data).hexdigest() in logical
        assert mesh_data[:index_start]==original_mesh[:index_start]
        end=index_start+index_size
        assert mesh_data[end:]==original_mesh[end:]
        same=sum(a==b for a,b in zip(mesh_data[index_start:end],original_mesh[index_start:end]))
        assert same>=last
        last=same
    assert not list((native/"ArmorVariantManager/Rise/StageCache").glob("*.mdf*"))
    (native/(stage_paths[0]+".2109148288")).unlink()
    (native/(stage_paths[-1]+".2109148288")).write_bytes(b"interrupted stage")
    assert request("stages")==result
    for logical in (stage_paths[0],stage_paths[-1]):
        assert sha256((native/(logical+".2109148288")).read_bytes()).hexdigest() in logical
    assert request("cumulative")[0]=="unavailable" and request("bands")[0]=="unavailable"
    assert request("stages", name="missing-slot")[0]=="unavailable"
    assert request("stages", source="ArmorVariantManager/Rise/DirectCache/d1_"+"f"*64+".mdf2")[0]=="unavailable"
    status, private = request("direct")
    assert status == "ready"
    assert request("stages", source=private) == result
    # A legacy installation has the direct MDF but no stored origin. A file
    # with the expected stem must reproduce its full original SHA before use.
    origins = list((native/"ArmorVariantManager/Rise/GeometryCache/Origins").glob("*.src"))
    assert len(origins)==1
    origins[0].unlink()
    raw.write_bytes(original+b"different source")
    status, why=request("stages", source=private)
    assert status=="unavailable" and "does not reproduce" in why and not origins[0].exists()
    raw.write_bytes(original)
    assert request("stages", source=private)==result and origins[0].is_file()
    raw.write_bytes(original + b"replacement")
    status, why=request("stages", source=private)
    assert status=="unavailable" and "changed" in why
    raw.unlink()
    archive(root/"re_chunk_000.pak", "natives/stm/"+mdf+".23", b"broken base")
    archive(root/"re_chunk_000.pak.patch_002.pak", "natives/stm/"+mdf+".23", original)
    assert request("stages", source=private)==result and request("stages")==result
    # Two independent loadlib modules in one process (as for a development
    # hot reload), plus opening the first module again in a new Lua table.
    twin=root/"worker_two.dll"
    shutil.copyfile(args.dll,twin)
    script=root/"concurrent.lua"
    script.write_text('''
local function loadworker(path) return assert(package.loadlib(path,"luaopen_avm_rise_cutout"))() end
local workers={loadworker(arg[1]),loadworker(arg[2]),loadworker(arg[1])}
local function ask(worker)
    return worker.request_geometry(arg[3]..".mesh",arg[3]..".mdf2","f_body265_01","ink",16,"stages","twin")
end
for _,worker in ipairs(workers) do ask(worker) end
collectgarbage()
local expected
for _,worker in ipairs(workers) do
    local limit=os.clock()+15
    local p,s,e
    repeat p,s,e=ask(worker) until s~="pending" or os.clock()>limit
    assert(p,e or s)
    assert(not expected or table.concat(expected.meshes)==table.concat(p.meshes))
    expected=p
end
print(expected.meshes[1],expected.meshes[15])
''',encoding="utf-8")
    calls=[subprocess.Popen([str(args.lua),str(script),str(args.dll),str(twin),part],cwd=root,
                            stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True) for _ in range(2)]
    pairs=[]
    for proc in calls:
        out, err=proc.communicate(timeout=25)
        assert proc.returncode==0,err
        pairs.append(out.strip().split("\t"))
    assert pairs[0]==pairs[1] and len(pairs[0])==2
    assert not list((native/"ArmorVariantManager").rglob("*.tmp"))
    cache=native/"ArmorVariantManager/Rise/StageCache"
    pinned=cache/("g2_"+"f"*64+".mesh.2109148288")
    with pinned.open("wb") as writer:
        # A sparse file exercises the accounting limit without generating
        # a gigabyte of fixture data. Its live handle prevents eviction.
        writer.truncate(1<<30)
    with pinned.open("rb"):
        status, why=request("stages")
        assert status=="unavailable" and "held by active" in why
    assert request("stages")==result and not pinned.exists()
    # The game can mount a PAK garment at a path whose loose model is a
    # microscopic dummy. Use a real Rise placeholder, including its bones.
    logical_model="natives/stm/"+model+".2109148288"
    packed_model=root/"re_chunk_000.pak.patch_001.pak"
    archive(packed_model, logical_model, original_mesh)
    dummy_path=Path("natives/STM/player/mod/f/pl279/f_leg279.mesh.2109148288")
    dummy=bytearray((args.fixture/dummy_path).read_bytes())
    assert struct.unpack_from("<I",dummy,4)[0]==21041600
    loose_model=native/(model+".2109148288")
    loose_model.write_bytes(dummy)
    assert request("stages")==result
    assert request("stages",name="missing-slot")[0]=="unavailable"
    replacement=original_mesh.replace(b"f_body265_01\0",b"X_body265_01\0")
    assert replacement!=original_mesh
    archive(packed_model,logical_model,replacement)
    assert request("stages")[0]=="unavailable"
    archive(packed_model,logical_model,original_mesh)
    # Same dummy material name and header but a visibly sized triangle:
    # a real loose mod stays authoritative over a valid stock archive.
    vertex_header=struct.unpack_from("<Q",dummy,80)[0]
    vertex_buffer=struct.unpack_from("<Q",dummy,vertex_header+8)[0]
    struct.pack_into("<f",dummy,vertex_buffer,1.0)
    loose_model.write_bytes(dummy)
    assert request("stages")[0]=="unavailable"
    print("PASS: 15 equal-layout monotonic stages, active source MDF, corruption/partial repair, "
          "path ownership, active patch precedence, verified dummy overlay, strict orphan migration and concurrent Lua workers")


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    for field in ("lua","dll","fixture","temp"):
        cli.add_argument("--"+field, type=lambda p: Path(p).resolve(), required=True)
    opts = cli.parse_args()
    with tempfile.TemporaryDirectory(dir=opts.temp) as directory:
        run(opts, Path(directory))
