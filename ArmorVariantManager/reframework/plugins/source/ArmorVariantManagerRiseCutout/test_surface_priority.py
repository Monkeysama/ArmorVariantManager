"""Verify real foreground promotion, bounded background service and independent early/complete sets."""
import argparse
import ctypes
from pathlib import Path
import subprocess
import tempfile
import time
from ctypes import wintypes

from test_surface import mesh


PROBE=r'''
local api=assert(package.loadlib(arg[1],"luaopen_avm_rise_cutout"))()
local function ask(item,active)
    return api.request_set("player/fixture.mesh",item.name or "Left",0,item.style or "silver","",
        item.nuki,"white",item.kind or "order","same generation",0,active)
end
local anchor={name="Overlap",style="ink",kind="dye",nuki=.831}
local early={name=anchor.name,style=anchor.style,nuki=anchor.nuki}
assert(select(2,ask(anchor))=="pending")
local leading=os.clock()
while os.clock()-leading<.035 do end -- allow the worker to take the anchor under the outer disk mutex
local tasks={{label="warm1",nuki=.1},{label="warm2",nuki=.2}}
for i=1,10 do tasks[#tasks+1]={label="hot"..i,nuki=.3+i*.01} end
tasks[#tasks+1]={label="full",style="amber",kind="dye",nuki=.615}
for _,r in ipairs(tasks) do assert(select(2,ask(r,false))=="pending") end
for i=3,#tasks do assert(select(2,ask(tasks[i],true))=="pending") end
assert(select(2,ask(early,false))=="pending")
local f=assert(io.open("queued","w"));f:write("ok");f:close()
local t=os.clock()
local fastest,complete
repeat
    fastest=ask(early,false);complete=ask(anchor,false)
    assert(os.clock()-t<15)
until fastest
assert(not complete,"full colour set was already complete before the separate verified order")
local lease,bytes=api.lease_set(fastest);assert(lease and bytes>0)
local order={}
while #order<#tasks do
    for _,r in ipairs(tasks) do
        if not r.done then
            local dir,status,why=ask(r,false);assert(status~="unavailable",why)
            if dir then r.done=dir;order[#order+1]=r.label end
        end
    end
    assert(os.clock()-t<20)
end
local place={};for i,label in ipairs(order) do place[label]=i end
assert(place.hot1==1 and place.hot4==4 and place.full==5 and place.warm1==9 and place.hot10<place.warm2,
       table.concat(order,","))
complete=assert(ask(anchor))
local legacy={style="ink",kind="none",nuki=.34}
local old
repeat old=ask(legacy,true);assert(os.clock()-t<20) until old
print(fastest)
print(complete)
print(old)
print(table.concat(order,","))
'''


def work(args,root):
    directory=root/"natives/stm/player"
    directory.mkdir(parents=True)
    (directory/"fixture.mesh.2109148288").write_bytes(mesh(21061800))
    script=root/"priority.lua"
    script.write_text(PROBE,encoding="utf-8")
    # Use the worker's actual inter-process publication mutex to build an
    # unambiguous pending queue. This injects no flags into the production DLL.
    value=14695981039346656037
    for byte in str(root.resolve()).encode("utf-16-le"):
        value=((value^byte)*1099511628211)&((1<<64)-1)
    core=ctypes.WinDLL("kernel32",use_last_error=True)
    core.CreateMutexW.argtypes=(ctypes.c_void_p,wintypes.BOOL,wintypes.LPCWSTR)
    core.CreateMutexW.restype=wintypes.HANDLE
    core.CloseHandle.argtypes=(wintypes.HANDLE,)
    core.ReleaseMutex.argtypes=(wintypes.HANDLE,)
    lock=core.CreateMutexW(None,True,"Local\\AVM_Rise_CacheWriter_"+str(value))
    assert lock
    proc=None
    try:
        proc=subprocess.Popen([str(args.lua),str(script),str(args.dll)],cwd=root,text=True,
                              stdout=subprocess.PIPE,stderr=subprocess.PIPE)
        until=time.monotonic()+8
        while not (root/"queued").exists() and proc.poll() is None and time.monotonic()<until:
            time.sleep(.005)
    finally:
        assert core.ReleaseMutex(lock)
        core.CloseHandle(lock)
    out,err=proc.communicate(timeout=25)
    assert proc.returncode==0,err
    early,full,legacy,order=out.strip().splitlines()
    base=root/"natives/stm"
    assert early!=full and {p.name for p in (base/early).iterdir()}=={"files.dat","order.tex.28"}
    assert (base/early/"order.tex.28").read_bytes()==(base/full/"order.tex.28").read_bytes()
    assert len(list((base/full).glob("edge_*.tex.28")))==31
    assert len(list((base/full).glob("deposit_*.tex.28")))==31
    assert len(list((base/legacy).glob("deposit_*.tex.28")))==31
    # Simulate an installation that has only the previous release's complete
    # set. A verified first layer can be shared on NTFS without recomposition.
    early_dir=base/early
    assert early_dir.resolve().parent==(base/"ArmorVariantManager/Rise/SurfaceCache").resolve()
    for name in ("files.dat","order.tex.28"):
        (early_dir/name).unlink()
    early_dir.rmdir()
    once=root/"once.lua"
    once.write_text('''
local a=assert(package.loadlib(arg[1],"luaopen_avm_rise_cutout"))()
local p,s,e;repeat p,s,e=a.request_set("player/fixture.mesh","Overlap",0,"ink","",.831,"white","order","upgrade",0,true) until s~="pending"
assert(p,e or s);print(p)
''',encoding="utf-8")
    fast=subprocess.check_output([str(args.lua),str(once),str(args.dll)],cwd=root,text=True).strip()
    restored=base/fast/"order.tex.28"
    original=base/full/"order.tex.28"
    assert fast==early and restored.read_bytes()==original.read_bytes()
    test_link=root/"hardlink-test"
    try:
        test_link.hardlink_to(original)
    except OSError:
        pass  # A filesystem without hard links uses the verified copy instead.
    else:
        assert restored.samefile(original)
        test_link.unlink()
    print("PASS: early order before full publication, matching pixels, legacy ink and priority order "+order)


if __name__=="__main__":
    cli=argparse.ArgumentParser(description=__doc__)
    for name in ("lua","dll","temp"):
        cli.add_argument("--"+name,type=lambda p:Path(p).resolve(),required=True)
    args=cli.parse_args()
    with tempfile.TemporaryDirectory(dir=args.temp) as temp:
        work(args,Path(temp))
