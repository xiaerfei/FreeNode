import CoreGraphics
import Foundation

/// 画板内容与纯几何操作，不依赖视图，便于单测。
struct BoardScene: Equatable {
    var elements: [Element] = []

    typealias Lookup = [UUID: Element]

    func lookup() -> Lookup { Dictionary(elements.map { ($0.id, $0) }, uniquingKeysWith: { $1 }) }

    // MARK: - 连线端点

    static let anchorGap: CGFloat = 5

    static func contains(_ shape: Element, _ p: CGPoint, gap: CGFloat = 0) -> Bool {
        let f = shape.frame
        let u = abs(p.x - f.midX), v = abs(p.y - f.midY)
        let a = f.width / 2 + gap, b = f.height / 2 + gap
        guard a > 0, b > 0 else { return false }
        switch shape.kind {
        case .ellipse: return (u / a) * (u / a) + (v / b) * (v / b) <= 1
        case .diamond: return u / (a + gap * 0.4) + v / (b + gap * 0.4) <= 1
        default: return u <= a && v <= b
        }
    }

    private static func boundary(_ shape: Element, from inside: CGPoint, to outside: CGPoint, gap: CGFloat) -> CGPoint {
        var lo: CGFloat = 0, hi: CGFloat = 1
        for _ in 0..<24 {
            let mid = (lo + hi) / 2
            if contains(shape, inside.lerp(outside, mid), gap: gap) { lo = mid } else { hi = mid }
        }
        return inside.lerp(outside, lo)
    }

    private static func anchorPoint(_ shape: Element, _ a: Anchor) -> CGPoint {
        let f = shape.frame
        let p = CGPoint(x: f.minX + a.fx * f.width, y: f.minY + a.fy * f.height)
        return contains(shape, p) ? p : boundary(shape, from: f.center, to: p, gap: 0)
    }

    /// 连线实际绘制的两个端点：吸附端落在图形边缘外侧，图形移动后自动跟随。
    static func ends(_ line: Element, _ lookup: Lookup) -> (CGPoint, CGPoint) {
        let s = line.from.flatMap { lookup[$0.id] }, t = line.to.flatMap { lookup[$0.id] }
        let a = s.map { anchorPoint($0, line.from!) } ?? line.start
        let b = t.map { anchorPoint($0, line.to!) } ?? line.end
        func clip(_ shape: Element?, _ p: CGPoint, _ q: CGPoint) -> CGPoint {
            guard let shape, !contains(shape, q, gap: anchorGap) else { return p }
            return boundary(shape, from: p, to: q, gap: anchorGap)
        }
        return (clip(s, a, b), clip(t, b, a))
    }

    /// 查找可吸附的图形，多个重叠时取面积最小的。
    func anchor(at p: CGPoint, tolerance: CGFloat) -> Anchor? {
        let hit = elements
            .filter { ($0.kind.isShape || $0.kind == .text) && Self.contains($0, p, gap: tolerance) }
            .min { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
        guard let f = hit?.frame, let id = hit?.id, f.width > 0, f.height > 0 else { return nil }
        return Anchor(id: id,
                      fx: max(0, min(1, (p.x - f.minX) / f.width)),
                      fy: max(0, min(1, (p.y - f.minY) / f.height)))
    }

    /// 给连线两端计算吸附；两端落在同一图形时不吸附。
    func anchored(_ line: Element, tolerance: CGFloat) -> Element {
        var line = line
        line.from = anchor(at: line.start, tolerance: tolerance)
        line.to = anchor(at: line.end, tolerance: tolerance)
        if let a = line.from, a.id == line.to?.id { line.from = nil; line.to = nil }
        return line
    }

    // MARK: - 范围与命中

    static func bounds(_ e: Element, _ lookup: Lookup) -> CGRect {
        guard e.kind.isLine else { return e.frame }
        let (a, b) = ends(e, lookup)
        return CGRect(corner: a, b)
    }

    /// 含线宽、箭头和标签的可见范围，用于剔除与导出裁切。
    static func visualBounds(_ e: Element, _ lookup: Lookup) -> CGRect {
        let base = bounds(e, lookup)
        switch e.kind {
        case .pen: return base.expanded(e.size.pen)
        case .marker: return base.expanded(e.size.marker / 2 + 1)
        case .arrow, .line:
            let r = base.expanded(10 + e.size.outline * 3)
            return e.text.isEmpty ? r : r.union(TextLayout.labelRect(e, center: base.center).expanded(6))
        case .text: return base.expanded(2)
        default: return base.expanded(e.size.outline)
        }
    }

    func contentBounds(_ ids: Set<UUID>? = nil) -> CGRect? {
        let map = lookup()
        return .bounding(elements.filter { ids?.contains($0.id) ?? true }.map { Self.visualBounds($0, map) })
    }

    func selectionBounds(_ ids: Set<UUID>) -> CGRect? {
        let map = lookup()
        return .bounding(elements.filter { ids.contains($0.id) }.map { Self.bounds($0, map) })
    }

    /// 是否点中笔迹、边框或文字本身（不含图形空白内部）。
    static func touches(_ e: Element, _ p: CGPoint, tolerance t: CGFloat, _ lookup: Lookup) -> Bool {
        guard visualBounds(e, lookup).expanded(t).contains(p) else { return false }
        switch e.kind {
        case .pen, .marker:
            let r = t + (e.kind == .pen ? e.size.pen : e.size.marker) / 2
            let q = p - e.frame.origin
            guard let first = e.points.first else { return false }
            var prev = CGPoint(x: first.x, y: first.y)
            if (q - prev).length <= r { return true }
            for s in e.points.dropFirst() {
                let cur = CGPoint(x: s.x, y: s.y)
                if q.distance(toSegment: prev, cur) <= r { return true }
                prev = cur
            }
            return false
        case .arrow, .line:
            let (a, b) = ends(e, lookup)
            if p.distance(toSegment: a, b) <= t + e.size.outline { return true }
            return !e.text.isEmpty && TextLayout.labelRect(e, center: a.lerp(b, 0.5)).contains(p)
        case .text:
            return e.frame.expanded(t).contains(p)
        case .image:
            return e.frame.contains(p)
        default:
            if contains(e, p, gap: t), !contains(e, p, gap: -t) { return true }
            guard !e.text.isEmpty else { return false }
            let m = TextLayout.measure(e)
            return CGRect(x: e.frame.midX - m.width / 2, y: e.frame.midY - m.height / 2,
                          width: m.width, height: m.height).contains(p)
        }
    }

    func hit(_ p: CGPoint, tolerance: CGFloat) -> UUID? {
        let map = lookup()
        // 截图会挡住下面的内容，只在它和它上面的元素里找。
        let cover = elements.lastIndex { $0.kind == .image && $0.frame.contains(p) }
        let above = cover.map { elements[$0...] } ?? elements[...]
        if let e = above.last(where: { $0.kind != .image && Self.touches($0, p, tolerance: tolerance, map) }) { return e.id }
        return above.filter { $0.kind == .image && $0.frame.contains(p) || $0.kind.isShape && Self.contains($0, p) }
            .min { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }?.id
    }

    /// 画在截图上的标注：层级在截图之上且中心落在截图内；连线任一端在截图内即算，连着截图外图形的除外。
    func annotations(on imageID: UUID) -> Set<UUID> {
        guard let i = elements.firstIndex(where: { $0.id == imageID && $0.kind == .image }) else { return [] }
        let map = lookup(), area = elements[i].frame
        let above = elements[(i + 1)...]
        var ids = Set(above.filter { !$0.kind.isLine && area.contains($0.frame.center) }.map(\.id))
        for e in above where e.kind.isLine {
            let (a, b) = Self.ends(e, map)
            let linked = [e.from, e.to].compactMap { $0?.id }.filter { map[$0] != nil }
            if area.contains(a) || area.contains(b), linked.allSatisfy(ids.contains) { ids.insert(e.id) }
        }
        return ids
    }

    // MARK: - 编辑

    /// 删除元素；指向它们的连线固定在当前位置，不会跳动。
    func removing(_ ids: Set<UUID>) -> BoardScene {
        let map = lookup()
        return BoardScene(elements: elements.filter { !ids.contains($0.id) }.map { e in
            guard e.kind.isLine else { return e }
            return Self.detached(e, map) { !ids.contains($0) }
        })
    }

    private static func detached(_ e: Element, _ map: Lookup, keep: (UUID) -> Bool) -> Element {
        let dropFrom = e.from.map { !keep($0.id) } ?? false
        let dropTo = e.to.map { !keep($0.id) } ?? false
        guard dropFrom || dropTo else { return e }
        var e = e
        (e.start, e.end) = ends(e, map)
        if dropFrom { e.from = nil }
        if dropTo { e.to = nil }
        return e
    }

    func translated(_ ids: Set<UUID>, by d: CGPoint) -> BoardScene {
        let map = lookup()
        return BoardScene(elements: elements.map { e in
            guard ids.contains(e.id) else { return e }
            var e = e.kind.isLine ? Self.detached(e, map) { ids.contains($0) } : e
            e.frame.origin = e.frame.origin + d
            e.start = e.start + d
            e.end = e.end + d
            return e
        })
    }

    func scaled(_ ids: Set<UUID>, from a: CGRect, to b: CGRect) -> BoardScene {
        let sx = a.width > 0 ? b.width / a.width : 1
        let sy = a.height > 0 ? b.height / a.height : 1
        func map(_ p: CGPoint) -> CGPoint {
            CGPoint(x: b.minX + (p.x - a.minX) * sx, y: b.minY + (p.y - a.minY) * sy)
        }
        return BoardScene(elements: elements.map { e in
            guard ids.contains(e.id) else { return e }
            var e = e
            e.start = map(e.start)
            e.end = map(e.end)
            e.frame = CGRect(origin: map(e.frame.origin),
                             size: CGSize(width: e.frame.width * sx, height: e.frame.height * sy))
            e.points = e.points.map { StrokePoint(x: $0.x * sx, y: $0.y * sy, w: $0.w) }
            if e.kind == .text {
                e.textScale *= min(sx, sy)
                e = TextLayout.fitted(e)
            }
            return e
        })
    }

    /// 复制出一组新元素：组内连线继续相连，连到组外的端点断开。
    func copies(_ ids: Set<UUID>, offset d: CGPoint) -> [Element] {
        let map = lookup()
        var renamed: [UUID: UUID] = [:]
        ids.forEach { renamed[$0] = UUID() }
        return elements.filter { ids.contains($0.id) }.map { e in
            var e = e.kind.isLine ? Self.detached(e, map) { ids.contains($0) } : e
            e.id = renamed[e.id]!
            e.from = e.from.map { Anchor(id: renamed[$0.id]!, fx: $0.fx, fy: $0.fy) }
            e.to = e.to.map { Anchor(id: renamed[$0.id]!, fx: $0.fx, fy: $0.fy) }
            e.frame.origin = e.frame.origin + d
            e.start = e.start + d
            e.end = e.end + d
            return e
        }
    }
}
