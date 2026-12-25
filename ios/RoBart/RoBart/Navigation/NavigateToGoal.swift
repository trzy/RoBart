//
//  NavigateToGoal.swift
//  RoBart
//
//  Created by Bart Trzynadlowski on 9/12/24.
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

//
//  TODO:
//  -----
//  - Smaller cells work better. Will need to do bounds testing during pathfinding.
//

import Foundation

func navigateToGoal(position goal: Vector3) async throws {
    defer { HoverboardController.send(.drive(leftThrottle: 0, rightThrottle: 0)) }
    let board = HoverboardController.shared
    guard await MainActor.run(body: { board.mode == .local }) else { return }
    // Refresh the map before each segment. Do not scan blindly or reuse a stale route.
    for _ in 0..<24 {
        try Task.checkCancellation()
        let current = ARSessionManager.shared.transform.position
        if (goal - current).xzProjected.magnitude <= board.positionGoalTolerance { return }
        guard let path = await updatePath(to: goal), !path.isEmpty else { return }
        try Task.checkCancellation()
        let next = path.dropFirst().first ?? goal
        let accepted = await MainActor.run { () -> Bool in
            guard board.mode == .local else { return false }
            board.send(.driveTo(position: next))
            return board.isMoving
        }
        guard accepted else { return }
        try await Task.sleep(timeout: .seconds(10), while: { board.isMoving })
        guard !board.isMoving, await MainActor.run(body: { board.mode == .local }) else { return }
    }
}

fileprivate func updatePath(to goal: Vector3) async -> [Vector3]? {
    // Update occupancy
    let succeeded = await NavigationController.shared.updateOccupancy()
    if !succeeded {
        return nil
    }

    // Compute path
    var timer = Util.Stopwatch()
    timer.start()
    let from = ARSessionManager.shared.transform.position
    let to = goal
    let bounds = Calibration.robotBounds
    let robotRadius = 0.5 * sqrt(bounds.x * bounds.x + bounds.z * bounds.z)
    let pathCells = findPath(NavigationController.shared.occupancy, from, to, robotRadius)

    // Convert path to positions
    let pathPositions = pathCells.map { NavigationController.shared.occupancy.cellToPosition($0) }
    log("Path computed: \(timer.elapsedMilliseconds()) ms")

    // Debug: send to handheld phones for visualization
    sendToHandheldPeers(path: pathPositions)

    return pathPositions.isEmpty ? nil : pathPositions
}

fileprivate func sendToHandheldPeers(path: [Vector3]) {
    // Send occupancy map and path to peers
    let msg = PeerOccupancyMessage(
        width: NavigationController.shared.occupancy.width(),
        depth: NavigationController.shared.occupancy.depth(),
        cellSide: NavigationController.shared.occupancy.cellSide(),
        centerPoint: NavigationController.shared.occupancy.centerPoint(),
        occupancy: NavigationController.shared.getOccupancyArray(),
        path: path,
        ourTransform: ARSessionManager.shared.transform
    )
    PeerManager.shared.send(msg, toPeersWithRole: .handheld, reliable: true)
}

fileprivate func log(_ message: String) {
    print("[NavigateToGoal] \(message)")
}
