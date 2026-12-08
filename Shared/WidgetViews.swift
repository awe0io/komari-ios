import SwiftUI
import WidgetKit
import KomariKit

// 小组件的界面。放在共用目录里，App 的演示页也能画出来截图检查。

private enum WidgetTone {
    static func color(_ tone: Headline.Tone?) -> Color {
        switch tone {
        case .good?: return Color(red: 0.204, green: 0.78, blue: 0.349)
        case .warning?: return Color(red: 1, green: 0.584, blue: 0)
        case .bad?: return Color(red: 1, green: 0.231, blue: 0.188)
        case nil: return .secondary
        }
    }

    static func usage(_ fraction: Double) -> Color {
        if fraction >= 0.9 { return color(.bad) }
        if fraction >= 0.7 { return color(.warning) }
        return Color(red: 0, green: 0.478, blue: 1)
    }
}

/// 几分钟前更新的；超过 1 小时提醒一下数据旧了。
private struct UpdatedLabel: View {
    var date: Date

    var body: some View {
        if Date().timeIntervalSince(date) > 3600 {
            Text("\(date, style: .relative)前更新")
        } else {
            Text(date, style: .time)
        }
    }
}

/// 没有快照（还没打开过 App，或者自签时没带 App Group）时的样子。
struct WidgetEmptyView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: "server.rack")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text("打开 Komari 看看")
                .font(.system(size: 15, weight: .semibold))
            Text("添加面板后，这里会显示服务器状态。")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// 小号：状态点 + 在线数 + 一句话。
struct SmallStatusView: View {
    var snapshot: PanelSnapshot

    var body: some View {
        let headline = snapshot.headline
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Circle()
                    .fill(WidgetTone.color(headline?.tone))
                    .frame(width: 8, height: 8)
                Text(snapshot.panelName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text("\(snapshot.onlineCount)")
                    .font(.system(size: 34, weight: .bold).monospacedDigit())
                Text("/ \(snapshot.servers.count)")
                    .font(.system(size: 15, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Text(headline?.text ?? "")
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(2)
                .minimumScaleFactor(0.85)
            Spacer(minLength: 6)
            UpdatedLabel(date: snapshot.updatedAt)
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// 中号：左边一句话，右边置顶和在线的前三台。
struct MediumStatusView: View {
    var snapshot: PanelSnapshot

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            SmallStatusView(snapshot: snapshot)
                .frame(width: 118)
            VStack(spacing: 8) {
                ForEach(snapshot.sortedServers.prefix(3)) { server in
                    ServerLine(server: server)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)
        }
    }
}

/// 大号：一句话 + 最多 6 台服务器，每台带 CPU、内存条。
struct LargeStatusView: View {
    var snapshot: PanelSnapshot

    var body: some View {
        let headline = snapshot.headline
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Circle()
                    .fill(WidgetTone.color(headline?.tone))
                    .frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 2) {
                    Text(headline?.text ?? snapshot.panelName)
                        .font(.system(size: 17, weight: .semibold))
                        .lineLimit(1)
                    if let detail = headline?.detail {
                        Text(detail)
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                Text("\(snapshot.onlineCount)/\(snapshot.servers.count)")
                    .font(.system(size: 20, weight: .bold).monospacedDigit())
            }
            VStack(spacing: 10) {
                ForEach(snapshot.sortedServers.prefix(6)) { server in
                    ServerLine(server: server, showsBars: true)
                }
            }
            Spacer(minLength: 0)
            HStack {
                Text("↑ \(KomariFormat.speed(snapshot.totalOut))  ↓ \(KomariFormat.speed(snapshot.totalIn))")
                Spacer()
                UpdatedLabel(date: snapshot.updatedAt)
            }
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// 一台服务器一行：图标、名字、CPU / 内存。
private struct ServerLine: View {
    var server: ServerSummary
    var showsBars = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                ServerIcon(region: server.region, style: server.style, size: 18)
                Text(server.name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(server.isOnline ? .primary : .secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if server.isOnline {
                    Text(percent(server.cpu))
                        .foregroundStyle(WidgetTone.usage(server.cpu ?? 0))
                        .frame(minWidth: 30, alignment: .trailing)
                    Text(percent(server.ram))
                        .foregroundStyle(WidgetTone.usage(server.ram ?? 0))
                        .frame(minWidth: 30, alignment: .trailing)
                } else {
                    Text("离线")
                        .foregroundStyle(WidgetTone.color(.bad))
                }
            }
            .font(.system(size: 12, weight: .semibold).monospacedDigit())
            if showsBars, server.isOnline {
                HStack(spacing: 6) {
                    Bar(fraction: server.cpu ?? 0)
                    Bar(fraction: server.ram ?? 0)
                    Bar(fraction: server.disk ?? 0)
                }
                .frame(height: 4)
                .padding(.leading, 24)
            }
        }
    }

    private func percent(_ value: Double?) -> String {
        guard let value else { return "–" }
        return "\(Int((value * 100).rounded()))%"
    }
}

private struct Bar: View {
    var fraction: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.25))
                Capsule()
                    .fill(WidgetTone.usage(fraction))
                    .frame(width: max(proxy.size.width * min(max(fraction, 0), 1), 4))
            }
        }
    }
}

/// 锁屏圆形：在线比例。
struct CircularStatusView: View {
    var snapshot: PanelSnapshot

    var body: some View {
        Gauge(value: Double(snapshot.onlineCount), in: 0...Double(max(snapshot.servers.count, 1))) {
            Image(systemName: "server.rack")
        } currentValueLabel: {
            Text("\(snapshot.onlineCount)")
                .monospacedDigit()
        }
        .gaugeStyle(.accessoryCircularCapacity)
    }
}

/// 锁屏长条：一句话 + 在线数和网速。
struct RectangularStatusView: View {
    var snapshot: PanelSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(snapshot.headline?.text ?? snapshot.panelName)
                .font(.system(size: 15, weight: .semibold))
                .lineLimit(1)
            Text("\(snapshot.onlineCount)/\(snapshot.servers.count) 在线 · ↓\(KomariFormat.speed(snapshot.totalIn))")
                .font(.system(size: 13).monospacedDigit())
                .lineLimit(1)
            if let detail = snapshot.headline?.detail {
                Text(detail)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension PanelSnapshot {
    /// 小组件预览和演示用。
    static var preview: PanelSnapshot {
        PanelSnapshot(
            panelName: "我的面板",
            updatedAt: Date(),
            servers: [
                ServerSummary(id: "1", name: "东京 ARM", region: "🇯🇵", isOnline: true, cpu: 0.14, ram: 0.38, disk: 0.43,
                              netIn: 250_000, netOut: 74_000, uptime: 18 * 86_400,
                              style: ServerStyle(pinned: true, symbol: "house", color: .green)),
                ServerSummary(id: "2", name: "香港 CN2", region: "🇭🇰", isOnline: true, cpu: 0.39, ram: 0.74, disk: 0.58,
                              netIn: 1_800_000, netOut: 670_000, uptime: 41 * 86_400,
                              style: ServerStyle(symbol: "bolt", color: .orange)),
                ServerSummary(id: "3", name: "洛杉矶", region: "🇺🇸", isOnline: true, cpu: 0.06, ram: 0.42, disk: 0.31,
                              netIn: 12_000, netOut: 9_000, uptime: 2 * 86_400),
                ServerSummary(id: "4", name: "法兰克福", region: "🇩🇪", isOnline: true, cpu: 0.22, ram: 0.51, disk: 0.66,
                              netIn: 80_000, netOut: 40_000, uptime: 9 * 86_400),
            ]
        )
    }
}
