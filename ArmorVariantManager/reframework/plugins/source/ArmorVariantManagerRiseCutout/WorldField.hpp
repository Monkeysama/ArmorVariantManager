#pragma once
// CPU evaluation of ArmorVariantManager-World's AmberCrystal.hlsl and
// DissolveCoverage.hlsl. Copyright (c) 2026 明月别枝(moon), MIT.
// The corresponding license ships in natives/STM/ArmorVariantManager/Rise/Dissolve.
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <type_traits>

namespace worldfield {
// Existing mesh fields use float; shared UV frames match the double-precision offline baker.
template <class T> struct ColorValue { T r{}, g{}, b{}; };
template <class T> struct SampleValue {
    T threshold{}, r{}, g{}, b{}, opacity{}, deposit{};
};
template <class T> struct PreparedValue {
    unsigned style{};
    T threshold{}, u{}, h{}, seam{}, start{}, tint{}, fibre{};
};
template <class T> inline T sat(T x) { return std::clamp(x, T(0.), T(1.)); }
template <class T> inline T smooth(std::type_identity_t<T> a, std::type_identity_t<T> b, T x) {
    const T v = sat((x-a)/(b-a));
    return v*v*(T(3.)-T(2.)*v);
}
template <class T> inline T mix(T a, T b, T t) { return a+(b-a)*t; }
template <class T> inline ColorValue<T> blend(ColorValue<T> a, ColorValue<T> b, T t) { return {mix(a.r,b.r,t),mix(a.g,b.g,t),mix(a.b,b.b,t)}; }
template <class T> inline ColorValue<T> scale(ColorValue<T> a, T k) { return {a.r*k,a.g*k,a.b*k}; }
template <class T> inline PreparedValue<T> prepare(unsigned style, T x, T y, T z, T height) {
    PreparedValue<T> p{};
    p.style=style;
    if (style==1) {
        p.h=sat(height);
        p.u=T(1.32)*x+T(.78)*z+T(.11)*p.h;
        const T bend=T(.145)*std::sin(T(5.6)*p.u+T(2.4)*p.h-T(.6))+T(.055)*std::sin(T(9.3)*p.u-T(3.8)*p.h+T(.5))-T(.14)*p.u;
        p.threshold=sat(p.h+T(4.)*p.h*(T(1.)-p.h)*bend);
    } else if (style==2) {
        const T ax=x+T(.38), ay=y-T(.21), az=z+T(.19);
        const T qx=ax+T(.075)*std::sin(ay*T(13.)+az*T(4.1)+T(.1));
        const T qy=ay+T(.075)*std::sin(az*T(13.)+ax*T(4.1)+T(2.3));
        const T qz=az+T(.075)*std::sin(ax*T(13.)+ay*T(4.1)+T(4.7));
        const T wet=T(.23)*std::cos(qx*T(17.8)+qy*T(4.2))+T(.18)*std::cos(qy*T(14.5)+qz*T(4.2))+T(.09)*std::cos(qz*T(16.4)+qx*T(4.2));
        const T grain=std::sin(T(142.)*qx+T(37.)*qy+T(53.)*qz+T(2.2)*std::sin(T(20.)*qy));
        const T field=T(.5)-T(1.23)*wet+T(.14)*x+T(.23)*y-T(.12)*z+T(.018)*grain;
        p.threshold=field<T(.14) ? T(.14)*std::exp((field-T(.14))/T(.14))
                    : field>T(.86) ? T(1.)-T(.14)*std::exp((T(.86)-field)/T(.14)) : field;
        p.fibre=T(.5)+T(.5)*std::sin(T(158.)*x+T(43.)*y+T(61.)*z+T(1.8)*std::sin(T(23.)*y));
    } else {
        const T gx=(x+T(.23)*y)*T(9.), gy=(y-T(.15)*x)*T(6.2), gz=z*T(7.6);
        const int bx=static_cast<int>(std::floor(gx)), by=static_cast<int>(std::floor(gy)), bz=static_cast<int>(std::floor(gz));
        T first=T(100.), second=T(100.), cx=0,cy=0,cz=0,nx=0,ny=0,nz=0;
        for (int dz=-1; dz<=1; ++dz) for (int dy=-1; dy<=1; ++dy) for (int dx=-1; dx<=1; ++dx) {
            const int ix=bx+dx, iy=by+dy, iz=bz+dz;
            std::uint32_t bits=std::uint32_t(ix)*1597334677u ^ std::uint32_t(iy)*3812015801u ^ std::uint32_t(iz)*958282793u;
            bits^=bits>>16; bits*=2246822519u; bits^=bits>>13;
            const T tint=T(bits&1023u)/T(1023.);
            const T sx=T(ix)+T(.22)+T(.56)*tint, sy=T(iy)+T(.22)+T(.56)*(T((bits>>10)&1023u)/T(1023.));
            const T sz=T(iz)+T(.22)+T(.56)*(T((bits>>20)&1023u)/T(1023.));
            const T a=gx-sx,b=gy-sy,c=gz-sz,dist=a*a+b*b+c*c;
            if (dist<first) {
                second=first; nx=cx; ny=cy; nz=cz; first=dist; cx=sx; cy=sy; cz=sz; p.tint=tint;
            } else if (dist<second) {
                second=dist; nx=sx; ny=sy; nz=sz;
            }
        }
        const T a=nx-cx,b=ny-cy,c=nz-cz;
        p.seam=(second-first)/std::max(T(2.)*std::sqrt(a*a+b*b+c*c),T(.001));
        p.start=T(.72)*sat(T(.5)+T(.64)*cx/T(9.)+T(.87)*cy/T(6.2)+T(.33)*cz/T(7.6)+(p.tint-T(.5))*T(.085));
        p.threshold=p.start+T(.245)*sat(p.seam/T(.42));
    }
    return p;
}

// pixel is fwidth(seam) for crystal and fwidth(threshold) for silk and ink.
// When available, pass the actual object-projected derivatives of u and d-bowA.
template <class T> inline SampleValue<T> sample(const PreparedValue<T>& p, T t, T pixel, T pixelU=0, T pixelBow=0) {
    SampleValue<T> s{};
    s.threshold=p.threshold;
    const T d=t-p.threshold;
    if (t<=0 || t>=1 || d<0) return s;
    const T px=std::max(pixel,T(.0001));
    ColorValue<T> color{};
    if (p.style==1) {
        const T u=p.u,h=p.h;
        const T lobe=T(.5)+T(.5)*std::cos(T(6.8)*u+T(2.8)*h-T(4.6)*t+T(.8));
        const T other=T(.5)+T(.5)*std::cos(T(7.6)*u-T(2.1)*h+T(3.4)*t+T(1.7));
        const T lead=std::min(T(7.4)*px,T(.086));
        const T bowA=lead*T(.26)+T(.165)*lobe*lobe,bowB=lead*T(.18)+T(.110)*other*other;
        const T pulse=std::pow(sat(T(.5)+T(.5)*std::cos(T(13.6)*u-T(10.)*t+T(2.2)*h)),T(9.));
        const auto stripe=[&](T center,T width) {
            return T(1.)-smooth(std::max(T(0.),width-px*T(.5)),width+px*T(.5),std::abs(d-center));
        };
        const T a=stripe(bowA,std::min((T(1.)+lobe+T(.9)*pulse)*px,T(.021)))*(T(.25)+T(.75)*lobe);
        const T b=stripe(bowB,std::min((T(.65)+T(.8)*other)*px,T(.014)))*(T(.15)+T(.85)*other);
        const T body=T(1.)-smooth(T(.73),T(1.),d/lead),core=T(1.)-smooth(T(.19),T(.46),d/lead);
        const T between=sat(d/std::max(bowA,T(.001)));
        T opacity=std::sin((sizeof(T) == sizeof(float) ? T(3.141593) : T(3.14159265358979323846))*between)*lobe*(T(.41)+T(.35)*lobe);
        constexpr ColorValue<T> white{T(1.),T(.97),T(1.)};
        color=scale(blend({T(.20),T(.055),T(.48)},{T(.64),T(.29),T(.91)},between*between),opacity);
        color=blend(color,blend({T(.47),T(.095),T(.99)},white,core),body); opacity=mix(opacity,T(1.),body);
        color=blend(color,{T(.43),T(.23),T(.91)},b); opacity=mix(opacity,T(1.),b);
        color=blend(color,blend({T(.70),T(.48),T(1.)},white,pulse),a); opacity=mix(opacity,T(1.),a);
        const T join=sat(T(1.)-std::abs(bowA-bowB)/std::max(T(3.)*px,T(.006)))*pulse*std::max(a,b);
        color=blend(color,white,join); opacity=std::max(opacity,join);
        const T along=(u-(-T(.67)+T(1.31)*t+T(.07)*std::sin(T(5.)*t)))/std::max(pixelU>0?pixelU:px,T(.0004));
        const T across=(d-bowA)/std::max(pixelBow>0?pixelBow:px,T(.0003));
        const T aa=along*along,cc=across*across;
        const T halo=T(.55)*std::exp2(-T(.009)*aa-T(.085)*cc);
        const T flare=std::max(std::exp2(-T(.011)*aa-T(1.4)*cc),T(.90)*std::exp2(-T(1.3)*aa-T(.10)*cc));
        color=blend(color,{T(.83),T(.57),T(1.)},halo); opacity=mix(opacity,T(1.),halo);
        color=blend(color,white,flare); opacity=mix(opacity,T(1.),flare);
        color=scale(color,T(1.)/std::max(opacity,T(.001)));
        s.opacity=opacity*smooth(0,T(.035),t)*(T(1.)-smooth(T(.955),T(1.),t));
    } else if (p.style==2) {
        const T width=std::clamp(T(17.)*px,T(.065),T(.22));
        if (d>width) return s;
        const T u=d/width;
        const T lip=(T(1.)-smooth(T(.13),T(.36),u))*(T(.80)+T(.20)*p.fibre);
        const T tide=(T(1.)-smooth(T(.025),T(.11),std::abs(u-(T(.67)+T(.035)*p.fibre))))*(T(.48)+T(.46)*p.fibre);
        color=blend(blend(blend({T(.012),T(.037),T(.077)},{T(.035),T(.21),T(.23)},u),{T(.32),T(.96),T(.74)},lip),{T(.19),T(.67),T(.60)},tide);
        s.opacity=std::max(T(1.)-smooth(T(.45),T(1.),u),tide)*T(.96)*smooth(0,T(.022),t)*(T(1.)-smooth(T(.965),T(1.),t));
        s.deposit=s.opacity*(T(1.)-lip)*(T(1.)-tide);
    } else {
        const T width=std::clamp(T(2.2)*px,T(.023),T(.10));
        const T vein=(T(1.)-smooth(T(.18)*width,width,p.seam))*(T(1.)-smooth(T(.22),T(.34),t-p.start));
        const T front=T(1.)-smooth(T(.009),T(.06),d);
        const T facet=T(.32)*(T(1.)-smooth(0,T(.13),d))*(T(.65)+T(.35)*p.tint);
        s.opacity=std::max(vein,std::max(front,facet));
        color=blend(blend({T(.81),T(.28),T(.035)},{T(1.),T(.62),T(.13)},front),{T(1.),T(.91),T(.56)},vein);
    }
    if (s.opacity < T(.004)) { s.opacity=0; s.deposit=0; return s; }
    s.r=color.r; s.g=color.g; s.b=color.b;
    return s;
}
template <class T> inline SampleValue<T> evaluate(unsigned style, T x, T y, T z, T h, T t, T pixel) {
    return sample(prepare(style,x,y,z,h),t,pixel);
}
template <class T> struct DyeWeightsValue { T r{},g{}; };
template <class T> inline DyeWeightsValue<T> dye(const SampleValue<T>& s,unsigned style) {
    if (s.opacity<=0) return {};
    constexpr ColorValue<T> main[3]={{T(.81),T(.28),T(.035)},{T(.47),T(.095),T(.99)},{T(.024),T(.119),T(.152)}};
    constexpr ColorValue<T> highlight[3]={{T(1.),T(.91),T(.56)},{T(1.),T(.97),T(1.)},{T(.32),T(.96),T(.74)}};
    const unsigned i=std::min(style,2u);
    const auto low=main[i], high=highlight[i];
    const T dr=high.r-low.r,dg=high.g-low.g,db=high.b-low.b;
    const T weight=sat(((s.r-low.r)*dr+(s.g-low.g)*dg+(s.b-low.b)*db)/(dr*dr+dg*dg+db*db));
    const T g=s.opacity*weight;
    // The stock shader mixes R first, then G. Preserve the contribution
    // (1-opacity) of the original garment, including under overlapping bands.
    return {g<T(1.) ? sat((s.opacity-g)/(T(1.)-g)) : T(0.),g};
}
using Color = ColorValue<float>;
using Sample = SampleValue<float>;
using Prepared = PreparedValue<float>;
using DyeWeights = DyeWeightsValue<float>;
} // namespace worldfield
