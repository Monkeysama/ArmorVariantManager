// Additional varyings supplied by a derived draw pipeline. The original PSO
// handles full coverage. A depth-only draw may have no source pixel shader.
#include "Field.hlsl"
#include "Coverage.hlsl"
#include "Albedo.hlsl"

#ifdef SHADOW
void main(float4 position : SV_Position, float4 local : AVMLOCAL,
          nointerpolation float4 box : AVMBOX, nointerpolation float4 effect : AVMEFFECT)
#else
float4 main(float4 local : AVMLOCAL, nointerpolation float4 box : AVMBOX,
            nointerpolation float4 effect : AVMEFFECT) : SV_Target0
#endif
{
    float3 coord;
    float4 coverage, edge;
    AVMField(local.xyz, box, effect, coord);
    AVMCoverage(coord, effect, coverage);
#ifdef CUT
    return float4(effect.y <= 0 || (effect.y < 1 && coverage.x < 0), 0, 0, 0);
#else
#ifndef SHADOW
    AVMAlbedo(coord, effect, coverage, edge);
#endif
    clip(effect.y <= 0 ? -1 : effect.y >= 1 ? 1 : coverage.x);
#ifndef SHADOW
    return edge;
#endif
#endif
}
