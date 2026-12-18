#include "RiseMesh.hpp"
#include "../Shared/Pak.hpp"
#include <cstring>
#include <iostream>
#include <fstream>
#include <stdexcept>

using namespace avm_draw;
static void expect(bool ok) {
    if (!ok)
        throw std::runtime_error("unexpected mesh result");
}
template<class T> void put(Bytes &b, size_t pos, T value) {
    memcpy(b.data() + pos, &value, sizeof value);
}
static Bytes fixture() {
    Bytes b(760);
    put(b,0,0x4853454du); put(b,4,21091000u); b[18] = 2;
    put(b,24,128ull); put(b,80,224ull); put(b,96,280ull); put(b,120,288ull);
    b[128]=1; b[129]=2;
    put(b,192,312ull); b[312]=1; put(b,328,344ull);
    b[345]=2;
    b[360]=1; b[364]=3;
    b[388]=3; b[392]=3; b[396]=3;
    put(b,224,416ull); put(b,232,448ull); put(b,240,576ull);
    b[256]=120; b[260]=12; b[266]=2;
    b[282]=1; put(b,288,600ull); put(b,296,608ull);
    memcpy(&b[600],"A",2); memcpy(&b[608],"B",2);
    b[418]=12; b[424]=1; b[426]=8; b[428]=72;
    for (U i=0;i<6;++i) {
        put(b,448+12*i,float(i));
        put(b,576+2*i,uint16_t(i%3));
    }
    return b;
}
// The test writes only to its own CTest build directory. Replace the bytes
// at the same path while preserving length and last write time.
static void stampTest() {
    namespace fs=std::filesystem;
    auto path=fs::current_path()/("mesh-stamp-"+std::to_string(GetCurrentProcessId())+".tmp");
    expect(!fs::exists(path));
    auto b=fixture();
    auto write=[&]() {
        std::ofstream f(path,std::ios::binary|std::ios::trunc);
        f.write(reinterpret_cast<const char *>(b.data()),b.size());
        f.close();
        expect(bool(f));
    };
    write();
    auto before=rise::stamp(path);
    auto time=fs::last_write_time(path);
    expect(before && before==rise::stamp(path));
    Sleep(20);
    put(b,448,1.0f);
    write();
    fs::last_write_time(path,time);
    auto after=rise::stamp(path);
    expect(after && before!=after && before.bytes==after.bytes && before.written==after.written);
    fs::remove(path);
    expect(!rise::stamp(path));
}
int main(int argc,char **argv) try {
    if (argc==1) stampTest();
    auto b=fixture();
    auto m=rise::parse(b);
    expect(m.indexWidth==2 && m.slots.at("A").material==0 && m.slots.at("B").bounds[3]==2 &&
           m.slots.at("A").bounds[0]==3 && m.buffers[0].positions.size()==72);
    State state{};
    // Equal buffers and layout are common for two actors in the same outfit.
    // Neither the upper tag nor a match on the low word alone grants ownership.
    expect(rise::sameInstance(1726,0x020006be) && !rise::sameInstance(1716,0x020006be));
    expect(!rise::sameInstance(1726,0x020106be) && !rise::sameInstance(0,0) &&
           !rise::sameInstance(0xffff,0xffff));
    state.key=11;
    state.ib={0x1000,12,DXGI_FORMAT_R16_UINT};
    state.vb[0]={0x2000,120,12}; state.vb[1]={0x2048,48,8};
    expect(rise::matches(m,state));
    ++state.vb[0].SizeInBytes;
    expect(!rise::matches(m,state));
    state.vb[0]={0x2000,192,12}; state.vb[1]={0x2048,120,12}; state.vb[2]={0x2090,48,8};
    expect(rise::matches(m,state));
    std::swap(state.vb[0],state.vb[1]);
    expect(rise::matches(m,state));
    ++state.ib.SizeInBytes;
    expect(!rise::matches(m,state));
    for (size_t off : {0, 24, 80, 120, 360, 392, 396, 418, 428, 576, 608}) {
        auto bad=b;
        bad[off]=off==608?'A':255;
        try { rise::parse(bad); } catch (const std::exception &) { continue; }
        throw std::runtime_error("corrupt mesh accepted");
    }
    for (int i=2;i<argc;++i) {
        auto path=std::string("natives/stm/")+argv[i]+".2109148288";
        auto mesh=rise::parse(read_asset(std::filesystem::u8path(argv[1]),path));
        auto &v=mesh.buffers[0];
        std::cout<<argv[i]<<" IB="<<v.indexBytes<<" VB="<<v.vertexBytes
                 <<" positions="<<v.positionBytes<<" slots="<<mesh.slots.size()<<"\n";
        for(auto &[name,s]:mesh.slots)
            std::cout<<"  "<<s.material<<" "<<name<<" "<<v.maxDraws[s.material]<<"\n";
    }
    return 0;
} catch(const std::exception &e) {
    std::cerr<<e.what()<<"\n";
    return 1;
}
