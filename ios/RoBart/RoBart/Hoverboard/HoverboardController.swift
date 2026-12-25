//
//  HoverboardController.swift
//  RoBart
//
//  Created by Bart Trzynadlowski on 8/6/24.
//
//  Hoverboard Coordinate System
//  ----------------------------
//  - ARKit forward points *out* of the screen. The back camera's axis is -forward. This is
//    considered hoverboard forward (i.e., we always use -frame.camera.transform.forward).
//  - Turning the phone/hoverboard to the right (clockwise) is a negative rotation about the up
//    axis. That is, a forward vector of (0,0,-1) rotated -90 degrees becomes (1,0,0). Positive
//    rotation angles are counter-clockwise rotations: (0,0,-1) rotated by +90 degrees about up
//    axis becomes (-1,0,0).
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

import ARKit
import UIKit
import Combine
import CoreBluetooth

enum HoverboardCommand {
    case message(_ message: SimpleBinaryMessage)
    case drive(leftThrottle: Float, rightThrottle: Float)
    case rotateInPlace(steering: Float)
    case rotateInPlaceBy(degrees: Float)
    case face(forward: Vector3)
    case driveForward(distance: Float)
    case driveTo(position: Vector3)
    case driveToFacing(position: Vector3, forward: Vector3)
}

class HoverboardController: ObservableObject {
    enum Mode { case locked, local, remote }
    @Published private(set) var mode = Mode.locked
    @Published private(set) var status = "Đã khóa"
    private var lastClear: TimeInterval = 0
    private var sessionEnd: TimeInterval = 0
    private var deadline: TimeInterval = 0
    // Exclusions in the current AR world, expanded for footprint and braking margin.
    private let exclusions: [(center: SIMD2<Float>, radius: Float)] = []
    private var origin: SIMD2<Float>?
    private var location = SIMD2<Float>.zero
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    // Called only from local UI. No network command may arm or change mode.
    func arm(_ requested: Mode) {
        guard mode == .locked, isConnected, Settings.shared.role == .robot,
              UIApplication.shared.applicationState == .active, now-lastClear < 0.15 else {
            lockMotion("Kiểm tra BLE, ARKit và khoảng trống")
            return
        }
        origin = location
        mode = requested
        sessionEnd = now + 15
        deadline = sessionEnd
        status = requested == .remote ? "Điều khiển web" : "Điều khiển iOS / AI"
    }

    func lockMotion(_ reason: String = "Đã khóa") {
        if !Thread.isMainThread {
            DispatchQueue.main.async { self.lockMotion(reason) }
            return
        }
        mode = .locked
        status = reason
        deadline = 0
        origin = nil
        _lastLoopTime = nil
        halt()
        NavigationController.shared.stopNavigation()
    }

    private func halt() {
        _targetForward = nil
        _targetPosition = nil
        _orientationPID.reset()
        _positionPID.reset()
        _leftMotorThrottle = 0
        _rightMotorThrottle = 0
        sendUpdateToBoard()
    }

    private func checkLease() -> Bool {
        guard mode != .locked else { return false }
        guard now < sessionEnd, now < deadline, now-lastClear < 0.20, isConnected,
              Settings.shared.role == .robot, UIApplication.shared.applicationState == .active else {
            lockMotion("Hết hạn lệnh hoặc mất tín hiệu")
            return false
        }
        return true
    }

    func remotePulse(_ action: String) {
        guard mode == .remote, checkLease() else { return }
        let t: Float = 0.01
        switch action {
        case "forward": _leftMotorThrottle = t; _rightMotorThrottle = t
        case "left": _leftMotorThrottle = -t; _rightMotorThrottle = t
        case "right": _leftMotorThrottle = t; _rightMotorThrottle = -t
        case "idle":
            halt()
            deadline = now + 1
            return
        default: lockMotion(); return
        }
        deadline = now + 0.25
        sendUpdateToBoard()
    }

    // A central depth check only. Does not cover the sides, stairs or rear.
    private func clearView(_ frame: ARFrame) -> Bool {
        guard case .normal = frame.camera.trackingState,
              (0..<0.15).contains(now-frame.timestamp),
              let depth = frame.sceneDepth?.depthMap,
              CVPixelBufferGetPixelFormatType(depth) == kCVPixelFormatType_DepthFloat32,
              CVPixelBufferLockBaseAddress(depth, .readOnly) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(depth, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(depth) else { return false }
        let w = CVPixelBufferGetWidth(depth), h = CVPixelBufferGetHeight(depth)
        var valid = 0, total = 0
        for y in stride(from: h/3, to: 2*h/3, by: 4) {
            let row = base.advanced(by: y * CVPixelBufferGetBytesPerRow(depth)).assumingMemoryBound(to: Float32.self)
            for x in stride(from: w/4, to: 3*w/4, by: 4) {
                total += 1
                if row[x].isFinite && row[x] > 0 {
                    if row[x] < 0.75 { return false }
                    valid += 1
                }
            }
        }
        let p = frame.camera.transform.columns.3
        location = SIMD2(p.x, p.z)
        let speed = ARSessionManager.shared.speed
        guard location.x.isFinite, location.y.isFinite, speed.isFinite, abs(speed) < 0.35,
              total > 0, valid*5 >= total*4 else { return false }
        for zone in exclusions {
            guard simd_distance(location, zone.center) > zone.radius else { return false }
        }
        if let origin = origin, simd_distance(location, origin) >= 1.5 { return false }
        return true
    }


    static let shared = HoverboardController()

    let hoverboardMessages = Util.AsyncStreamMulticaster<Data>()

    var isConnected: Bool {
        return _connection != nil
    }

    static var isConnected: Bool {
        return shared.isConnected
    }

    var controlLoopHz: Float = 20 {
        didSet {
            controlLoopHz = max(5, min(30, controlLoopHz))
        }
    }

    var orientationPIDGains = PID.Gains(Kp: 2.0, Ki: 1e-6, Kd: 0) {
        didSet {
            _orientationPID.gains = orientationPIDGains
        }
    }

    var positionPIDGains = PID.Gains(Kp: 1.0, Ki: 0, Kd: 0) {
        didSet {
            _positionPID.gains = positionPIDGains
        }
    }

    /// Maximum error in meters for position goal. Goal is considered achieved when both this is
    /// satisfied and the speed is below the threshold.
    var positionGoalTolerance: Float = 0.1

    /// Maximum speed at which the position goal is considered to be achieved provided that the
    /// distance is also within tolerance.
    var positionGoalMaximumSpeed: Float = 0.05

    /// Maximum error in degrees for orientation. Orientation goal is considered achieved when this
    /// condition is satisfied and the angular speed is sufficiently low.
    var orientationGoalTolerance: Float = 2.8

    /// Angular speed at which the orientation goal is considered to be achieved provided
    /// orientation is also within tolerance.
    var orientationGoalMaximumAngularSpeed: Float = 2.0

    var maxThrottle: Float = 0.01

    var isMoving: Bool {
        return _targetForward != nil || _targetPosition != nil || _leftMotorThrottle != 0 || _rightMotorThrottle != 0
    }

    private let _ble = AsyncBluetoothManager(
        service: CBUUID(string: "df72a6f9-a217-11ee-a726-a4b1c10ba08a"),
        rxCharacteristic: CBUUID(string: "9472ed74-a21a-11ee-91d6-a4b1c10ba08a"),
        txCharacteristic: CBUUID(string: "76b6bf48-a21a-11ee-8cae-a4b1c10ba08a")
    )

    private var _connection: AsyncBluetoothManager.Connection?

    private var _leftMotorThrottle: Float = 0.0 {
        didSet {
            _leftMotorThrottle = clamp(_leftMotorThrottle, min: -1.0, max: 1.0)
        }
    }

    private var _rightMotorThrottle: Float = 0.0 {
        didSet {
            _rightMotorThrottle = clamp(_rightMotorThrottle, min: -1.0, max: 1.0)
        }
    }

    private var _targetForward: Vector3? {
        didSet {
            if let forward = _targetForward {
                _targetForward = forward.xzProjected.normalized
            }
        }
    }

    private var _targetPosition: Vector3? {
        didSet {
            if let position = _targetPosition {
                _targetPosition = position.xzProjected
            }
        }
    }

    private var _lastLoopTime: TimeInterval?
    private let _orientationPID: PID    // target and current forward angle in -> target angular velocity out
    private let _positionPID: PID       // target and current position in -> target forward velocity out
    private var _lastFrameTimestamp: TimeInterval?
    private let _angularVelocityFromSteering = Util.Interpolator(filename: "angular_velocity_kitchen_floor.txt")
    private let _steeringFromAngularVelocity = Util.Interpolator(filename: "angular_velocity_kitchen_floor.txt", columns: 2, columnX: 1, columnY: 0)

    private var _subscriptions = Set<AnyCancellable>()

    static func send(_ command: HoverboardCommand) {
        shared.send(command)
    }

    fileprivate init() {
        _orientationPID = PID(gains: orientationPIDGains)
        _positionPID = PID(gains: positionPIDGains)
    }

    @MainActor func runTask() async {
        Timer.publish(every: 0.05, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            _ = self?.checkLease()
        }.store(in: &_subscriptions)
        NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)
            .sink { [weak self] _ in self?.lockMotion() }.store(in: &_subscriptions)
        // Subscribe to frame updates from ARKit
        ARSessionManager.shared.frames.receive(on: DispatchQueue.main).sink { [weak self] (frame: ARFrame) in
            self?.onFrame(frame)
        }.store(in: &_subscriptions)

        // Bluetooth connection to hoverboard only if we are the robot
        Settings.shared.$role.sink { [weak self] (role: Role) in
            if role != .robot {
                log("Disconnecting Bluetooth because we are no longer the robot")
                self?.lockMotion()
                self?._ble.disconnect()
            }
        }.store(in: &_subscriptions)

        // Bluetooth loop
        while true {
            while Settings.shared.role != .robot {
                try? await Task.sleep(for: .seconds(5))
            }
            let peripheral = await findDevice()
            if let connection = await _ble.connect(to: peripheral) {
                log("Connection succeeded!")
                _connection = connection
                lockMotion("BLE đã kết nối · Đã khóa")
                do {
                    for try await data in connection.receivedData {
                        // Send received message to any subscribers
                        hoverboardMessages.broadcast(data)
                    }
                } catch let error as AsyncBluetoothManager.StreamError {
                    log("Disconnected: \(error.localizedDescription)")
                } catch {
                    log("Error: \(error.localizedDescription)")
                }
            } else {
                log("Connection FAILED!")
            }
            _connection = nil
            lockMotion("Mất BLE")
            try? await Task.sleep(for: .seconds(1))
        }
    }

    func send(_ command: HoverboardCommand) {
        if !Thread.isMainThread {
            let issued = now
            DispatchQueue.main.async {
                if self.now-issued < 0.10 { self.send(command) }
                else { self.lockMotion("Lệnh trễ") }
            }
            return
        }
        if case .drive(let left, let right) = command, left == 0, right == 0 { halt(); return }
        guard Settings.shared.role == .robot else { return }
        guard mode == .local, checkLease() else { return }
        switch command {
        case .message(let message):
            // Send message immediately
            if message is HoverboardPingMessage { _connection?.send(message) }

        case .drive(let leftThrottle, let rightThrottle):
            guard leftThrottle.isFinite, rightThrottle.isFinite else { lockMotion(); return }
            deadline = now + 0.25
            _leftMotorThrottle = leftThrottle
            _rightMotorThrottle = rightThrottle
            log("Left=\(_leftMotorThrottle), Right=\(_rightMotorThrottle)")
            sendUpdateToBoard()

            // Disable PID control
            _targetForward = nil
            _targetPosition = nil

        case .rotateInPlace(let steering):
            // Turn left (steering > 0): left=-steering, right=steering
            // Turn right (steering < 0): left=-steering, right=steering
            send(.drive(leftThrottle: -steering, rightThrottle: steering))

            // Disable PID control
            _targetForward = nil
            _targetPosition = nil

        case .rotateInPlaceBy(let degrees):
            // New orientation set point
            let currentForward = -ARSessionManager.shared.transform.forward.xzProjected
            _targetForward = currentForward.rotated(by: degrees, about: .up)
            _targetPosition = nil   // no position target

        case .face(let forward):
            // New orientation set point
            _targetForward = forward.xzProjected
            _targetPosition = nil

        case .driveForward(let distance):
            // New position set point along current forward direction
            let currentForward = -ARSessionManager.shared.transform.forward.xzProjected.normalized
            _targetForward = currentForward
            _targetPosition = ARSessionManager.shared.transform.position.xzProjected + currentForward * distance

        case .driveTo(let position):
            _targetForward = nil
            _targetPosition = position.xzProjected

        case .driveToFacing(let position, let forward):
            _targetForward = forward.xzProjected
            _targetPosition = position.xzProjected
        }
    }

    private func findDevice() async -> CBPeripheral {
        while (true) {
            for await devices in _ble.discoveredDevices {
                if !devices.isEmpty {
                    log("Discovered devices:")
                    for device in devices {
                        log("  uuid=\(device.peripheral.identifier), rssi=\(device.rssi)")
                    }
                    if let device = devices.first {
                        return device.peripheral
                    }
                }
            }
        }
    }

    private func sendUpdateToBoard() {
        guard let connection = _connection else { return }
        let moving = _leftMotorThrottle != 0 || _rightMotorThrottle != 0
        if moving {
            guard maxThrottle.isFinite, maxThrottle > 0, _leftMotorThrottle.isFinite,
                  _rightMotorThrottle.isFinite else { lockMotion(); return }
            guard checkLease() else { return }
        }
        let cap = moving ? min(maxThrottle, 0.10) : 0
        let message = HoverboardMotorMessage(leftMotorThrottle: min(cap, max(-cap, _leftMotorThrottle)),
                                             rightMotorThrottle: min(cap, max(-cap, _rightMotorThrottle)))
        connection.send(message)
    }

    private func onFrame(_ frame: ARFrame) {
        guard Settings.shared.role == .robot else { return }

        if mode != .locked && !checkLease() { return }
        guard clearView(frame) else {
            lastClear = 0
            if mode != .locked { lockMotion("Kiểm tra độ sâu, vận tốc và vùng hoạt động") }
            return
        }
        lastClear = frame.timestamp
        guard mode == .local else { return }

        guard let lastTimestamp = _lastLoopTime else {
            // Need to wait two consecutive frames to start measuring time
            _lastLoopTime = frame.timestamp
            return
        }

        // Adhere to control loop frequency
        let loopPeriod = TimeInterval(1.0 / controlLoopHz)
        let timeEpsilon = 1e-3
        guard frame.timestamp > (lastTimestamp + loopPeriod - timeEpsilon) else {
            return
        }
        _lastLoopTime = frame.timestamp

        let deltaTime = Float(frame.timestamp - lastTimestamp)
        let currentForward = -frame.camera.transform.forward.xzProjected.normalized
        let currentPosition = frame.camera.transform.position.xzProjected
        let speed = ARSessionManager.shared.speed
        let angularSpeed = ARSessionManager.shared.angularSpeed

        var leftMotorThrottle: Float = 0
        var rightMotorThrottle: Float = 0
        var pidEnabled = false

        // Orientation target: use target if one set, otherwise use vector toward target position if position set, otherwise none
        let targetForward = _targetForward != nil ? _targetForward! : (_targetPosition != nil ? (_targetPosition! - currentPosition).xzProjected.normalized : nil)
        if let targetForward = targetForward {
            var runOrientationPID = true

            // Orientation error: if heading to a position, we must keep the orientation PID active
            // but if only rotating, we stop when we hit our goal.
            let orientationErrorDegrees = Vector3.signedAngle(from: currentForward, to: targetForward, axis: Vector3.up)
            if _targetPosition == nil && abs(orientationErrorDegrees) <= abs(orientationGoalTolerance) && angularSpeed <= orientationGoalMaximumAngularSpeed {
                _targetForward = nil
                runOrientationPID = false
                leftMotorThrottle = 0
                rightMotorThrottle = 0
            }

            if runOrientationPID {
                // Orientation PID -> desired velocity
                let targetAngularVelocity = _orientationPID.update(deltaTime: deltaTime, error: orientationErrorDegrees)

                // Compute motor steering value based on desired velocity
                var steering = _steeringFromAngularVelocity.interpolate(x: targetAngularVelocity)
                steering = clamp(steering, min: -maxThrottle, max: maxThrottle)
                leftMotorThrottle += -steering
                rightMotorThrottle += steering

                log("Orientation: error=\(orientationErrorDegrees) angularSpeed=\(angularSpeed) targetVel=\(targetAngularVelocity) steer=\(steering)")
            }

            // Send update this frame (we had a target but may not anymore; we need to at least
            // send over the stop values)
            pidEnabled = true
        }

        // Forward position target
        if let targetPosition = _targetPosition {
            // PID measures linear distance along direction of travel (while orientation PID
            // continuously orients toward goal). We stop when the actual position is close enough.
            if (targetPosition - currentPosition).magnitude <= positionGoalTolerance && speed <= positionGoalMaximumSpeed {
                _targetPosition = nil
                _targetForward = nil
                leftMotorThrottle = 0
                rightMotorThrottle = 0
            }

            if let targetPosition = _targetPosition {
                // Position PID -> desired forward velocity
                let positionError = positionErrorAlongForwardAxis(currentPosition: currentPosition, targetPosition: targetPosition, currentForward: currentForward)
                let targetLinearVelocity = _positionPID.update(deltaTime: deltaTime, error: positionError)

                // Velocity -> throttle. If PID P gain is 1.0, this is simply a matter of rescaling to
                // allowed throttle range.
                let direction = sign(targetLinearVelocity)
                let throttle = abs(targetLinearVelocity).mapClamped(oldMin: 0, oldMax: 1, newMin: 0, newMax: maxThrottle)
                leftMotorThrottle += direction * throttle
                rightMotorThrottle += direction * throttle

                log("Position: error=\(positionError) speed=\(speed) targetVel=\(targetLinearVelocity) throttle=\(direction * throttle)")
            }

            // Send update this frame
            pidEnabled = true
        }

        // Send to board
        if pidEnabled {
            guard leftMotorThrottle.isFinite, rightMotorThrottle.isFinite else { lockMotion(); return }
            _leftMotorThrottle = leftMotorThrottle
            _rightMotorThrottle = rightMotorThrottle
            sendUpdateToBoard()
        }
    }

    private func estimateAngularVelocity(deltaTime: Float, lastForward: Vector3, currentForward: Vector3) -> Float {
        let degreesMoved = Vector3.signedAngle(from: lastForward.xzProjected, to: currentForward.xzProjected, axis: .up)
        let degreesPerSecond = degreesMoved / deltaTime
        return degreesPerSecond
    }

    private func positionErrorAlongForwardAxis(currentPosition: Vector3, targetPosition: Vector3, currentForward: Vector3) -> Float {
        let position = Vector3.dot(targetPosition - currentPosition, currentForward) * currentForward + currentPosition
        let delta = position - currentPosition
        let distance = delta.xzProjected.magnitude;
        let sign = sign(Vector3.dot(delta, currentForward))
        return sign * distance;
    }
}

fileprivate func log(_ message: String) {
    print("[HoverboardController] \(message)")
}
