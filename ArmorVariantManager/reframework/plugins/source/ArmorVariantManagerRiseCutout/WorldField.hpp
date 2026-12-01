#pragma once
// CPU evaluation of ArmorVariantManager-World's AmberCrystal.hlsl and
// DissolveCoverage.hlsl. Copyright (c) 2026 明月别枝(moon), MIT.
// The corresponding license ships in natives/STM/ArmorVariantManager/Rise/Dissolve.
#include <algorithm>
#include <cmath>
#include <cstdint>

namespace worldfield {
struct Color { float r{}, g{}, b{}; };
struct Sample {
    float threshold{}, r{}, g{}, b{}, opacity{}, deposit{};
};
struct Prepared {
    unsigned style{};
    float threshold{}, u{}, h{}, seam{}, start{}, tint{}, fibre{};
};
inline float sat(float x) { return std::clamp(x, 0.f, 1.f); }
inline float smooth(float a, float b, float x) {
    const float v = sat((x-a)/(b-a));
    return v*v*(3.f-2.f*v);
}
inline float mix(float a, float b, float t) { return a+(b-a)*t; }
inline Color blend(Color a, Color b, float t) { return {mix(a.r,b.r,t),mix(a.g,b.g,t),mix(a.b,b.b,t)}; }
inline Color scale(Color a, float k) { return {a.r*k,a.g*k,a.b*k}; }
inline Prepared prepare(unsigned style, float x, float y, float z, float height) {
    Prepared p{};
    p.style=style;
    if (style==1) {
        p.h=sat(height);
        p.u=1.32f*x+.78f*z+.11f*p.h;
        const float bend=.145f*std::sin(5.6f*p.u+2.4f*p.h-.6f)+.055f*std::sin(9.3f*p.u-3.8f*p.h+.5f)-.14f*p.u;
        p.threshold=sat(p.h+4.f*p.h*(1.f-p.h)*bend);
    } else if (style==2) {
        const float ax=x+.38f, ay=y-.21f, az=z+.19f;
        const float qx=ax+.075f*std::sin(ay*13.f+az*4.1f+.1f);
        const float qy=ay+.075f*std::sin(az*13.f+ax*4.1f+2.3f);
        const float qz=az+.075f*std::sin(ax*13.f+ay*4.1f+4.7f);
        const float wet=.23f*std::cos(qx*17.8f+qy*4.2f)+.18f*std::cos(qy*14.5f+qz*4.2f)+.09f*std::cos(qz*16.4f+qx*4.2f);
        const float grain=std::sin(142.f*qx+37.f*qy+53.f*qz+2.2f*std::sin(20.f*qy));
        const float field=.5f-1.23f*wet+.14f*x+.23f*y-.12f*z+.018f*grain;
        p.threshold=field<.14f ? .14f*std::exp((field-.14f)/.14f)
                    : field>.86f ? 1.f-.14f*std::exp((.86f-field)/.14f) : field;
        p.fibre=.5f+.5f*std::sin(158.f*x+43.f*y+61.f*z+1.8f*std::sin(23.f*y));
    } else {
        const float gx=(x+.23f*y)*9.f, gy=(y-.15f*x)*6.2f, gz=z*7.6f;
        const int bx=static_cast<int>(std::floor(gx)), by=static_cast<int>(std::floor(gy)), bz=static_cast<int>(std::floor(gz));
        float first=100.f, second=100.f, cx=0,cy=0,cz=0,nx=0,ny=0,nz=0;
        for (int dz=-1; dz<=1; ++dz) for (int dy=-1; dy<=1; ++dy) for (int dx=-1; dx<=1; ++dx) {
            const int ix=bx+dx, iy=by+dy, iz=bz+dz;
            std::uint32_t bits=std::uint32_t(ix)*1597334677u ^ std::uint32_t(iy)*3812015801u ^ std::uint32_t(iz)*958282793u;
            bits^=bits>>16; bits*=2246822519u; bits^=bits>>13;
            const float tint=float(bits&1023u)/1023.f;
            const float sx=float(ix)+.22f+.56f*tint, sy=float(iy)+.22f+.56f*(float((bits>>10)&1023u)/1023.f);
            const float sz=float(iz)+.22f+.56f*(float((bits>>20)&1023u)/1023.f);
            const float a=gx-sx,b=gy-sy,c=gz-sz,dist=a*a+b*b+c*c;
            if (dist<first) {
                second=first; nx=cx; ny=cy; nz=cz; first=dist; cx=sx; cy=sy; cz=sz; p.tint=tint;
            } else if (dist<second) {
                second=dist; nx=sx; ny=sy; nz=sz;
            }
        }
        const float a=nx-cx,b=ny-cy,c=nz-cz;
        p.seam=(second-first)/std::max(2.f*std::sqrt(a*a+b*b+c*c),.001f);
        p.start=.72f*sat(.5f+.64f*cx/9.f+.87f*cy/6.2f+.33f*cz/7.6f+(p.tint-.5f)*.085f);
        p.threshold=p.start+.245f*sat(p.seam/.42f);
    }
    return p;
}

// pixel is fwidth(seam) for crystal and fwidth(threshold) for silk and ink.
// When available, pass the actual object-projected derivatives of u and d-bowA.
inline Sample sample(const Prepared& p, float t, float pixel, float pixelU=0, float pixelBow=0) {
    Sample s{};
    s.threshold=p.threshold;
    const float d=t-p.threshold;
    if (t<=0 || t>=1 || d<0) return s;
    const float px=std::max(pixel,.0001f);
    Color color{};
    if (p.style==1) {
        const float u=p.u,h=p.h;
        const float lobe=.5f+.5f*std::cos(6.8f*u+2.8f*h-4.6f*t+.8f);
        const float other=.5f+.5f*std::cos(7.6f*u-2.1f*h+3.4f*t+1.7f);
        const float lead=std::min(7.4f*px,.086f);
        const float bowA=lead*.26f+.165f*lobe*lobe,bowB=lead*.18f+.110f*other*other;
        const float pulse=std::pow(sat(.5f+.5f*std::cos(13.6f*u-10.f*t+2.2f*h)),9.f);
        const auto stripe=[&](float center,float width) {
            return 1.f-smooth(std::max(0.f,width-px*.5f),width+px*.5f,std::abs(d-center));
        };
        const float a=stripe(bowA,std::min((1.f+lobe+.9f*pulse)*px,.021f))*(.25f+.75f*lobe);
        const float b=stripe(bowB,std::min((.65f+.8f*other)*px,.014f))*(.15f+.85f*other);
        const float body=1.f-smooth(.73f,1.f,d/lead),core=1.f-smooth(.19f,.46f,d/lead);
        const float between=sat(d/std::max(bowA,.001f));
        float opacity=std::sin(3.141593f*between)*lobe*(.41f+.35f*lobe);
        constexpr Color white{1.f,.97f,1.f};
        color=scale(blend({.20f,.055f,.48f},{.64f,.29f,.91f},between*between),opacity);
        color=blend(color,blend({.47f,.095f,.99f},white,core),body); opacity=mix(opacity,1.f,body);
        color=blend(color,{.43f,.23f,.91f},b); opacity=mix(opacity,1.f,b);
        color=blend(color,blend({.70f,.48f,1.f},white,pulse),a); opacity=mix(opacity,1.f,a);
        const float join=sat(1.f-std::abs(bowA-bowB)/std::max(3.f*px,.006f))*pulse*std::max(a,b);
        color=blend(color,white,join); opacity=std::max(opacity,join);
        const float along=(u-(-.67f+1.31f*t+.07f*std::sin(5.f*t)))/std::max(pixelU>0?pixelU:px,.0004f);
        const float across=(d-bowA)/std::max(pixelBow>0?pixelBow:px,.0003f);
        const float aa=along*along,cc=across*across;
        const float halo=.55f*std::exp2(-.009f*aa-.085f*cc);
        const float flare=std::max(std::exp2(-.011f*aa-1.4f*cc),.90f*std::exp2(-1.3f*aa-.10f*cc));
        color=blend(color,{.83f,.57f,1.f},halo); opacity=mix(opacity,1.f,halo);
        color=blend(color,white,flare); opacity=mix(opacity,1.f,flare);
        color=scale(color,1.f/std::max(opacity,.001f));
        s.opacity=opacity*smooth(0,.035f,t)*(1.f-smooth(.955f,1.f,t));
    } else if (p.style==2) {
        const float width=std::clamp(17.f*px,.065f,.22f);
        if (d>width) return s;
        const float u=d/width;
        const float lip=(1.f-smooth(.13f,.36f,u))*(.80f+.20f*p.fibre);
        const float tide=(1.f-smooth(.025f,.11f,std::abs(u-(.67f+.035f*p.fibre))))*(.48f+.46f*p.fibre);
        color=blend(blend(blend({.012f,.037f,.077f},{.035f,.21f,.23f},u),{.32f,.96f,.74f},lip),{.19f,.67f,.60f},tide);
        s.opacity=std::max(1.f-smooth(.45f,1.f,u),tide)*.96f*smooth(0,.022f,t)*(1.f-smooth(.965f,1.f,t));
        s.deposit=s.opacity*(1.f-lip)*(1.f-tide);
    } else {
        const float width=std::clamp(2.2f*px,.023f,.10f);
        const float vein=(1.f-smooth(.18f*width,width,p.seam))*(1.f-smooth(.22f,.34f,t-p.start));
        const float front=1.f-smooth(.009f,.06f,d);
        const float facet=.32f*(1.f-smooth(0,.13f,d))*(.65f+.35f*p.tint);
        s.opacity=std::max(vein,std::max(front,facet));
        color=blend(blend({.81f,.28f,.035f},{1.f,.62f,.13f},front),{1.f,.91f,.56f},vein);
    }
    if (s.opacity < .004f) { s.opacity=0; s.deposit=0; return s; }
    s.r=color.r; s.g=color.g; s.b=color.b;
    return s;
}
inline Sample evaluate(unsigned style, float x, float y, float z, float h, float t, float pixel) {
    return sample(prepare(style,x,y,z,h),t,pixel);
}
struct DyeWeights { float r{},g{}; };
inline DyeWeights dye(const Sample& s,unsigned style) {
    if (s.opacity<=0) return {};
    constexpr Color main[3]={{.81f,.28f,.035f},{.47f,.095f,.99f},{.024f,.119f,.152f}};
    constexpr Color highlight[3]={{1.f,.91f,.56f},{1.f,.97f,1.f},{.32f,.96f,.74f}};
    const unsigned i=std::min(style,2u);
    const auto low=main[i], high=highlight[i];
    const float dr=high.r-low.r,dg=high.g-low.g,db=high.b-low.b;
    const float weight=sat(((s.r-low.r)*dr+(s.g-low.g)*dg+(s.b-low.b)*db)/(dr*dr+dg*dg+db*db));
    const float g=s.opacity*weight;
    // The stock shader mixes R first, then G. Preserve the contribution
    // (1-opacity) of the original garment, including under overlapping bands.
    return {g<1.f ? sat((s.opacity-g)/(1.f-g)) : 0.f,g};
}
} // namespace worldfield
