import AppKit
import XCTest
@testable import FreeNode

private func imageData(_ w: Int, _ h: Int, dpi: CGFloat = 72, type: NSBitmapImageRep.FileType = .png) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor.systemTeal.setFill()
    NSRect(x: 0, y: 0, width: w, height: h).fill()
    // 上半部分为红色，用来检查绘制时没有上下颠倒
    NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1).setFill()
    NSRect(x: 0, y: h / 2, width: w, height: h - h / 2).fill()
    NSGraphicsContext.restoreGraphicsState()
    rep.size = NSSize(width: CGFloat(w) * 72 / dpi, height: CGFloat(h) * 72 / dpi)
    return rep.representation(using: type, properties: [:])!
}

final class ImageAssetTests: XCTestCase {
    func testRetinaScreenshotUsesHalfSize() throws {
        let a = try XCTUnwrap(ImageAsset(imageData: imageData(400, 200, dpi: 144)))
        XCTAssertEqual(a.pixelSize, CGSize(width: 400, height: 200))
        XCTAssertEqual(a.pointSize.width, 200, accuracy: 1)
        XCTAssertEqual(a.cgImage?.width, 400)
    }

    func testTiffIsConvertedAndGarbageRejected() throws {
        let a = try XCTUnwrap(ImageAsset(imageData: imageData(100, 60, dpi: 144, type: .tiff)))
        XCTAssertTrue(a.data.starts(with: [0x89, 0x50, 0x4E, 0x47]))
        XCTAssertEqual(a.pointSize.width, 50, accuracy: 1)
        XCTAssertNil(ImageAsset(imageData: Data("not an image".utf8)))
    }

    func testPasteboardPriority() throws {
        let pb = NSPasteboard(name: .init("freenode.tests.\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }
        func outcome(_ text: String?, _ image: Data?, _ file: URL? = nil) -> String {
            pb.clearContents()
            if let file { pb.writeObjects([file as NSURL]) }
            if let text { pb.setString(text, forType: .string) }
            if let image { pb.setData(image, forType: .png) }
            switch ImageImport.read(pb) {
            case .images(let i): return "images\(i.count)"
            case .unreadable: return "unreadable"
            case .none: return "none"
            }
        }
        let png = imageData(20, 20)
        XCTAssertEqual(outcome(nil, png), "images1")
        XCTAssertEqual(outcome("https://example.com/a.png", png), "images1")
        XCTAssertEqual(outcome("单元格文字", png), "none")
        XCTAssertEqual(outcome("只有文字", nil), "none")
        XCTAssertEqual(outcome(nil, Data([1, 2, 3])), "unreadable")

        let dir = FileManager.default.temporaryDirectory
        let good = dir.appendingPathComponent(UUID().uuidString + ".png"), bad = dir.appendingPathComponent(UUID().uuidString + ".txt")
        try png.write(to: good)
        try Data("text".utf8).write(to: bad)
        defer { [good, bad].forEach { try? FileManager.default.removeItem(at: $0) } }
        XCTAssertEqual(outcome(nil, nil, good), "images1")
        XCTAssertEqual(outcome(nil, png, bad), "unreadable")
    }
}

final class ImageSceneTests: XCTestCase {
    private func shot(_ frame: CGRect, px: Int = 40) -> Element {
        Element(kind: .image, frame: frame, image: ImageAsset(imageData: imageData(px, px)))
    }

    func testAnnotationsFollowImage() {
        let image = shot(CGRect(x: 0, y: 0, width: 400, height: 300))
        let below = Element(kind: .rectangle, frame: CGRect(x: 10, y: 10, width: 50, height: 50))
        let inside = Element(kind: .rectangle, frame: CGRect(x: 100, y: 100, width: 80, height: 40))
        let outside = Element(kind: .rectangle, frame: CGRect(x: 600, y: 100, width: 80, height: 40))
        let note = Element(kind: .arrow, start: CGPoint(x: 500, y: 50), end: CGPoint(x: 200, y: 80))
        var scene = BoardScene(elements: [below, image, inside, outside, note])
        let flow = scene.anchored(Element(kind: .arrow, start: CGPoint(x: 640, y: 120), end: CGPoint(x: 300, y: 200)), tolerance: 4)
        scene.elements.append(flow)
        XCTAssertNil(scene.anchored(note, tolerance: 8).to, "箭头指进截图时不能吸附到截图边缘")
        XCTAssertEqual(scene.annotations(on: image.id), [inside.id, note.id])
        XCTAssertEqual(scene.annotations(on: inside.id), [])
    }

    func testHitOrderAroundImage() {
        let below = Element(kind: .rectangle, frame: CGRect(x: 50, y: 50, width: 60, height: 60))
        let image = shot(CGRect(x: 0, y: 0, width: 400, height: 300))
        let mark = Element(kind: .rectangle, frame: CGRect(x: 200, y: 100, width: 80, height: 40))
        let frame = Element(kind: .rectangle, frame: CGRect(x: -50, y: -50, width: 600, height: 500))
        let scene = BoardScene(elements: [below, image, mark, frame])
        XCTAssertEqual(scene.hit(CGPoint(x: 80, y: 80), tolerance: 4), image.id, "被截图盖住的图形不应被点中")
        XCTAssertEqual(scene.hit(CGPoint(x: 240, y: 120), tolerance: 4), mark.id)
        XCTAssertEqual(scene.hit(CGPoint(x: 350, y: 250), tolerance: 4), image.id)
        XCTAssertEqual(scene.hit(CGPoint(x: 500, y: 400), tolerance: 4), frame.id)
    }

    func testFileRoundTripAndVersion() throws {
        let doc = BoardDocument()
        doc.board.scene = BoardScene(elements: [Element(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 10, height: 10))])
        func version() throws -> Int? {
            try (JSONSerialization.jsonObject(with: doc.data(ofType: BoardDocument.typeName)) as? [String: Any])?["version"] as? Int
        }
        XCTAssertEqual(try version(), 1)
        doc.board.scene.elements.append(shot(CGRect(x: 0, y: 0, width: 40, height: 40)))
        XCTAssertEqual(try version(), 2)
        let other = BoardDocument()
        try other.read(from: doc.data(ofType: BoardDocument.typeName), ofType: BoardDocument.typeName)
        XCTAssertEqual(other.board.scene.elements[1].image?.data, doc.board.scene.elements[1].image?.data)

        // 首版应用写出的文件没有 image 字段
        let old = #"{"version":1,"elements":[{"id":"11111111-1111-1111-1111-111111111111","kind":"text","frame":[[0,0],[9,9]],"points":[],"start":[0,0],"end":[0,0],"color":"blue","size":1,"filled":false,"text":"旧","textScale":1}]}"#
        try other.read(from: Data(old.utf8), ofType: BoardDocument.typeName)
        XCTAssertEqual(other.board.scene.elements.first?.text, "旧")
    }

    func testExportKeepsOrientationAndDetail() throws {
        let image = Element(kind: .image, frame: CGRect(x: 0, y: 0, width: 100, height: 100), image: ImageAsset(imageData: imageData(300, 300)))
        let rep = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(Exporter.png(BoardScene(elements: [image])))))
        XCTAssertGreaterThan(rep.pixelsWide, 300, "缩小显示的截图要按原始清晰度导出")
        let top = try XCTUnwrap(rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh * 2 / 5)?.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(top.redComponent, 0.8)
        XCTAssertLessThan(top.greenComponent, 0.3)
    }
}

final class ImageCanvasTests: XCTestCase {
    func testClickMoveEraseAndNarrowSelection() {
        let doc = BoardDocument()
        doc.makeWindowControllers()
        let window = doc.windowControllers[0].window!
        window.layoutIfNeeded()
        let canvas = window.contentView!.subviews.compactMap { $0 as? CanvasView }.first!
        defer { doc.updateChangeCount(.changeCleared); doc.close() }
        let board = doc.board
        let image = Element(kind: .image, frame: CGRect(x: 100, y: 100, width: 400, height: 300), image: ImageAsset(imageData: imageData(400, 300)))
        let mark = Element(kind: .rectangle, frame: CGRect(x: 200, y: 200, width: 80, height: 40))
        board.scene = BoardScene(elements: [image, mark])
        board.setTool(.select)

        func send(_ type: NSEvent.EventType, _ p: CGPoint, _ clicks: Int = 1) {
            let e = NSEvent.mouseEvent(with: type, location: canvas.convert(canvas.toView(p), to: nil), modifierFlags: [], timestamp: 0,
                                       windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
            switch type {
            case .leftMouseDown: canvas.mouseDown(with: e)
            case .leftMouseDragged: canvas.mouseDragged(with: e)
            default: canvas.mouseUp(with: e)
            }
        }
        func click(_ p: CGPoint, _ clicks: Int = 1) { send(.leftMouseDown, p, clicks); send(.leftMouseUp, p, clicks) }

        let blank = CGPoint(x: 450, y: 350)
        send(.leftMouseDown, blank)
        XCTAssertEqual(board.selection, [image.id, mark.id])
        send(.leftMouseDragged, CGPoint(x: 480, y: 350))
        send(.leftMouseUp, CGPoint(x: 480, y: 350))
        XCTAssertEqual(board.scene.elements[0].frame.minX, 130, accuracy: 0.5)
        XCTAssertEqual(board.scene.elements[1].frame.minX, 230, accuracy: 0.5)

        click(CGPoint(x: 270, y: 220))
        XCTAssertEqual(board.selection, [mark.id])
        click(blank, 2)
        XCTAssertEqual(board.selection, [image.id])

        board.setTool(.eraser)
        send(.leftMouseDown, CGPoint(x: 270, y: 150))
        send(.leftMouseDragged, CGPoint(x: 270, y: 330))
        send(.leftMouseUp, CGPoint(x: 270, y: 330))
        XCTAssertEqual(board.scene.elements.map(\.id), [image.id], "橡皮只擦标注，不擦截图")
    }
}
