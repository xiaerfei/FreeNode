import AppKit

enum MainMenu {
    private static let recents = RecentsMenu()

    static func build() -> NSMenu {
        let main = NSMenu()
        add(main, "FreeNode", [
            item("关于 FreeNode", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            .separator(),
            item("隐藏 FreeNode", #selector(NSApplication.hide(_:)), "h"),
            item("隐藏其他", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item("全部显示", #selector(NSApplication.unhideAllApplications(_:))),
            .separator(),
            item("退出 FreeNode", #selector(NSApplication.terminate(_:)), "q"),
        ])

        let recent = item("打开最近使用", nil)
        recent.submenu = NSMenu(title: "打开最近使用")
        recent.submenu?.delegate = recents
        add(main, "文件", [
            item("新建画板", #selector(NSDocumentController.newDocument(_:)), "n"),
            item("打开…", #selector(NSDocumentController.openDocument(_:)), "o"),
            recent,
            .separator(),
            item("关闭", #selector(NSWindow.performClose(_:)), "w"),
            item("保存…", #selector(NSDocument.save(_:)), "s"),
            item("复制画板", #selector(NSDocument.duplicate(_:)), "s", [.command, .shift]),
            item("重新命名…", #selector(NSDocument.rename(_:))),
            item("移到…", #selector(NSDocument.move(_:))),
            .separator(),
            item("导出为 PNG…", #selector(BoardWindowController.exportPNG(_:)), "e"),
            item("导出为 PDF…", #selector(BoardWindowController.exportPDF(_:)), "e", [.command, .shift]),
        ])

        add(main, "编辑", [
            item("撤销", Selector(("undo:")), "z"),
            item("重做", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item("剪切", #selector(NSText.cut(_:)), "x"),
            item("复制", #selector(NSText.copy(_:)), "c"),
            item("粘贴", #selector(NSText.paste(_:)), "v"),
            item("创建副本", #selector(CanvasView.duplicate(_:)), "d"),
            item("删除", #selector(NSText.delete(_:))),
            item("全选", #selector(NSText.selectAll(_:)), "a"),
        ])

        // ⌘= 和 ⌘+（按住 ⇧ 或用小键盘）都能放大，菜单里只显示一项。
        let zoomInAlias = item("放大", #selector(CanvasView.zoomIn(_:)), "=")
        zoomInAlias.isHidden = true
        zoomInAlias.allowsKeyEquivalentWhenHidden = true
        add(main, "显示", [
            item("放大", #selector(CanvasView.zoomIn(_:)), "+"),
            zoomInAlias,
            item("缩小", #selector(CanvasView.zoomOut(_:)), "-"),
            item("实际大小", #selector(CanvasView.zoomActual(_:)), "0"),
            item("放大到 200%", #selector(CanvasView.zoomDouble(_:)), "2"),
            item("显示全部内容", #selector(CanvasView.zoomToFit(_:)), "9"),
            .separator(),
            item("进入全屏幕", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
        ])

        let window = add(main, "窗口", [
            item("最小化", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("缩放", #selector(NSWindow.performZoom(_:))),
        ])
        NSApp.windowsMenu = window
        add(main, "帮助", [item("快捷键一览", #selector(BoardWindowController.showShortcuts(_:)), "/")])
        return main
    }

    @discardableResult
    private static func add(_ main: NSMenu, _ title: String, _ items: [NSMenuItem]) -> NSMenu {
        let menu = NSMenu(title: title)
        items.forEach(menu.addItem)
        let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        holder.submenu = menu
        main.addItem(holder)
        return menu
    }

    private static func item(_ title: String, _ action: Selector?, _ key: String = "",
                             _ flags: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.keyEquivalentModifierMask = flags
        return i
    }
}

private final class RecentsMenu: NSObject, NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for url in NSDocumentController.shared.recentDocumentURLs {
            let i = NSMenuItem(title: url.deletingPathExtension().lastPathComponent, action: #selector(open(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = url
            menu.addItem(i)
        }
        if menu.items.isEmpty { menu.addItem(NSMenuItem(title: "无最近画板", action: nil, keyEquivalent: "")) }
    }

    @objc private func open(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
            if let error { NSApp.presentError(error) }
        }
    }
}
