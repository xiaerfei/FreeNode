import SwiftUI

final class TrayHostingView: NSHostingView<ToolTray> {
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// 画布底部的工具条：工具、颜色、粗细、填充。
struct ToolTray: View {
    @ObservedObject var board: Board

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Tool.allCases) { tool in
                TrayButton(label: tool.info.name, tip: "\(tool.info.name) \(tool.info.key)", width: 38, isOn: board.tool == tool) {
                    board.setTool(tool)
                } content: {
                    toolIcon(tool)
                }
                if tool == .hand || tool == .eraser { divider }
            }
            divider
            ForEach(Array(Ink.allCases.enumerated()), id: \.element) { i, ink in
                let isOn = board.color == ink
                TrayButton(label: ink.name, tip: "\(ink.name) \(i + 1)", width: 26, isOn: false, isSelected: isOn) {
                    board.setColor(ink)
                } content: {
                    Circle().fill(Color(nsColor: ink.color)).frame(width: 15, height: 15)
                        .padding(3)
                        .overlay(Circle().strokeBorder(Color(nsColor: ink.color), lineWidth: isOn ? 2 : 0))
                }
            }
            divider
            ForEach(SizeStep.allCases, id: \.self) { step in
                TrayButton(label: step.name, tip: "粗细：\(step.name)，按 [ 或 ] 调整", width: 28, isOn: board.size == step) {
                    board.setSize(step)
                } content: {
                    Capsule().frame(width: 15, height: [2, 4, 7][step.rawValue])
                }
            }
            if board.showsFill {
                divider
                TrayButton(label: "填充底色", tip: "填充底色 F", isOn: board.filled) {
                    board.toggleFill()
                } content: {
                    Image(systemName: "drop.halffull").font(.system(size: 14, weight: .medium))
                }
            }
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white)
            .shadow(color: .black.opacity(0.14), radius: 10, y: 3))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.black.opacity(0.1)))
        .padding(12)
        .fixedSize()
    }

    /// 图标右下角标出快捷键字母。
    private func toolIcon(_ tool: Tool) -> some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                // textformat 符号在中文系统下会变成「格式」二字，文字工具直接画字母。
                if tool == .text {
                    Text(verbatim: "T").font(.system(size: 17, weight: .medium, design: .serif))
                } else {
                    Image(systemName: tool.info.symbol).font(.system(size: 15, weight: .medium))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.trailing, 8)
            .padding(.bottom, 4)
            Text(verbatim: tool.info.key)
                .font(.system(size: 9, weight: .semibold))
                .opacity(0.65)
                .padding(.trailing, 3)
                .padding(.bottom, 2)
        }
    }

    private var divider: some View {
        Rectangle().fill(.black.opacity(0.1)).frame(width: 1, height: 20).padding(.horizontal, 5)
    }
}

private struct TrayButton<Content: View>: View {
    let label: String
    let tip: String
    var width: CGFloat = 34
    let isOn: Bool
    var isSelected: Bool?
    let action: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            content()
                .frame(width: width, height: 32)
                .foregroundStyle(isOn ? Color.white : Color(white: 0.2))
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isOn ? Color(nsColor: Ink.blue.color) : .black.opacity(hovering ? 0.06 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(tip)
        .accessibilityLabel(label)
        .accessibilityAddTraits((isSelected ?? isOn) ? .isSelected : [])
    }
}
