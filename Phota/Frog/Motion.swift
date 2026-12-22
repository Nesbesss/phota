import Foundation
import SwiftUI

// Time is in milliseconds, as in MOTION.md. Everything here is a pure function of time.

/// Travel (a lid closing, a turn): strong ease-in-out. Arrive (a mouth opening): strong ease-out.
let travel = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.77, y: 0), endControlPoint: UnitPoint(x: 0.175, y: 1))
let arrive = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.23, y: 1), endControlPoint: UnitPoint(x: 0.32, y: 1))

/// Key poses: (ms, value), sorted by time.
typealias Keys = [(Double, Double)]

/// A smooth track through key poses. It passes through each key without stopping and never
/// overshoots one (a monotone cubic). Repeat a value to hold it.
func flow(_ t: Double, _ k: Keys) -> Double {
    let n = k.count
    if t <= k[0].0 { return k[0].1 }
    if t >= k[n - 1].0 { return k[n - 1].1 }
    var i = 0
    while k[i + 1].0 < t { i += 1 }
    func slope(_ j: Int) -> Double { (k[j + 1].1 - k[j].1) / (k[j + 1].0 - k[j].0) }
    func tangent(_ j: Int) -> Double {
        guard j > 0, j < n - 1 else { return 0 }
        let a = slope(j - 1), b = slope(j)
        guard a * b > 0 else { return 0 }
        let h0 = k[j].0 - k[j - 1].0, h1 = k[j + 1].0 - k[j].0
        let w0 = 2 * h1 + h0, w1 = h1 + 2 * h0
        return (w0 + w1) / (w0 / a + w1 / b)
    }
    let h = k[i + 1].0 - k[i].0, s = (t - k[i].0) / h, s2 = s * s, s3 = s2 * s
    return (2 * s3 - 3 * s2 + 1) * k[i].1 + (s3 - 2 * s2 + s) * h * tangent(i)
        + (-2 * s3 + 3 * s2) * k[i + 1].1 + (s3 - s2) * h * tangent(i + 1)
}

/// 0 → 1 inside a window of time, 0 before it and 1 after.
func seg(_ t: Double, _ a: Double, _ b: Double, _ curve: UnitCurve = arrive) -> Double {
    t <= a ? 0 : t >= b ? 1 : curve.value(at: (t - a) / (b - a))
}

/// Back and forth from -1 to 1.
func wave(_ t: Double, _ period: Double, _ phase: Double = 0) -> Double { sin((t / period + phase) * .pi * 2) }

/// A stable pseudo-random number in 0..<1 for item `i`.
nonisolated func seeded(_ i: Int, _ salt: Double = 0) -> Double {
    let x = sin(Double(i) * 12.9898 + salt * 78.233) * 43758.5453
    return x - floor(x)
}

func mix(_ a: Double, _ b: Double, _ k: Double) -> Double { a + (b - a) * k }
nonisolated func clamp(_ x: Double, _ lo: Double = 0, _ hi: Double = 1) -> Double { min(hi, max(lo, x)) }

/// A damped spring that keeps its speed when the goal changes, so nothing ever jumps or restarts.
struct Spring {
    var value: Double
    var speed = 0.0
    var goal: Double
    /// Roughly how long it takes, in seconds, and how much it bounces (1 = not at all).
    var response: Double
    var damping: Double

    init(_ value: Double, response: Double = 0.4, damping: Double = 1) {
        self.value = value
        goal = value
        self.response = response
        self.damping = damping
    }

    mutating func step(_ dt: Double) {
        let k = SpringStep(dt: dt, response: response, damping: damping)
        let x = value - goal
        (value, speed) = (goal + k.xx * x + k.xv * speed, k.vx * x + k.vv * speed)
    }

    mutating func jump(to v: Double) { value = v; goal = v; speed = 0 }
    var isSettled: Bool { abs(value - goal) < 0.001 && abs(speed) < 0.01 }
}

/// One exact time step of a damped spring. Stable at any frame rate, and the same four numbers move every tile.
struct SpringStep {
    let xx, xv, vx, vv: Double

    init(dt: Double, response: Double, damping: Double) {
        let w = 2 * .pi / response
        if damping >= 0.999 {
            let e = exp(-w * dt)
            xx = e * (1 + w * dt); xv = e * dt; vx = -e * w * w * dt; vv = e * (1 - w * dt)
        } else {
            let wd = w * (1 - damping * damping).squareRoot(), a = damping * w
            let e = exp(-a * dt), c = cos(wd * dt), s = sin(wd * dt)
            xx = e * (c + a / wd * s); xv = e * s / wd
            vx = -e * s * (wd + a * a / wd); vv = e * (c - a / wd * s)
        }
    }
}
