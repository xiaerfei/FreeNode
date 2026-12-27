import AppKit
import XCTest
@testable import FreeNode

/// 键盘快捷键、缩放范围与画布拖动。
final class ShortcutTests: XCTestCase {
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

    private func key(_ type: NSEvent.EventType, _ code: UInt16, _ chars: String) {
        let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                 context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
        type == .keyDown ? canvas.keyDown(with: e) : canvas.keyUp(with: e)
    }

    private func drag(_ a: CGPoint, _ b: CGPoint) {
        for (type, p) in [(NSEvent.EventType.leftMouseDown, a), (.leftMouseDragged, b), (.leftMouseUp, b)] {
            let e = NSEvent.mouseEvent(with: type, location: canvas.convert(p, to: nil), modifierFlags: [], timestamp: 0,
                                       windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            switch type {
            case .leftMouseDown: canvas.mouseDown(with: e)
            case .leftMouseDragged: canvas.mouseDragged(with: e)
            default: canvas.mouseUp(with: e)
            }
        }
    }

    func testZoomStaysBetween10And500Percent() {
        canvas.setZoom(20)
        XCTAssertEqual(canvas.zoom, 5)
        XCTAssertFalse(canvas.canZoomIn)
        canvas.setZoom(0.001)
        XCTAssertEqual(canvas.zoom, 0.1, accuracy: 0.0001)
        XCTAssertFalse(canvas.canZoomOut)

        canvas.zoomActual(nil)
        var seen: [CGFloat] = []
        while canvas.canZoomIn { canvas.zoomIn(nil); seen.append(canvas.zoom) }
        XCTAssertEqual(seen, [1.25, 1.5, 2, 3, 4, 5])
        canvas.setZoom(1.7)
        canvas.zoomOut(nil)
        XCTAssertEqual(canvas.zoom, 1.5)
    }

    func testZoomKeepsPointUnderCursor() {
        let p = CGPoint(x: 300, y: 200), before = canvas.toWorld(p)
        canvas.setZoom(5, at: p)
        XCTAssertEqual(canvas.toWorld(p).x, before.x, accuracy: 0.001)
        XCTAssertEqual(canvas.toWorld(p).y, before.y, accuracy: 0.001)
    }

    func testPanAt200PercentWithSpaceAndHandTool() {
        board.setTool(.pen)
        canvas.zoomDouble(nil)
        let grabbed = canvas.toWorld(CGPoint(x: 300, y: 200))
        key(.keyDown, 49, " ")
        drag(CGPoint(x: 300, y: 200), CGPoint(x: 420, y: 260))
        key(.keyUp, 49, " ")
        XCTAssertEqual(canvas.toWorld(CGPoint(x: 420, y: 260)).x, grabbed.x, accuracy: 0.001, "抓住的点要跟着指针走")
        XCTAssertEqual(canvas.toWorld(CGPoint(x: 420, y: 260)).y, grabbed.y, accuracy: 0.001)
        XCTAssertTrue(board.scene.elements.isEmpty, "拖动画布时不能画出笔迹")
        XCTAssertEqual(board.tool, .pen, "松开空格后仍是原来的工具")

        drag(CGPoint(x: 300, y: 200), CGPoint(x: 320, y: 220))
        XCTAssertEqual(board.scene.elements.count, 1, "松开空格后恢复画线")

        key(.keyDown, 5, "g")
        XCTAssertEqual(board.tool, .hand)
        let x = canvas.origin.x
        drag(CGPoint(x: 300, y: 200), CGPoint(x: 200, y: 200))
        XCTAssertEqual(canvas.origin.x, x + 50, accuracy: 0.001)
        XCTAssertEqual(board.scene.elements.count, 1)
    }

    func testArrowKeysPanOrNudge() {
        let y = canvas.origin.y
        key(.keyDown, 125, "")
        XCTAssertEqual(canvas.origin.y, y + 40, accuracy: 0.001)

        let box = Element(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 50, height: 50))
        board.scene = BoardScene(elements: [box])
        board.setTool(.select)
        board.selection = [box.id]
        key(.keyDown, 124, "")
        XCTAssertEqual(board.scene.elements[0].frame.minX, 1)
        XCTAssertEqual(canvas.origin.y, y + 40, accuracy: 0.001)
    }

    func testBrushKeys() {
        let keys: [(UInt16, String, Tool)] = [(35, "p", .pen), (4, "h", .marker), (14, "e", .eraser), (15, "r", .rectangle),
                                              (31, "o", .ellipse), (2, "d", .diamond), (0, "a", .arrow), (37, "l", .line),
                                              (17, "t", .text), (9, "v", .select)]
        for (code, char, tool) in keys {
            key(.keyDown, code, char)
            XCTAssertEqual(board.tool, tool, char)
        }
        XCTAssertEqual(Set(Tool.allCases.map(\.info.key)).count, Tool.allCases.count, "快捷键不能重复")

        key(.keyDown, 35, "p")
        key(.keyDown, 30, "]")
        XCTAssertEqual(board.size, .large)
        key(.keyDown, 30, "]")
        XCTAssertEqual(board.size, .large)
        key(.keyDown, 33, "[")
        key(.keyDown, 33, "[")
        XCTAssertEqual(board.size, .small)
        key(.keyDown, 19, "2")
        XCTAssertEqual(board.color, .red)
        key(.keyDown, 3, "f")
        XCTAssertFalse(board.filled, "画笔没有填充，F 不起作用")
        key(.keyDown, 15, "r")
        key(.keyDown, 3, "f")
        XCTAssertTrue(board.filled)
    }

    func testMenuKeyEquivalentsAreUnique() {
        var seen: [String: String] = [:]
        for item in MainMenu.build().items.flatMap({ $0.submenu?.items ?? [] }) where !item.keyEquivalent.isEmpty {
            let id = "\(item.keyEquivalentModifierMask.rawValue)-\(item.keyEquivalent)"
            XCTAssertNil(seen[id], "\(item.title) 与 \(seen[id] ?? "") 冲突")
            seen[id] = item.title
        }
    }
}
