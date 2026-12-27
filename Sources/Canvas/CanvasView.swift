import AppKit

final class CanvasView: NSView, NSTextViewDelegate, NSMenuItemValidation {
    static let zoomRange: ClosedRange<CGFloat> = 0.1...5
    static let zoomLevels: [CGFloat] = [0.1, 0.25, 0.5, 0.75, 1, 1.25, 1.5, 2, 3, 4, 5]
    static let pasteType = NSPasteboard.PasteboardType("com.xiaerfei.freenode.elements")

    let board: Board
    var showToast: ((String) -> Void)?
    var onZoomChange: ((CGFloat) -> Void)?
    /// 文字输入有改动但尚未提交，用来提示文档需要保存。
    var onPendingEdit: (() -> Void)?

    private let renderer = Renderer()
    private(set) var origin = CGPoint.zero
    private(set) var zoom: CGFloat = 1 { didSet { onZoomChange?(zoom) } }
    private var needsInitialFit = true

    private enum Drag {
        case pan(last: CGPoint)
        case ink
        case erase(last: CGPoint)
        case shape(from: CGPoint)
        case line(from: CGPoint)
        case endpoint(UUID, isStart: Bool)
        case move(from: CGPoint, hit: UUID, active: Bool)
        case resize(anchor: CGPoint, corner: CGPoint, box: CGRect)
        case marquee(from: CGPoint, keep: Set<UUID>)
        case placeText(CGPoint)
    }

    private var drag: Drag?
    /// 拖动开始前的内容，用于登记撤销和按总位移重算。
    private var base = BoardScene()
    /// 正在绘制、尚未落到画板的元素。
    private var live: Element?
    private var samples: [StrokePoint] = []
    private var marquee: CGRect?
    private var anchorHint: UUID?
    private var holdTimer: Timer?
    private var holdPoint = CGPoint.zero
    private var snapped = false
    private var spaceHeld = false

    private var editor: LabelEditor?
    private var editing: Element?

    init(board: Board) {
        self.board = board
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = true
        board.onChange = { [weak self] in
            guard let self else { return }
            self.needsDisplay = true
            self.window?.invalidateCursorRects(for: self)
        }
        board.endEditing = { [weak self] in self?.endEditing() }
        board.pendingScene = { [weak self] in self?.pendingScene() ?? board.scene }
        registerForDraggedTypes(ImageImport.types)
        setAccessibilityRole(.layoutArea)
        setAccessibilityLabel("画布")
    }

    required init?(coder: NSCoder) { fatalError("仅支持代码创建") }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: - 坐标与视野

    func toWorld(_ p: CGPoint) -> CGPoint { origin + p * (1 / zoom) }
    func toView(_ p: CGPoint) -> CGPoint { (p - origin) * zoom }
    private func toView(_ r: CGRect) -> CGRect {
        CGRect(origin: toView(r.origin), size: CGSize(width: r.width * zoom, height: r.height * zoom))
    }
    private func location(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }

    private func viewportChanged() {
        needsDisplay = true
        layoutEditor()
    }

    func setZoom(_ z: CGFloat, at p: CGPoint? = nil) {
        let p = p ?? CGPoint(x: bounds.midX, y: bounds.midY)
        let world = toWorld(p)
        zoom = max(Self.zoomRange.lowerBound, min(Self.zoomRange.upperBound, z))
        origin = world - p * (1 / zoom)
        viewportChanged()
    }

    @objc func zoomToFit(_ sender: Any?) {
        guard bounds.width > 0 else { return }
        guard let r = board.scene.contentBounds() else {
            zoom = 1
            origin = .zero
            return viewportChanged()
        }
        let room = CGSize(width: bounds.width - 80, height: bounds.height - 180)
        zoom = max(Self.zoomRange.lowerBound, min(1, min(room.width / max(r.width, 1), room.height / max(r.height, 1))))
        origin = r.center - CGPoint(x: bounds.midX, y: bounds.midY - 30) * (1 / zoom)
        viewportChanged()
    }

    var canZoomIn: Bool { zoom < Self.zoomRange.upperBound - 0.001 }
    var canZoomOut: Bool { zoom > Self.zoomRange.lowerBound + 0.001 }

    @objc func zoomIn(_ sender: Any?) { setZoom(Self.zoomLevels.first { $0 > zoom + 0.001 } ?? zoom) }
    @objc func zoomOut(_ sender: Any?) { setZoom(Self.zoomLevels.last { $0 < zoom - 0.001 } ?? zoom) }
    @objc func zoomActual(_ sender: Any?) { setZoom(1) }
    @objc func zoomDouble(_ sender: Any?) { setZoom(2) }

    /// 画面按屏幕点数移动，与缩放倍率无关。
    private func pan(_ dx: CGFloat, _ dy: CGFloat) {
        origin = origin + CGPoint(x: dx, y: dy) * (1 / zoom)
        viewportChanged()
    }

    override func layout() {
        super.layout()
        if needsInitialFit, bounds.width > 0 {
            needsInitialFit = false
            zoomToFit(nil)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        let k: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 12
        if event.modifierFlags.contains(.command) {
            setZoom(zoom * exp(event.scrollingDeltaY * k * 0.006), at: location(event))
        } else {
            origin = origin - CGPoint(x: event.scrollingDeltaX, y: event.scrollingDeltaY) * (k / zoom)
            viewportChanged()
        }
    }

    override func magnify(with event: NSEvent) { setZoom(zoom * (1 + event.magnification), at: location(event)) }
    override func smartMagnify(with event: NSEvent) { zoomToFit(nil) }

    // MARK: - 绘制

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setFillColor(.white)
        ctx.fill(dirtyRect)
        drawGrid(ctx, dirtyRect)

        ctx.saveGState()
        ctx.scaleBy(x: zoom, y: zoom)
        ctx.translateBy(x: -origin.x, y: -origin.y)
        let clip = CGRect(origin: toWorld(dirtyRect.origin),
                          size: CGSize(width: dirtyRect.width / zoom, height: dirtyRect.height / zoom))
        renderer.draw(board.scene, in: ctx, clip: clip, hidingTextOf: editing?.id)
        if let live { renderer.draw(live, in: ctx, board.scene.lookup()) }
        ctx.restoreGState()

        drawOverlays(ctx)
        if board.scene.elements.isEmpty, live == nil, editing == nil { drawHint() }
    }

    private func drawGrid(_ ctx: CGContext, _ rect: CGRect) {
        var step = 24 * zoom
        while step < 16 { step *= 2 }
        let ox = (-origin.x * zoom).truncatingRemainder(dividingBy: step)
        let oy = (-origin.y * zoom).truncatingRemainder(dividingBy: step)
        ctx.setFillColor(CGColor(srgbRed: 0.80, green: 0.83, blue: 0.86, alpha: 1))
        var dots: [CGRect] = []
        var y = oy + ((rect.minY - oy) / step).rounded(.down) * step
        while y <= rect.maxY {
            var x = ox + ((rect.minX - ox) / step).rounded(.down) * step
            while x <= rect.maxX {
                dots.append(CGRect(x: x - 0.75, y: y - 0.75, width: 1.5, height: 1.5))
                x += step
            }
            y += step
        }
        ctx.fill(dots)
    }

    private func drawHint() {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineSpacing = 6
        let s = NSMutableAttributedString(string: "直接开始画\n", attributes: [
            .font: NSFont.systemFont(ofSize: 20, weight: .semibold),
            .foregroundColor: NSColor(white: 0.45, alpha: 1), .paragraphStyle: style])
        s.append(NSAttributedString(string: "画完一笔先别松手，停顿一下，手绘的方框和箭头会变规整\n截图可以直接粘贴或拖进来标注", attributes: [
            .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor(white: 0.45, alpha: 1), .paragraphStyle: style]))
        s.draw(with: CGRect(x: 20, y: bounds.midY - 70, width: bounds.width - 40, height: 110), options: .usesLineFragmentOrigin)
    }

    private var accent: CGColor { CGColor(srgbRed: 0.12, green: 0.42, blue: 0.90, alpha: 1) }

    private func drawOverlays(_ ctx: CGContext) {
        ctx.setStrokeColor(accent)
        ctx.setLineWidth(1.5)
        if let id = anchorHint, let e = board.scene.lookup()[id] {
            ctx.stroke(toView(e.frame).expanded(5))
        }
        if let m = marquee {
            let r = toView(m)
            ctx.setFillColor(accent.copy(alpha: 0.08)!)
            ctx.fill(r)
            ctx.setLineWidth(1)
            ctx.stroke(r)
        }
        guard editing == nil, !board.selection.isEmpty else { return }
        let map = board.scene.lookup()
        if let line = selectedLine {
            let (a, b) = BoardScene.ends(line, map)
            [a, b].forEach { drawHandle(ctx, toView($0), round: true) }
            return
        }
        ctx.setLineWidth(1)
        if board.selection.count > 1 {
            for id in board.selection {
                if let e = map[id] { ctx.stroke(toView(BoardScene.bounds(e, map)).expanded(3)) }
            }
        }
        if let box = selectionBox {
            ctx.stroke(box)
            corners(box).forEach { drawHandle(ctx, $0, round: false) }
        }
    }

    private func drawHandle(_ ctx: CGContext, _ p: CGPoint, round: Bool) {
        let r = CGRect(x: p.x - 4.5, y: p.y - 4.5, width: 9, height: 9)
        let path = CGPath(roundedRect: r, cornerWidth: round ? 4.5 : 2, cornerHeight: round ? 4.5 : 2, transform: nil)
        ctx.setFillColor(.white)
        ctx.setLineWidth(1.5)
        ctx.addPath(path)
        ctx.drawPath(using: .fillStroke)
    }

    private static let boxPadding: CGFloat = 6
    private var selectionBox: CGRect? {
        board.scene.selectionBounds(board.selection).map { toView($0).expanded(Self.boxPadding) }
    }
    private func corners(_ r: CGRect) -> [CGPoint] {
        [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
         CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
    }
    private var selectedLine: Element? {
        guard board.selection.count == 1, let e = board.scene.lookup()[board.selection.first!], e.kind.isLine else { return nil }
        return e
    }

    // MARK: - 光标

    override func resetCursorRects() {
        let cursor: NSCursor
        if spaceHeld {
            cursor = .openHand
        } else {
            switch board.tool {
            case .select: cursor = .arrow
            case .hand: cursor = .openHand
            case .text: cursor = .iBeam
            case .eraser: cursor = Self.eraserCursor
            default: cursor = .crosshair
            }
        }
        addCursorRect(bounds, cursor: cursor)
    }

    private static let eraserCursor: NSCursor = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { r in
            let p = NSBezierPath(ovalIn: r.insetBy(dx: 2, dy: 2))
            NSColor.white.withAlphaComponent(0.7).setFill()
            p.fill()
            NSColor.darkGray.setStroke()
            p.stroke()
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: 9, y: 9))
    }()

    // MARK: - 鼠标

    override func mouseDown(with event: NSEvent) {
        endEditing()
        window?.makeFirstResponder(self)
        let v = location(event), p = toWorld(v)
        base = board.scene
        if spaceHeld || board.tool == .hand { drag = .pan(last: v); NSCursor.closedHand.push(); return }

        switch board.tool {
        case .select: beginSelect(event, v, p)
        case .hand: break
        case .pen, .marker:
            drag = .ink
            snapped = false
            NSEvent.isMouseCoalescingEnabled = false
            samples = [StrokePoint(x: p.x, y: p.y, w: pressure(event) ?? 0.8)]
            updateInk()
            restartHold(v)
        case .eraser:
            drag = .erase(last: p)
            erase(from: p, to: p)
        case .rectangle, .ellipse, .diamond: drag = .shape(from: p)
        case .arrow, .line: drag = .line(from: p)
        case .text: drag = .placeText(p)
        }
    }

    private func beginSelect(_ event: NSEvent, _ v: CGPoint, _ p: CGPoint) {
        if let line = selectedLine {
            let (a, b) = BoardScene.ends(line, board.scene.lookup())
            if (toView(b) - v).length < 9 { drag = .endpoint(line.id, isStart: false); return }
            if (toView(a) - v).length < 9 { drag = .endpoint(line.id, isStart: true); return }
        } else if let box = selectionBox, let i = corners(box).firstIndex(where: { ($0 - v).length < 9 }) {
            let r = board.scene.selectionBounds(board.selection)!
            drag = .resize(anchor: corners(r)[(i + 2) % 4], corner: corners(r)[i], box: r)
            return
        }

        let hit = board.scene.hit(p, tolerance: 6 / zoom)
        if event.clickCount == 2 {
            if let hit, let e = board.scene.lookup()[hit] {
                if e.kind.holdsText { beginEditing(e) } else { board.selection = [hit] }
            } else {
                beginNewText(at: p)
            }
            return
        }
        let extend = event.modifierFlags.contains(.shift)
        if let hit {
            if extend { board.selection.formSymmetricDifference([hit]) }
            else if !board.selection.contains(hit) { selectOnly(hit) }
            drag = .move(from: p, hit: hit, active: false)
        } else {
            if !extend { board.selection = [] }
            drag = .marquee(from: p, keep: board.selection)
        }
    }

    /// 选中截图时连同画在上面的标注，移动、复制、删除都一起处理；双击截图则只选截图本身。
    private func selectOnly(_ id: UUID) {
        board.selection = board.scene.annotations(on: id).union([id])
    }

    override func mouseDragged(with event: NSEvent) {
        guard let current = drag else { return }
        let v = location(event), p = toWorld(v)
        let shift = event.modifierFlags.contains(.shift)
        switch current {
        case .pan(let last):
            origin = origin - (v - last) * (1 / zoom)
            drag = .pan(last: v)
            viewportChanged()
        case .ink:
            if !snapped { addSample(p, event) }
            if !snapped, (v - holdPoint).length > 4 { restartHold(v) }
        case .erase(let last):
            erase(from: last, to: p)
            drag = .erase(last: p)
        case .shape(let from):
            live = shapeElement(from, p, square: shift)
            needsDisplay = true
        case .line(let from):
            var e = lineElement(from, p, straight: shift)
            e = board.scene.anchored(e, tolerance: 8 / zoom)
            anchorHint = e.to?.id
            live = e
            needsDisplay = true
        case .endpoint(let id, let isStart):
            moveEndpoint(id, isStart, to: p)
        case .move(let from, let hit, let active):
            guard active || (p - from).length * zoom > 3 else { return }
            drag = .move(from: from, hit: hit, active: true)
            board.scene = base.translated(board.selection, by: p - from)
        case .resize(let anchor, let corner, let box):
            resize(anchor: anchor, corner: corner, box: box, to: p, uniform: shift)
        case .marquee(let from, let keep):
            let r = CGRect(corner: from, p)
            marquee = r
            let map = board.scene.lookup()
            board.selection = keep.union(board.scene.elements.filter { r.contains(BoardScene.bounds($0, map)) }.map(\.id))
            needsDisplay = true
        case .placeText:
            break
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard let current = drag else { return }
        defer {
            drag = nil
            live = nil
            marquee = nil
            anchorHint = nil
            needsDisplay = true
        }
        let p = toWorld(location(event))
        switch current {
        case .pan:
            NSCursor.pop()
        case .ink:
            holdTimer?.invalidate()
            NSEvent.isMouseCoalescingEnabled = true
            if let e = live { board.edit("绘制") { $0.elements.append(e) } }
        case .erase:
            board.commit(from: base, "擦除")
        case .shape(let from):
            finishShape(from)
        case .line:
            guard let e = live, (e.end - e.start).length * zoom > 6 else { return }
            board.edit(e.kind == .arrow ? "添加箭头" : "添加直线") { $0.elements.append(e) }
            board.setTool(.select)
            board.selection = [e.id]
        case .endpoint: board.commit(from: base, "调整端点")
        case .move(_, let hit, let active):
            // 在多选中单击（没有拖动）时，收窄为只选被点的元素。
            if active { board.commit(from: base, "移动") }
            else if !event.modifierFlags.contains(.shift) { selectOnly(hit) }
        case .resize: board.commit(from: base, "调整大小")
        case .marquee: break
        case .placeText: beginNewText(at: p)
        }
    }

    override func otherMouseDown(with event: NSEvent) { drag = .pan(last: location(event)); NSCursor.closedHand.push() }
    override func otherMouseDragged(with event: NSEvent) { mouseDragged(with: event) }
    override func otherMouseUp(with event: NSEvent) { mouseUp(with: event) }

    // MARK: - 画笔

    /// 数位板或随航的 Apple Pencil 返回真实压感，鼠标和触控板返回 nil。
    private func pressure(_ e: NSEvent) -> CGFloat? {
        e.subtype == .tabletPoint ? 0.35 + CGFloat(e.pressure) * 1.2 : nil
    }

    private func addSample(_ raw: CGPoint, _ event: NSEvent) {
        guard let last = samples.last else { return }
        let prev = CGPoint(x: last.x, y: last.y)
        let p = prev.lerp(raw, 0.65)
        let step = (p - prev).length * zoom
        guard step > 0.8 else { return }
        let target = pressure(event) ?? (1.1 - min(step / 40, 1) * 0.5)
        samples.append(StrokePoint(x: p.x, y: p.y, w: last.w + (target - last.w) * 0.25))
        updateInk()
    }

    private func updateInk() {
        guard let kind = board.tool.kind else { return }
        let e = Element.ink(kind, samples: samples, color: board.color, size: board.size, id: live?.id ?? UUID())
        live = e
        let tail = samples.suffix(5).map { CGRect(origin: CGPoint(x: $0.x, y: $0.y), size: .zero) }
        let margin = kind == .marker ? e.size.marker : e.size.pen * 1.5
        if let r = CGRect.bounding(tail) { setNeedsDisplay(toView(r.expanded(margin)).expanded(2)) }
        if samples.count == 1, board.scene.elements.isEmpty { needsDisplay = true }
    }

    private func restartHold(_ v: CGPoint) {
        holdPoint = v
        holdTimer?.invalidate()
        guard board.tool == .pen else { return }
        let timer = Timer(timeInterval: 0.45, repeats: false) { [weak self] _ in self?.snapInk() }
        RunLoop.main.add(timer, forMode: .common)
        holdTimer = timer
    }

    private func snapInk() {
        guard case .ink = drag, !snapped,
              let result = ShapeRecognizer.recognize(samples.map { CGPoint(x: $0.x, y: $0.y) }, minSize: 24 / zoom) else { return }
        snapped = true
        switch result {
        case .shape(let kind, let frame):
            live = Element(kind: kind, frame: frame, color: board.color, size: board.size, filled: board.filled)
        case .line(let kind, let a, let b):
            live = board.scene.anchored(Element(kind: kind, start: a, end: b, color: board.color, size: board.size),
                                        tolerance: 14 / zoom)
        }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        needsDisplay = true
    }

    private func erase(from a: CGPoint, to b: CGPoint) {
        let steps = max(1, Int((b - a).length * zoom / 5))
        let map = board.scene.lookup()
        var ids = Set<UUID>()
        for i in 0...steps {
            let p = a.lerp(b, CGFloat(i) / CGFloat(steps))
            for e in board.scene.elements where e.kind != .image && BoardScene.touches(e, p, tolerance: 7 / zoom, map) { ids.insert(e.id) }
        }
        if !ids.isEmpty { board.scene = board.scene.removing(ids) }
    }

    // MARK: - 图形与连线

    private func shapeElement(_ a: CGPoint, _ b: CGPoint, square: Bool) -> Element {
        var b = b
        if square {
            let d = b - a, s = max(abs(d.x), abs(d.y))
            b = a + CGPoint(x: d.x < 0 ? -s : s, y: d.y < 0 ? -s : s)
        }
        return Element(kind: board.tool.kind!, frame: CGRect(corner: a, b), color: board.color, size: board.size, filled: board.filled)
    }

    private func finishShape(_ from: CGPoint) {
        var e = live ?? shapeElement(from, from, square: false)
        if max(e.frame.width, e.frame.height) * zoom < 8 {
            e.frame = CGRect(x: from.x - 80, y: from.y - 40, width: 160, height: 80)
        }
        board.edit("添加图形") { $0.elements.append(e) }
        board.setTool(.select)
        board.selection = [e.id]
        beginEditing(e)
    }

    private func lineElement(_ a: CGPoint, _ b: CGPoint, straight: Bool) -> Element {
        var b = b
        if straight {
            let d = b - a, step = CGFloat.pi / 12
            let angle = (atan2(d.y, d.x) / step).rounded() * step
            b = a + CGPoint(x: cos(angle), y: sin(angle)) * d.length
        }
        return Element(kind: board.tool.kind!, start: a, end: b, color: board.color, size: board.size)
    }

    private func moveEndpoint(_ id: UUID, _ isStart: Bool, to p: CGPoint) {
        var scene = base
        guard let i = scene.elements.firstIndex(where: { $0.id == id }) else { return }
        var e = scene.elements[i]
        let ends = BoardScene.ends(e, base.lookup())
        let target = scene.anchor(at: p, tolerance: 8 / zoom)
        if isStart {
            e.start = p
            if e.to == nil { e.end = ends.1 }
            e.from = target?.id == e.to?.id ? nil : target
            anchorHint = e.from?.id
        } else {
            e.end = p
            if e.from == nil { e.start = ends.0 }
            e.to = target?.id == e.from?.id ? nil : target
            anchorHint = e.to?.id
        }
        scene.elements[i] = e
        board.scene = scene
    }

    private func resize(anchor: CGPoint, corner: CGPoint, box: CGRect, to p: CGPoint, uniform: Bool) {
        let keepsRatio = base.elements.contains { board.selection.contains($0.id) && ($0.kind == .text || $0.kind == .image) }
        let d = corner - anchor, q = p - anchor
        var sx = d.x == 0 ? 1 : max(q.x / d.x, 8 / zoom / abs(d.x))
        var sy = d.y == 0 ? 1 : max(q.y / d.y, 8 / zoom / abs(d.y))
        if uniform || keepsRatio { sx = max(sx, sy); sy = sx }
        let to = CGRect(corner: anchor, CGPoint(x: anchor.x + d.x * sx, y: anchor.y + d.y * sy))
        var scene = base.scaled(board.selection, from: box, to: to)
        for i in scene.elements.indices where board.selection.contains(scene.elements[i].id) && scene.elements[i].kind.isShape {
            scene.elements[i] = TextLayout.fitted(scene.elements[i])
        }
        board.scene = scene
    }

    // MARK: - 文字

    private func beginNewText(at p: CGPoint) {
        var e = Element(kind: .text, color: board.color, size: board.size)
        e.frame.size = TextLayout.measure(e)
        e.frame.origin = CGPoint(x: p.x, y: p.y - e.frame.height / 2)
        board.setTool(.select)
        beginEditing(e)
    }

    func beginEditing(_ e: Element) {
        endEditing()
        editing = e
        let v = LabelEditor.make()
        v.string = e.text
        v.delegate = self
        v.onFinish = { [weak self] in self?.endEditing() }
        editor = v
        addSubview(v)
        layoutEditor()
        window?.makeFirstResponder(v)
        v.selectAll(nil)
        needsDisplay = true
    }

    private func layoutEditor() {
        guard let editor, var e = editing else { return }
        e.text = editor.string
        let attrs = TextLayout.attributes(e, zoom: zoom)
        editor.typingAttributes = attrs
        editor.insertionPointColor = e.color.color
        if editor.markedRange().length == 0 {
            editor.textStorage?.setAttributes(attrs, range: NSRange(location: 0, length: (editor.string as NSString).length))
        }
        let size = TextLayout.measure(e)
        let center: CGPoint
        if e.kind == .text {
            center = CGPoint(x: e.frame.minX + size.width / 2, y: e.frame.minY + size.height / 2)
        } else {
            center = BoardScene.bounds(e, board.scene.lookup()).center
        }
        var r = toView(TextLayout.labelRect(e, center: center))
        if e.kind == .text { r.size.width += 40 }
        if e.kind.isLine { r = r.insetBy(dx: -20, dy: 0) }
        editor.textContainer?.size = CGSize(width: r.width, height: .greatestFiniteMagnitude)
        editor.drawsBackground = e.kind.isLine
        editor.backgroundColor = .white
        editor.frame = r
    }

    func textDidChange(_ notification: Notification) {
        layoutEditor()
        onPendingEdit?()
    }

    private func editedElement() -> Element? {
        guard let editor, var e = editing else { return nil }
        e.text = editor.string.trimmingCharacters(in: .whitespacesAndNewlines)
        return TextLayout.fitted(e)
    }

    private func applying(_ e: Element, to scene: BoardScene) -> BoardScene {
        var scene = scene
        if let i = scene.elements.firstIndex(where: { $0.id == e.id }) {
            if e.kind == .text, e.text.isEmpty { return scene.removing([e.id]) }
            scene.elements[i] = e
        } else if !e.text.isEmpty {
            scene.elements.append(e)
        }
        return scene
    }

    func pendingScene() -> BoardScene {
        editedElement().map { applying($0, to: board.scene) } ?? board.scene
    }

    func endEditing() {
        guard let e = editedElement(), let view = editor else { return }
        let hadFocus = window?.firstResponder === view
        editor = nil
        editing = nil
        view.delegate = nil
        view.removeFromSuperview()
        if hadFocus { window?.makeFirstResponder(self) }
        board.edit("编辑文字") { $0 = applying(e, to: $0) }
        board.selection = Set(board.scene.elements.map(\.id)).intersection([e.id])
        needsDisplay = true
    }

    // MARK: - 键盘

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .control, .option])
        guard flags.isEmpty else { return super.keyDown(with: event) }
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        switch event.keyCode {
        case 49:
            if !spaceHeld { spaceHeld = true; window?.invalidateCursorRects(for: self) }
        case 51, 117: delete(nil)
        case 53: board.selection.isEmpty ? board.setTool(.select) : (board.selection = [])
        case 36, 76:
            if board.selection.count == 1, let e = board.scene.lookup()[board.selection.first!], e.kind.holdsText {
                beginEditing(e)
            }
        case 123: arrowKey(-1, 0, step)
        case 124: arrowKey(1, 0, step)
        case 125: arrowKey(0, 1, step)
        case 126: arrowKey(0, -1, step)
        case 33, 30:
            board.stepSize(event.keyCode == 33 ? -1 : 1)
            showToast?("粗细：\(board.size.name)")
        case 3 where board.showsFill:
            board.toggleFill()
            showToast?(board.filled ? "填充底色：开" : "填充底色：关")
        default:
            let key = event.charactersIgnoringModifiers?.uppercased()
            if let tool = Tool.allCases.first(where: { $0.info.key == key }) { board.setTool(tool) }
            else if let n = key.flatMap(Int.init), Ink.allCases.indices.contains(n - 1) { board.setColor(Ink.allCases[n - 1]) }
            else { super.keyDown(with: event) }
        }
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 { releaseSpace() } else { super.keyUp(with: event) }
    }

    func releaseSpace() {
        guard spaceHeld else { return }
        spaceHeld = false
        window?.invalidateCursorRects(for: self)
    }

    /// 有选中时微调位置，没有选中时平移画布。
    private func arrowKey(_ x: CGFloat, _ y: CGFloat, _ step: CGFloat) {
        guard !board.selection.isEmpty, board.tool == .select else { return pan(x * step * 40, y * step * 40) }
        let dx = x * step, dy = y * step
        board.edit("移动") { $0 = $0.translated(board.selection, by: CGPoint(x: dx, y: dy)) }
    }

    // MARK: - 编辑菜单

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(delete(_:)), #selector(cut(_:)), #selector(duplicate(_:)): return !board.selection.isEmpty
        case #selector(copy(_:)), #selector(selectAll(_:)): return !board.scene.elements.isEmpty
        case #selector(zoomIn(_:)): return canZoomIn
        case #selector(zoomOut(_:)): return canZoomOut
        default: return true
        }
    }

    @objc func delete(_ sender: Any?) {
        guard !board.selection.isEmpty else { return }
        board.edit("删除") { $0 = $0.removing(board.selection) }
    }

    /// 同时写入图片和可编辑元素：粘贴到聊天工具得到图片，粘贴回画布得到原元素。没有选区时复制整张画板。
    @objc func copy(_ sender: Any?) {
        endEditing()
        let ids = board.selection.isEmpty ? Set(board.scene.elements.map(\.id)) : board.selection
        guard let png = Exporter.png(board.scene, ids: ids) else { showToast?("画板还是空的"); return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(png, forType: .png)
        if let data = try? JSONEncoder().encode(board.scene.copies(ids, offset: .zero)) {
            pb.setData(data, forType: Self.pasteType)
        }
        showToast?(board.selection.isEmpty ? "已复制整张图，可直接粘贴发送" : "已复制选中部分，可直接粘贴发送")
    }

    @objc func cut(_ sender: Any?) { copy(sender); delete(sender) }

    @objc func paste(_ sender: Any?) {
        let pb = NSPasteboard.general
        if let data = pb.data(forType: Self.pasteType), let items = try? JSONDecoder().decode([Element].self, from: data) {
            let clip = BoardScene(elements: items)
            guard let r = clip.contentBounds() else { return }
            let center = toWorld(CGPoint(x: bounds.midX, y: bounds.midY - 30))
            insert(clip.copies(Set(items.map(\.id)), offset: center - r.center), "粘贴")
            return
        }
        switch ImageImport.read(pb) {
        case .images(let images): return insertImages(images, at: CGPoint(x: bounds.midX, y: bounds.midY - 30))
        case .unreadable: showToast?("无法读取这张图片"); return
        case .none: break
        }
        if let s = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
            var e = Element(kind: .text, color: board.color, size: .small, text: s)
            e = TextLayout.fitted(e)
            e.frame.origin = toWorld(CGPoint(x: bounds.midX, y: bounds.midY - 30)) - CGPoint(x: e.frame.width / 2, y: e.frame.height / 2)
            insert([e], "粘贴")
        } else {
            showToast?("剪贴板里没有可粘贴的内容")
        }
    }

    // MARK: - 图片

    /// 按原始大小放在指定位置；超出可见区域时等比缩小，多张依次错开。
    private func insertImages(_ images: [ImageAsset], at p: CGPoint) {
        let room = CGSize(width: bounds.width * 0.8 / zoom, height: max(120, bounds.height - 180) / zoom)
        let items = images.enumerated().map { i, image -> Element in
            let s = image.pointSize
            let k = min(1, room.width / s.width, room.height / s.height)
            let size = CGSize(width: s.width * k, height: s.height * k)
            let c = toWorld(p) + CGPoint(x: 24, y: 24) * CGFloat(i)
            let frame = CGRect(x: c.x - size.width / 2, y: c.y - size.height / 2, width: size.width, height: size.height)
            return Element(kind: .image, frame: frame, image: image)
        }
        insert(items, "插入图片")
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard case .images(let images) = ImageImport.read(sender.draggingPasteboard) else {
            showToast?("只能拖入图片")
            return false
        }
        window?.makeFirstResponder(self)
        insertImages(images, at: convert(sender.draggingLocation, from: nil))
        return true
    }

    @objc func duplicate(_ sender: Any?) {
        guard !board.selection.isEmpty else { return }
        insert(board.scene.copies(board.selection, offset: CGPoint(x: 20, y: 20)), "创建副本")
    }

    override func selectAll(_ sender: Any?) {
        board.setTool(.select)
        board.selection = Set(board.scene.elements.map(\.id))
    }

    private func insert(_ items: [Element], _ name: String) {
        board.setTool(.select)
        board.edit(name) { $0.elements += items }
        board.selection = Set(items.map(\.id))
    }
}
