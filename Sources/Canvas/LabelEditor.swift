import AppKit

/// 画布上的就地文字输入框，Esc 或 ⌘↩ 结束。
final class LabelEditor: NSTextView {
    var onFinish: (() -> Void)?
    private let ownUndo = UndoManager()

    // [为何要改] 输入框使用独立的 UndoManager，不共用文档的。
    // [不改会怎样] 逐字输入会登记到文档撤销栈，输入框移除后再按撤销，会对已消失的视图操作。
    // [改了解决什么] 输入中撤销只作用于文字；结束输入后整段文字算文档的一步撤销。
    override var undoManager: UndoManager? { ownUndo }

    static func make() -> LabelEditor {
        let v = LabelEditor(frame: .zero)
        v.drawsBackground = false
        v.isRichText = false
        v.allowsUndo = true
        v.textContainerInset = .zero
        v.textContainer?.lineFragmentPadding = 0
        v.textContainer?.widthTracksTextView = false
        v.isAutomaticQuoteSubstitutionEnabled = false
        v.isAutomaticDashSubstitutionEnabled = false
        v.isAutomaticTextReplacementEnabled = false
        return v
    }

    override func cancelOperation(_ sender: Any?) { onFinish?() }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36, event.modifierFlags.contains(.command) { onFinish?() } else { super.keyDown(with: event) }
    }
}
