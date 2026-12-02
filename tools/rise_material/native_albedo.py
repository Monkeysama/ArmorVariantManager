"""Route dissolve pigments to the Rise material's diffuse color on the two supported masters."""
from contextlib import contextmanager
from dataclasses import replace
from hashlib import sha256
import re
from types import SimpleNamespace

SSA = r"%[\w.]+"
OPERAND = re.compile(SSA)
ASSIGNMENT = re.compile(rf"\s*({SSA}) = (.*?)(?:\s+;.*)?$")
SATURATE = re.compile(rf"@dx\.op\.unary\.f32\(i32 7, float ({SSA})\)")
STORE_SCENE_RGB = re.compile(r"storeOutput.f32\(i32 5, i32 0, i32 0, i8 ([0-2]),")
STORE_DIFFUSE_RGB = re.compile(rf"storeOutput.f32\(i32 5, i32 1, i32 0, i8 ([0-2]), float ({SSA})\)")


def forward_diffuse(lines, environment_slot):
    """Locate the native RGB triple after the material-environment multiplier, ahead of lighting."""
    # Both stock and Moon use EnvironmentInfo.userGlobalParams[16] (byte offset
    # 320, CB register 20). Its xyz is dotted with the normal. W weights the
    # saturated dot, then the shader adds 1 and multiplies each albedo channel.
    # Match the data flow because SSA numbering varies by pass and shader model.
    legacy = f"i32 57, i8 2, i32 \\d+, i32 {environment_slot},"
    descriptor = f"i32 {environment_slot}, i32 {environment_slot}, i32 0, i8 2"
    modern = f"i32 217, %dx.types.ResBind {{ {descriptor} }}, i32 {environment_slot},"
    handles, environment = set(), set()
    components, dots, saturated, weights, factors = {}, set(), {}, set(), set()
    colors = {}
    for index, line in enumerate(lines):
        definition = ASSIGNMENT.match(line)
        if not definition:
            continue
        name, expr = definition.groups()
        if ("@dx.op.createHandle(" in expr and re.search(legacy, expr)) or modern in expr:
            handles.add(name)
        alias = re.search(rf"annotateHandle\(i32 216, %dx\.types\.Handle ({SSA}),", expr)
        if alias and alias[1] in handles:
            handles.add(name)
        cb = re.search(rf"cbufferLoadLegacy.f32\(i32 59, %dx.types.Handle ({SSA}), i32 20\)", expr)
        if cb and cb[1] in handles:
            environment.add(name)
        component = re.fullmatch(rf"extractvalue %dx.types.CBufRet.f32 ({SSA}), ([0-3])", expr)
        if component and component[1] in environment:
            components[name] = int(component[2])
        if "@dx.op.dot3.f32" in expr:
            operands = re.findall(rf"float ({SSA})", expr)
            if [components[v] for v in operands if v in components] == [0, 1, 2]:
                dots.add(name)
        sat = SATURATE.search(expr)
        if sat:
            saturated[name] = sat[1]
        if expr.startswith("fmul "):
            operands = OPERAND.findall(expr)
            if any(saturated.get(v) in dots for v in operands) and any(components.get(v) == 3 for v in operands):
                weights.add(name)
            for factor in factors.intersection(operands):
                colors.setdefault(factor, []).append((index, name))
        if expr.startswith("fadd ") and "1.000000e+00" in expr and weights.intersection(OPERAND.findall(expr)):
            factors.add(name)
    clipped = set(saturated.values())
    triples = [[(i, name) for i, name in rows if name in clipped] for rows in colors.values()]
    candidates = [rows for rows in triples if len(rows) == 3]
    if len(candidates) != 1:
        raise ValueError(f"Expected a unique three-channel Forward albedo, found {len(candidates)}")
    rows = candidates[0]
    if [i for i, _ in rows] != list(range(rows[0][0], rows[0][0] + 3)):
        raise ValueError("Native Forward albedo components are no longer defined together")
    return rows[-1][0], [name for _, name in rows]


def output_channels(site, lines):
    channels = []
    for index, _, argument in site.stores or site.roots:
        match = STORE_SCENE_RGB.search(lines[index])
        if argument != 4 or not match:
            return []
        channels.append(int(match[1]))
    return channels


def group_forward_stores(assembly, plan):
    # Moon's debug variants finish the MatCap calculation separately for
    # each channel. Delay RGB stores to the end of their common basic block
    # so the final RGB is available for measuring luminance in each edit.
    lines = assembly.splitlines(keepends=True)
    stores = [i for i, line in enumerate(lines) if STORE_SCENE_RGB.search(line)]
    if len(stores) != 3:
        raise ValueError("Expected one Forward scene output")
    first, last = stores[0], stores[-1]
    if last == first + 2:
        return assembly, plan
    other = [i for i in range(first, last + 1) if i not in stores]
    if any(re.search(r"^\s*(?:br |ret |switch |store |call void|; <label>|[\w.]+:)", lines[i]) for i in other):
        raise ValueError("Cannot group scene stores across a side effect or control-flow boundary")
    order = list(range(len(lines)))
    order[first:last + 1] = other + stores
    offsets = {old: new for new, old in enumerate(order)}

    def new_stores(records):
        return tuple((offsets[i], value, argument) for i, value, argument in records)

    adjusted = []
    for edit in plan:
        sites = tuple(replace(site, stores=new_stores(site.stores), roots=new_stores(site.roots),
                              exit=offsets.get(site.exit), read=offsets.get(site.read)) for site in edit.sites)
        adjusted.append(replace(edit, sites=sites, discards=tuple(offsets[index] for index in edit.discards)))
    return "".join(lines[index] for index in order), tuple(adjusted)


def forward_plan(plan, lines, environment_slot):
    # Forward RT0 is already lit. Use the luminance of the *original* output
    # divided by the original albedo luminance at that pixel. The World tint
    # participates in scene brightness while retaining its hue under warm
    # lights, and away from the band its original material is untouched.
    native = {}
    for edit in plan:
        for site in edit.sites:
            channels = output_channels(site, lines)
            if channels:
                for lane, value in zip(channels, site.arguments, strict=True):
                    if lane in native:
                        raise ValueError("Duplicate Forward color lane")
                    native[lane] = value
    if native.keys() != {0, 1, 2}:
        raise ValueError("Missing original Forward scene RGB")
    _, albedo = forward_diffuse(lines, environment_slot)
    rgb = tuple(native[i] for i in range(3))
    luma = "float3(.2126,.7152,.0722)"
    light = f"dot(max(AVMLit,0),{luma})/max(.04,dot(saturate(AVMBase),{luma}))"
    gain = f"(clamp({light},.055,.36)*(VAR_AVM_Effect.x<1.5?1.9:1.0))"
    result = []
    for edit in plan:
        if edit.value_type not in ("float", "float3") or "VAR_AVM_Effect.x" not in edit.expression:
            result.append(edit)
            continue
        if not all(output_channels(site, lines) for site in edit.sites):
            raise ValueError("Unexpected Forward color projection")
        # Keep the whole World RGBA as one HLSL argument. Accessing RGB and A
        # through separate expressions duplicated the Voronoi loop in DXIL.
        default = re.search(r",\s*1(?:\.0*)?f?\)$", edit.expression)
        if default is None:
            raise ValueError("Missing default gain on the World pigment blend")
        expression = edit.expression[:default.start()] + ", " + gain + ")"
        sites = tuple(replace(site, arguments=site.arguments + rgb + tuple(albedo)) for site in edit.sites)
        result.append(replace(edit, expression=expression, sites=sites,
                              taps=edit.taps + (("AVMLit", "float3"), ("AVMBase", "float3"))))
    return tuple(result)


def diffuse_plan(plan, lines, family, environment_slot):
    if family == "Forward":
        return forward_plan(plan, lines, environment_slot)
    diffuse = {}
    for index, line in enumerate(lines):
        store = STORE_DIFFUSE_RGB.search(line)
        if store:
            channel = int(store[1])
            if channel in diffuse:
                raise ValueError(f"Multiple Deferred albedo stores for channel {channel}")
            diffuse[channel] = (index, store[2])
    if set(diffuse) != {0, 1, 2}:
        raise ValueError("Missing native Deferred diffuse color in SV_Target1")
    result, changed = [], []
    for edit in plan:
        if edit.value_type not in ("float", "float3"):
            result.append(edit)
            continue
        sites = []
        for site in edit.sites:
            channels = output_channels(site, lines)
            if not channels:
                sites.append(site)
                continue
            if len(channels) != len(site.arguments) or len(edit.taps) != 1:
                raise ValueError("Unexpected color surface tap layout")
            changed.extend(channels)
            # Only replace the RGB arguments on RT1. RT0 is encoded emission,
            # RT1.a carries material flags, and RT2/RT3 have other meanings.
            values = tuple(diffuse[channel][1] for channel in channels)
            stores = tuple((diffuse[channel][0], lane, 4) for lane, channel in enumerate(channels))
            sites.append(replace(site, arguments=values, frontier=(), tail=(), roots=(), stores=stores))
        result.append(replace(edit, sites=tuple(sites)))
    if sorted(changed) != [0, 1, 2]:
        raise ValueError(f"{family} did not map all three diffuse channels exactly once: {changed}")
    return tuple(result)


@contextmanager
def native_albedo_sites(document):
    # REasy 0.7.8 exposes output pins but does not expose the original
    # prelighting diffuse as a graph pin. Set the compiled edit sites while
    # preparing the job, before any cache key or worker payload is produced.
    from file_handlers.mmtr.profiles import re_engine_dxil_authoring as dx

    families = {}
    for target in document.sdf.targets:
        for program in target.programs:
            pixel = program.shader("pixel")
            family = next((f for f in ("Forward", "Deferred") if f in program.name), None)
            if pixel and pixel.present and family:
                key = sha256(pixel.payload).hexdigest()
                if families.setdefault(key, family) != family:
                    raise ValueError("One source pixel shader serves incompatible color passes")
    original = dx._prepare_dxil_job
    visited = set()

    def prepare(ir, source, destination, **options):
        key = source.source_sha256.lower()
        plan = options.get("surface_plan", ())
        if key in families and any(e.value_type in ("float", "float3") and e.taps for e in plan):
            environment_slot = next(r.bind_point for r in source.resources if r.name == "EnvironmentInfo")
            assembly = ir.to_assembly()
            family = families[key]
            if family == "Forward":
                assembly, plan = group_forward_stores(assembly, plan)
                ir = SimpleNamespace(to_assembly=lambda: assembly)
            options["surface_plan"] = diffuse_plan(plan, assembly.splitlines(), family, environment_slot)
            visited.add(key)
        return original(ir, source, destination, **options)

    dx._prepare_dxil_job = prepare
    try:
        yield
        if visited != families.keys():
            raise ValueError(f"Skipped {len(families.keys() - visited)} source color shaders")
    finally:
        dx._prepare_dxil_job = original
