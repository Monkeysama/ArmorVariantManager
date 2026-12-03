"""Verify the live skinned Deferred draw contract in the rebuilt Rise MMTR."""
import re
from functools import lru_cache
from hashlib import sha256


SSA = r"%[\w.]+"


def semantic(text, name, semantic_index=0):
    # Pre-transform passes have both POSITION0 and POSITION1. The signature
    # entry points to a metadata list containing its semantic index.
    indices_with_lane = set(re.findall(rf"^!(\d+) = !\{{i32 {semantic_index}\}}$", text, re.M))
    rows = re.findall(r'!\{i32 (\d+), !"' + name + r'", i8 \d+, i8 \d+, !(\d+),', text)
    found = {value for value, indices in rows if indices in indices_with_lane}
    if len(found) != 1:
        raise ValueError(f"missing or ambiguous DXIL signature for {name}")
    return found.pop()


def input_values(text, name):
    signature = semantic(text, name)
    return {int(component): set(re.findall(
        rf"^\s*({SSA}) = call float @dx\.op\.loadInput\.f32\(i32 4, i32 {signature}, i32 0, i8 {component},",
        text, re.M)) for component in range(3)}


def verify_position(vertex, pixel):
    inputs = input_values(vertex, "POSITION")
    signature = semantic(vertex, "REASYVALUE")
    stores = re.findall(
        rf"@dx\.op\.storeOutput\.f32\(i32 5, i32 {signature}, i32 0, i8 (\d+), float ([^)]+)\)", vertex)
    outputs = {int(channel): value for channel, value in stores}
    for component in range(3):
        if outputs.get(component) not in inputs[component]:
            raise ValueError(f"VS varying {component} does not directly carry POSITION0.{('x', 'y', 'z')[component]}")
    if not all(input_values(pixel, "REASYVALUE").values()):
        raise ValueError("PS does not consume all three bind-position components")


def verify_material(program, pixel):
    material = next(((cb, binding) for cb, binding in zip(program.constant_buffers, program.bindings[0])
                     if cb.name == "UserMaterial" and "pixel" in binding.active_stages), None)
    if material is None:
        raise ValueError("missing UserMaterial PS binding")
    cb, binding = material
    slot = binding.bind_slots[4]
    registers = {v.name: v.byte_offset // 16 for v in cb.variables
                 if v.byte_offset % 16 == 0 and v.byte_size == 16}
    # SM 6.0 uses a range ID and a binding index. Newer targets lower CBVs
    # to a static binding followed by an annotateHandle alias.
    handles = set(re.findall(
        rf"^\s*({SSA}) = call %dx\.types\.Handle @dx\.op\.createHandle\(i32 57, i8 2, i32 \d+, i32 {slot},",
        pixel, re.M))
    handles.update(re.findall(
        rf"^\s*({SSA}) = call %dx\.types\.Handle @dx\.op\.createHandleFromBinding\(i32 217, "
        rf"%dx\.types\.ResBind \{{ i32 {slot}, i32 {slot}, i32 0, i8 2 \}}, i32 {slot},", pixel, re.M))
    for alias, original in re.findall(
            rf"^\s*({SSA}) = call %dx\.types\.Handle @dx\.op\.annotateHandle\(i32 216, %dx\.types\.Handle ({SSA}),",
            pixel, re.M):
        if original in handles:
            handles.add(alias)
    loaded = {int(register) for handle, register in re.findall(
        rf"@dx\.op\.cbufferLoadLegacy\.f32\(i32 59, %dx\.types\.Handle ({SSA}), i32 (\d+)\)", pixel)
              if handle in handles}
    for name in ("AVM_Bounds", "AVM_Effect"):
        if registers.get(name) not in loaded:
            raise ValueError(f"PS does not load UserMaterial.{name} from cb{slot}")


def verify_color(pixel, target=0):
    # A program may read the entire field solely for discard. Check the
    # actual scene-color outputs, including the Forward path used in Rise.
    varying = input_values(pixel, "REASYVALUE")
    signature = semantic(pixel, "SV_Target", target)
    stores = dict(re.findall(
        rf"@dx\.op\.storeOutput\.f32\(i32 5, i32 {signature}, i32 0, i8 (\d+), float ({SSA})\)", pixel))
    definitions = dict(re.findall(rf"^\s*({SSA}) = ([^;\n]+)", pixel, re.M))
    derivatives = {name for name, expr in definitions.items() if re.search(
        r"@dx\.op\.unary\.f32\(i32 (?:83|84),", expr)}
    for channel in ("0", "1", "2"):
        pending = [stores.get(channel)]
        ancestors = set()
        while pending:
            value = pending.pop()
            if value in definitions and value not in ancestors:
                ancestors.add(value)
                pending.extend(re.findall(SSA, definitions[value]))
        if not ancestors & derivatives or not all(ancestors & component for component in varying.values()):
            raise ValueError(f"SV_Target{target}[{channel}] does not consume bind-position xyz and the anti-aliased color band")


def protected_deferred_outputs(text):
    """Compare the native expression graph of every output except diffuse RGB."""
    definitions = dict(re.findall(rf"^\s*({SSA}) = ([^;\n]+)", text, re.M))
    stores = {(int(target), int(lane), kind): value for kind, target, lane, value in re.findall(
        r"@dx\.op\.storeOutput\.(\w+)\(i32 5, i32 (\d+), i32 0, i8 (\d+), \w+ ([^)]+)\)", text)
        if target != "1" or lane not in ("0", "1", "2")}

    @lru_cache(maxsize=None)
    def operation(value):
        if value not in definitions:
            # A phi mentions the basic blocks containing its arguments. Their
            # LLVM names are local to the regenerated program.
            if re.fullmatch(r"%\d+|%(?:reasy|avm)\.[\w.]+", value):
                value = "block"
            return value, ()
        expr = definitions[value].strip()
        expr = re.sub(r", ![\w.]+ !\d+", "", expr)
        # Shader model 6.6 annotates the entire CBV's byte size, which grows
        # when the two parameters are appended. Retain its slot, kind and all
        # actual load register/element addresses.
        expr = re.sub(r"(ResourceProperties \{ i32 13, i32 )\d+( \})", r"\g<1>size\2", expr)
        operands = re.findall(SSA, expr)
        return re.sub(SSA, "$", expr), operands

    return stores, operation


def verify_deferred_outputs(original, compiled):
    before, op_before = protected_deferred_outputs(original)
    after, op_after = protected_deferred_outputs(compiled)
    if not before or before.keys() != after.keys():
        raise ValueError("Deferred output signature outside diffuse RGB changed")
    visited = set()
    for output, root in before.items():
        pending = [(root, after[output])]
        while pending:
            lhs, rhs = pending.pop()
            if (lhs, rhs) in visited:
                continue
            visited.add((lhs, rhs))
            instr, arguments = op_before(lhs)
            rebuilt, inputs = op_after(rhs)
            if instr != rebuilt or len(arguments) != len(inputs):
                raise ValueError(f"Changed native expression for SV_Target{output[0]}[{output[1]}]: {instr} / {rebuilt}")
            pending.extend(zip(arguments, inputs))


def verify_skinned_rise(document, *, native_albedo=False, original=None):
    """Raise ValueError if a graphics target constant-folds the dissolve or loses its bindings."""
    from file_handlers.sdf.dxc import disassemble_dxil

    keys = [target.key for target in document.sdf.targets]
    if set(keys) != {"baseline", "gen2", "gen3"} or len(keys) != 3:
        raise ValueError(f"unexpected Rise shader targets {keys}")
    if original is not None:
        checked = set()
        for source, target in zip(original.sdf.targets, document.sdf.targets, strict=True):
            for before, after in zip(source.programs, target.programs, strict=True):
                if (source.key, before.name) != (target.key, after.name):
                    raise ValueError("Rebuilt program order changed")
                if "Deferred" not in before.name:
                    continue
                pair = [p.shader("pixel") for p in (before, after)]
                if not pair[0] or not pair[0].present:
                    continue
                hashes = tuple(sha256(s.payload).digest() for s in pair)
                if hashes in checked:
                    continue
                try:
                    verify_deferred_outputs(*(disassemble_dxil(s.payload) for s in pair))
                except ValueError as exc:
                    raise ValueError(f"{target.key}/{after.name}: {exc}") from exc
                checked.add(hashes)
    for target in document.sdf.targets:
        for name in ("DeferredSkinning", "ADeferredSkinning", "DeferredPreTransform", "ADeferredPreTransform",
                     "ForwardSkinningLW", "AForwardSkinningLW"):
            matches = [p for p in target.programs if p.name == name]
            if len(matches) != 1:
                raise ValueError(f"{target.key}/{name}: expected one visible material pass")
            program = matches[0]
            vertex = program.shader("vertex")
            pixel = program.shader("pixel")
            if not vertex or not vertex.present or not pixel or not pixel.present:
                raise ValueError(f"{target.key}/{name}: missing material bytecode")
            vs, ps = disassemble_dxil(vertex.payload), disassemble_dxil(pixel.payload)
            try:
                verify_position(vs, ps)
                verify_material(program, ps)
                verify_color(ps, int(native_albedo and "Deferred" in name))
            except ValueError as exc:
                raise ValueError(f"{target.key}/{name}: {exc}") from exc
