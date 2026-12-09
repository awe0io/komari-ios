import SwiftUI
import KomariKit

// MARK: - 分组卡片

/// iOS 设置风格的分组：13 号灰色小标题 + 圆角 26 的纯色卡片。
struct GroupCard<Content: View>: View {
    var title: String?
    var footer: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let title {
                Text(title)
                    .font(Typo.caption)
                    .foregroundStyle(Palette.secondary)
                    .padding(.leading, 20)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            if let footer {
                Text(footer)
                    .font(Typo.caption)
                    .foregroundStyle(Palette.secondary)
                    .padding(.horizontal, 20)
                    .padding(.top, 1)
            }
        }
    }
}

/// 卡片里的一行：左边标签，右边值。
struct InfoRow: View {
    var label: String
    var value: String
    var showsSeparator = true

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text(label)
                    .font(Typo.body)
                    .foregroundStyle(Palette.text)
                    .layoutPriority(1)
                Spacer(minLength: 8)
                Text(value)
                    .font(Typo.body.monospacedDigit())
                    .foregroundStyle(Palette.secondary)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 15)
            .frame(minHeight: 53)
            if showsSeparator { RowSeparator() }
        }
        .accessibilityElement(children: .combine)
    }
}

/// 1pt 分隔线，两端缩进 20。
struct RowSeparator: View {
    var body: some View {
        Rectangle()
            .fill(Palette.separator)
            .frame(height: 1)
            .padding(.horizontal, 20)
    }
}

/// 把若干 (标签, 值) 排成带分隔线的行，最后一行不画线。
struct InfoRows: View {
    var items: [(String, String)]

    var body: some View {
        ForEach(Array(items.enumerated()), id: \.offset) { index, item in
            InfoRow(label: item.0, value: item.1, showsSeparator: index < items.count - 1)
        }
    }
}

// MARK: - 图标块

/// 导航列表里的彩色图标块（和系统设置一样）：28pt 方块、圆角 7、白色图标。
struct IconBlock: View {
    var symbol: String
    var color: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 28, height: 28)
            .background(color, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// 图标块 + 文字的标签，列表分隔线会自动对齐到文字。
struct IconLabel: View {
    var title: String
    var symbol: String
    var color: Color

    init(_ title: String, symbol: String, color: Color) {
        self.title = title
        self.symbol = symbol
        self.color = color
    }

    var body: some View {
        Label {
            Text(title).foregroundStyle(Palette.text)
        } icon: {
            IconBlock(symbol: symbol, color: color)
        }
    }
}

// MARK: - 数据块

/// 圆角 24 的数据块：标题、主数值、进度、补充说明。
struct MetricTile: View {
    var title: String
    var value: String
    var detail: String?
    var fraction: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(Typo.caption)
                .foregroundStyle(Palette.secondary)
            Text(value)
                .font(Typo.tileValue)
                .foregroundStyle(Palette.text)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .liveNumber(value)
            if let fraction {
                UsageBar(fraction: fraction)
                    .frame(height: 6)
            }
            if let detail {
                Text(detail)
                    .font(Typo.caption.monospacedDigit())
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .liveNumber(detail)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue([value, detail].compactMap { $0 }.joined(separator: "，"))
    }
}

/// 细进度条，轨道用 surfaceMuted，颜色随用量变化。
struct UsageBar: View {
    var fraction: Double
    var tint: Color?

    var body: some View {
        let clamped = min(max(fraction.isFinite ? fraction : 0, 0), 1)
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.surfaceMuted)
                Capsule()
                    .fill(tint ?? Palette.usage(clamped))
                    .frame(width: max(proxy.size.width * clamped, clamped > 0 ? proxy.size.height : 0))
            }
        }
        // 新数据到来时进度条平滑地伸缩，颜色跟着过渡
        .motion(Motion.data, value: clamped)
        .accessibilityElement()
        .accessibilityValue(KomariFormat.percent(fraction: clamped))
    }
}

// MARK: - 状态

/// 在线 / 离线 胶囊。
struct StatusCapsule: View {
    var online: Bool

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(online ? Palette.success : Palette.secondary)
                .frame(width: 7, height: 7)
            Text(online ? "在线" : "离线")
                .font(Typo.captionStrong)
                .foregroundStyle(online ? Palette.success : Palette.secondary)
        }
        .padding(.horizontal, 10)
        .frame(height: 24)
        .background(
            (online ? Palette.success.opacity(0.14) : Palette.surfaceMuted),
            in: Capsule()
        )
        .accessibilityElement(children: .combine)
    }
}

/// 卡片里用来选择的胶囊菜单（系统 Menu），例如“CPU ⌃⌄”。
struct MenuCapsule<Value: Hashable, LabelContent: View>: View {
    @Binding var selection: Value
    var options: [Value]
    var accessibilityTitle: String
    var title: (Value) -> String
    @ViewBuilder var label: () -> LabelContent

    var body: some View {
        Menu {
            Picker(accessibilityTitle, selection: $selection) {
                ForEach(options, id: \.self) { option in
                    Text(title(option)).tag(option)
                }
            }
        } label: {
            HStack(spacing: 4) {
                label()
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 11, weight: .semibold))
            }
            .font(Typo.captionStrong)
            .foregroundStyle(Palette.accent)
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(Palette.accentSoft, in: Capsule())
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(accessibilityTitle)
        .accessibilityValue(title(selection))
    }
}

// MARK: - 悬浮玻璃

extension View {
    /// 悬浮控件用系统液态玻璃；iOS 26 以前退回 ultraThinMaterial。
    @ViewBuilder
    func floatingGlass<S: Shape>(in shape: S) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular.interactive(), in: shape)
        } else {
            self.background(.ultraThinMaterial, in: shape)
        }
        #else
        self.background(.ultraThinMaterial, in: shape)
        #endif
    }
}

/// 主要按钮：胶囊、最小高 50，等待时就地转圈。
struct PrimaryButtonStyle: ButtonStyle {
    var isWorking = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        ZStack {
            configuration.label.opacity(isWorking ? 0 : 1)
            if isWorking { ProgressView().tint(.white) }
        }
        .font(.system(size: 17, weight: .semibold))
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, minHeight: 50)
        .background(Palette.accent.opacity(isEnabled ? 1 : 0.4), in: Capsule())
        .opacity(configuration.isPressed ? 0.8 : 1)
        .motion(Motion.quick, value: configuration.isPressed)
    }
}
