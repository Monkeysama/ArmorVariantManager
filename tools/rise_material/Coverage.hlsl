// Derived from ArmorVariantManager-World's AmberCrystal and DissolveCoverage shaders (MIT).
void AVMCoverage(float3 coord, float4 effect, out float4 m) {
    float phase = effect.y;
    m = float4(phase - coord.x, 0, 0, 0);
    [branch] if (effect.x > 1.5 && phase > 0 && phase < 1) {
        [branch] if (effect.x < 2.5) {
            float3 local = coord;
            // Anisotropic cells have longer facets along the cloth. Both the sites
            // and the activation order are stationary when the transition reverses.
            float3 q = float3(local.x + 0.23 * local.y, local.y - 0.15 * local.x, local.z);
            float3 grid = q * float3(9.0, 6.2, 7.6);
            int3 base = (int3)floor(grid);
            float first = 100.0, second = 100.0;
            float3 closest = 0, neighbor = 0;
            float tint = 0;
            [loop] for (int z = -1; z <= 1; ++z)[loop] for (int y = -1; y <= 1; ++y)[loop] for (int x = -1;
                                                                                                x <= 1; ++x) {
                int3 cell = base + int3(x, y, z);

                uint bitPattern =
                    (uint)cell.x * 1597334677u ^ (uint)cell.y * 3812015801u ^ (uint)cell.z * 958282793u;
                bitPattern ^= bitPattern >> 16;
                bitPattern *= 2246822519u;
                bitPattern ^= bitPattern >> 13;
                float3 jitter =
                    float3(bitPattern & 1023u, (bitPattern >> 10) & 1023u, (bitPattern >> 20) & 1023u) /
                    1023.0;

                float3 site = (float3)cell + 0.22 + 0.56 * jitter;
                float3 offset = grid - site;
                float d = dot(offset, offset);
                if (d < first) {
                    second = first;
                    neighbor = closest;
                    first = d;
                    closest = site;
                    tint = jitter.x;
                } else if (d < second) {
                    second = d;
                    neighbor = site;
                }
            }
            float seam = (second - first) / max(2.0 * length(neighbor - closest), 0.001);
            float3 center = closest / float3(9.0, 6.2, 7.6);
            float order = saturate(0.5 + dot(center, float3(0.64, 0.87, 0.33)) + (tint - 0.5) * 0.085);
            float start = order * 0.72;
            float age = phase - start;
            float inward = saturate(seam / 0.42);
            m = float4(age - .245 * inward, age, seam, tint);
        }
        else {
            float3 p = coord;
            float3 q = p + float3(.38, -.21, .19);
            q += .075 * sin(q.yzx * 13.0 + q.zxy * 4.1 + float3(.1, 2.3, 4.7));
            float3 wet = cos(q * float3(17.8, 14.5, 16.4) + q.yzx * 4.2);
            float droplets = .5 - dot(wet, float3(.23, .18, .09));
            float grain = sin(dot(q, float3(142, 37, 53)) + 2.2 * sin(q.y * 20));
            float inkLevel = (droplets - .5) * 1.23 + .5 + dot(p, float3(.14, .23, -.12)) + .018 * grain;
            // Soft tails preserve the order of the first and last droplets instead of
            // clipping an entire patch to one activation time.
            if (inkLevel < .14)
                inkLevel = .14 * exp((inkLevel - .14) / .14);
            else if (inkLevel > .86)
                inkLevel = 1 - .14 * exp((.86 - inkLevel) / .14);
            m = float4(phase - inkLevel, 0, 0, 0);
        }
    }
}
