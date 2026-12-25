// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include <algorithm>
#include <vector>
#include <cstddef>

namespace robart {
using Index = std::size_t;
enum class Cell { free, obstacle, unseen, forbidden };

// Row-major, four-connected. goal == grid.size() requests the nearest reachable
// observation point. Never stand on an unseen cell or assume unobserved = free.
inline std::vector<Index> route(const std::vector<Cell>& grid, Index w, Index start,
                                Index goal, Index radius) {
    const Index n = grid.size();
    if (!w || n % w || start >= n || goal > n) return {};
    const Index h = n / w;
    if (radius > (std::min(w,h)-1)/2) return {};
    const Index stride = w+1;
    // Summed area table: constant-time clearance tests regardless of footprint.
    std::vector<Index> sum(stride*(h+1));
    for (Index i=0; i<n; ++i) {
        const Index k=(i/w+1)*stride+i%w+1;
        sum[k]=sum[k-1]+sum[k-stride]-sum[k-stride-1]+(grid[i]!=Cell::free);
    }
    auto safe = [&](Index i) {
        const Index x=i%w, y=i/w, r=radius;
        if (x<r || y<r || x+r>=w || y+r>=h) return false;
        const Index a=(y-r)*stride+x-r, b=(y+r+1)*stride+x+r+1;
        return sum[a]+sum[b]==sum[a+2*r+1]+sum[b-2*r-1];
    };
    if (!safe(start) || (goal<n && !safe(goal))) return {};
    std::vector<Index> parent(n,n), queue{start};
    parent[start]=start;
    for (Index q=0; q<queue.size(); ++q) {
        const Index i=queue[q], x=i%w, y=i/w, d=radius+1;
        if (i==goal || (goal==n && (
            (x>=d && grid[i-d]==Cell::unseen) ||
            (x+d<w && grid[i+d]==Cell::unseen) ||
            (y>=d && grid[i-w*d]==Cell::unseen) ||
            (y+d<h && grid[i+w*d]==Cell::unseen)))) {
            std::vector<Index> path{i};
            for (Index j=i; j!=start;) {
                const Index prev=parent[j];
                if (prev!=start && (j/w==prev/w)==(prev/w==parent[prev]/w)) {
                    j=prev;
                    continue;
                }
                path.push_back(prev);
                j=prev;
            }
            std::reverse(path.begin(),path.end());
            return path;
        }
        auto visit = [&](Index j) {
            if (parent[j]==n && safe(j)) {
                parent[j]=i;
                queue.push_back(j);
            }
        };
        if (x) visit(i-1);
        if (x+1<w) visit(i+1);
        if (y) visit(i-w);
        if (y+1<h) visit(i+w);
    }
    return {};
}
}
