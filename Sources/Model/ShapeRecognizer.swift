import CoreGraphics

/// 把一笔手绘识别成规整图形，识别不出返回 nil，保留原笔迹。
enum ShapeRecognizer {
    enum Result: Equatable {
        case shape(Kind, CGRect)
        case line(Kind, CGPoint, CGPoint)
    }

    static func recognize(_ raw: [CGPoint], minSize: CGFloat) -> Result? {
        let pts = resample(raw, count: 96)
        guard pts.count > 8, let first = pts.first, let last = pts.last else { return nil }
        let xs = pts.map(\.x), ys = pts.map(\.y)
        let box = CGRect(corner: CGPoint(x: xs.min()!, y: ys.min()!), CGPoint(x: xs.max()!, y: ys.max()!))
        let diag = hypot(box.width, box.height)
        guard diag >= minSize else { return nil }

        let closed = (first - last).length < diag * 0.3 && min(box.width, box.height) > max(box.width, box.height) * 0.1
        return closed ? closedShape(pts, box) : straightLine(pts, first)
    }

    private static func closedShape(_ pts: [CGPoint], _ box: CGRect) -> Result? {
        var ellipse: CGFloat = 0, rect: CGFloat = 0, diamond: CGFloat = 0
        for p in pts {
            let u = abs(p.x - box.midX) / (box.width / 2), v = abs(p.y - box.midY) / (box.height / 2)
            ellipse += abs(hypot(u, v) - 1)
            rect += abs(max(u, v) - 1)
            diamond += abs(u + v - 1)
        }
        let best = [(Kind.ellipse, ellipse), (.rectangle, rect), (.diamond, diamond)].min { $0.1 < $1.1 }!
        return best.1 / CGFloat(pts.count) < 0.14 ? .shape(best.0, box) : nil
    }

    /// 从起点到最远点够直就算线；越过最远点后还有一小段回折，视为一笔画出的箭头。
    private static func straightLine(_ pts: [CGPoint], _ first: CGPoint) -> Result? {
        let reaches = pts.map { ($0 - first).length }
        // 画箭头时笔尖会多次经过顶点，取第一次到达的位置，否则折返部分会被算进箭杆。
        var tip = reaches.firstIndex { $0 >= reaches.max()! * 0.96 }!
        while tip + 1 < pts.count, reaches[tip + 1] > reaches[tip] { tip += 1 }
        let reach = reaches[tip]
        let shaft = pathLength(pts[...tip]), rest = pathLength(pts[tip...])
        guard shaft > 0, reach / shaft > 0.93 else { return nil }
        let end = leveled(first, pts[tip])
        if rest < reach * 0.08 { return .line(.line, first, end) }
        if rest < reach * 1.1 { return .line(.arrow, first, end) }
        return nil
    }

    /// 接近水平或垂直（约 5° 内）时拉平。
    private static func leveled(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
        let d = b - a
        if abs(d.y) < abs(d.x) * 0.09 { return CGPoint(x: b.x, y: a.y) }
        if abs(d.x) < abs(d.y) * 0.09 { return CGPoint(x: a.x, y: b.y) }
        return b
    }

    private static func pathLength(_ pts: ArraySlice<CGPoint>) -> CGFloat {
        zip(pts, pts.dropFirst()).reduce(0) { $0 + ($1.1 - $1.0).length }
    }

    private static func resample(_ pts: [CGPoint], count: Int) -> [CGPoint] {
        let total = pathLength(pts[...])
        guard total > 0, var prev = pts.first else { return [] }
        let step = total / CGFloat(count - 1)
        var out = [prev], need = step
        for p in pts.dropFirst() {
            var d = (p - prev).length
            while d >= need, d > 0 {
                prev = prev.lerp(p, need / d)
                out.append(prev)
                d = (p - prev).length
                need = step
            }
            need -= d
            prev = p
        }
        if out.count < count { out.append(pts.last!) }
        return out
    }
}
