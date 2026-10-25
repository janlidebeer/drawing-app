import XCTest
@testable import InputKit

/// Expected values come from tools/refmodel.py ("PressureSimulator" golden), not from this code.
final class PressureSimulatorTests: XCTestCase {
    func testGoldenSequence() {
        var sim = PressureSimulator()
        let samples: [(x: Double, t: Double)] = [(0, 0.00), (0, 0.01), (50, 0.02), (150, 0.03), (150, 0.04)]
        let expected = [0.6, 0.72, 0.594, 0.5058, 0.65406]
        for (i, s) in samples.enumerated() {
            XCTAssertEqual(sim.pressure(x: s.x, y: 0, time: s.t), expected[i], accuracy: 1e-9, "sample \(i)")
        }
    }

    func testFirstSampleUsesNeutralStart() {
        var sim = PressureSimulator()
        XCTAssertEqual(sim.pressure(x: 10, y: 10, time: 0), 0.6, accuracy: 1e-12)
    }

    func testSustainedFastMotionSettlesNearMinimum() {
        var sim = PressureSimulator()
        _ = sim.pressure(x: 0, y: 0, time: 0)
        var last = 1.0
        for i in 1..<60 { last = sim.pressure(x: Double(i) * 100, y: 0, time: Double(i) * 0.01) }
        XCTAssertEqual(last, 0.3, accuracy: 0.01)
    }

    func testResetReturnsToNeutralStart() {
        var sim = PressureSimulator()
        _ = sim.pressure(x: 0, y: 0, time: 0)
        _ = sim.pressure(x: 500, y: 0, time: 0.01)
        sim.reset()
        XCTAssertEqual(sim.pressure(x: 0, y: 0, time: 1), 0.6, accuracy: 1e-12)
    }

    func testLinearCurveIsIdentity() {
        XCTAssertEqual(PressureCurve.linear.apply(0.37), 0.37, accuracy: 1e-12)
    }

    func testTwoSegmentCurve() {
        let c = PressureCurve(points: [(0, 0), (0.5, 0.8), (1, 1)])
        XCTAssertEqual(c.apply(0.25), 0.4, accuracy: 1e-12)
        XCTAssertEqual(c.apply(0.75), 0.9, accuracy: 1e-12)
        XCTAssertEqual(c.apply(-1), 0, accuracy: 1e-12)
        XCTAssertEqual(c.apply(2), 1, accuracy: 1e-12)
    }
}
