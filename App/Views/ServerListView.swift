import SwiftUI
import UIKit
import KomariKit

/// 一个面板的服务器列表：顶部概览，下面按分组列出服务器，在线的在前。
struct ServerListView: View {
    @Environment(AppModel.self) private var app
    let model: DashboardModel
    /// 打开某台服务器的详情（地球上点图标时用）。
    var onOpen: (String) -> Void = { _ in }
    /// 面板里还没有服务器时的“添加服务器”。
    var onAddServer: () -> Void = {}
    /// iPad 两栏：点卡片在右边一栏打开详情（不推入），当前那台高亮。
    var opensInPlace = false
    var selectedID: String?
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
            .map { DashboardModel.NodeGroup(title: $0.title, entries: $0.entries.filter(filter.includes), id: $0.id) }
            .filter { !$0.entries.isEmpty }
        if sort != .panel {
            let all = groups.flatMap(\.entries).sorted(by: sort.ascending)
            return all.isEmpty ? [] : [DashboardModel.NodeGroup(title: sort.title, entries: all, id: "sorted")]
        }
        let pinned = groups.flatMap(\.entries).filter { style($0)?.pinned == true }
        guard !pinned.isEmpty else { return groups }
        let ids = Set(pinned.map(\.id))
        let rest = groups
            .map { DashboardModel.NodeGroup(title: $0.title, entries: $0.entries.filter { !ids.contains($0.id) }, id: $0.id) }
            .filter { !$0.entries.isEmpty }
        return [DashboardModel.NodeGroup(title: "置顶", entries: pinned, id: "pinned")] + rest
    }

    private func style(_ entry: DashboardModel.Entry) -> ServerStyle? {
        style(of: entry.id)
    }

    private func style(of id: String) -> ServerStyle? {
        app.style(id, in: model.instance)
    }

    var body: some View {
        let groups = sections
        List {
            Section {
                OverviewCard(
                    model: model,
                    headline: app.headline(for: model.instance),
                    styles: Dictionary(model.nodes.compactMap { node in style(of: node.uuid).map { (node.uuid, $0) } }, uniquingKeysWith: { first, _ in first }),
                    onRelogin: onRelogin,
                    onOpen: onOpen
                )
                .listRowInsets(EdgeInsets())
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
                        .glassButton()
                    }
                }
                .listRowBackground(Color.clear)
            } else if model.nodes.isEmpty {
                Section {
                    ContentUnavailableView {
                        Label("面板里还没有服务器", systemImage: "server.rack")
                    } description: {
                        Text("添加服务器并在上面安装 agent，这里会自动出现。")
                    } actions: {
                        Button("添加服务器", action: onAddServer)
                            .glassButton(prominent: true)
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
                            .glassButton()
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
                                    if !opensInPlace {
                                        NavigationLink(value: entry.node.uuid) { EmptyView() }
                                            .opacity(0)
                                            .accessibilityHidden(true)
                                    }
                                }
                                .modifier(OpenInPlace(isOn: opensInPlace, isSelected: selectedID == entry.node.uuid) {
                                    onOpen(entry.node.uuid)
                                })
                                // 透明的链接读屏点不到，给卡片本身一个打开详情的动作
                                .accessibilityAction { onOpen(entry.node.uuid) }
                                .contextMenu { menu(for: entry) }
                                .swipeActions(edge: .leading) {
                                    let pinned = style(entry)?.pinned == true
                                    Button {
                                        togglePin(entry)
                                    } label: {
                                        Label(pinned ? "取消置顶" : "置顶", systemImage: pinned ? "pin.slash" : "pin")
                                    }
                                    .tint(Palette.accent)
                                }
                                .swipeActions(edge: .trailing) {
                                    Button {
                                        editing = entry
                                    } label: {
                                        Label("编辑", systemImage: "slider.horizontal.3")
                                    }
                                    .tint(Color(uiColor: .systemBlue))
                                    // 离线的连不上终端，和长按菜单一样不给
                                    if entry.isOnline {
                                        Button {
                                            terminalTarget = entry
                                        } label: {
                                            Label("终端", systemImage: "terminal")
                                        }
                                        .tint(Color(uiColor: .darkGray))
                                    }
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
        .panelSwitcher()
        // 长按菜单里的“复制 IP”要用管理接口里的 IP，不等用户先去一趟“后台”
        .task(id: model.hasLoaded) {
            guard model.hasLoaded else { return }
            await app.admin(for: model.instance).loadIfNeeded()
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
            if let ip = app.admin(for: model.instance).client(entry.id)?.address {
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

/// 首页顶上的概览卡片：左边一句话状态和两个大数字，右下角露出“你的服务器星球”。
struct OverviewCard: View {
    let model: DashboardModel
    var headline: Headline?
    var styles: [String: ServerStyle] = [:]
    var onRelogin: () -> Void
    var onOpen: (String) -> Void = { _ in }

    /// 地球直径；放在右下角，往外探出一截（右边 58、下边 60），左边缘不压到数字，被卡片圆角裁掉。
    @State private var cardWidth: CGFloat = 370
    /// 直径 260；窄屏（SE、mini）上缩小，左边缘不压到左边的大数字
    private var globeSize: CGFloat { min(260, max(200, cardWidth - 107)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Circle()
                    .fill(Palette.headline(headline?.tone))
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

            Spacer(minLength: 28)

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
            // 数字只占左半边，右边留给地球
            .frame(maxWidth: 170, alignment: .leading)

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
                    .foregroundStyle(Palette.dangerText)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(Palette.danger.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    // 垫一层不透明的底，地球转到下面也看得清
                    .background(Palette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .padding(.top, 16)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, minHeight: 236, alignment: .topLeading)
        // 地球垫在文字后面，不参与排版
        .background(alignment: .bottomTrailing) {
            if !markers.isEmpty {
                GlobeView(markers: markers, hubID: hubID, onSelect: onOpen)
                    .frame(width: globeSize, height: globeSize)
                    .offset(x: 58, y: 60)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { cardWidth = $0 }
    }

    /// 每台服务器一个标记；同一个国家的错开一点。不知道在哪的不画。
    private var markers: [GlobeView.Marker] {
        var perCountry: [String: Int] = [:]
        return model.entries.compactMap { entry in
            guard let code = GlobeGeometry.countryCode(entry.node.region),
                  let base = GlobeGeometry.coordinate(code) else { return nil }
            let index = perCountry[code, default: 0]
            perCountry[code] = index + 1
            let spot = GlobeGeometry.spread(base, index: index)
            return GlobeView.Marker(
                id: entry.id,
                lat: spot.0,
                lon: spot.1,
                region: entry.node.region,
                style: styles[entry.id],
                online: entry.isOnline
            )
        }
    }

    /// 弧线的起点：置顶的第一台，没有置顶就是第一台在线的。
    private var hubID: String? {
        let entries = model.entries
        return entries.first { styles[$0.id]?.pinned == true }?.id ?? entries.first(where: \.isOnline)?.id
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
            .foregroundStyle(model.nodes.isEmpty ? Palette.warningText : Palette.dangerText)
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
                        .foregroundStyle(Palette.dangerText)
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

// MARK: - 切换面板

extension View {
    /// 多个面板时：点标题切换面板；iOS 26 起标题下面写着当前是哪个面板，不用点开才知道。
    func panelSwitcher() -> some View {
        modifier(PanelSwitcher())
    }
}

private struct PanelSwitcher: ViewModifier {
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        let switchable = app.instances.count > 1
        content
            .toolbarTitleMenu {
                if switchable {
                    ForEach(app.instances) { instance in
                        Button {
                            app.select(instance.id)
                        } label: {
                            if instance.id == app.selected?.id {
                                Label(instance.name, systemImage: "checkmark")
                            } else {
                                Text(instance.name)
                            }
                        }
                    }
                }
            }
            .modifier(PanelSubtitle(name: switchable ? app.selected?.name : nil))
    }
}

private struct PanelSubtitle: ViewModifier {
    var name: String?

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), let name {
            content.navigationSubtitle(name)
        } else {
            content
        }
        #else
        content
        #endif
    }
}

/// iPad 两栏时的卡片：点一下在右边打开，选中的那张垫浅蓝底。
private struct OpenInPlace: ViewModifier {
    var isOn: Bool
    var isSelected: Bool
    var open: () -> Void

    func body(content: Content) -> some View {
        if isOn {
            content
                .contentShape(Rectangle())
                .onTapGesture(perform: open)
                .listRowBackground(isSelected ? Palette.accentSoft : Palette.surface)
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        } else {
            content
        }
    }
}
