import SwiftUI
import KomariKit

/// 一个面板的服务器列表：顶部概览，下面按分组列出服务器，在线的在前。
struct ServerListView: View {
    @Environment(AppModel.self) private var app
    let model: DashboardModel
    var onRelogin: () -> Void

    @State private var query = ""
    @State private var styling: DashboardModel.Entry?

    /// 置顶的单独放最上面一组，其余按面板的分组。
    private var sections: [DashboardModel.NodeGroup] {
        let groups = model.groups(matching: query)
        let pinned = groups.flatMap(\.entries).filter { style($0)?.pinned == true }
        guard !pinned.isEmpty else { return groups }
        let ids = Set(pinned.map(\.id))
        let rest = groups
            .map { DashboardModel.NodeGroup(title: $0.title, entries: $0.entries.filter { !ids.contains($0.id) }) }
            .filter { !$0.entries.isEmpty }
        return [DashboardModel.NodeGroup(title: "置顶", entries: pinned)] + rest
    }

    private func style(_ entry: DashboardModel.Entry) -> ServerStyle? {
        app.style(entry.id, in: model.instance)
    }

    var body: some View {
        let groups = sections
        List {
            Section {
                OverviewCard(model: model, headline: app.headline(for: model.instance), onRelogin: onRelogin)
            }

            if !model.hasLoaded {
                ForEach(0..<3, id: \.self) { _ in
                    Section {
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
                // 一台服务器一张卡片；有分组时在每组第一张上面写组名
                ForEach(groups) { group in
                    ForEach(Array(group.entries.enumerated()), id: \.element.id) { index, entry in
                        Section {
                            ServerRow(entry: entry, style: style(entry))
                                .background {
                                    // 整张卡片可点，不要系统行尾的箭头
                                    NavigationLink(value: entry.node.uuid) { EmptyView() }
                                        .opacity(0)
                                }
                                .contextMenu { menu(for: entry) }
                        } header: {
                            if groups.count > 1, index == 0 {
                                Text(group.title)
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(12)
        // 服务器上线、下线时卡片换位置；加载完时骨架换成真数据
        .motion(Motion.standard, value: model.entries.map { "\($0.node.uuid)\($0.isOnline)" })
        .motion(Motion.standard, value: model.hasLoaded)
        // 第一个分组（概览卡片）没有标题，系统默认还是留出标题的高度；收紧，和设置页的间距一致
        .contentMargins(.top, 12, for: .scrollContent)
        .navigationTitle("服务器")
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
        .sheet(item: $styling) { entry in
            ServerStyleSheet(
                name: entry.node.displayName,
                region: entry.node.region,
                style: style(entry) ?? ServerStyle()
            ) { newStyle in
                withMotion { app.setStyle(newStyle, for: entry.id, in: model.instance) }
            }
        }
        .modifier(SearchWhenLong(isEnabled: model.nodes.count > 6, text: $query))
    }
}

extension ServerListView {
    @ViewBuilder
    fileprivate func menu(for entry: DashboardModel.Entry) -> some View {
        let current = style(entry) ?? ServerStyle()
        Button {
            var next = current
            next.pinned.toggle()
            withMotion { app.setStyle(next, for: entry.id, in: model.instance) }
        } label: {
            Label(current.pinned ? "取消置顶" : "置顶", systemImage: current.pinned ? "pin.slash" : "pin")
        }
        Button {
            styling = entry
        } label: {
            Label("更换图标", systemImage: "paintpalette")
        }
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
    var headline: Headline?
    var onRelogin: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle()
                    .fill(tone)
                    .frame(width: 8, height: 8)
                Text(headline?.text ?? model.title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                    .contentTransition(.opacity)
                Spacer(minLength: 8)
                RefreshState(model: model)
            }
            .motion(Motion.standard, value: headline)

            // 一行数字：在线数和总网速；有补充说明时放在后面
            HStack(spacing: 0) {
                Text("\(model.onlineCount)/\(model.nodes.count) 在线")
                    .liveNumber(model.onlineCount)
                Text("  ↑ \(KomariFormat.speed(model.totalUploadSpeed))  ↓ \(KomariFormat.speed(model.totalDownloadSpeed))")
                    .liveNumber(model.totalUploadSpeed + model.totalDownloadSpeed)
                Spacer(minLength: 0)
            }
            .font(Typo.secondaryBody.monospacedDigit())
            .foregroundStyle(Palette.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.leading, 16)
            .accessibilityElement(children: .combine)

            if let detail = headline?.detail, headline?.tone != .good {
                Text(detail)
                    .font(Typo.secondaryBody)
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
                    .padding(.leading, 16)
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
                .padding(.top, 6)
            }
        }
        .padding(.vertical, 6)
    }

    private var tone: Color {
        switch headline?.tone {
        case .good?: return Palette.success
        case .warning?: return Palette.warning
        case .bad?: return Palette.danger
        case nil: return Palette.tertiary
        }
    }

    private func issueText(_ issue: KomariError) -> String {
        if model.instance.auth == .app { return "扫码绑定已失效，点这里重新扫码" }
        if issue == .twoFactorRequired { return "登录已过期，需要重新输入两步验证码" }
        return "登录失败：\(issue.localizedDescription)"
    }
}

/// 右上角的刷新状态：只在出错和第一次加载时出现。
private struct RefreshState: View {
    let model: DashboardModel

    var body: some View {
        if model.error != nil {
            // 具体原因在列表的空状态里说明，这里只提示正在重试
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.triangle.fill")
                Text(model.nodes.isEmpty ? "正在重试" : "连接中断")
                    .lineLimit(1)
            }
            .font(Typo.caption)
            .foregroundStyle(Palette.warning)
            .accessibilityElement(children: .combine)
        } else if model.lastUpdated == nil {
            ProgressView()
                .controlSize(.mini)
        }
        // 正常时什么也不显示，数字在动就说明是实时的
    }
}

// MARK: - 服务器卡片

/// 一台服务器：名字和运行时间 → CPU / 内存 / 硬盘三栏（大数字 + 进度条 + 用量）→ 网速和负载。
struct ServerRow: View {
    let entry: DashboardModel.Entry
    var style: ServerStyle?

    var body: some View {
        let status = entry.status
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ServerIcon(region: entry.node.region, style: style, size: 24)
                Text(entry.node.displayName)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(entry.isOnline ? Palette.text : Palette.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if entry.isOnline, let status {
                    Text("↓ \(KomariFormat.speed(status.netIn ?? 0))")
                        .font(Typo.caption.monospacedDigit())
                        .foregroundStyle(Palette.secondary)
                        .lineLimit(1)
                        .liveNumber(status.netIn ?? 0)
                } else if !entry.isOnline {
                    Text("离线")
                        .font(Typo.caption)
                        .foregroundStyle(Palette.secondary)
                }
            }

            if entry.isOnline, let status {
                HStack(spacing: 16) {
                    Metric(title: "CPU", fraction: (status.cpu ?? 0) / 100)
                    Metric(title: "内存", fraction: status.ramFraction ?? 0)
                    Metric(title: "硬盘", fraction: status.diskFraction ?? 0)
                }
            }
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(.isButton)
    }

    private var accessibilityText: String {
        var parts = [entry.node.displayName, entry.isOnline ? "在线" : "离线"]
        if entry.isOnline, let status = entry.status {
            parts.append("CPU \(KomariFormat.percent(status.cpu ?? 0))")
            if let ram = status.ramFraction { parts.append("内存 \(KomariFormat.percent(fraction: ram))") }
            if let disk = status.diskFraction { parts.append("硬盘 \(KomariFormat.percent(fraction: disk))") }
            parts.append("下载 \(KomariFormat.speed(status.netIn ?? 0))")
        }
        return parts.joined(separator: "，")
    }
}

/// 卡片里的一栏：名字、整数百分比、细条。用量细节放到详情页，这里只看一眼高不高。
private struct Metric: View {
    var title: String
    var fraction: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(Typo.caption)
                .foregroundStyle(Palette.secondary)
            Text("\(Int((min(max(fraction, 0), 1) * 100).rounded()))%")
                .font(.system(size: 20, weight: .bold).monospacedDigit())
                .foregroundStyle(Palette.text)
                .lineLimit(1)
                .liveNumber(fraction)
            UsageBar(fraction: fraction)
                .frame(height: 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
