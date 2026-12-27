import AppKit

/// 把元素画进 CGContext（翻转坐标系，y 向下）。屏幕、PNG、PDF 共用。
final class Renderer {
    private var cache: [UUID: (points: [StrokePoint], width: CGFloat, path: CGPath)] = [:]

    func draw(_ scene: BoardScene, in ctx: CGContext, clip: CGRect? = nil, hidingTextOf hidden: UUID? = nil) {
        let map = scene.lookup()
        if cache.count > scene.elements.count * 2 + 200 { cache.removeAll() }
        for e in scene.elements {
            if let clip, !clip.intersects(BoardScene.visualBounds(e, map).expanded(1)) { continue }
            draw(e, in: ctx, map, hideText: e.id == hidden)
        }
    }

    func draw(_ e: Element, in ctx: CGContext, _ map: BoardScene.Lookup, hideText: Bool = false) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        let color = e.color.color.cgColor
        ctx.setStrokeColor(color)
        ctx.setFillColor(color)
        ctx.setLineWidth(e.size.outline)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        switch e.kind {
        case .pen:
            ctx.translateBy(x: e.frame.minX, y: e.frame.minY)
            ctx.addPath(inkPath(e))
            ctx.fillPath()
        case .marker:
            ctx.translateBy(x: e.frame.minX, y: e.frame.minY)
            ctx.setBlendMode(.multiply)
            ctx.setAlpha(0.35)
            ctx.setLineWidth(e.size.marker)
            ctx.addPath(markerPath(e))
            ctx.strokePath()
        case .rectangle, .ellipse, .diamond:
            let path = Self.outline(e)
            if e.filled {
                ctx.setFillColor(e.color.color.withAlphaComponent(0.14).cgColor)
                ctx.addPath(path)
                ctx.fillPath()
            }
            ctx.addPath(path)
            ctx.strokePath()
            if !hideText { drawLabel(e, center: e.frame.center, in: ctx) }
        case .arrow, .line:
            drawLine(e, in: ctx, map, hideText: hideText)
        case .text:
            if !hideText { drawLabel(e, center: e.frame.center, in: ctx) }
        case .image:
            drawImage(e, in: ctx)
        }
    }

    private func drawImage(_ e: Element, in ctx: CGContext) {
        let f = e.frame
        if let image = e.image?.cgImage {
            ctx.saveGState()
            ctx.translateBy(x: f.minX, y: f.maxY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(origin: .zero, size: f.size))
            ctx.restoreGState()
        }
        // 白底截图放在白画布上看不出边界，描一圈浅灰细线。
        ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.18))
        ctx.setLineWidth(1)
        ctx.stroke(f)
    }

    static func outline(_ e: Element, inset: CGFloat = 0) -> CGPath {
        let f = e.frame.insetBy(dx: inset, dy: inset)
        switch e.kind {
        case .ellipse:
            return CGPath(ellipseIn: f, transform: nil)
        case .diamond:
            let p = CGMutablePath()
            p.addLines(between: [CGPoint(x: f.midX, y: f.minY), CGPoint(x: f.maxX, y: f.midY),
                                 CGPoint(x: f.midX, y: f.maxY), CGPoint(x: f.minX, y: f.midY)])
            p.closeSubpath()
            return p
        default:
            let r = max(0, min(8, f.width / 2, f.height / 2))
            return CGPath(roundedRect: f, cornerWidth: r, cornerHeight: r, transform: nil)
        }
    }

    private func drawLine(_ e: Element, in ctx: CGContext, _ map: BoardScene.Lookup, hideText: Bool) {
        let (a, b) = BoardScene.ends(e, map)
        ctx.move(to: a)
        ctx.addLine(to: b)
        let d = b - a
        if e.kind == .arrow, d.length > 1 {
            let head = min(9 + e.size.outline * 3, d.length * 0.6)
            let angle = atan2(d.y, d.x)
            let wing = { (t: CGFloat) in CGPoint(x: b.x - head * cos(angle + t), y: b.y - head * sin(angle + t)) }
            ctx.move(to: wing(0.48))
            ctx.addLine(to: b)
            ctx.addLine(to: wing(-0.48))
        }
        ctx.strokePath()
        guard !e.text.isEmpty, !hideText else { return }
        let center = a.lerp(b, 0.5)
        ctx.setFillColor(.white)
        ctx.fill(TextLayout.labelRect(e, center: center).insetBy(dx: -5, dy: -1))
        drawLabel(e, center: center, in: ctx)
    }

    private func drawLabel(_ e: Element, center: CGPoint, in ctx: CGContext) {
        guard !e.text.isEmpty else { return }
        let old = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        NSAttributedString(string: e.text, attributes: TextLayout.attributes(e))
            .draw(with: TextLayout.labelRect(e, center: center), options: [.usesLineFragmentOrigin, .usesFontLeading])
        NSGraphicsContext.current = old
    }

    // MARK: - 笔迹

    private func inkPath(_ e: Element) -> CGPath {
        if let hit = cache[e.id], hit.width == e.size.pen, hit.points == e.points { return hit.path }
        let path = Self.variableWidthPath(e.points, width: e.size.pen)
        cache[e.id] = (e.points, e.size.pen, path)
        return path
    }

    /// 采样点之间按中点二次曲线插值，得到平滑的中心线。
    static func smooth(_ pts: [StrokePoint]) -> [StrokePoint] {
        guard pts.count > 2 else { return pts }
        func mid(_ a: StrokePoint, _ b: StrokePoint) -> StrokePoint {
            StrokePoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2, w: (a.w + b.w) / 2)
        }
        var out = [pts[0]]
        for i in 1..<(pts.count - 1) {
            let a = i == 1 ? pts[0] : mid(pts[i - 1], pts[i]), c = pts[i]
            let b = i == pts.count - 2 ? pts[i + 1] : mid(pts[i], pts[i + 1])
            let steps = max(1, min(24, Int(hypot(b.x - a.x, b.y - a.y) / 1.2)))
            for k in 1...steps {
                let t = CGFloat(k) / CGFloat(steps), s = 1 - t
                out.append(StrokePoint(x: s * s * a.x + 2 * s * t * c.x + t * t * b.x,
                                       y: s * s * a.y + 2 * s * t * c.y + t * t * b.y,
                                       w: s * s * a.w + 2 * s * t * c.w + t * t * b.w))
            }
        }
        return out
    }

    // [为何要改] 笔迹按「平缓段一条轮廓，急转弯处断开并补圆」生成，而不是整笔一条轮廓。
    // [不改会怎样] 整笔一条轮廓时，急转弯内侧会翻折，翻折部分与笔身的环绕方向相反，填充后出现空洞；
    //   每点补圆虽然没有空洞，但 2000 笔的画板整屏重绘超过 1 秒。
    // [改了解决什么] 任意自交笔迹都是实心，且每点只占两个顶点；荧光笔走等宽描边，不受影响。
    static func variableWidthPath(_ raw: [StrokePoint], width: CGFloat) -> CGPath {
        var pts: [StrokePoint] = []
        for p in smooth(raw) {
            if let q = pts.last, hypot(p.x - q.x, p.y - q.y) < 0.01 { continue }
            pts.append(p)
        }
        let path = CGMutablePath()
        func radius(_ p: StrokePoint) -> CGFloat { max(0.3, p.w * width / 2) }
        func dot(_ p: StrokePoint) {
            let r = radius(p)
            path.move(to: CGPoint(x: p.x + r, y: p.y))
            path.addArc(center: CGPoint(x: p.x, y: p.y), radius: r, startAngle: 0, endAngle: 2 * .pi, clockwise: false)
            path.closeSubpath()
        }
        guard pts.count > 1 else { pts.first.map(dot); return path }

        var left: [CGPoint] = [], right: [CGPoint] = []
        func add(_ p: StrokePoint, _ dir: CGPoint) {
            let r = radius(p)
            left.append(CGPoint(x: p.x + dir.y * r, y: p.y - dir.x * r))
            right.append(CGPoint(x: p.x - dir.y * r, y: p.y + dir.x * r))
        }
        func closeRun() {
            path.addLines(between: left + right.reversed())
            path.closeSubpath()
            left.removeAll(keepingCapacity: true)
            right.removeAll(keepingCapacity: true)
        }
        func segment(_ i: Int) -> (dir: CGPoint, length: CGFloat) {
            let d = CGPoint(x: pts[i + 1].x - pts[i].x, y: pts[i + 1].y - pts[i].y)
            return (d * (1 / d.length), d.length)
        }

        dot(pts[0])
        var prev = segment(0)
        add(pts[0], prev.dir)
        for i in 1..<(pts.count - 1) {
            let next = segment(i)
            let sum = prev.dir + next.dir
            let cosHalf = sum.length / 2
            let tanHalf = cosHalf > 0.01 ? sqrt(max(0, 1 - cosHalf * cosHalf)) / cosHalf : .infinity
            if cosHalf < 0.9 || radius(pts[i]) * tanHalf > min(prev.length, next.length) {
                add(pts[i], prev.dir)
                closeRun()
                dot(pts[i])
                add(pts[i], next.dir)
            } else {
                add(pts[i], sum * (1 / sum.length))
            }
            prev = next
        }
        add(pts[pts.count - 1], prev.dir)
        closeRun()
        dot(pts[pts.count - 1])
        return path
    }

    private func markerPath(_ e: Element) -> CGPath {
        let pts = Self.smooth(e.points).map { CGPoint(x: $0.x, y: $0.y) }
        let path = CGMutablePath()
        guard let first = pts.first else { return path }
        path.move(to: first)
        if pts.count == 1 { path.addLine(to: first) }
        pts.dropFirst().forEach { path.addLine(to: $0) }
        return path
    }
}
