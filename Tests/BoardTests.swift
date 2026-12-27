import AppKit
import XCTest
@testable import FreeNode

final class SceneTests: XCTestCase {
    private func box(_ x: CGFloat, _ y: CGFloat, _ kind: Kind = .rectangle) -> Element {
        Element(kind: kind, frame: CGRect(x: x, y: y, width: 100, height: 60))
    }

    func testArrowFollowsMovedShape() {
        let a = box(0, 0), b = box(300, 0)
        var scene = BoardScene(elements: [a, b])
        let arrow = scene.anchored(Element(kind: .arrow, start: CGPoint(x: 50, y: 30), end: CGPoint(x: 350, y: 30)), tolerance: 4)
        scene.elements.append(arrow)
        XCTAssertEqual(arrow.from?.id, a.id)
        XCTAssertEqual(arrow.to?.id, b.id)
        var ends = BoardScene.ends(arrow, scene.lookup())
        XCTAssertEqual(ends.0.x, 105, accuracy: 0.1)
        XCTAssertEqual(ends.1.x, 295, accuracy: 0.1)

        scene = scene.translated([b.id], by: CGPoint(x: 100, y: 0))
        ends = BoardScene.ends(scene.elements[2], scene.lookup())
        XCTAssertEqual(ends.1.x, 395, accuracy: 0.1)
    }

    func testDeletingShapeFreezesArrow() {
        let a = box(0, 0), b = box(300, 0)
        var scene = BoardScene(elements: [a, b])
        scene.elements.append(scene.anchored(Element(kind: .arrow, start: CGPoint(x: 50, y: 30), end: CGPoint(x: 350, y: 30)), tolerance: 4))
        let before = BoardScene.ends(scene.elements[2], scene.lookup())
        scene = scene.removing([b.id])
        let arrow = scene.elements[1]
        let after = BoardScene.ends(arrow, scene.lookup())
        XCTAssertNil(arrow.to)
        XCTAssertEqual(before.0.x, after.0.x, accuracy: 0.5)
        XCTAssertEqual(before.1.x, after.1.x, accuracy: 0.5)
    }

    func testCopiesKeepInnerConnections() {
        let a = box(0, 0), b = box(300, 0)
        var scene = BoardScene(elements: [a, b])
        scene.elements.append(scene.anchored(Element(kind: .arrow, start: CGPoint(x: 50, y: 30), end: CGPoint(x: 350, y: 30)), tolerance: 4))
        let c = scene.copies(Set(scene.elements.map(\.id)), offset: .zero)
        XCTAssertEqual(c[2].from?.id, c[0].id)
        XCTAssertEqual(c[2].to?.id, c[1].id)
        XCTAssertTrue(Set(c.map(\.id)).isDisjoint(with: scene.elements.map(\.id)))
    }

    func testHitPrefersSmallShapeInsideBigFrame() {
        let small = box(100, 100)
        let frame = Element(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 600, height: 400))
        let scene = BoardScene(elements: [small, frame])
        XCTAssertEqual(scene.hit(CGPoint(x: 130, y: 120), tolerance: 4), small.id)
        XCTAssertEqual(scene.hit(CGPoint(x: 500, y: 300), tolerance: 4), frame.id)
        XCTAssertNil(scene.hit(CGPoint(x: 700, y: 300), tolerance: 4))
    }
}

final class RecognizerTests: XCTestCase {
    private func path(_ corners: [CGPoint], wobble: CGFloat = 3) -> [CGPoint] {
        var out: [CGPoint] = []
        for (a, b) in zip(corners, corners.dropFirst()) {
            for i in 0..<30 {
                let p = a.lerp(b, CGFloat(i) / 30)
                out.append(CGPoint(x: p.x + sin(CGFloat(out.count) * 0.7) * wobble, y: p.y + cos(CGFloat(out.count) * 0.5) * wobble))
            }
        }
        return out
    }

    private func kind(_ pts: [CGPoint]) -> Kind? {
        switch ShapeRecognizer.recognize(pts, minSize: 24) {
        case .shape(let k, _), .line(let k, _, _): return k
        case nil: return nil
        }
    }

    func testShapes() {
        XCTAssertEqual(kind(path([.init(x: 0, y: 0), .init(x: 200, y: 6), .init(x: 196, y: 110), .init(x: 4, y: 104), .init(x: 0, y: 8)])), .rectangle)
        XCTAssertEqual(kind(path([.init(x: 100, y: 0), .init(x: 200, y: 60), .init(x: 100, y: 120), .init(x: 0, y: 60), .init(x: 96, y: 4)])), .diamond)
        let circle = (0..<80).map { i -> CGPoint in
            let t = CGFloat(i) / 80 * 2 * .pi
            return CGPoint(x: 100 + cos(t) * (90 + sin(t * 5) * 4), y: 60 + sin(t) * 60)
        }
        XCTAssertEqual(kind(circle), .ellipse)
    }

    func testLines() {
        XCTAssertEqual(kind(path([.init(x: 0, y: 0), .init(x: 220, y: 8)], wobble: 1.5)), .line)
        XCTAssertEqual(kind(path([.init(x: 0, y: 0), .init(x: 220, y: 8), .init(x: 195, y: -12), .init(x: 220, y: 8), .init(x: 195, y: 26)], wobble: 1)), .arrow)
    }

    func testHandwritingIsLeftAlone() {
        let scribble = (0..<200).map { CGPoint(x: CGFloat($0) * 1.2, y: sin(CGFloat($0) * 0.35) * 30) }
        XCTAssertNil(kind(scribble))
    }
}

final class DocumentTests: XCTestCase {
    private func sampleDocument() -> BoardDocument {
        let doc = BoardDocument()
        doc.board.scene = BoardScene(elements: [
            Element.ink(.pen, samples: (0..<40).map { StrokePoint(x: CGFloat($0) * 4, y: sin(CGFloat($0) / 4) * 20, w: 1) }, color: .red, size: .medium),
            Element(kind: .rectangle, frame: CGRect(x: 0, y: 60, width: 140, height: 70), color: .blue, filled: true, text: "推流开始"),
        ])
        return doc
    }

    func testSaveAndReload() throws {
        let doc = sampleDocument()
        let data = try doc.data(ofType: BoardDocument.typeName)
        let other = BoardDocument()
        try other.read(from: data, ofType: BoardDocument.typeName)
        XCTAssertEqual(other.board.scene.elements.map(\.id), doc.board.scene.elements.map(\.id))
        XCTAssertEqual(other.board.scene.elements[1], doc.board.scene.elements[1])
        XCTAssertEqual(other.board.scene.elements[0].points.count, 40)
    }

    func testRejectsNewerVersionAndGarbage() {
        let doc = BoardDocument()
        XCTAssertThrowsError(try doc.read(from: Data(#"{"version":99,"elements":[]}"#.utf8), ofType: BoardDocument.typeName))
        XCTAssertThrowsError(try doc.read(from: Data("oops".utf8), ofType: BoardDocument.typeName))
    }

    func testUndoRedo() {
        let doc = sampleDocument()
        let id = doc.board.scene.elements[0].id
        doc.undoManager?.groupsByEvent = false
        doc.undoManager?.beginUndoGrouping()
        doc.board.edit("删除") { $0 = $0.removing([id]) }
        doc.undoManager?.endUndoGrouping()
        XCTAssertEqual(doc.board.scene.elements.count, 1)
        doc.undoManager?.undo()
        XCTAssertEqual(doc.board.scene.elements.count, 2)
        doc.undoManager?.redo()
        XCTAssertEqual(doc.board.scene.elements.count, 1)
    }

    func testExport() throws {
        let scene = sampleDocument().board.scene
        let png = try XCTUnwrap(Exporter.png(scene))
        XCTAssertGreaterThan(try XCTUnwrap(NSBitmapImageRep(data: png)).pixelsWide, 300)
        XCTAssertTrue(try XCTUnwrap(Exporter.pdf(scene)).starts(with: Data("%PDF".utf8)))
        XCTAssertNil(Exporter.png(BoardScene()))
    }
}

final class InkPathTests: XCTestCase {
    func testStrokeIsSolidAlongCenterline() {
        let zigzag = [(0, 0), (40, 30), (2, 2), (45, 0), (0, 40), (3, 38), (1, 41), (30, 41)].map { StrokePoint(x: $0.0, y: $0.1, w: 1) }
        let loops = (0..<200).map { i -> StrokePoint in
            let t = CGFloat(i) / 9
            return StrokePoint(x: t * 5 + cos(t * 3) * 6, y: sin(t * 3) * 6, w: 0.6 + 0.4 * sin(t))
        }
        for pts in [zigzag, loops] {
            let path = Renderer.variableWidthPath(pts, width: 8)
            for p in Renderer.smooth(pts) {
                XCTAssertTrue(path.contains(CGPoint(x: p.x, y: p.y), using: .winding), "空洞在 \(p)")
            }
        }
    }
}

/// 用真实 NSEvent 驱动画布，覆盖鼠标到元素的整条链路。
final class CanvasInteractionTests: XCTestCase {
    private var doc: BoardDocument!
    private var window: NSWindow!
    private var canvas: CanvasView!
    private var board: Board { doc.board }

    override func setUp() {
        doc = BoardDocument()
        doc.makeWindowControllers()
        window = doc.windowControllers[0].window!
        window.layoutIfNeeded()
        canvas = window.contentView!.subviews.compactMap { $0 as? CanvasView }.first!
    }

    override func tearDown() {
        doc.updateChangeCount(.changeCleared)
        doc.close()
    }

    private func event(_ type: NSEvent.EventType, _ p: CGPoint, clicks: Int = 1) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: canvas.convert(p, to: nil), modifierFlags: [], timestamp: 0,
                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
    }

    private func drag(_ pts: [CGPoint], hold: TimeInterval = 0) {
        canvas.mouseDown(with: event(.leftMouseDown, pts[0]))
        pts.dropFirst().forEach { canvas.mouseDragged(with: event(.leftMouseDragged, $0)) }
        if hold > 0 { RunLoop.main.run(until: Date(timeIntervalSinceNow: hold)) }
        canvas.mouseUp(with: event(.leftMouseUp, pts.last!))
    }

    private func line(_ a: CGPoint, _ b: CGPoint, _ n: Int = 25) -> [CGPoint] {
        (0...n).map { a.lerp(b, CGFloat($0) / CGFloat(n)) }
    }

    private func type(_ s: String) {
        let editor = canvas.subviews.compactMap { $0 as? LabelEditor }.first
        XCTAssertNotNil(editor)
        editor?.insertText(s, replacementRange: NSRange(location: NSNotFound, length: 0))
    }

    func testDrawFlowchart() throws {
        board.setTool(.rectangle)
        drag(line(CGPoint(x: 100, y: 100), CGPoint(x: 260, y: 180)))
        type("推流")
        XCTAssertEqual(board.pendingScene?().elements[0].text, "推流", "输入中的文字要能被保存")
        board.setTool(.diamond)
        drag(line(CGPoint(x: 420, y: 80), CGPoint(x: 600, y: 200)))
        type("网络正常?")
        board.setTool(.arrow)
        drag(line(CGPoint(x: 240, y: 140), CGPoint(x: 440, y: 140)))
        XCTAssertEqual(board.scene.elements.map(\.kind), [.rectangle, .diamond, .arrow])
        XCTAssertEqual(board.scene.elements[0].text, "推流")
        let arrow = board.scene.elements[2]
        XCTAssertEqual(arrow.from?.id, board.scene.elements[0].id)
        XCTAssertEqual(arrow.to?.id, board.scene.elements[1].id)

        let mid = BoardScene.bounds(arrow, board.scene.lookup()).center
        canvas.mouseDown(with: event(.leftMouseDown, canvas.toView(mid), clicks: 2))
        canvas.mouseUp(with: event(.leftMouseUp, canvas.toView(mid), clicks: 2))
        type("开始")
        canvas.endEditing()
        XCTAssertEqual(board.scene.elements[2].text, "开始")

        board.setTool(.pen)
        board.setColor(.red)
        drag((0..<120).map { i in
            let t = CGFloat(i) / 10
            return CGPoint(x: 120 + t * 40, y: 300 + sin(t * 2) * 30)
        })
        board.setTool(.marker)
        drag(line(CGPoint(x: 120, y: 160), CGPoint(x: 250, y: 160)))
        XCTAssertEqual(board.scene.elements.suffix(2).map(\.kind), [.pen, .marker])
    }

    func testHoldSnapsToRectangleAndArrowBinds() {
        board.setTool(.pen)
        let c = [CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 104), CGPoint(x: 297, y: 220), CGPoint(x: 103, y: 216), CGPoint(x: 100, y: 106)]
        drag(zip(c, c.dropFirst()).flatMap { line($0, $1) }, hold: 0.7)
        XCTAssertEqual(board.scene.elements.map(\.kind), [.rectangle])
        drag(line(CGPoint(x: 250, y: 160), CGPoint(x: 520, y: 160)), hold: 0.7)
        XCTAssertEqual(board.scene.elements.last?.kind, .line)
        XCTAssertEqual(board.scene.elements.last?.from?.id, board.scene.elements[0].id)
    }

    func testReleaseWithoutHoldKeepsInk() {
        board.setTool(.pen)
        drag(line(CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 100)))
        XCTAssertEqual(board.scene.elements.map(\.kind), [.pen])
    }

    func testSelectMoveAndErase() {
        board.setTool(.rectangle)
        drag(line(CGPoint(x: 100, y: 100), CGPoint(x: 260, y: 180)))
        canvas.endEditing()
        let x = board.scene.elements[0].frame.minX
        drag(line(CGPoint(x: 180, y: 140), CGPoint(x: 230, y: 140)))
        XCTAssertEqual(board.scene.elements[0].frame.minX, x + 50, accuracy: 0.5)
        board.setTool(.eraser)
        drag(line(CGPoint(x: 120, y: 60), CGPoint(x: 200, y: 260), 3))
        XCTAssertTrue(board.scene.elements.isEmpty)
    }

    /// 借用系统剪贴板跑一段测试，结束后恢复原内容。
    private func withPasteboard(_ body: (NSPasteboard) throws -> Void) rethrows {
        let pb = NSPasteboard.general
        let saved = (pb.pasteboardItems ?? []).map { item -> NSPasteboardItem in
            let copy = NSPasteboardItem()
            item.types.forEach { t in item.data(forType: t).map { _ = copy.setData($0, forType: t) } }
            return copy
        }
        defer { pb.clearContents(); pb.writeObjects(saved) }
        try body(pb)
    }

    func testPasteLargeScreenshotFitsViewAndCopiesBack() throws {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1290, pixelsHigh: 2796, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try withPasteboard { pb in
            pb.clearContents()
            pb.setData(png, forType: .png)
            canvas.paste(nil)
            let e = try XCTUnwrap(board.scene.elements.first)
            XCTAssertEqual(e.kind, .image)
            XCTAssertEqual(board.selection, [e.id])
            XCTAssertLessThan(e.frame.height, canvas.bounds.height)
            XCTAssertEqual(e.frame.width / e.frame.height, 1290 / 2796, accuracy: 0.001)
            XCTAssertTrue(canvas.bounds.contains(canvas.toView(e.frame.origin)))
            canvas.copy(nil)
            canvas.paste(nil)
            XCTAssertEqual(board.scene.elements.map(\.kind), [.image, .image])
            XCTAssertEqual(board.scene.elements[1].image?.data, png)
        }
    }

    func testCopyThenPasteRoundTrip() {
        withPasteboard { pb in
            board.setTool(.pen)
            drag(line(CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 130)))
            canvas.copy(nil)
            XCTAssertNotNil(pb.data(forType: .png))
            canvas.paste(nil)
            XCTAssertEqual(board.scene.elements.count, 2)
        }
    }

    func testEmptyTextLeavesNothing() {
        board.setTool(.text)
        drag([CGPoint(x: 200, y: 200)])
        canvas.endEditing()
        XCTAssertTrue(board.scene.elements.isEmpty)
    }
}
