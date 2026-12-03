// Derived from ArmorVariantManager-World's AmberCrystal and DissolveCoverage shaders (MIT).
void AVMField(float3 p, float4 box, float4 effect, out float3 field) {
    // p is already interpolated. Preserve its continuity for the anti-aliased edge.
    float3 local = clamp((p - box.xyz) * box.w, -.5, .5);
    field = local;
    [branch] if (effect.x > .5 && effect.x < 1.5) {
        float h = saturate((p.y - effect.z) * effect.w);
        float u = dot(local.xz, float2(1.32, .78)) + .11 * h;
        float bend = .145 * sin(5.6 * u + 2.4 * h - .6) + .055 * sin(9.3 * u - 3.8 * h + .5) - .14 * u;
        field = float3(saturate(h + 4 * h * (1 - h) * bend), u, h);
    }
}
