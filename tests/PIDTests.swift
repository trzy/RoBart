// Run with swiftc together with PID.swift.
import Foundation

@main
enum PIDTests {
    static func main() {
        let pid = PID(gains: .init(Kp: 0, Ki: 0, Kd: 1))
        precondition(pid.update(deltaTime: 0.125, error: 1) == 0)
        precondition(pid.update(deltaTime: 0.125, error: 3) == 16)
        precondition(pid.update(deltaTime: 0.125, error: 4) == 8)
        precondition(pid.update(deltaTime: 0, error: 5) == 0)
        precondition(pid.update(deltaTime: 0.125, error: 6) == 0)
        precondition(pid.update(deltaTime: 0.125, error: .nan) == 0)
    }
}
