//
//  FindPath.cpp
//  RoBart
//
//  Created by Bart Trzynadlowski on 9/10/24.
//
//  This file is part of RoBart.
//
//  RoBart is free software: you can redistribute it and/or modify it under the
//  terms of the GNU General Public License as published by the Free Software
//  Foundation, either version 3 of the License, or (at your option) any later
//  version.
//
//  RoBart is distributed in the hope that it will be useful, but WITHOUT
//  ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
//  FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for
//  more details.
//
//  You should have received a copy of the GNU General Public License along
//  with RoBart. If not, see <http://www.gnu.org/licenses/>.
//

#include "FindPath.hpp"
#include "GridPlan.hpp"
#include <cmath>

std::vector<OccupancyMap::CellIndices> findPath(const OccupancyMap &map, simd_float3 from, simd_float3 to, float radius)
{
    const auto w = map.cellsWide(), h = map.cellsDeep();
    const float step = map.cellSide();
    if (!w || !h || !std::isfinite(step) || step <= 0 ||
        !std::isfinite(radius) || radius < 0 || radius / step >= std::min(w,h)) return {};
    // positionToCell clamps coordinates. Reject outside points before conversion.
    auto inside = [&](simd_float3 p) {
        const auto origin = map.cellToPosition({0,0});
        const float x = (p.x-origin.x)/step, z = (p.z-origin.z)/step;
        return x >= -0.5f && z >= -0.5f && x < float(w)-0.5f && z < float(h)-0.5f;
    };
    if (!inside(from) || !inside(to)) return {};
    auto index = [&](simd_float3 p) {
        auto c = map.positionToCell(p);
        return c.cellZ*w+c.cellX;
    };
    std::vector<robart::Cell> grid(w*h);
    for (size_t i=0; i<grid.size(); ++i)
        grid[i] = map.at(i%w,i/w)==0 ? robart::Cell::free : robart::Cell::obstacle;

    std::vector<OccupancyMap::CellIndices> path;
    for (auto i : robart::route(grid,w,index(from),index(to),size_t(std::ceil(radius/step))))
        path.emplace_back(i%w,i/w);
    return path;
}
