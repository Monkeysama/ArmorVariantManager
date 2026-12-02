"""Compile a supported Rise master variant and encode its verified binary delta."""
import argparse
import copy
from contextlib import contextmanager
import dataclasses
import hashlib
import json
import os
from pathlib import Path
import re
import sys

HERE = Path(__file__).resolve().parent
SOURCE_DIGESTS = {
    "PL_Default": "a3f1d8541ee795f3183b860e0ec2c90a7dd56c16667f7249b35f0efc64df95cc",
    "Moon_MatCap": "fd29f4c9550af0384c6e4db54f241ee5958c59ba835c8da7fd5486bb262c2a03",
}


@contextmanager
def source_value_names(template):
    if template != "Moon_MatCap":
        yield
        return
    # Moon was itself compiled with REasy. Its existing SSA local names would
    # collide with the new splice's equally named temporaries in the color PS.
    # Rename the original locals and every use before merging unmodified code.
    from file_handlers.mmtr.profiles.re_engine_dxil_authoring import ReEngineDxilSemanticIr
    original = ReEngineDxilSemanticIr.to_assembly

    def independent_names(ir):
        return original(ir).replace("%reasy.surface.", "%avm.author.surface.")

    ReEngineDxilSemanticIr.to_assembly = independent_names
    try:
        yield
    finally:
        ReEngineDxilSemanticIr.to_assembly = original


def configure_compiler(args):
    source, runtime = args.reasy_source.resolve(), args.runtime_dir.resolve()
    libs = args.python_libs.resolve() if args.python_libs else runtime
    dxc = runtime / "dxcompiler.dll"
    if not dxc.is_file():
        raise FileNotFoundError(dxc)
    os.environ["REASY_DXCOMPILER_PATH"] = str(dxc)
    sys.path[:0] = list(map(str, (source, runtime, libs, HERE)))
    sys._MEIPASS = str(source)
    directories = {runtime, runtime / "PySide6", runtime / "shiboken6", libs / "PySide6", libs / "shiboken6"}
    return [os.add_dll_directory(str(path)) for path in directories if path.is_dir()]


def shader_body(filename):
    source = (HERE / filename).read_text(encoding="utf-8")
    body = source[source.index("{") + 1:source.rindex("}")]
    # REasy limits each code node's text size. Keep whitespace between HLSL
    # tokens which would otherwise form a different name or operator.
    body = re.sub(r"//[^\n]*", "", body)
    body = re.sub(r"\s+", " ", body).strip()
    return re.sub(r"\s*([,;{}()=<>*/])\s*", r"\1", body)


def add_effect(project):
    graph = project["graph"]
    surface = next(n["id"] for n in graph["nodes"] if n["kind"] == "material_surface")

    def node(node_id, kind, **properties):
        graph["nodes"].append(dict(id=node_id, kind=kind, position=[0, 0], properties=properties))

    def wire(start, end):
        graph["links"].append(dict(source=list(start), target=list(end)))

    def code(name, inputs, output, body):
        node(name, "code", inputs=[dict(name=n, type=t) for n, t in inputs],
             outputs=[dict(name=output[0], type=output[1])], body=body)

    for name in ("AVM_Bounds", "AVM_Effect"):
        project["parameters"].append(dict(id="p" + name, name=name, type="float4", default=[0] * 4,
            role="custom", group="AVM", minimum=None, maximum=None, source_name="", source_byte_offset=None))
        node(name, "material_parameter", parameter_id="p" + name, name=name, value_type="float4")

    node("avm_pos", "re_engine_surface_data", datum="attribute:POSITION0.xyz", label="Bind position", value_type="float3")
    # Rise's worn vertex programs have no UserMaterial cbuffer. Only the raw
    # attribute crosses this stage. Reading an MDF parameter here yields zero.
    node("avm_transfer", "re_engine_per_vertex", value_type="float3")
    wire(("avm_pos", "value"), ("avm_transfer", "value"))
    node("avm_available", "re_engine_where_available", value_type="float3")
    node("avm_fallback", "constant", value_type="float3", value=[0, 0, 0])
    wire(("avm_transfer", "result"), ("avm_available", "value"))
    wire(("avm_fallback", "value"), ("avm_available", "otherwise"))
    code("avm_field", [("p", "float3"), ("box", "float4"), ("effect", "float4")], ("field", "float3"),
         shader_body("Field.hlsl"))
    wire(("avm_available", "result"), ("avm_field", "p"))
    wire(("AVM_Bounds", "value"), ("avm_field", "box"))
    wire(("AVM_Effect", "value"), ("avm_field", "effect"))
    code("avm_metric", [("coord", "float3"), ("effect", "float4")], ("m", "float4"), shader_body("Coverage.hlsl"))
    wire(("avm_field", "field"), ("avm_metric", "coord"))
    wire(("AVM_Effect", "value"), ("avm_metric", "effect"))
    code("avm_band", [("field", "float3"), ("effect", "float4"), ("m", "float4")], ("result", "float4"),
         shader_body("Albedo.hlsl"))
    wire(("avm_metric", "m"), ("avm_band", "m"))
    wire(("avm_field", "field"), ("avm_band", "field"))
    wire(("AVM_Effect", "value"), ("avm_band", "effect"))

    # Preserve the original material's alpha-test and shading outside surviving bands.
    node("avm_unit_light", "constant", value_type="float", values=[1.0])
    for link in list(graph["links"]):
        owner, pin = link["target"]
        if owner != surface:
            continue
        original = link["source"]
        if pin == "channel_pixel_discard_discard0_x_bool":
            code("avm_discard", [("orig", "bool"), ("metric", "float4"), ("effect", "float4")],
                 ("kill", "bool"), "kill=orig || (effect.x>.5 && (effect.y<=0 || (effect.y<1 && metric.x<0)));")
            link["source"] = ["avm_discard", "kill"]
            wire(original, ("avm_discard", "orig"))
            wire(("avm_metric", "m"), ("avm_discard", "metric"))
            wire(("AVM_Effect", "value"), ("avm_discard", "effect"))
        elif pin.startswith("channel_pixel_output_sv_target0_"):
            channel, kind = pin.split("_")[-2:]
            if channel in ("x", "y", "z", "xyz"):
                name = "mix_" + channel
                code(name, [("orig", kind), ("band", "float4"), ("gain", "float")], ("result", kind),
                     f"result=lerp(orig,band.{channel}*gain,band.w);")
                link["source"] = [name, "result"]
                wire(original, (name, "orig"))
                wire(("avm_band", "result"), (name, "band"))
                wire(("avm_unit_light", "value"), (name, "gain"))
    return surface


def coverage_graph(project, surface):
    depth = copy.deepcopy(project)
    graph = depth["graph"]
    inputs = {tuple(link["target"]): link["source"] for link in graph["links"]}
    for link in graph["links"]:
        name = link["source"][0]
        if link["target"][0] == surface and name.startswith("mix_"):
            link["source"] = inputs[name, "orig"]
    graph["nodes"] = [node for node in graph["nodes"] if not node["id"].startswith("mix_")
                      and node["id"] not in ("avm_band", "avm_unit_light")]
    kept = {node["id"] for node in graph["nodes"]}
    graph["links"] = [link for link in graph["links"] if link["source"][0] in kept and link["target"][0] in kept]
    return depth


def compile_variant(source):
    from file_handlers.mmtr.mmtr_file import MmtrFile
    from file_handlers.mmtr.material_project import MmtrMaterialProject, build_material_project, new_material_project
    from file_handlers.mmtr.material_variant import _rebuild_variant_member
    from native_albedo import native_albedo_sites
    from verify import verify_skinned_rise

    document = MmtrFile.from_path(source, game="MHRise").require_document()
    project = json.loads(new_material_project(document).to_json())
    surface = add_effect(project)
    color = MmtrMaterialProject.from_json(json.dumps(project))
    depth = MmtrMaterialProject.from_json(json.dumps(coverage_graph(project, surface)))
    print("Compiling original render passes with dissolve color and coverage", flush=True)
    with native_albedo_sites(document):
        color_build = build_material_project(color, document)
    depth_build = build_material_project(depth, document)
    selected = {}
    for build, wants_color in ((color_build, True), (depth_build, False)):
        for item in build.replacements:
            program = document.sdf.targets[item.target_index].programs[item.program_index]
            # Rise's worn armor uses ForwardSkinningLW in the training area.
            # Deferred paths still provide albedo for the corresponding draws.
            visible_color = "Deferred" in program.name or "Forward" in program.name
            if visible_color == wants_color:
                key = (item.target_index, item.program_index, item.stage)
                if key in selected and selected[key] != item:
                    raise ValueError(f"Conflicting shader stages for {key}")
                selected[key] = item
    merged = dataclasses.replace(color_build, replacements=tuple(selected.values()))
    payload, rebuilt = _rebuild_variant_member(document, merged, color, "world.mmtr.220427553")
    verify_skinned_rise(rebuilt, native_albedo=True, original=document)
    return payload


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("master", type=Path, help="Locally extracted original .mmtr.220427553")
    parser.add_argument("output", type=Path, help="Destination .avmdelta")
    parser.add_argument("--reasy-source", required=True, type=Path)
    parser.add_argument("--runtime-dir", required=True, type=Path)
    parser.add_argument("--python-libs", type=Path, help="PySide6 and shiboken6 package root if separate")
    parser.add_argument("--template", choices=SOURCE_DIGESTS, default="PL_Default")
    args = parser.parse_args()
    dll_handles = configure_compiler(args)
    from delta import encode, decode

    source = args.master.read_bytes()
    if hashlib.sha256(source).hexdigest() != SOURCE_DIGESTS[args.template]:
        raise ValueError("Source master does not match the selected template revision")
    with source_value_names(args.template):
        payload = compile_variant(args.master)
    patch, _ = encode(source, payload)
    if decode(source, patch) != payload:
        raise ValueError("Compiled master does not match the delta round trip")
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_bytes(patch)
    print(f"{args.output}: {len(patch):,} bytes; rebuilt SHA256 {hashlib.sha256(payload).hexdigest()}")
    for handle in dll_handles:
        handle.close()


if __name__ == "__main__":
    main()
