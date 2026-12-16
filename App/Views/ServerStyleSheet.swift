import SwiftUI

/// 给一台服务器换图标、颜色、置顶。改了立刻生效，只存在本机。
struct ServerStyleSheet: View {
    let name: String
    let region: String?
    @State var style: ServerStyle
    var onChange: (ServerStyle) -> Void

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 6)

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 10) {
                        ServerIcon(region: region ?? "🖥️", style: style, size: 64)
                            .frame(height: 64)
                            .motion(Motion.spring, value: style)
                        Text(name)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Palette.text)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)

                    Toggle("置顶", isOn: $style.pinned)
                        .tint(Palette.success)
                } footer: {
                    Text("只改这台手机上的样子，不会改面板。")
                }

                Section("颜色") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 5), spacing: 12) {
                        ForEach(ServerStyle.StyleColor.allCases) { color in
                            Button {
                                style.color = color
                                if style.symbol == nil { style.symbol = "server.rack" }
                            } label: {
                                Circle()
                                    .fill(color.color)
                                    .frame(width: 36, height: 36)
                                    .overlay {
                                        if style.symbol != nil, style.color == color {
                                            Circle().strokeBorder(Palette.surface, lineWidth: 3)
                                            Circle().strokeBorder(color.color, lineWidth: 1.5).padding(-4)
                                        }
                                    }
                                    .frame(width: 44, height: 44)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(color.title)
                            // 用国旗时颜色不起作用，界面上也不高亮，读屏也不说“已选”
                            .accessibilityAddTraits(style.symbol != nil && style.color == color ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 6)
                }

                Section("图标") {
                    LazyVGrid(columns: columns, spacing: 12) {
                        iconButton(symbol: nil)
                        ForEach(ServerStyle.symbols, id: \.self) { symbol in
                            iconButton(symbol: symbol)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
            .navigationTitle("图标")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onChange(of: style) { _, newValue in
            onChange(newValue)
        }
        .sensoryFeedback(.selection, trigger: style)
    }

    /// `symbol` 为空是“用国旗”。
    private func iconButton(symbol: String?) -> some View {
        let selected = style.symbol == symbol
        return Button {
            style.symbol = symbol
        } label: {
            Group {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(selected ? .white : Palette.secondary)
                } else {
                    Text(region.flatMap { $0.isEmpty ? nil : $0 } ?? "🏳️")
                        .font(.system(size: 22))
                }
            }
            .frame(width: 44, height: 44)
            .background(
                selected ? AnyShapeStyle(style.color.color) : AnyShapeStyle(Palette.surfaceMuted.opacity(0.6)),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay {
                if selected, symbol == nil {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Palette.accent, lineWidth: 2)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(symbol.map(ServerStyle.symbolTitle) ?? "用国旗")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
