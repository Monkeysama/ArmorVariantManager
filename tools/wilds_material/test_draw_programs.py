"""Run with a DXC executable and the directory containing the worker DXC runtime."""
import argparse
from pathlib import Path
import subprocess
import tempfile
import unittest

from dxil import Dxc
from draw_programs import DrawPrograms, check_pair, classify, helpers, signature

SOURCE = """
struct Out { float4 pos:SV_Position; float4 color:COLOR; };
Out VS(float3 pos:POSITION, float4 color:COLOR) {
    Out o; o.pos = float4(pos, 1); o.color = color; return o;
}
float4 DepthVS(float3 pos:POSITION):SV_Position { return float4(pos, 1); }
struct Clipped {float4 pos:SV_Position; float plane:SV_ClipDistance0;};
Clipped ClippedVS(float3 pos:POSITION) {
    Clipped o; o.pos = float4(pos,1); o.plane = pos.y; return o;
}
struct GBuffer {float4 other:SV_Target0; float4 base:SV_Target1;};
GBuffer Deferred(Out i, bool front:SV_IsFrontFace) {
    GBuffer o; o.other=i.color.yzwx;
    o.base=float4(i.color.rgb * (front ? 0.8 : 0.3), i.color.a); return o;
}
GBuffer Fixed(Out i) {
    GBuffer o; o.other=i.color; o.base=float4(0, i.color.r, 0.5, i.color.a); return o;
}
float4 Forward(Out i):SV_Target0 { return i.color; }
[earlydepthstencil] float4 Early(Out i):SV_Target0 { return i.color; }
float4 Recolored(Out i):SV_Target0 { return i.color.zyxw; }
void Cut(Out i) { clip(i.color.a-0.5); }
struct Aux {float4 normal:SV_Target0; float4 roughness:SV_Target1; float4 flags:SV_Target2;};
Aux PrePass(Out i) {
    Aux o; o.normal=i.color.wyzx; o.roughness=i.color.x; o.flags=i.color; return o;
}
"""


class LayoutTests(unittest.TestCase):
    def test_bounds(self):
        for raw in (b"", b"DXBC" + bytes(100), b"DXBC" + bytes(20) + b"\x20\0\0\0\xff\xff\xff\xff"):
            with self.assertRaises(ValueError):
                signature(raw)

    def test_match(self):
        row = ("COLOR", 0, 0, 3, 1, 7, 0)
        check_pair([row], [row])
        for index, other in ((0, "FOG"), (1, 1), (3, 1), (4, 2), (5, 15)):
            with self.assertRaises(ValueError):
                check_pair([row], [row[:index] + (other,) + row[index+1:]])


class LinkTests(unittest.TestCase):
    compiler = runtime = worker = None

    @classmethod
    def setUpClass(cls):
        if not cls.compiler:
            raise unittest.SkipTest("supply --compiler and --runtime for DXC tests")
        cls.tmp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(cls.tmp.cleanup)
        cls.work = Path(cls.tmp.name)
        cls.dx = Dxc(cls.runtime)
        cls.addClassCleanup(cls.dx.close)
        cls.libs = helpers(cls.dx, cls.compiler, cls.work)
        cls.raw = {}
        source = cls.work / "fixture.hlsl"
        source.write_text(SOURCE)
        for name in ("VS", "DepthVS", "ClippedVS", "Deferred", "Forward", "Cut", "PrePass", "Recolored", "Fixed", "Early"):
            dest = cls.work / name
            profile = "vs_6_5" if name.endswith("VS") else "ps_6_5"
            subprocess.run([cls.compiler, "-T", profile, "-E", name, "-Fo", dest, source], check=True)
            cls.raw[name] = dest.read_bytes()

        # Rise forward programs can export channels from different blocks.
        text = cls.dx.disassemble(cls.raw["Forward"])
        stores = [line for line in text.splitlines() if "call void @dx.op.storeOutput.f32" in line]
        for i, line in enumerate(stores[1:3]):
            text = text.replace(line, f"  br label %channel{i}\n\nchannel{i}:\n" + line)
        cls.raw["Split"] = cls.dx.assemble(text)

    def test_split_rgb(self):
        src = self.raw["Split"]
        text = self.dx.disassemble(src)
        self.assertGreaterEqual(text.count("  br "), 2)
        _, result = DrawPrograms(self.dx, self.libs).link(self.raw["VS"], src, "forward")
        self.assertEqual(signature(src), signature(result))
        self.assertIn("@dx.op.discard", self.dx.disassemble(result))
        self.assertEqual(self.dx.invoke(3, result), result)

    def test_early_depth_is_not_committed_before_discard(self):
        linker = DrawPrograms(self.dx, self.libs)
        ps = self.raw["Early"]
        self.assertIn("i32 0, i64 8", self.dx.disassemble(ps))
        _, linked = linker.link(self.raw["VS"], ps, "forward")
        code = self.dx.disassemble(linked)
        self.assertIn("@dx.op.discard", code)
        self.assertNotIn("i32 0, i64 8", code)
        self.assertEqual(self.dx.invoke(3, linked), linked)

    def test_draw_passes(self):
        linker = DrawPrograms(self.dx, self.libs)
        for name in ("Deferred", "Forward", "Cut"):
            vs, ps = linker.link(self.raw["VS"], self.raw[name], name.lower())
            self.assertEqual(signature(vs)[:-3], signature(self.raw["VS"]))
            self.assertEqual(signature(ps), signature(self.raw[name]))
            self.assertIn("@dx.op.discard", self.dx.disassemble(ps))
            self.assertEqual(self.dx.invoke(3, ps), ps)
        self.assertEqual(len(linker.memory), 4)
        _, shadow = linker.link(self.raw["DepthVS"], b"", "cut")
        self.assertFalse(signature(shadow))

    def test_depth_with_existing_clip_distance(self):
        linker = DrawPrograms(self.dx, self.libs)
        src = self.raw["ClippedVS"]
        vs, ps = linker.link(src, b"", "cut")
        self.assertEqual(signature(vs)[:-3], signature(src))
        self.assertIn("SV_CLIPDISTANCE", {x[0] for x in signature(vs)})
        self.assertEqual(signature(ps, b"ISG1")[1:], signature(vs)[-3:])
        self.assertEqual(self.dx.invoke(3, ps), ps)
        # Extra unused application varyings are legal on depth-only draws.
        vs, ps = linker.link(self.raw["VS"], b"", "cut")
        self.assertEqual(signature(vs)[:-3], signature(self.raw["VS"]))
        self.assertFalse(signature(ps))
        with self.assertRaisesRegex(ValueError, "unmatched pixel input"):
            linker.link(src, self.raw["Cut"], "cut")

    def test_constant_colors_and_empty_output(self):
        self.assertEqual(classify(1, self.raw["Cut"]), 0)
        self.assertEqual(classify(1, self.raw["Fixed"]), 1)
        self.assertEqual(classify(2, b""), 2)
        linker = DrawPrograms(self.dx, self.libs)
        _, linked = linker.link(self.raw["VS"], self.raw["Fixed"], "deferred")
        self.assertEqual(signature(linked), signature(self.raw["Fixed"]))
        self.assertEqual(self.dx.invoke(3, linked), linked)

    def test_clear_before_color(self):
        # Simulate the extra zero stores observed before the live RGB block.
        original = self.dx.disassemble(self.raw["Deferred"])
        stores = [line for line in original.splitlines()
                  if "call void @dx.op.storeOutput.f32(i32 5, i32 1, i32 0, i8 " in line][:3]
        self.assertEqual(len(stores), 3)
        clear = "".join(line.split(", float ")[0] + ", float 0.000000e+00)\n" for line in stores)
        raw = self.dx.assemble(original.replace(stores[0], clear + stores[0]))
        linker = DrawPrograms(self.dx, self.libs)
        _, linked = linker.link(self.raw["VS"], raw, "deferred")
        self.assertEqual(self.dx.invoke(3, linked), linked)
        self.assertEqual(signature(linked), signature(raw))
        self.assertEqual(self.dx.disassemble(linked).count(
            "call void @dx.op.storeOutput.f32(i32 5, i32 1, i32 0, i8 "), 7)
        ambiguous = original.replace(stores[0], stores[0] + "\n" + stores[0])
        with self.assertRaisesRegex(ValueError, "ambiguous color write"):
            linker.link(self.raw["VS"], self.dx.assemble(ambiguous), "deferred")

    def test_prepass_retains_all_outputs(self):
        linker = DrawPrograms(self.dx, self.libs)
        ps = self.raw["PrePass"]
        _, linked = linker.link(self.raw["VS"], ps, "prepass")
        self.assertEqual(signature(ps), signature(linked))
        self.assertIn("@dx.op.discard", self.dx.disassemble(linked))
        self.assertNotIn("%avf0", self.dx.disassemble(linked))

    def test_reject(self):
        linker = DrawPrograms(self.dx, self.libs)
        vs, ps = self.raw["VS"], self.raw["Forward"]
        linked, _ = linker.link(vs, ps, "forward")
        for args in ((vs, ps, "cut"), (vs, ps, "prepass"), (vs, ps, "deferred"), (vs, ps, "unknown"),
                     (self.raw["DepthVS"], ps, "forward"), (linked, ps, "forward"),
                     (vs, b"", "prepass"), (vs, b"", "forward"), (vs, ps[:-1], "forward")):
            with self.assertRaises(ValueError):
                linker.link(*args)

    def test_author_pixel_edit_reuses_only_vertex_stage(self):
        linker = DrawPrograms(self.dx, self.libs)
        vs1, ps1 = linker.link(self.raw["VS"], self.raw["Forward"], "forward")
        vs2, ps2 = linker.link(self.raw["VS"], self.raw["Recolored"], "forward")
        self.assertIs(vs1, vs2)
        self.assertNotEqual(ps1, ps2)
        self.assertEqual(len(linker.memory), 3)

    def test_packaged_worker(self):
        """Exercise the actual isolated process, including private DXC repair."""
        if not self.worker:
            self.skipTest("supply --worker for native parity and integrity tests")
        import shutil
        root = self.work / "native"
        job = root / "batch"
        job.mkdir(parents=True)
        rise = self.worker.name == "AVM_RiseDrawWorker.exe"
        folder = root / "Rise/bin/Draw" if rise else root
        folder.mkdir(exist_ok=True, parents=True)
        worker = folder / self.worker.name
        bundle = folder / "DxcRuntime.zst"
        shutil.copyfile(self.worker, worker)
        source = self.worker.with_name(bundle.name)
        if rise and not source.exists():
            source = self.worker.parents[3] / "Wilds/bin/Draw" / bundle.name
        packed = source.read_bytes()
        reference = DrawPrograms(self.dx, self.libs)
        roles = ("cut", "deferred", "forward", "prepass")
        cases = [
            ("VS", "Deferred", 1), ("VS", "Fixed", 1), ("VS", "Early", 2),
            ("VS", "Forward", 2), ("VS", "Recolored", 2), ("VS", "PrePass", 3),
            ("VS", "Cut", 0), ("VS", "Cut", 1), ("DepthVS", "", 0), ("ClippedVS", "", 0),
            ("VS", "", 0), ("DepthVS", "Forward", 2), ("VS", "Forward", 0),
            ("VS", "Forward", 3), ("VS", "Forward", 1), ("VS", "", 2), ("VS", "bad", 2),
        ]
        if rise:
            cases.append(("VS", "Split", 2))
        expected = []
        (job / "roles").write_bytes(bytes(c[2] for c in cases))
        for i, (vertex, pixel, role) in enumerate(cases):
            v = self.raw[vertex]
            p = self.raw.get(pixel, b"" if not pixel else b"DXBC")
            (job / f"{i}.vin").write_bytes(v)
            (job / f"{i}.pin").write_bytes(p)
            try:
                kind = classify(role, p)
                expected.append(reference.link(v, p, roles[kind]))
            except ValueError:
                expected.append(None)

        def verify():
            for ext in ("ok", "err", "vs", "ps", "reused"):
                for path in job.glob("*." + ext if ext != "reused" else ext):
                    path.unlink()
            subprocess.run([worker, job], cwd=root, timeout=15, check=True)
            for i, pair in enumerate(expected):
                with self.subTest(case=cases[i]):
                    err = job / f"{i}.err"
                    self.assertEqual(err.exists(), pair is None, err.read_text() if err.exists() else "")
                    self.assertEqual((job / f"{i}.ok").exists(), pair is not None)
                    if pair:
                        for ext, program in zip(("vs", "ps"), pair):
                            self.assertEqual((job / f"{i}.{ext}").read_bytes(), program)
            for name in ("dxcompiler.dll", "dxil.dll"):
                self.assertEqual((root / "dxc" / name).read_bytes(), (self.runtime / name).read_bytes())
            return int((job / "reused").read_text())

        bundle.write_bytes(packed[:-1] + bytes([packed[-1] ^ 1]))
        failed = subprocess.run([worker, job], cwd=root, timeout=15, capture_output=True)
        self.assertNotEqual(failed.returncode, 0)
        self.assertIn(b"unexpected private DXC bundle", failed.stderr)
        self.assertFalse((root / "dxc").exists())
        bundle.write_bytes(packed)
        self.assertEqual(verify(), 0)
        self.assertEqual(verify(), len(reference.memory))
        next(p for p in (root / "programs").rglob("*") if p.is_file()).write_bytes(b"truncated")
        (root / "dxc" / "dxil.dll").write_bytes(b"truncated")
        self.assertEqual(verify(), len(reference.memory) - 1)
        if rise:
            # A universal install has one shared bundle next to the Wilds worker.
            shared = root / "Wilds/bin/Draw"
            shared.mkdir(parents=True)
            bundle.rename(shared / bundle.name)
            (root / "dxc" / "dxil.dll").unlink()
            self.assertEqual(verify(), len(reference.memory))

    def test_cache(self):
        args = self.raw["VS"], self.raw["Forward"], "forward"
        folder = self.work / "cache"
        expected = DrawPrograms(self.dx, self.libs, folder).link(*args)
        warm = DrawPrograms(self.dx, self.libs, folder)
        self.assertEqual(warm.link(*args), expected)
        self.assertEqual(warm.cache.reused, 2)
        next(folder.iterdir()).write_bytes(b"truncated")
        repair = DrawPrograms(self.dx, self.libs, folder)
        self.assertEqual(repair.link(*args), expected)
        self.assertEqual(repair.cache.reused, 1)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--compiler", type=Path, required=True)
    parser.add_argument("--runtime", type=Path, required=True)
    parser.add_argument("--worker", type=Path)
    args = parser.parse_args()
    if args.worker:
        LinkTests.worker = args.worker.resolve()
    LinkTests.compiler, LinkTests.runtime = args.compiler.resolve(), args.runtime.resolve()
    unittest.main(argv=[__file__])
