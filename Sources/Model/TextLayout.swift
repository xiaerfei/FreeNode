import AppKit

/// 文字排版：字号、可用宽度、测量。画布绘制、导出、编辑框共用，保证三处换行一致。
enum TextLayout {
    static func fontSize(_ e: Element) -> CGFloat {
        let table: [CGFloat]
        if e.kind == .text { table = [18, 24, 36] }
        else if e.kind.isLine { table = [13, 15, 20] }
        else { table = [15, 17, 24] }
        return table[e.size.rawValue] * e.textScale
    }

    static func attributes(_ e: Element, zoom: CGFloat = 1) -> [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.alignment = e.kind == .text ? .left : .center
        style.lineBreakMode = e.kind.isShape ? .byWordWrapping : .byClipping
        return [
            .font: NSFont.systemFont(ofSize: fontSize(e) * zoom, weight: e.kind == .text ? .regular : .medium),
            .foregroundColor: e.color.color,
            .paragraphStyle: style,
        ]
    }

    static func innerWidth(_ e: Element) -> CGFloat {
        switch e.kind {
        case .rectangle: return max(24, e.frame.width - 20)
        case .ellipse: return max(24, e.frame.width * 0.72)
        case .diamond: return max(24, e.frame.width * 0.56)
        default: return .greatestFiniteMagnitude
        }
    }

    static func measure(_ e: Element) -> CGSize {
        let text = e.text.isEmpty ? " " : e.text
        let rect = NSAttributedString(string: text, attributes: attributes(e)).boundingRect(
            with: CGSize(width: innerWidth(e), height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading])
        return CGSize(width: ceil(rect.width), height: ceil(rect.height))
    }

    /// 文字放不下时长高图形；纯文字元素的 frame 直接等于文字大小。
    static func fitted(_ e: Element) -> Element {
        var e = e
        if e.kind == .text {
            e.frame.size = measure(e)
        } else if e.kind.isShape, !e.text.isEmpty {
            let h = measure(e).height
            let needed: CGFloat
            switch e.kind {
            case .ellipse: needed = h / 0.68
            case .diamond: needed = h / 0.44
            default: needed = h + 16
            }
            if needed > e.frame.height {
                e.frame.origin.y -= (needed - e.frame.height) / 2
                e.frame.size.height = needed
            }
        }
        return e
    }

    static func labelRect(_ e: Element, center: CGPoint) -> CGRect {
        let m = measure(e)
        let w = e.kind.isShape ? innerWidth(e) : m.width
        return CGRect(x: center.x - w / 2, y: center.y - m.height / 2, width: w, height: m.height)
    }
}
