import AppKit

enum Kind: String, Codable {
    case pen, marker, rectangle, ellipse, diamond, arrow, line, text, image

    var isInk: Bool { self == .pen || self == .marker }
    var isShape: Bool { self == .rectangle || self == .ellipse || self == .diamond }
    var isLine: Bool { self == .arrow || self == .line }
    var holdsText: Bool { !isInk && self != .image }
}

enum Ink: String, Codable, CaseIterable {
    case black, red, amber, green, blue, purple

    var color: NSColor {
        switch self {
        case .black: return NSColor(srgbRed: 0.13, green: 0.15, blue: 0.17, alpha: 1)
        case .red: return NSColor(srgbRed: 0.85, green: 0.20, blue: 0.17, alpha: 1)
        case .amber: return NSColor(srgbRed: 0.93, green: 0.60, blue: 0.04, alpha: 1)
        case .green: return NSColor(srgbRed: 0.10, green: 0.56, blue: 0.35, alpha: 1)
        case .blue: return NSColor(srgbRed: 0.12, green: 0.42, blue: 0.90, alpha: 1)
        case .purple: return NSColor(srgbRed: 0.48, green: 0.31, blue: 0.80, alpha: 1)
        }
    }

    var name: String {
        switch self {
        case .black: return "墨黑"
        case .red: return "红"
        case .amber: return "琥珀"
        case .green: return "绿"
        case .blue: return "蓝"
        case .purple: return "紫"
        }
    }
}

enum SizeStep: Int, Codable, CaseIterable {
    case small, medium, large

    var name: String { ["细", "中", "粗"][rawValue] }
    var pen: CGFloat { [2.5, 4.5, 8][rawValue] }
    var marker: CGFloat { [12, 20, 32][rawValue] }
    var outline: CGFloat { [1.5, 2.5, 4.5][rawValue] }
}

/// 笔迹采样点。x / y 相对元素 frame 原点，w 是笔宽系数（1 为标准宽度）。
struct StrokePoint: Codable, Equatable {
    var x: CGFloat
    var y: CGFloat
    var w: CGFloat

    init(x: CGFloat, y: CGFloat, w: CGFloat) {
        self.x = x; self.y = y; self.w = w
    }

    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        x = try c.decode(CGFloat.self)
        y = try c.decode(CGFloat.self)
        w = try c.decode(CGFloat.self)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.unkeyedContainer()
        for v in [x, y, w] { try c.encode((v * 100).rounded() / 100) }
    }
}

/// 连线端点吸附到图形的位置。fx / fy 是在图形 frame 内的比例坐标。
struct Anchor: Codable, Equatable {
    var id: UUID
    var fx: CGFloat
    var fy: CGFloat
}

struct Element: Codable, Equatable, Identifiable {
    var id = UUID()
    var kind: Kind
    var frame = CGRect.zero
    var points: [StrokePoint] = []
    var start = CGPoint.zero
    var end = CGPoint.zero
    var from: Anchor?
    var to: Anchor?
    var color = Ink.black
    var size = SizeStep.medium
    var filled = false
    var text = ""
    var textScale: CGFloat = 1
    var image: ImageAsset?

    /// 由画布坐标的采样点生成笔迹元素。
    static func ink(_ kind: Kind, samples: [StrokePoint], color: Ink, size: SizeStep, id: UUID = UUID()) -> Element {
        let xs = samples.map(\.x), ys = samples.map(\.y)
        let minX = xs.min() ?? 0, minY = ys.min() ?? 0
        let frame = CGRect(x: minX, y: minY, width: (xs.max() ?? 0) - minX, height: (ys.max() ?? 0) - minY)
        let local = samples.map { StrokePoint(x: $0.x - minX, y: $0.y - minY, w: $0.w) }
        return Element(id: id, kind: kind, frame: frame, points: local, color: color, size: size)
    }
}
