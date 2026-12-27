import CoreGraphics

func + (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x + b.x, y: a.y + b.y) }
func - (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x - b.x, y: a.y - b.y) }
func * (a: CGPoint, k: CGFloat) -> CGPoint { CGPoint(x: a.x * k, y: a.y * k) }

extension CGPoint {
    var length: CGFloat { hypot(x, y) }

    func lerp(_ other: CGPoint, _ t: CGFloat) -> CGPoint { self + (other - self) * t }

    func distance(toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let d = b - a
        let len2 = d.x * d.x + d.y * d.y
        guard len2 > 0 else { return (self - a).length }
        let t = max(0, min(1, ((x - a.x) * d.x + (y - a.y) * d.y) / len2))
        return (self - a.lerp(b, t)).length
    }
}

extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }

    init(corner a: CGPoint, _ b: CGPoint) {
        self.init(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    func expanded(_ d: CGFloat) -> CGRect { insetBy(dx: -d, dy: -d) }

    /// CGRect.union 会把零面积矩形当普通矩形处理，但 .null 参与时返回另一方，这里统一成可选语义。
    static func bounding(_ rects: [CGRect]) -> CGRect? {
        rects.isEmpty ? nil : rects.reduce(CGRect.null) { $0.union($1) }
    }
}
