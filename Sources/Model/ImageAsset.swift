import AppKit
import ImageIO
import UniformTypeIdentifiers

/// 画板内嵌的图片。内容不可变，元素拷贝和撤销记录共用同一份数据。
final class ImageAsset: Codable, Equatable {
    let id: UUID
    let data: Data
    /// 像素尺寸，已按拍摄方向转正。
    let pixelSize: CGSize
    /// 原始显示尺寸，Retina 截图为像素的一半。
    let pointSize: CGSize

    private static let maxPixels = 8192

    lazy var cgImage: CGImage? = {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        // 走缩略图接口是为了让系统按 EXIF 方向转正，尺寸上限取原图大小，不会缩小普通截图。
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: min(CGFloat(Self.maxPixels), max(pixelSize.width, pixelSize.height)),
        ] as CFDictionary)
    }()

    /// 无法识别为图片时返回 nil。PNG / JPEG / HEIC 原样保存，其他格式（如剪贴板 TIFF）转成 PNG。
    convenience init?(imageData: Data) {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let type = CGImageSourceGetType(source) as String? else { return nil }
        var stored = imageData
        if ![UTType.png, .jpeg, .heic].map(\.identifier).contains(type) {
            guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
            let out = NSMutableData()
            guard let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
            let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
            let keep = props.filter { [kCGImagePropertyDPIWidth, kCGImagePropertyDPIHeight, kCGImagePropertyOrientation].contains($0.key) }
            CGImageDestinationAddImage(dest, image, keep as CFDictionary)
            guard CGImageDestinationFinalize(dest) else { return nil }
            stored = out as Data
        }
        self.init(id: UUID(), data: stored)
    }

    private init?(id: UUID, data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? CGFloat,
              let h = props[kCGImagePropertyPixelHeight] as? CGFloat, w > 0, h > 0 else { return nil }
        self.id = id
        self.data = data
        let rotated = (props[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        pixelSize = rotated ? CGSize(width: h, height: w) : CGSize(width: w, height: h)
        let dpi = props[kCGImagePropertyDPIWidth] as? CGFloat ?? 72
        let scale = dpi > 72 && dpi <= 216 ? dpi / 72 : 1
        pointSize = CGSize(width: pixelSize.width / scale, height: pixelSize.height / scale)
    }

    private enum CodingKeys: String, CodingKey { case id, data }

    convenience init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = try c.decode(UUID.self, forKey: .id), data = try c.decode(Data.self, forKey: .data)
        guard let probe = ImageAsset(id: id, data: data) else {
            throw DecodingError.dataCorruptedError(forKey: .data, in: c, debugDescription: "图片数据无法识别")
        }
        self.init(copy: probe)
    }

    private init(copy o: ImageAsset) {
        id = o.id; data = o.data; pixelSize = o.pixelSize; pointSize = o.pointSize
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(data, forKey: .data)
    }

    static func == (a: ImageAsset, b: ImageAsset) -> Bool { a.id == b.id }
}

/// 从剪贴板或拖放内容中取图片。
enum ImageImport {
    enum Outcome {
        case images([ImageAsset])
        /// 含有文件或图片数据，但都读不出图片。
        case unreadable
        case none
    }

    static let types: [NSPasteboard.PasteboardType] = [.fileURL, .png, .tiff]

    // [为何要改] 剪贴板常同时带有文字和图片，需要按来源决定取哪一种。
    // [不改会怎样] 访达复制的文件会贴成文件图标或文件名，表格里复制的文字会贴成一张图。
    // [改了解决什么] 文件优先按内容读取；同时有普通文字时取文字，文字只是网址（浏览器复制图片）时取图片。
    static func read(_ pb: NSPasteboard) -> Outcome {
        let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if !urls.isEmpty {
            let images = urls.compactMap { try? Data(contentsOf: $0) }.compactMap(ImageAsset.init(imageData:))
            return images.isEmpty ? .unreadable : .images(images)
        }
        guard let data = pb.data(forType: .png) ?? pb.data(forType: .tiff) else { return .none }
        if let s = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
            let isLink = !s.contains(where: \.isWhitespace) && URL(string: s)?.scheme != nil
            if !isLink { return .none }
        }
        return ImageAsset(imageData: data).map { .images([$0]) } ?? .unreadable
    }
}
