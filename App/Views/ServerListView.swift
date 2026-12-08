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
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(tone)
                            .frame(width: 8, height: 8)
                        Text(headline?.text ?? model.title)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Palette.text)
                            .lineLimit(2)
                            .contentTransition(.opacity)
                    }
                    if let detail = headline?.detail {
                        Text(detail)
                            .font(Typo.secondaryBody)
                            .foregroundStyle(Palette.secondary)
                            .lineLimit(1)
                            .padding(.leading, 16)
                            .contentTransition(.opacity)
                    }
                }
                .motion(Motion.standard, value: headline)
                .accessibilityElement(children: .combine)
                Spacer(minLength: 8)
                RefreshState(model: model)
            }

            HStack(alignment: .bottom) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(model.onlineCount)")
                        .font(Typo.statValue)
                        .foregroundStyle(Palette.text)
                        .liveNumber(model.onlineCount)
                    Text("/ \(model.nodes.count) 在线")
                        .font(Typo.secondaryStrong)
                        .foregroundStyle(Palette.secondary)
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
                    .liveNumber(model.totalUploaded + model.totalDownloaded)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 8)
                if headline != nil {
                    Text(model.title)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .font(Typo.caption.monospacedDigit())
            .foregroundStyle(Palette.secondary)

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

private struct SpeedLabel: View {
    var symbol: String
    var value: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Palette.secondary)
            Text(value)
                .liveNumber(value)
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

// MARK: - 服务器卡片

/// 一台服务器：名字和运行时间 → CPU / 内存 / 硬盘三栏（大数字 + 进度条 + 用量）→ 网速和负载。
struct ServerRow: View {
    let entry: DashboardModel.Entry
    var style: ServerStyle?

    var body: some View {
        let status = entry.status
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                ServerIcon(region: entry.node.region, style: style, size: 26)
                Text(entry.node.displayName)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(entry.isOnline ? Palette.text : Palette.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if entry.isOnline, let uptime = status?.uptime {
                    Text("运行 \(KomariFormat.shortDuration(uptime))")
                        .font(Typo.caption)
                        .foregroundStyle(Palette.secondary)
                        .lineLimit(1)
                } else if !entry.isOnline {
                    StatusCapsule(online: false)
                }
            }

            if entry.isOnline, let status {
                HStack(alignment: .top, spacing: 16) {
                    Metric(title: "CPU", fraction: (status.cpu ?? 0) / 100,
                           detail: entry.node.cpuCores.map { "\($0) 核" })
                    Metric(title: "内存", fraction: status.ramFraction ?? 0,
                           detail: usage(status.ram, status.ramTotal ?? entry.node.memTotal))
                    Metric(title: "硬盘", fraction: status.diskFraction ?? 0,
                           detail: usage(status.disk, status.diskTotal ?? entry.node.diskTotal))
                }

                HStack(spacing: 12) {
                    SpeedLabel(symbol: "arrow.up", value: KomariFormat.speed(status.netOut ?? 0))
                    SpeedLabel(symbol: "arrow.down", value: KomariFormat.speed(status.netIn ?? 0))
                    Spacer(minLength: 8)
                    if let load = status.load {
                        Text("负载 \(KomariFormat.load(load))")
                            .liveNumber(load)
                    }
                }
                .font(Typo.caption.monospacedDigit())
                .foregroundStyle(Palette.secondary)
                .lineLimit(1)
            }
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(.isButton)
    }

    private func usage(_ used: Double?, _ total: Double?) -> String? {
        guard let used, let total, total > 0 else { return nil }
        return "\(KomariFormat.bytes(used)) / \(KomariFormat.bytes(total))"
    }

    private var accessibilityText: String {
        var parts = [entry.node.displayName, entry.isOnline ? "在线" : "离线"]
        if entry.isOnline, let status = entry.status {
            parts.append("CPU \(KomariFormat.percent(status.cpu ?? 0))")
            if let ram = status.ramFraction { parts.append("内存 \(KomariFormat.percent(fraction: ram))") }
            if let disk = status.diskFraction { parts.append("硬盘 \(KomariFormat.percent(fraction: disk))") }
            parts.append("上传 \(KomariFormat.speed(status.netOut ?? 0))")
            parts.append("下载 \(KomariFormat.speed(status.netIn ?? 0))")
            if let uptime = status.uptime { parts.append("已运行 \(KomariFormat.duration(uptime))") }
        }
        return parts.joined(separator: "，")
    }
}

/// 卡片里的一栏：标题、大号百分比、进度条、用量。
private struct Metric: View {
    var title: String
    var fraction: Double
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(Typo.caption)
                .foregroundStyle(Palette.secondary)
            Text(KomariFormat.percent(fraction: fraction))
                .font(.system(size: 20, weight: .bold).monospacedDigit())
                .foregroundStyle(Palette.text)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .liveNumber(fraction)
            UsageBar(fraction: fraction)
                .frame(height: 4)
            Text(detail ?? " ")
                .font(Typo.small)
                .foregroundStyle(Palette.tertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .liveNumber(detail)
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
