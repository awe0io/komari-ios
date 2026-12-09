import SwiftUI
import UIKit
import Charts
import KomariKit

/// 一个面板的服务器列表：顶部概览，下面按分组列出服务器，在线的在前。
struct ServerListView: View {
    @Environment(AppModel.self) private var app
    let model: DashboardModel
    var onRelogin: () -> Void

    @State private var query = ""
    @State private var styling: DashboardModel.Entry?
    @State private var execTarget: DashboardModel.Entry?
    @State private var terminalTarget: DashboardModel.Entry?
    @State private var filesTarget: DashboardModel.Entry?
    @State private var editing: DashboardModel.Entry?
    @AppStorage("home.sort") private var sort: HomeSort = .panel
    @AppStorage("home.filter") private var filter: HomeFilter = .all

    /// 置顶的单独放最上面一组，其余按面板的分组；选了别的排序时不分组，按指标排成一列。
    private var sections: [DashboardModel.NodeGroup] {
        let groups = model.groups(matching: query)
            .map { DashboardModel.NodeGroup(title: $0.title, entries: $0.entries.filter(filter.includes)) }
            .filter { !$0.entries.isEmpty }
        if sort != .panel {
            let all = groups.flatMap(\.entries).sorted(by: sort.ascending)
            return all.isEmpty ? [] : [DashboardModel.NodeGroup(title: sort.title, entries: all)]
        }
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
            } else if groups.isEmpty {
                Section {
                    ContentUnavailableView {
                        Label(filter.emptyTitle, systemImage: filter == .offline ? "checkmark.circle" : "moon.zzz")
                    } description: {
                        Text("换成“全部”就能看到其他服务器。")
                    } actions: {
                        Button("显示全部") { withMotion { filter = .all } }
                            .buttonStyle(.bordered)
                            .buttonBorderShape(.capsule)
                    }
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
                                .swipeActions(edge: .leading) {
                                    let pinned = style(entry)?.pinned == true
                                    Button {
                                        togglePin(entry)
                                    } label: {
                                        Label(pinned ? "取消置顶" : "置顶", systemImage: pinned ? "pin.slash" : "pin")
                                    }
                                    .tint(Color(uiColor: .systemOrange))
                                }
                                .swipeActions(edge: .trailing) {
                                    Button {
                                        editing = entry
                                    } label: {
                                        Label("编辑", systemImage: "slider.horizontal.3")
                                    }
                                    .tint(Color(uiColor: .systemBlue))
                                    Button {
                                        terminalTarget = entry
                                    } label: {
                                        Label("终端", systemImage: "terminal")
                                    }
                                    .tint(Color(uiColor: .darkGray))
                                }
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
        .motion(Motion.standard, value: sort)
        .motion(Motion.standard, value: filter)
        .sensoryFeedback(.selection, trigger: sort)
        .sensoryFeedback(.selection, trigger: filter)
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
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Section("排序") {
                        Picker("排序", selection: $sort) {
                            ForEach(HomeSort.allCases) { option in
                                Label(option.title, systemImage: option.symbol).tag(option)
                            }
                        }
                        .pickerStyle(.inline)
                    }
                    Section("显示") {
                        Picker("显示", selection: $filter) {
                            ForEach(HomeFilter.allCases) { option in
                                Text(option.title).tag(option)
                            }
                        }
                        .pickerStyle(.inline)
                    }
                } label: {
                    Image(systemName: sort == .panel && filter == .all
                          ? "line.3.horizontal.decrease.circle"
                          : "line.3.horizontal.decrease.circle.fill")
                }
                .accessibilityLabel("排序和筛选")
            }
        }
        .refreshable {
            await model.refresh(full: true)
        }
        .sheet(item: $execTarget) { entry in
            let admin = app.admin(for: model.instance)
            NavigationStack {
                ExecView(admin: admin, preselected: [entry.id])
            }
            .task { await admin.loadIfNeeded() }
        }
        .fullScreenCover(item: $terminalTarget) { entry in
            NavigationStack {
                TerminalScreen(admin: app.admin(for: model.instance), uuid: entry.id) {
                    terminalTarget = nil
                }
            }
        }
        .sheet(item: $filesTarget) { entry in
            let admin = app.admin(for: model.instance)
            NavigationStack {
                FileBrowserView(admin: admin, uuid: entry.id)
            }
            .task { await admin.loadIfNeeded() }
        }
        .sheet(item: $editing) { entry in
            let admin = app.admin(for: model.instance)
            NavigationStack {
                ServerEditorView(admin: admin, uuid: entry.id)
            }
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
    fileprivate func togglePin(_ entry: DashboardModel.Entry) {
        var next = style(entry) ?? ServerStyle()
        next.pinned.toggle()
        withMotion { app.setStyle(next, for: entry.id, in: model.instance) }
    }

    @ViewBuilder
    fileprivate func menu(for entry: DashboardModel.Entry) -> some View {
        let current = style(entry) ?? ServerStyle()
        Section {
            Button {
                togglePin(entry)
            } label: {
                Label(current.pinned ? "取消置顶" : "置顶", systemImage: current.pinned ? "pin.slash" : "pin")
            }
            Button {
                styling = entry
            } label: {
                Label("更换图标", systemImage: "paintpalette")
            }
        }
        Section {
            Button {
                terminalTarget = entry
            } label: {
                Label("终端", systemImage: "terminal")
            }
            .disabled(!entry.isOnline)
            Button {
                filesTarget = entry
            } label: {
                Label("文件", systemImage: "folder")
            }
            .disabled(!entry.isOnline)
            Button {
                execTarget = entry
            } label: {
                Label("执行命令", systemImage: "apple.terminal")
            }
            Button {
                editing = entry
            } label: {
                Label("编辑服务器", systemImage: "slider.horizontal.3")
            }
            if let ip = app.admin(for: model.instance).client(entry.id)?.ipv4, !ip.isEmpty {
                Button {
                    UIPasteboard.general.string = ip
                } label: {
                    Label("复制 IP", systemImage: "doc.on.doc")
                }
            }
        }
    }
}

/// 首页的排序方式。
enum HomeSort: String, CaseIterable, Identifiable {
    case panel, name, cpu, memory, network, expiry

    var id: String { rawValue }

    var title: String {
        switch self {
        case .panel: "面板顺序"
        case .name: "名称"
        case .cpu: "CPU 占用"
        case .memory: "内存占用"
        case .network: "网速"
        case .expiry: "到期时间"
        }
    }

    var symbol: String {
        switch self {
        case .panel: "list.bullet"
        case .name: "textformat"
        case .cpu: "cpu"
        case .memory: "memorychip"
        case .network: "arrow.up.arrow.down"
        case .expiry: "calendar"
        }
    }

    /// 占用和网速从高到低，到期从近到远；离线的总在最后。
    func ascending(_ a: DashboardModel.Entry, _ b: DashboardModel.Entry) -> Bool {
        if a.isOnline != b.isOnline, self != .name, self != .expiry { return a.isOnline }
        switch self {
        case .panel:
            return false
        case .name:
            return a.node.displayName.localizedStandardCompare(b.node.displayName) == .orderedAscending
        case .cpu:
            return (a.status?.cpu ?? 0) > (b.status?.cpu ?? 0)
        case .memory:
            return (a.status?.ramFraction ?? 0) > (b.status?.ramFraction ?? 0)
        case .network:
            return Self.speed(a) > Self.speed(b)
        case .expiry:
            return Self.expiry(a) < Self.expiry(b)
        }
    }

    private static func speed(_ entry: DashboardModel.Entry) -> Double {
        (entry.status?.netIn ?? 0) + (entry.status?.netOut ?? 0)
    }

    /// 没设到期日或者是长期的排到最后。
    private static func expiry(_ entry: DashboardModel.Entry) -> Date {
        guard let date = entry.node.expiredAt, date.isMeaningful, !ServerDraft.isLongTerm(date) else { return .distantFuture }
        return date
    }
}

/// 首页只看在线或离线的。
enum HomeFilter: String, CaseIterable, Identifiable {
    case all, online, offline

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "全部"
        case .online: "只看在线"
        case .offline: "只看离线"
        }
    }

    var emptyTitle: String {
        switch self {
        case .all: "没有服务器"
        case .online: "没有在线的服务器"
        case .offline: "没有离线的服务器"
        }
    }

    func includes(_ entry: DashboardModel.Entry) -> Bool {
        switch self {
        case .all: true
        case .online: entry.isOnline
        case .offline: !entry.isOnline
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

/// 首页顶上的实时概览：一句话状态 → 总网速大数字和在线数 → 最近两分钟的网速曲线 → 每台服务器一格的健康条。
struct OverviewCard: View {
    let model: DashboardModel
    var headline: Headline?
    var onRelogin: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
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

            if let detail = headline?.detail, headline?.tone != .good {
                Text(detail)
                    .font(Typo.secondaryBody)
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
                    .padding(.leading, 16)
                    .padding(.top, 2)
            }

            // 左边两个大数字（总网速、在线数），右边可以拖着转的地球
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(KomariFormat.speed(model.totalUploadSpeed + model.totalDownloadSpeed))
                            .font(Typo.statValue)
                            .foregroundStyle(Palette.text)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .liveNumber(model.totalUploadSpeed + model.totalDownloadSpeed)
                        Text("↑ \(KomariFormat.speed(model.totalUploadSpeed))  ↓ \(KomariFormat.speed(model.totalDownloadSpeed))")
                            .font(Typo.caption.monospacedDigit())
                            .foregroundStyle(Palette.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .liveNumber(model.totalUploadSpeed + model.totalDownloadSpeed)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("总网速")
                    .accessibilityValue("\(KomariFormat.speed(model.totalUploadSpeed + model.totalDownloadSpeed))，上传 \(KomariFormat.speed(model.totalUploadSpeed))，下载 \(KomariFormat.speed(model.totalDownloadSpeed))")
                    VStack(alignment: .leading, spacing: 2) {
                        (Text("\(model.onlineCount)").foregroundStyle(Palette.text)
                            + Text("/\(model.nodes.count)").foregroundStyle(Palette.secondary))
                            .font(Typo.statValue)
                            .lineLimit(1)
                            .liveNumber(model.onlineCount)
                        Text("在线")
                            .font(Typo.caption)
                            .foregroundStyle(Palette.secondary)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("在线")
                    .accessibilityValue("\(model.onlineCount) 台，共 \(model.nodes.count) 台")
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                GlobeView(markers: globeMarkers)
                    .frame(width: 156, height: 156)
            }
            .padding(.top, 12)

            ThroughputSparkline(samples: model.throughput)
                .frame(height: 56)
                .padding(.top, 12)

            if !model.nodes.isEmpty {
                FleetStrip(entries: model.entries)
                    .frame(height: 6)
                    .padding(.top, 12)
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
                .padding(.top, 12)
            }
        }
        .padding(.vertical, 8)
    }

    /// 按国家合并的服务器，地球上一个国家一个标记。
    private var globeMarkers: [GlobeView.Marker] {
        var result: [String: GlobeView.Marker] = [:]
        for entry in model.entries {
            guard let code = GlobeGeometry.countryCode(entry.node.region) else { continue }
            var marker = result[code] ?? GlobeView.Marker(code: code, flag: GlobeGeometry.flag(code), online: 0, total: 0)
            marker.total += 1
            if entry.isOnline { marker.online += 1 }
            result[code] = marker
        }
        return result.values.sorted { $0.code < $1.code }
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

/// 最近两分钟的总网速：下载一条实线带淡面积，上传 50% 的强调色。没有坐标轴，只看起伏。
private struct ThroughputSparkline: View {
    var samples: [DashboardModel.ThroughputSample]

    var body: some View {
        let peak = max(samples.map { max($0.up, $0.down) }.max() ?? 0, 1)
        Chart {
            ForEach(samples) { sample in
                AreaMark(
                    x: .value("时间", sample.time),
                    yStart: .value("起点", 0),
                    yEnd: .value("下载", sample.down)
                )
                .foregroundStyle(
                    LinearGradient(
                        colors: [Palette.accent.opacity(0.28), Palette.accent.opacity(0)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .interpolationMethod(.monotone)
                LineMark(
                    x: .value("时间", sample.time),
                    y: .value("下载", sample.down),
                    series: .value("系列", "下载")
                )
                .foregroundStyle(Palette.accent)
                .interpolationMethod(.monotone)
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                LineMark(
                    x: .value("时间", sample.time),
                    y: .value("上传", sample.up),
                    series: .value("系列", "上传")
                )
                .foregroundStyle(Palette.accent.opacity(0.5))
                .interpolationMethod(.monotone)
                .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .chartYScale(domain: 0...(peak * 1.15))
        .chartPlotStyle { $0.background(Color.clear) }
        .overlay {
            if samples.count < 2 {
                // 刚打开还没攒够点：画一条平的轨道，不让卡片跳高度
                Capsule()
                    .fill(Palette.surfaceMuted)
                    .frame(height: 2)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("最近两分钟的网速曲线")
        .accessibilityValue(trendText)
    }

    private var trendText: String {
        let downs = samples.map(\.down)
        guard let low = downs.min(), let high = downs.max() else { return "还没有数据" }
        return "下载在 \(KomariFormat.speed(low)) 到 \(KomariFormat.speed(high)) 之间"
    }
}

/// 每台服务器一格：正常绿色，用量偏高橙色，快满或离线红色。一眼看出整组机器的状况。
private struct FleetStrip: View {
    var entries: [DashboardModel.Entry]

    var body: some View {
        HStack(spacing: entries.count > 30 ? 2 : 3) {
            ForEach(entries) { entry in
                Capsule()
                    .fill(color(entry))
                    .frame(maxWidth: .infinity)
            }
        }
        .motion(Motion.data, value: entries.map { color($0).description })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summary)
    }

    private func peak(_ entry: DashboardModel.Entry) -> Double {
        guard let status = entry.status else { return 0 }
        return max((status.cpu ?? 0) / 100, status.ramFraction ?? 0, status.diskFraction ?? 0)
    }

    private func color(_ entry: DashboardModel.Entry) -> Color {
        guard entry.isOnline else { return Palette.danger }
        let value = peak(entry)
        if value >= 0.9 { return Palette.danger }
        if value >= 0.7 { return Palette.warning }
        return Palette.success
    }

    private var summary: String {
        let offline = entries.filter { !$0.isOnline }.count
        let busy = entries.filter { $0.isOnline && peak($0) >= 0.7 }.count
        let fine = entries.count - offline - busy
        var parts = ["\(fine) 台正常"]
        if busy > 0 { parts.append("\(busy) 台用量偏高") }
        if offline > 0 { parts.append("\(offline) 台离线") }
        return parts.joined(separator: "，")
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

/// 一台服务器一行：图标 + 名字 + 网速，右边 CPU / 内存 / 硬盘三个圆环。用量细节放到详情页。
struct ServerRow: View {
    let entry: DashboardModel.Entry
    var style: ServerStyle?

    var body: some View {
        let status = entry.status
        HStack(spacing: 12) {
            ServerIcon(region: entry.node.region, style: style, size: 28)
                .frame(width: 28)
                .opacity(entry.isOnline ? 1 : 0.5)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.node.displayName)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(entry.isOnline ? Palette.text : Palette.secondary)
                    .lineLimit(1)
                if entry.isOnline, let status {
                    Text("↓ \(KomariFormat.speed(status.netIn ?? 0))  ↑ \(KomariFormat.speed(status.netOut ?? 0))")
                        .font(Typo.caption.monospacedDigit())
                        .foregroundStyle(Palette.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .liveNumber((status.netIn ?? 0) + (status.netOut ?? 0))
                } else {
                    Text("离线")
                        .font(Typo.caption)
                        .foregroundStyle(Palette.danger)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if entry.isOnline, let status {
                HStack(spacing: 10) {
                    UsageRing(title: "CPU", fraction: (status.cpu ?? 0) / 100)
                    UsageRing(title: "内存", fraction: status.ramFraction ?? 0)
                    UsageRing(title: "硬盘", fraction: status.diskFraction ?? 0)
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
            parts.append("上传 \(KomariFormat.speed(status.netOut ?? 0))")
        }
        return parts.joined(separator: "，")
    }
}

/// 卡片里的一个圆环：中间整数百分比，下面名字。颜色随用量变化（强调色 → 提醒 → 危险）。
private struct UsageRing: View {
    var title: String
    var fraction: Double

    var body: some View {
        let clamped = min(max(fraction.isFinite ? fraction : 0, 0), 1)
        VStack(spacing: 3) {
            ZStack {
                Circle()
                    .stroke(Palette.surfaceMuted, lineWidth: 4)
                Circle()
                    .trim(from: 0, to: max(clamped, 0.001))
                    .stroke(Palette.usage(clamped), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(Int((clamped * 100).rounded()))")
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .liveNumber(clamped)
            }
            .frame(width: 38, height: 38)
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(Palette.secondary)
                .lineLimit(1)
        }
        // 新数据到来时圆环平滑地伸缩，颜色跟着过渡
        .motion(Motion.data, value: clamped)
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
