import Foundation
import CoreGraphics

public enum RecognizedBrushGesture: String, Equatable {
    case highlighter
    case lasso
}

public struct StrokeClassificationResult: Equatable {
    public let gesture: RecognizedBrushGesture
    public let minimumBoundingRect: CGRect
    public let totalArcLength: CGFloat
    public let netWindingRadians: CGFloat
}

public enum StrokeClassifier {
    public static func classify(
        points: [CGPoint],
        invocationMode: BrushInvocationMode,
        brushWidth: CGFloat = 26.0
    ) -> StrokeClassificationResult {
        let bbox = minimumUprightBoundingRect(for: points)

        if invocationMode == .forceOCR {
            return StrokeClassificationResult(
                gesture: .highlighter,
                minimumBoundingRect: bbox,
                totalArcLength: computeArcLength(points),
                netWindingRadians: 0
            )
        }
        if invocationMode == .forceScreenshot {
            return StrokeClassificationResult(
                gesture: .lasso,
                minimumBoundingRect: bbox,
                totalArcLength: computeArcLength(points),
                netWindingRadians: 0
            )
        }

        let resampled = resample(points: points, minSpacing: 6.0)
        let arcLen = computeArcLength(resampled)
        guard resampled.count >= 6 else {
            return StrokeClassificationResult(
                gesture: .highlighter,
                minimumBoundingRect: bbox,
                totalArcLength: arcLen,
                netWindingRadians: 0
            )
        }

        let diagonal = hypot(bbox.width, bbox.height)
        let minDim = min(bbox.width, bbox.height)
        let maxDim = max(bbox.width, bbox.height)
        let startEndDist = hypot(
            resampled.last!.x - resampled.first!.x,
            resampled.last!.y - resampled.first!.y
        )

        let (netWinding, sharpReversalCount) = computeWindingAndReversals(resampled)
        let absWinding = abs(netWinding)
        let closureRatio = diagonal > 1 ? (startEndDist / diagonal) : 1.0
        let hasLoopIntersection = hasNonAdjacentIntersection(resampled)
        let polygonArea = computeShoelaceArea(resampled)
        let bboxArea = max(bbox.width * bbox.height, 1)
        let areaFillRatio = polygonArea / bboxArea

        // Evaluate STRONG loop closure & enclosed area FIRST so circling a single horizontal/vertical line of text still classifies as `.lasso`!
        let isStrongClosedLoop = (absWinding >= 3.85 && closureRatio <= 0.45 && minDim >= 18 && areaFillRatio >= 0.25)
        let isStrongIntersectingLoop = (hasLoopIntersection && minDim >= 22 && areaFillRatio >= 0.30 && sharpReversalCount <= 1)
        if isStrongClosedLoop || isStrongIntersectingLoop {
            return StrokeClassificationResult(
                gesture: .lasso,
                minimumBoundingRect: bbox,
                totalArcLength: arcLen,
                netWindingRadians: netWinding
            )
        }

        // Flat / open stroke (single-line or double-line horizontal/vertical highlight without strong loop closure)
        if minDim < max(brushWidth * 1.35, 34.0) && (maxDim / max(minDim, 1)) > 2.6 {
            return StrokeClassificationResult(
                gesture: .highlighter,
                minimumBoundingRect: bbox,
                totalArcLength: arcLen,
                netWindingRadians: netWinding
            )
        }

        // Back-and-forth zig-zag scrubbing produces sharp >140° fold-backs with low enclosed area
        if sharpReversalCount >= 2 && absWinding < 3.6 && areaFillRatio < 0.32 {
            return StrokeClassificationResult(
                gesture: .highlighter,
                minimumBoundingRect: bbox,
                totalArcLength: arcLen,
                netWindingRadians: netWinding
            )
        }

        let isWindingLoop = (absWinding >= 3.25 && closureRatio <= 0.52 && minDim >= 22 && areaFillRatio >= 0.24 && sharpReversalCount <= 1)
        let isClosedPerimeter = (closureRatio <= 0.46 && arcLen >= diagonal * 1.68 && minDim >= 24 && areaFillRatio >= 0.30 && sharpReversalCount <= 1)

        let gesture: RecognizedBrushGesture = (isWindingLoop || isClosedPerimeter)
            ? .lasso
            : .highlighter

        return StrokeClassificationResult(
            gesture: gesture,
            minimumBoundingRect: bbox,
            totalArcLength: arcLen,
            netWindingRadians: netWinding
        )
    }

    /// Interpolates sparse 2-point fast flick strokes so hit-testing and arc checks never miss fast drags.
    public static func densifyStroke(_ points: [CGPoint], maxStep: CGFloat = 6.0) -> [CGPoint] {
        guard points.count >= 2 else { return points }
        var out: [CGPoint] = [points[0]]
        for i in 1..<points.count {
            let a = points[i - 1]
            let b = points[i]
            let dist = hypot(b.x - a.x, b.y - a.y)
            if dist > maxStep {
                let steps = Int(ceil(dist / maxStep))
                for s in 1...steps {
                    let t = CGFloat(s) / CGFloat(steps)
                    out.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
                }
            } else {
                out.append(b)
            }
        }
        return out
    }

    public static func minimumUprightBoundingRect(for points: [CGPoint], padding: CGFloat = 0, clampTo bounds: CGRect? = nil) -> CGRect {
        guard let first = points.first else { return .zero }
        var minX = first.x
        var maxX = first.x
        var minY = first.y
        var maxY = first.y
        for p in points.dropFirst() {
            if p.x < minX { minX = p.x }
            if p.x > maxX { maxX = p.x }
            if p.y < minY { minY = p.y }
            if p.y > maxY { maxY = p.y }
        }
        var rect = CGRect(
            x: minX - padding,
            y: minY - padding,
            width: max(maxX - minX + padding * 2, 1),
            height: max(maxY - minY + padding * 2, 1)
        )
        if let bounds {
            rect = rect.intersection(bounds)
        }
        return rect.isNull ? .zero : rect
    }

    // MARK: - Geometry Helpers

    public static func distanceFromPointToSegment(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lenSq = dx * dx + dy * dy
        if lenSq < 0.0001 {
            return hypot(p.x - a.x, p.y - a.y)
        }
        var t = ((p.x - a.x) * dx + (p.y - a.y) * dy) / lenSq
        t = max(0, min(1, t))
        let projX = a.x + t * dx
        let projY = a.y + t * dy
        return hypot(p.x - projX, p.y - projY)
    }

    public static func distanceFromPointToPolyline(_ p: CGPoint, polyline: [CGPoint]) -> CGFloat {
        guard let first = polyline.first else { return .greatestFiniteMagnitude }
        if polyline.count == 1 {
            return hypot(p.x - first.x, p.y - first.y)
        }
        var best = CGFloat.greatestFiniteMagnitude
        for i in 0..<(polyline.count - 1) {
            let d = distanceFromPointToSegment(p, polyline[i], polyline[i + 1])
            if d < best { best = d }
        }
        return best
    }

    /// How far `p` lies past the start or end of the stroke, measured along the stroke's direction at that end;
    /// 0 when the stroke passes alongside `p`. A brush leaves a round cap past where the pen stopped, and callers use
    /// this so that cap alone does not pick up the next character.
    public static func overshootPastEnds(_ p: CGPoint, polyline: [CGPoint]) -> CGFloat {
        guard polyline.count >= 2 else { return 0 }
        var best = CGFloat.greatestFiniteMagnitude, bestIndex = 0, bestT: CGFloat = 0
        for i in 0..<(polyline.count - 1) {
            let a = polyline[i], b = polyline[i + 1]
            let dx = b.x - a.x, dy = b.y - a.y, len2 = dx * dx + dy * dy
            let t = len2 > 0 ? max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2)) : 0
            let d = hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
            if d < best { best = d; bestIndex = i; bestT = t }
        }
        let atStart = bestIndex == 0 && bestT == 0
        let atEnd = bestIndex == polyline.count - 2 && bestT == 1
        guard atStart || atEnd else { return 0 }
        let fromTip = atStart ? polyline : polyline.reversed()
        let tip = fromTip[0]
        // Direction into the stroke over a few points, so jitter right at the tip does not swing it.
        guard let inner = fromTip.first(where: { hypot($0.x - tip.x, $0.y - tip.y) >= 8 }) ?? fromTip.last,
              inner != tip else { return 0 }
        let len = hypot(inner.x - tip.x, inner.y - tip.y)
        return max(0, -((p.x - tip.x) * (inner.x - tip.x) + (p.y - tip.y) * (inner.y - tip.y)) / len)
    }

    private static func resample(points: [CGPoint], minSpacing: CGFloat) -> [CGPoint] {
        guard let first = points.first else { return [] }
        var out: [CGPoint] = [first]
        for pt in points.dropFirst() {
            let prev = out.last!
            if hypot(pt.x - prev.x, pt.y - prev.y) >= minSpacing {
                out.append(pt)
            }
        }
        if let last = points.last, out.last != last {
            out.append(last)
        }
        return out
    }

    public static func computeArcLength(_ points: [CGPoint]) -> CGFloat {
        guard points.count >= 2 else { return 0 }
        var sum: CGFloat = 0
        for i in 0..<(points.count - 1) {
            sum += hypot(points[i + 1].x - points[i].x, points[i + 1].y - points[i].y)
        }
        return sum
    }

    private static func computeWindingAndReversals(_ points: [CGPoint]) -> (CGFloat, Int) {
        guard points.count >= 3 else { return (0, 0) }
        var signedWinding: CGFloat = 0
        var reversals = 0
        for i in 1..<(points.count - 1) {
            let v1 = CGPoint(x: points[i].x - points[i - 1].x, y: points[i].y - points[i - 1].y)
            let v2 = CGPoint(x: points[i + 1].x - points[i].x, y: points[i + 1].y - points[i].y)
            let l1 = hypot(v1.x, v1.y)
            let l2 = hypot(v2.x, v2.y)
            guard l1 > 0.5 && l2 > 0.5 else { continue }
            let cross = v1.x * v2.y - v1.y * v2.x
            let dot = v1.x * v2.x + v1.y * v2.y
            let angle = atan2(cross, dot)
            if abs(angle) > 2.45 {
                reversals += 1
            } else {
                signedWinding += angle
            }
        }
        return (signedWinding, reversals)
    }

    private static func computeShoelaceArea(_ points: [CGPoint]) -> CGFloat {
        guard points.count >= 3 else { return 0 }
        var area: CGFloat = 0
        for i in 0..<points.count {
            let j = (i + 1) % points.count
            area += points[i].x * points[j].y - points[j].x * points[i].y
        }
        return abs(area) * 0.5
    }

    private static func hasNonAdjacentIntersection(_ points: [CGPoint]) -> Bool {
        guard points.count >= 6 else { return false }
        let segCount = points.count - 1
        // Cap checked vertex count to keep long strokes O(1) bounded
        let step = max(1, segCount / 90)
        var i = 0
        while i < segCount {
            let nextI = min(i + step, segCount)
            var j = nextI + step * 2
            while j < segCount {
                let nextJ = min(j + step, segCount)
                if segmentsIntersect(points[i], points[nextI], points[j], points[nextJ]) {
                    return true
                }
                j += step
            }
            i += step
        }
        return false
    }

    private static func segmentsIntersect(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint) -> Bool {
        func ccw(_ p1: CGPoint, _ p2: CGPoint, _ p3: CGPoint) -> CGFloat {
            (p2.x - p1.x) * (p3.y - p1.y) - (p2.y - p1.y) * (p3.x - p1.x)
        }
        let d1 = ccw(a, b, c)
        let d2 = ccw(a, b, d)
        let d3 = ccw(c, d, a)
        let d4 = ccw(c, d, b)
        return ((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0)) &&
               ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0))
    }
}
