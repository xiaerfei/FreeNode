import SwiftUI

/// 快捷键一览，从工具栏键盘按钮或 ⌘/ 打开。
struct ShortcutsView: View {
    private typealias Row = (name: String, key: String)

    private var tools: [Row] { Tool.allCases.map { ($0.info.name, $0.info.key) } }
    private let brush: [Row] = [
        ("颜色", "1 – 6"), ("变细 / 变粗", "[  ]"), ("填充底色", "F"),
        ("画成规整图形", "画完停顿"), ("撤销 / 重做", "⌘Z / ⇧⌘Z"),
    ]
    private let canvas: [Row] = [
        ("临时拖动画布", "按住空格"), ("移动画布", "双指滑动 / 方向键"),
        ("放大 / 缩小", "⌘+ / ⌘−"), ("在指针处缩放", "双指捏合 / ⌘滚轮"),
        ("100% / 200%", "⌘0 / ⌘2"), ("显示全部内容", "⌘9"),
    ]
    private let share: [Row] = [
        ("复制图片", "⌘C"), ("粘贴截图", "⌘V"), ("创建副本", "⌘D"), ("导出 PNG / PDF", "⌘E / ⇧⌘E"),
    ]

    var body: some View {
        HStack(alignment: .top, spacing: 32) {
            table { section("工具", tools, isFirst: true) }
            table {
                section("画笔", brush, isFirst: true)
                section("画布", canvas)
                section("复制与导出", share)
            }
        }
        .padding(20)
        .fixedSize()
    }

    private func table<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 6, content: content)
    }

    @ViewBuilder
    private func section(_ title: String, _ rows: [Row], isFirst: Bool = false) -> some View {
        Text(title).font(.system(size: 13, weight: .semibold)).padding(.top, isFirst ? 0 : 12)
        ForEach(rows, id: \.name) { row in
            GridRow {
                Text(row.name)
                Text(row.key).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
            }
            .font(.system(size: 13))
        }
    }
}
