// SPDX-License-Identifier: GPL-3.0-or-later
#include "../hoverboard/MotorLimits.hpp"
#include "../ios/RoBart/RoBart/Navigation/Pathfinding/GridPlan.hpp"
#include <cassert>
#include <climits>
#include <iostream>
#include <queue>

using namespace robart;
using Path = std::vector<Index>;

int main() {
    assert(MotorLimits::valid(-0.1f) && MotorLimits::valid(0.f));
    assert(!MotorLimits::valid(NAN) && !MotorLimits::valid(INFINITY));
    assert(!MotorLimits::valid(-0.11f) && !MotorLimits::valid(0.101f));
    assert(!MotorLimits::expired(349,0) && MotorLimits::expired(350,0));
    assert(MotorLimits::expired(249,ULONG_MAX-100));
    std::vector<Cell> map(49,Cell::free);
    assert(route(map,7,8,8,1)==Path{8});
    assert(route(map,7,0,8,1).empty());
    assert(route(map,7,8,49,1).empty());
    map[26]=Cell::unseen;
    assert(route(map,7,22,49,1)==Path({22,24}));
    assert(route(map,7,22,25,1).empty());
    map[26]=Cell::forbidden;
    assert(route(map,7,22,49,1).empty());
    assert(route(map,7,22,26,0).empty());
    // Compare against an independent unit-step distance field on all 4x4 maps.
    for (int mask=0; mask<65536; ++mask) {
        std::vector<Cell> grid(16);
        int dist[16];
        for (int i=0;i<16;++i) {
            grid[i]=mask&(1<<i) ? Cell::obstacle : Cell::free;
            dist[i]=100;
        }
        if (!(mask&1)) dist[0]=0;
        for (int pass=0;pass<16;++pass)
            for (int i=0;i<16;++i) if (grid[i]==Cell::free) {
                if (i%4) dist[i]=std::min(dist[i],1+dist[i-1]);
                if (i%4<3) dist[i]=std::min(dist[i],1+dist[i+1]);
                if (i>=4) dist[i]=std::min(dist[i],1+dist[i-4]);
                if (i<12) dist[i]=std::min(dist[i],1+dist[i+4]);
            }
        auto p=route(grid,4,0,15,0);
        assert(p.empty()==(dist[15]==100));
        if (p.empty()) continue;
        assert(p.front()==0 && p.back()==15);
        int length=0;
        for (Index k=1;k<p.size();++k) {
            int a=p[k-1], b=p[k];
            assert(a!=b && (a%4==b%4 || a/4==b/4));
            int step=(a%4==b%4 ? 4 : 1)*(a<b?1:-1);
            for (;a!=b;a+=step) { assert(grid[a]==Cell::free); ++length; }
        }
        assert(length==dist[15]);
    }
    std::cout<<"PASS: motor bounds, timeout, clearance, frontier and 65536 maps\n";
}
