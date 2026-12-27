import AppKit

enum Exporter {
    private static let padding: CGFloat = 24

    private static func prepare(_ scene: BoardScene, _ ids: Set<UUID>?) -> (BoardScene, CGRect)? {
        guard let r = scene.contentBounds(ids) else { return nil }
        // 连线端点依赖被连图形的位置，所以先按完整画板固定端点，再挑出要导出的部分。
        let picked = ids.map { BoardScene(elements: scene.copies($0, offset: .zero)) } ?? scene
        return (picked, r.expanded(padding).integral)
    }

    private static func render(_ scene: BoardScene, _ rect: CGRect, scale: CGFloat, in ctx: CGContext) {
        ctx.translateBy(x: 0, y: rect.height * scale)
        ctx.scaleBy(x: scale, y: -scale)
        ctx.setFillColor(.white)
        ctx.fill(CGRect(origin: .zero, size: rect.size))
        ctx.translateBy(x: -rect.minX, y: -rect.minY)
        Renderer().draw(scene, in: ctx)
    }

    /// 白底 2 倍图；含有缩小显示的截图时提高倍率（最多 4 倍），避免截图文字变糊。
    /// 画板特别大时降低倍率，长边不超过 8000 像素。空画板返回 nil。
    static func png(_ scene: BoardScene, ids: Set<UUID>? = nil) -> Data? {
        guard let (scene, rect) = prepare(scene, ids) else { return nil }
        let detail = scene.elements.compactMap { e in e.image.map { $0.pixelSize.width / max(e.frame.width, 1) } }.max() ?? 2
        let scale = min(max(2, min(4, detail)), 8000 / max(rect.width, rect.height))
        let w = max(1, Int(rect.width * scale)), h = max(1, Int(rect.height * scale))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        render(scene, rect, scale: scale, in: ctx)
        guard let image = ctx.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: image)
        rep.size = rect.size
        return rep.representation(using: .png, properties: [:])
    }

    static func pdf(_ scene: BoardScene) -> Data? {
        guard let (scene, rect) = prepare(scene, nil) else { return nil }
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: rect.size)
        guard let consumer = CGDataConsumer(data: data), let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        ctx.beginPDFPage(nil)
        render(scene, rect, scale: 1, in: ctx)
        ctx.endPDFPage()
        ctx.closePDF()
        return data as Data
    }
}
