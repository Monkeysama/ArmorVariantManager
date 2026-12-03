// Derived from ArmorVariantManager-World's AmberCrystal and DissolveCoverage shaders (MIT).
void AVMAlbedo(float3 field, float4 effect, float4 m, out float4 result) {
    result = 0;
    [branch] if (effect.x > .5 && effect.y > 0 && effect.y < 1 && m.x >= 0) {
        [branch] if (effect.x < 1.5) {
            float d = effect.y - field.x, u = field.y, h = field.z, t = effect.y;
            float px = max(fwidth(d), .0001);
            // Two ribbons peel away over different spans and meet again at the hem.
            float lobe = .5 + .5 * cos(6.8 * u + 2.8 * h - 4.6 * t + .8);
            float other = .5 + .5 * cos(7.6 * u - 2.1 * h + 3.4 * t + 1.7);
            float lead = min(7.4 * px, .086);
            float bowA = lead * .26 + .165 * lobe * lobe;
            float bowB = lead * .18 + .110 * other * other;
            float pulse = pow(saturate(.5 + .5 * cos(13.6 * u - 10.0 * t + 2.2 * h)), 9);
            float wA = min((1.0 + 1.0 * lobe + .9 * pulse) * px, .021);
            float a =
                (1 - smoothstep(max(0, wA - px * .5), wA + px * .5, abs(d - bowA))) * (.25 + .75 * lobe);
            float wB = min((.65 + .8 * other) * px, .014);
            float b =
                (1 - smoothstep(max(0, wB - px * .5), wB + px * .5, abs(d - bowB))) * (.15 + .85 * other);
            float body = (1 - smoothstep(.73, 1.0, d / lead));
            float core = (1 - smoothstep(.19, .46, d / lead));
            float between = saturate(d / max(bowA, .001));
            float veil = sin(3.141593 * between) * lobe * (.41 + .35 * lobe);
            float3 violet = float3(.47, .095, .99), silver = float3(1.0, .97, 1.0);
            float3 lightA = lerp(float3(.70, .48, 1), silver, pulse);
            float3 lightB = float3(.43, .23, .91);
            // Compose fine threads over cloth with straight alpha, preserving material at rest.
            float opacity = veil;
            float3 satin = lerp(float3(.20, .055, .48), float3(.64, .29, .91), between * between);
            float3 color = satin * veil;
            color = lerp(color, lerp(violet, silver, core), body);
            opacity = lerp(opacity, 1, body);
            color = lerp(color, lightB, b);
            opacity = lerp(opacity, 1, b);
            color = lerp(color, lightA, a);
            opacity = lerp(opacity, 1, a);
            float join = saturate(1 - abs(bowA - bowB) / max(3 * px, .006)) * pulse * max(a, b);
            color = lerp(color, silver, join);
            opacity = max(opacity, join);
            // A single traveling highlight stays on the outer silk thread. Its broad
            // reflection and short crossing ray read at different viewing distances.
            float along = (u - (-.67 + 1.31 * t + .07 * sin(5 * t))) / max(fwidth(u), .0004);
            float across = (d - bowA) / max(fwidth(d - bowA), .0003);
            float halo = .55 * exp2(-.009 * along * along - .085 * across * across);
            float flare = max(exp2(-.011 * along * along - 1.4 * across * across),
                              .90 * exp2(-1.3 * along * along - .10 * across * across));
            color = lerp(color, float3(.83, .57, 1), halo);
            opacity = lerp(opacity, 1, halo);
            color = lerp(color, silver, flare);
            opacity = lerp(opacity, 1, flare);
            float envelope = smoothstep(0, .035, t) * (1 - smoothstep(.955, 1, t));
            float alpha = opacity * envelope;
            result = float4(color / max(opacity, .001), alpha >= .004 ? alpha : 0);
        }
        else if (effect.x < 2.5) {
            float seamWidth = clamp(2.2 * fwidth(m.z), .023, .10);
            float vein =
                (1.0 - smoothstep(.18 * seamWidth, seamWidth, m.z)) * (1.0 - smoothstep(.22, .34, m.y));
            float front = 1.0 - smoothstep(.009, .06, m.x);
            float facet = .32 * (1.0 - smoothstep(.0, .13, m.x)) * (.65 + .35 * m.w);
            float alpha = max(vein, max(front, facet));
            float3 ember = float3(.81, .28, .035);
            float3 honey = float3(1.0, .62, .13);
            float3 light = float3(1.0, .91, .56);
            result = float4(lerp(lerp(ember, honey, front), light, vein), alpha >= .004 ? alpha : 0);
        }
        else {
            float phase = effect.y;
            float3 p = field;
            float distance = m.x;
            float pixel = max(fwidth(distance), .0001);

            float u = distance / clamp(17.0 * pixel, .065, .22);

            // A broken sea-green meniscus, a dark wet deposit, then a translucent wash.
            float fibre = .5 + .5 * sin(dot(p, float3(158, 43, 61)) + 1.8 * sin(p.y * 23));
            float lip = (1.0 - smoothstep(.13, .36, u)) * (.80 + .20 * fibre);
            float tide = (1.0 - smoothstep(.025, .11, abs(u - (.67 + .035 * fibre)))) * (.48 + .46 * fibre);
            float3 pigment = lerp(float3(.012, .037, .077), float3(.035, .21, .23), u);
            float3 color = lerp(pigment, float3(.32, .96, .74), lip);
            color = lerp(color, float3(.19, .67, .60), tide);
            float fade = smoothstep(0, .022, phase) * (1.0 - smoothstep(.965, 1.0, phase));
            result = float4(color, (u <= 1) ? max(1.0 - smoothstep(.45, 1.0, u), tide) * .96 * fade : 0);
        }
    }
}
