"""Check material-space mapping, UV overlap and atomic repair using the shipping Lua module."""
import argparse
import math
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile
from test_cutouts import archive


def mesh(version):
    # Two independent material draws use the same square UVs with different
    # bind-space orientations. The third draw repeats A's UVs on a second,
    # physically smaller disconnected copy, as on symmetrical ornaments.
    uv = [(0, 0), (1, 0), (1, 1), (0, 1)]
    left = [(u, v, 0.) for u, v in uv]
    right = [(.3 * v, u * (1 - .45 * v), .7 * v) for u, v in uv]
    small = [(.2 * u, .2 * v, .2) for u, v in uv]
    verts = left + right + left + small
    size = 2048
    b = bytearray(size)
    def put(offset, fmt, *v):
        struct.pack_into("<" + fmt, b, offset, *v)
    put(0, "4I", 0x4853454d, version, size, 0)
    put(18, "H", 3)
    for pos, ptr in [(24, 128), (80, 512), (96, 640), (120, 656)]:
        put(pos, "Q", ptr)
    put(128, "4B", 1, 3, 1, 0)
    put(128 + 64, "Q", 224)
    put(224, "B", 1)
    put(240, "Q", 256)
    put(257, "B", 3)
    for s, (count, first, base) in enumerate([(6, 0, 0), (6, 6, 4), (12, 12, 8)]):
        put(272 + s*24, "B3x3I", s, count, first, base)
    vb, ib, elems = 1024, 1536, 592
    put(512, "3Q", elems, vb, ib)
    put(544, "IIHH", len(verts)*16, 48, 2, 2)
    put(elems, "HHIHHI", 0, 12, 0, 2, 4, len(verts)*12)
    put(640, "3H", 0, 1, 2)
    put(656, "3Q", 704, 712, 720)
    for pos, name in ((704,b"Left"),(712,b"Right"),(720,b"Overlap")):
        b[pos:pos+len(name)] = name
    for i, xyz in enumerate(verts):
        put(vb + 12*i, "fff", *xyz)
        put(vb + 12*len(verts) + 4*i, "ee", *uv[i % 4])
    face = [0, 1, 2, 0, 2, 3]
    put(ib, "24H", *(face*3 + [i+4 for i in face]))
    return b


def rank(file, u, v):
    data = file.read_bytes()
    w,h=struct.unpack_from("<HH",data,8)
    off,pitch,_=struct.unpack_from("<QII",data,40)
    x,y=int(u*w),int(v*h)
    return data[off+y*pitch+x],(x+.5)/w,(y+.5)/h


def order(x, z, h):
    u=1.32*x+.78*z+.11*h
    bend=.145*math.sin(5.6*u+2.4*h-.6)+.055*math.sin(9.3*u-3.8*h+.5)-.14*u
    threshold=min(1,max(0,h+4*h*(1-h)*bend))
    return 1+round(253*(1-threshold))


def right_order(u, v):
    # World computes the nonlinear field at each of the three original
    # vertices, then interpolates the signed distance within the triangle.
    hv = [0., 1., .55, 0.]
    corners = [(0,0), (1,0), (1,1), (0,1)]
    def quant(x):
        return math.floor(1023 * (x + .5) + .5) / 1023 - .5
    rank = [order(quant(.3 * (y - .5)), quant(.7 * (y - .5)), h) for (_, y), h in zip(corners, hv)]
    if u >= v:
        return rank[0]*(1-u)+rank[1]*(u-v)+rank[2]*v
    return rank[0]*(1-v)+rank[2]*u+rank[3]*(v-u)


def test(lua, dll, root):
    local = root/"surface.dll"
    shutil.copyfile(dll,local)
    model = root/"natives/stm/player/fixture.mesh.2109148288"
    model.parent.mkdir(parents=True)
    probe=root/"run.lua"
    probe.write_text("""
local api=assert(package.loadlib(arg[2],"luaopen_avm_rise_cutout"))()
local outside,state,why=api.ready_texture("ArmorVariantManager/Rise/SurfaceCache/s2_e/../order.tex")
assert(outside==false and state=="unavailable" and why:find("outside",1,true))
local supported,state,why=api.ready_texture("ArmorVariantManager/Rise/SurfaceCache/s2_e/edge_31.tex")
assert(supported==false and state=="unavailable" and why:find("unsupported",1,true))
for _,n in ipairs({"Left","Right","Overlap"}) do
    local start=os.clock()
    local dir,status,err
    repeat
        dir,status,err=api.request_set("player/fixture.mesh",n,0,"silver","",.5,"white","dye",arg[1],0)
        assert(os.clock()-start<15)
    until status~="pending"
    assert(dir,err)
    local lease,bytes=api.lease_set(dir)
    assert(lease and math.type(bytes)=="integer")
    api.release_set(lease)
    print(dir.." "..bytes)
end
""",encoding="utf-8")
    def build(tag):
        result=subprocess.run([str(lua),"run.lua",tag,str(local.resolve())],cwd=root,text=True,capture_output=True)
        assert result.returncode==0,result.stderr
        paths=[]
        for row in result.stdout.splitlines():
            name,amount=row.split()
            path=root/"natives/stm"/name
            assert int(amount)==sum(f.stat().st_size for f in path.glob("*.tex.28"))
            paths.append(path)
        return paths
    for version in (21061800,21091000):
        model.write_bytes(mesh(version))
        sets=build("first holder")
        for path in sets:
            assert len(list(path.glob("edge_*.tex.28")))==31
            assert (path/"order.tex.28").is_file() and (path/"files.dat").is_file()
        for at in ((.15,.25),(.75,.4),(.35,.65),(.8,.85)):
            left,u,v=rank(sets[0]/"order.tex.28",*at)
            right,_,_=rank(sets[1]/"order.tex.28",*at)
            shared,_,_=rank(sets[2]/"order.tex.28",*at)
            assert abs(left-(1+253*(1-v)))<=1
            assert abs(right-right_order(u,v))<=1
            # The larger connected chart remains intact, including the
            # material's half-depth offset. Averaging either copy fails this.
            assert abs(shared-left)<=1
        damaged=sets[0]/"edge_16.tex.28"
        clean=damaged.read_bytes()
        damaged.write_bytes(clean[:-4]+b"oops")
        (sets[1]/"edge_07.tex.28").unlink()
        assert build("different holder")==sets
        assert damaged.read_bytes()==clean and (sets[1]/"edge_07.tex.28").exists()

    # An appearance mount can supply a stock draw while the loose file at
    # that logical path still contains a microscopic single-material dummy.
    model_in_pak = mesh(21061800)
    archive(root/"re_chunk_000.pak","natives/stm/player/fixture.mesh.2109148288",model_in_pak)
    dummy = mesh(21041600)
    dummy[129] = dummy[257] = 1
    dummy[704:710] = b"dummy\0"
    for i in range(4):
        struct.pack_into("<3f",dummy,1024+12*i,1e-5*(i%2),1e-5*(i//2),0.)
    model.write_bytes(dummy)
    assert len(build("pinned stock over dummy")) == 3
    # A real garment may simply be called "dummy". It must retain precedence.
    struct.pack_into("<f",dummy,1024,1.)
    model.write_bytes(dummy)
    result=subprocess.run([str(lua),"run.lua","normal loose mesh",str(local.resolve())],cwd=root,text=True,capture_output=True)
    assert result.returncode!=0 and "unsupported Rise mesh version" in result.stderr


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    for arg in ("lua","dll","temp"):
        parser.add_argument("--"+arg,type=Path,required=True)
    args=parser.parse_args()
    with tempfile.TemporaryDirectory(dir=args.temp) as temp:
        test(args.lua.resolve(),args.dll.resolve(),Path(temp))
    print("PASS: stock and mod mesh layouts, oriented 3D fields, shared UV island priority, full set repair and leases")
