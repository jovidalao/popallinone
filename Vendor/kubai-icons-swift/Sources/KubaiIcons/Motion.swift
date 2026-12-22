import Foundation
import CoreGraphics

// The two-tone motion, ported from packages/core/src/duotone.js.
// Hover: 480ms on cubic-bezier(.34, 1.56, .64, 1), a small overshoot, to a pose held while
// active; leave: 360ms back on cubic-bezier(.33, 1, .68, 1). Keyframed motions spread their
// keyframes evenly and add 110ms for each one after the first.

enum DuoTiming {
    static let duration: Double = 480
    static let step: Double = 110
    static let back: Double = 360
    static let ease = bezier(0.34, 1.56, 0.64, 1)
    static let easeBack = bezier(0.33, 1, 0.68, 1)
}

/// A CSS cubic-bezier timing function: x is time, the result is progress.
func bezier(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) -> @Sendable (Double) -> Double {
    let cx = 3 * x1, bx = 3 * (x2 - x1) - cx, ax = 1 - cx - bx
    let cy = 3 * y1, by = 3 * (y2 - y1) - cy, ay = 1 - cy - by
    return { x in
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        var t = x
        for _ in 0..<8 {
            let e = ((ax * t + bx) * t + cx) * t - x
            if abs(e) < 1e-5 { break }
            let d = (3 * ax * t + 2 * bx) * t + cx
            if abs(d) < 1e-6 { break }
            t -= e / d
        }
        return ((ay * t + by) * t + cy) * t
    }
}

private func inOut(_ t: Double) -> Double { t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2 }

let restPose: DuoPose = [.x: 0, .y: 0, .r: 0, .s: 1, .sx: 1, .sy: 1, .a: 1, .w: 1]

extension DuoMove {
    var restValues: DuoPose { restPose.merging(rest) { _, b in b } }

    /// How many keyframes the longest track has.
    var keyCount: Int {
        targets.values.reduce(1) { m, t in if case .keys(let k) = t { return max(m, k.count) }; return m }
    }

    /// The values `q` of the way through a motion from `from`: towards the held pose when `on`,
    /// back to rest otherwise. Only the values this move touches are returned.
    func values(_ q: Double, from: DuoPose?, on: Bool) -> DuoPose {
        let r = restValues
        var o: DuoPose = [:]
        for k in DuoKey.allCases where targets[k] != nil || rest[k] != nil {
            let start = (from ?? r)[k] ?? r[k]!
            let target: DuoTrack = on ? (targets[k] ?? .held(r[k]!)) : .held(r[k]!)
            o[k] = track(start, target, q, on ? DuoTiming.ease : DuoTiming.easeBack)
        }
        return o
    }
}

private func track(_ from: Double, _ v: DuoTrack, _ q: Double, _ ease: (Double) -> Double) -> Double {
    let pts: [Double]
    switch v {
    case .held(let x): pts = [from, x]
    case .keys(let xs): pts = [from] + xs
    }
    let m = pts.count - 1
    if m == 1 { return from + (pts[1] - from) * ease(q) }
    // Keys that keep moving the same way are one stretch: the motion runs through them without
    // stopping and slows only where it turns back or holds still.
    // q below 0 would index before the first keyframe.
    let k = min(Double(m) - 1e-9, max(0, q * Double(m)))
    func way(_ j: Int) -> Double { let d = pts[j + 1] - pts[j]; return d > 0 ? 1 : (d < 0 ? -1 : 0) }
    var a = Int(k.rounded(.down)), b = a + 1
    let d = way(a)
    if d != 0 {
        while a > 0 && way(a - 1) == d { a -= 1 }
        while b < m && way(b) == d { b += 1 }
    }
    let t = (k - Double(a)) / Double(b - a)
    return pts[a] + (pts[b] - pts[a]) * (b == m ? ease(t) : inOut(t))
}

extension DuoIcon {
    /// How long the motion in runs, in ms.
    var duration: Double {
        ms ?? DuoTiming.duration + DuoTiming.step * Double((moves.values.map(\.keyCount).max() ?? 1) - 1)
    }
}

/// The state of an icon's motion: a pure function of time, so a view can draw any frame.
/// Changing `active` starts a new motion from wherever the current one is.
struct DuoMotion: Sendable {
    private(set) var active = false
    /// When the current motion started, in ms.
    private var start: Double = -.infinity
    /// The pose of each target when it started.
    private var from: [String: DuoPose]

    init(_ icon: DuoIcon) {
        from = icon.moves.mapValues(\.restValues)
    }

    /// The pose of each target at `time` (ms).
    func poses(_ icon: DuoIcon, at time: Double) -> [String: DuoPose] {
        let run = active ? icon.duration : DuoTiming.back
        let q = run <= 0 ? 1 : min(1, max(0, (time - start) / run))
        var out: [String: DuoPose] = [:]
        for (k, p) in icon.moves {
            let f = from[k] ?? p.restValues
            out[k] = f.merging(p.values(q, from: f, on: active)) { _, b in b }
        }
        return out
    }

    /// Starts the motion in (true) or back to rest (false) at `time`; `instant` jumps there.
    mutating func set(_ on: Bool, icon: DuoIcon, at time: Double, instant: Bool = false) {
        guard on != active, !icon.moves.isEmpty else { return }
        from = poses(icon, at: time)
        active = on
        start = instant ? -.infinity : time
    }

    /// Whether a motion is still running at `time`.
    func isRunning(_ icon: DuoIcon, at time: Double) -> Bool {
        time - start < (active ? icon.duration : DuoTiming.back)
    }

    /// How long until the current motion ends, in ms.
    func remaining(_ icon: DuoIcon, at time: Double) -> Double {
        max(0, (active ? icon.duration : DuoTiming.back) - (time - start))
    }
}

extension DuoMove {
    /// translate(x + ox, y + oy) rotate(r) scale(s·sx, s·sy) translate(-ox, -oy)
    func transform(_ v: DuoPose) -> CGAffineTransform {
        let g = { (k: DuoKey) in v[k] ?? restPose[k]! }
        let s = g(.s)
        return CGAffineTransform(translationX: g(.x) + origin.x, y: g(.y) + origin.y)
            .rotated(by: g(.r) * .pi / 180)
            .scaledBy(x: s * g(.sx), y: s * g(.sy))
            .translatedBy(x: -origin.x, y: -origin.y)
    }
}
