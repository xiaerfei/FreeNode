import AppKit

enum Tool: String, CaseIterable, Identifiable {
    case select, hand, pen, marker, eraser, rectangle, ellipse, diamond, arrow, line, text

    var id: String { rawValue }

    var info: (name: String, symbol: String, key: String) {
        switch self {
        case .select: return ("选择", "cursorarrow", "V")
        case .hand: return ("拖动画布", "hand.raised", "G")
        case .pen: return ("画笔", "scribble.variable", "P")
        case .marker: return ("荧光笔", "highlighter", "H")
        case .eraser: return ("橡皮", "eraser", "E")
        case .rectangle: return ("矩形", "rectangle", "R")
        case .ellipse: return ("椭圆", "oval", "O")
        case .diamond: return ("菱形", "diamond", "D")
        case .arrow: return ("箭头", "arrow.right", "A")
        case .line: return ("直线", "line.diagonal", "L")
        case .text: return ("文字", "textformat", "T")
        }
    }

    var kind: Kind? { Kind(rawValue: rawValue) }
}

/// 一个画板的编辑状态。只在主线程使用。
final class Board: ObservableObject {
    @Published private(set) var tool = Tool.pen
    @Published private(set) var inkColor = Ink.black
    @Published private(set) var markerColor = Ink.amber
    @Published private(set) var size = SizeStep.medium
    @Published private(set) var filled = false
    @Published var selection: Set<UUID> = [] { didSet { if selection != oldValue { onChange?() } } }

    var scene = BoardScene() { didSet { onChange?() } }

    weak var undoManager: UndoManager?
    /// 内容、选区或工具变化后重绘。
    var onChange: (() -> Void)?
    /// 切换工具或样式前，结束正在进行的文字输入。
    var endEditing: (() -> Void)?
    /// 把尚未提交的文字输入并进来的内容，保存时使用。
    var pendingScene: (() -> BoardScene)?

    var color: Ink { tool == .marker ? markerColor : inkColor }

    var showsFill: Bool {
        if tool.kind?.isShape == true { return true }
        return scene.elements.contains { selection.contains($0.id) && $0.kind.isShape }
    }

    func setTool(_ t: Tool) {
        endEditing?()
        tool = t
        if t != .select, t != .hand { selection = [] }
        onChange?()
    }

    func setColor(_ c: Ink) {
        endEditing?()
        if tool == .marker { markerColor = c } else { inkColor = c }
        restyle("更改颜色") { $0.color = c }
    }

    func setSize(_ s: SizeStep) {
        endEditing?()
        size = s
        restyle("更改粗细") { $0.size = s; $0 = TextLayout.fitted($0) }
    }

    /// 粗细加一档或减一档，已到头时不变。
    func stepSize(_ delta: Int) {
        if let s = SizeStep(rawValue: size.rawValue + delta) { setSize(s) }
    }

    func toggleFill() {
        endEditing?()
        filled.toggle()
        let value = filled
        restyle("更改填充") { if $0.kind.isShape { $0.filled = value } }
    }

    private func restyle(_ name: String, _ change: (inout Element) -> Void) {
        guard !selection.isEmpty else { return }
        let old = scene
        var new = scene
        for i in new.elements.indices where selection.contains(new.elements[i].id) { change(&new.elements[i]) }
        scene = new
        commit(from: old, name)
    }

    /// 登记一步撤销。拖动过程中直接改 scene，松手时用拖动前的内容调用一次。
    func commit(from old: BoardScene, _ name: String) {
        guard old != scene else { return }
        undoManager?.registerUndo(withTarget: self) { board in
            let current = board.scene
            board.scene = old
            board.pruneSelection()
            board.commit(from: current, name)
        }
        undoManager?.setActionName(name)
    }

    func edit(_ name: String, _ change: (inout BoardScene) -> Void) {
        let old = scene
        var new = scene
        change(&new)
        scene = new
        pruneSelection()
        commit(from: old, name)
    }

    private func pruneSelection() {
        selection.formIntersection(scene.elements.map(\.id))
    }
}
