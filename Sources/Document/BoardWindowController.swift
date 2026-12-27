import AppKit
import SwiftUI
import UniformTypeIdentifiers

final class BoardWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate,
                                   NSToolbarItemValidation, NSMenuItemValidation {
    private let board: Board
    private let canvas: CanvasView
    private let toast = ToastView()
    private let zoomButton = NSButton(title: "100%", target: nil, action: #selector(showZoomMenu(_:)))

    init(board: Board) {
        self.board = board
        canvas = CanvasView(board: board)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 780),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init(window: window)
        window.delegate = self
        window.minSize = NSSize(width: 860, height: 480)
        window.appearance = NSAppearance(named: .aqua)
        window.tabbingMode = .preferred
        window.center()
        shouldCascadeWindows = true
        buildContent(window)
        buildToolbar(window)
        window.makeFirstResponder(canvas)
    }

    required init?(coder: NSCoder) { fatalError("仅支持代码创建") }

    private func buildContent(_ window: NSWindow) {
        let root = NSView()
        let tray = TrayHostingView(rootView: ToolTray(board: board))
        for v in [canvas, tray, toast] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(v)
        }
        NSLayoutConstraint.activate([
            canvas.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            canvas.topAnchor.constraint(equalTo: root.topAnchor),
            canvas.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            tray.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            tray.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -10),
            toast.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            toast.bottomAnchor.constraint(equalTo: tray.topAnchor, constant: -8),
        ])
        window.contentView = root
        canvas.showToast = { [weak self] in self?.toast.show($0) }
        canvas.onZoomChange = { [weak self] in self?.zoomButton.title = "\(Int(($0 * 100).rounded()))%" }
        canvas.onPendingEdit = { [weak self] in (self?.document as? NSDocument)?.updateChangeCount(.changeDone) }
    }

    func windowDidResignKey(_ notification: Notification) { canvas.releaseSpace() }

    // MARK: - 工具栏

    private func buildToolbar(_ window: NSWindow) {
        let bar = NSToolbar(identifier: "board")
        bar.delegate = self
        bar.displayMode = .iconOnly
        window.toolbar = bar
        window.toolbarStyle = .unified
    }

    private static let undo = NSToolbarItem.Identifier("undo")
    private static let redo = NSToolbarItem.Identifier("redo")
    private static let zoomOut = NSToolbarItem.Identifier("zoomOut")
    private static let zoom = NSToolbarItem.Identifier("zoom")
    private static let zoomIn = NSToolbarItem.Identifier("zoomIn")
    private static let shortcuts = NSToolbarItem.Identifier("shortcuts")
    private static let fit = NSToolbarItem.Identifier("fit")
    private static let copyImage = NSToolbarItem.Identifier("copyImage")
    private static let share = NSToolbarItem.Identifier("share")

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.undo, Self.redo, .flexibleSpace, Self.zoomOut, Self.zoom, Self.zoomIn, Self.fit, .space,
         Self.shortcuts, Self.copyImage, Self.share]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch id {
        case Self.undo: return item(id, "撤销", "arrow.uturn.backward", "撤销 ⌘Z", #selector(undoEdit(_:)))
        case Self.redo: return item(id, "重做", "arrow.uturn.forward", "重做 ⇧⌘Z", #selector(redoEdit(_:)))
        case Self.fit: return item(id, "显示全部", "arrow.up.left.and.down.right.magnifyingglass", "显示全部内容 ⌘9", #selector(showAll(_:)))
        case Self.zoomOut: return item(id, "缩小", "minus", "缩小 ⌘−", #selector(zoomOutStep(_:)))
        case Self.zoomIn: return item(id, "放大", "plus", "放大 ⌘+，最大 500%", #selector(zoomInStep(_:)))
        case Self.shortcuts: return item(id, "快捷键", "keyboard", "快捷键一览 ⌘/", #selector(showShortcuts(_:)))
        case Self.copyImage: return item(id, "复制图片", "doc.on.doc", "复制图片 ⌘C：有选中则只复制选中部分", #selector(copyImage(_:)))
        case Self.zoom:
            let i = NSToolbarItem(itemIdentifier: id)
            zoomButton.target = self
            zoomButton.bezelStyle = .toolbar
            zoomButton.toolTip = "选择缩放比例"
            zoomButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 56).isActive = true
            i.label = "缩放"
            i.view = zoomButton
            return i
        case Self.share:
            let i = NSToolbarItem(itemIdentifier: id)
            let image = NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: "共享")!
            let button = NSButton(image: image, target: self, action: #selector(shareImage(_:)))
            button.bezelStyle = .toolbar
            button.toolTip = "把画板图片发给其他人"
            i.label = "共享"
            i.view = button
            return i
        default: return nil
        }
    }

    private func item(_ id: NSToolbarItem.Identifier, _ label: String, _ symbol: String, _ tip: String, _ action: Selector) -> NSToolbarItem {
        let i = NSToolbarItem(itemIdentifier: id)
        i.label = label
        i.toolTip = tip
        i.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        i.isBordered = true
        i.target = self
        i.action = action
        return i
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        switch item.itemIdentifier {
        case Self.undo: return board.undoManager?.canUndo ?? false
        case Self.redo: return board.undoManager?.canRedo ?? false
        case Self.zoomIn: return canvas.canZoomIn
        case Self.zoomOut: return canvas.canZoomOut
        case Self.copyImage, Self.fit: return !board.scene.elements.isEmpty
        default: return true
        }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(exportPNG(_:)), #selector(exportPDF(_:)), #selector(showAll(_:)): return !board.scene.elements.isEmpty
        default: return true
        }
    }

    @objc private func undoEdit(_ sender: Any?) { canvas.endEditing(); board.undoManager?.undo() }
    @objc private func redoEdit(_ sender: Any?) { canvas.endEditing(); board.undoManager?.redo() }
    @objc private func showAll(_ sender: Any?) { canvas.zoomToFit(sender) }
    @objc private func zoomInStep(_ sender: Any?) { canvas.zoomIn(sender) }
    @objc private func zoomOutStep(_ sender: Any?) { canvas.zoomOut(sender) }

    @objc private func showZoomMenu(_ sender: NSButton) {
        let menu = NSMenu()
        for level in CanvasView.zoomLevels.reversed() {
            let i = NSMenuItem(title: "\(Int((level * 100).rounded()))%", action: #selector(pickZoom(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = level
            i.state = abs(level - canvas.zoom) < 0.005 ? .on : .off
            menu.addItem(i)
        }
        menu.addItem(.separator())
        let fit = NSMenuItem(title: "显示全部内容", action: #selector(showAll(_:)), keyEquivalent: "")
        fit.target = self
        menu.addItem(fit)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.isFlipped ? sender.bounds.maxY + 6 : -6), in: sender)
    }

    @objc private func pickZoom(_ sender: NSMenuItem) {
        if let level = sender.representedObject as? CGFloat { canvas.setZoom(level) }
    }

    private lazy var shortcutsPopover: NSPopover = {
        let p = NSPopover()
        p.behavior = .transient
        p.contentViewController = NSHostingController(rootView: ShortcutsView())
        return p
    }()

    @objc func showShortcuts(_ sender: Any?) {
        if shortcutsPopover.isShown { return shortcutsPopover.close() }
        guard let item = window?.toolbar?.visibleItems?.first(where: { $0.itemIdentifier == Self.shortcuts }) else {
            guard let view = window?.contentView else { return }
            return shortcutsPopover.show(relativeTo: NSRect(x: view.bounds.midX, y: view.bounds.maxY - 1, width: 1, height: 1), of: view, preferredEdge: .minY)
        }
        shortcutsPopover.show(relativeTo: item)
    }

    @objc private func copyImage(_ sender: Any?) { canvas.copy(sender) }

    // MARK: - 共享与导出

    private var baseName: String {
        let name = (document as? NSDocument)?.displayName ?? "画板"
        let stem = name.hasSuffix(".freenode") ? String(name.dropLast(9)) : name
        return stem.components(separatedBy: CharacterSet(charactersIn: "/:")).joined(separator: "-")
    }

    // [为何要改] 用普通按钮加 NSSharingServicePicker，不用 NSSharingServicePickerToolbarItem。
    // [不改会怎样] 后者每次刷新工具栏都会索取分享内容，未点击就反复生成图片，并打断正在输入的文字。
    // [改了解决什么] 只在点击时结束输入并生成一次图片。
    @objc private func shareImage(_ sender: NSButton) {
        canvas.endEditing()
        guard let png = Exporter.png(board.scene) else { toast.show("画板还是空的"); return }
        do {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent(baseName + ".png")
            try png.write(to: url)
            NSSharingServicePicker(items: [url]).show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
        } catch {
            toast.show("生成图片失败：\(error.localizedDescription)")
        }
    }

    @objc func exportPNG(_ sender: Any?) { export(.png) { Exporter.png($0) } }
    @objc func exportPDF(_ sender: Any?) { export(.pdf) { Exporter.pdf($0) } }

    private func export(_ type: UTType, _ make: @escaping (BoardScene) -> Data?) {
        canvas.endEditing()
        guard let window else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = baseName
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            do {
                guard let data = make(self.board.scene) else { throw CocoaError(.fileWriteUnknown) }
                try data.write(to: url)
                self.toast.show("已导出 \(url.lastPathComponent)")
            } catch {
                NSAlert(error: error).beginSheetModal(for: window)
            }
        }
    }
}
