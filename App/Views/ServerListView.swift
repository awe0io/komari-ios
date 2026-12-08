import SwiftUI
import KomariKit

/// 一个面板的服务器列表：顶部概览，下面按分组列出服务器，在线的在前。
struct ServerListView: View {
    @Environment(AppModel.self) private var app
    let model: DashboardModel
    var onRelogin: () -> Void

    @State private var query = ""

    var body: some View {
        let groups = model.groups(matching: query)
        List {
            Section {
                OverviewCard(model: model, onRelogin: onRelogin)
            }

            if !model.hasLoaded {
                Section("服务器") {
                    ForEach(0..<3, id: \.self) { _ in
                        ServerRow(entry: .placeholder)
                            .redacted(reason: .placeholder)
                    }
                }
            } else if model.nodes.isEmpty, let error = model.error {
                Section {
                    ContentUnavailableView {
                        Label("连不上面板", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(error.localizedDescription)
                    } actions: {
                        Button("重试") {
                            Task { await model.refresh(full: true) }
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                    }
                }
                .listRowBackground(Color.clear)
            } else if model.nodes.isEmpty {
                Section {
                    ContentUnavailableView {
                        Label("面板里还没有服务器", systemImage: "server.rack")
                    } description: {
                        Text("在网页后台添加服务器并安装 agent，这里会自动出现。")
                    }
                }
                .listRowBackground(Color.clear)
            } else if groups.isEmpty, !query.isEmpty {
                Section {
                    ContentUnavailableView.search(text: query)
                }
                .listRowBackground(Color.clear)
            } else {
                ForEach(groups) { group in
                    Section {
                        ForEach(group.entries) { entry in
                            NavigationLink(value: entry.node.uuid) {
                                ServerRow(entry: entry)
                            }
                        }
                    } header: {
                        Text(group.title)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(24)
        // 第一个分组（概览卡片）没有标题，系统默认还是留出标题的高度；收紧，和设置页的间距一致
        .contentMargins(.top, 12, for: .scrollContent)
        .navigationTitle(model.title)
        .toolbarTitleDisplayMode(.inlineLarge)
        .toolbarTitleMenu {
            if app.instances.count > 1 {
                ForEach(app.instances) { instance in
                    Button {
                        app.select(instance.id)
                    } label: {
                        if instance.id == model.instance.id {
                            Label(instance.name, systemImage: "checkmark")
                        } else {
                            Text(instance.name)
                        }
                    }
                }
            }
        }
        .refreshable {
            await model.refresh(full: true)
        }
        .modifier(SearchWhenLong(isEnabled: model.nodes.count > 6, text: $query))
    }
}

/// 服务器多的时候才显示搜索框，少的时候不占顶部的地方。
private struct SearchWhenLong: ViewModifier {
    var isEnabled: Bool
    @Binding var text: String

    func body(content: Content) -> some View {
        if isEnabled {
            content.searchable(text: $text, prompt: "名称、地区、系统或标签")
        } else {
            content
        }
    }
}

// MARK: - 概览

/// 在线数量、总网速、总流量，以及刷新状态。
struct OverviewCard: View {
    let model: DashboardModel
    var onRelogin: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("在线")
                        .font(Typo.caption)
                        .foregroundStyle(Palette.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text("\(model.onlineCount)")
                            .font(Typo.statValue)
                            .foregroundStyle(Palette.text)
                        Text("/ \(model.nodes.count)")
                            .font(Typo.secondaryStrong)
                            .foregroundStyle(Palette.secondary)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("在线 \(model.onlineCount) 台，共 \(model.nodes.count) 台")

                Spacer(minLength: 12)

                VStack(alignment: .trailing, spacing: 4) {
                    SpeedLabel(symbol: "arrow.up", value: KomariFormat.speed(model.totalUploadSpeed))
                    SpeedLabel(symbol: "arrow.down", value: KomariFormat.speed(model.totalDownloadSpeed))
                }
                .font(Typo.secondaryStrong)
                .foregroundStyle(Palette.text)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("总上传 \(KomariFormat.speed(model.totalUploadSpeed))，总下载 \(KomariFormat.speed(model.totalDownloadSpeed))")
            }

            HStack(spacing: 8) {
                Text("总流量 ↑ \(KomariFormat.bytes(model.totalUploaded))  ↓ \(KomariFormat.bytes(model.totalDownloaded))")
                    .font(Typo.caption.monospacedDigit())
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 8)
                RefreshState(model: model)
            }

            if let issue = model.authIssue {
                Button(action: onRelogin) {
                    HStack(spacing: 8) {
                        Image(systemName: "person.crop.circle.badge.exclamationmark")
                        Text(issueText(issue))
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Palette.tertiary)
                    }
                    .font(Typo.secondaryBody)
                    .foregroundStyle(Palette.warning)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(Palette.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 6)
    }

    private func issueText(_ issue: KomariError) -> String {
        if model.instance.auth == .app { return "扫码绑定已失效，点这里重新扫码" }
        if issue == .twoFactorRequired { return "登录已过期，需要重新输入两步验证码" }
        return "登录失败：\(issue.localizedDescription)"
    }
}

private struct SpeedLabel: View {
    var symbol: String
    var value: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Palette.secondary)
            Text(value)
        }
    }
}

/// 右下角的刷新状态：正常时是“实时”，出错时在原地说明。
private struct RefreshState: View {
    let model: DashboardModel

    var body: some View {
        if model.error != nil {
            // 具体原因在列表的空状态里说明，这里只提示正在重试
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.triangle.fill")
                Text(model.nodes.isEmpty ? "正在重试" : "连接中断，正在重试")
                    .lineLimit(1)
            }
            .font(Typo.caption)
            .foregroundStyle(Palette.warning)
            .accessibilityElement(children: .combine)
        } else if model.lastUpdated != nil {
            HStack(spacing: 5) {
                Circle()
                    .fill(Palette.success)
                    .frame(width: 6, height: 6)
                Text("实时")
            }
            .font(Typo.caption)
            .foregroundStyle(Palette.secondary)
            .accessibilityElement(children: .combine)
        } else {
            ProgressView()
                .controlSize(.mini)
        }
    }
}

// MARK: - 服务器行

struct ServerRow: View {
    let entry: DashboardModel.Entry

    var body: some View {
        let status = entry.status
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if let region = entry.node.region, !region.isEmpty {
                    Text(region)
                        .font(.system(size: 17))
                }
                Text(entry.node.displayName)
                    .font(Typo.body)
                    .foregroundStyle(entry.isOnline ? Palette.text : Palette.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if entry.isOnline, let status {
                    HStack(spacing: 10) {
                        SpeedLabel(symbol: "arrow.up", value: KomariFormat.speed(status.netOut ?? 0))
                        SpeedLabel(symbol: "arrow.down", value: KomariFormat.speed(status.netIn ?? 0))
                    }
                    .font(Typo.small)
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
                } else {
                    StatusCapsule(online: false)
                }
            }

            if entry.isOnline, let status {
                HStack(spacing: 12) {
                    MiniMeter(title: "CPU", fraction: (status.cpu ?? 0) / 100)
                    MiniMeter(title: "内存", fraction: status.ramFraction ?? 0)
                    MiniMeter(title: "硬盘", fraction: status.diskFraction ?? 0)
                }
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        var parts = [entry.node.displayName, entry.isOnline ? "在线" : "离线"]
        if entry.isOnline, let status = entry.status {
            parts.append("CPU \(KomariFormat.percent(status.cpu ?? 0))")
            if let ram = status.ramFraction { parts.append("内存 \(KomariFormat.percent(fraction: ram))") }
            if let disk = status.diskFraction { parts.append("硬盘 \(KomariFormat.percent(fraction: disk))") }
            parts.append("上传 \(KomariFormat.speed(status.netOut ?? 0))")
            parts.append("下载 \(KomariFormat.speed(status.netIn ?? 0))")
        }
        return parts.joined(separator: "，")
    }
}

private struct MiniMeter: View {
    var title: String
    var fraction: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(title)
                    .foregroundStyle(Palette.secondary)
                Spacer(minLength: 2)
                Text(KomariFormat.percent(fraction: fraction))
                    .foregroundStyle(Palette.text)
            }
            .font(Typo.small)
            .lineLimit(1)
            UsageBar(fraction: fraction)
                .frame(height: 4)
        }
        .frame(maxWidth: .infinity)
    }
}

extension DashboardModel.Entry {
    /// 加载时的骨架行。
    static var placeholder: DashboardModel.Entry {
        var node = Node(uuid: UUID().uuidString, name: "server-name")
        node.region = "🏳️"
        var status = NodeStatus(client: node.uuid)
        status.online = true
        status.cpu = 20
        status.ram = 1
        status.ramTotal = 2
        status.disk = 1
        status.diskTotal = 3
        status.netIn = 1024
        status.netOut = 1024
        return DashboardModel.Entry(node: node, status: status)
    }
}
