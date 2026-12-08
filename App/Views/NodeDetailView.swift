import SwiftUI
import KomariKit

/// 一台服务器的详情：实时数据块 → 历史图表 → 延迟 → 运行状态 → 系统信息 → 账单。
struct NodeDetailView: View {
    let model: DashboardModel
    let uuid: String
    /// 有管理权限时右上角可以编辑这台服务器。
    var admin: AdminModel?

    @State private var history = NodeHistoryModel()
    @State private var range: HistoryRange = .hour1
    @State private var editing = false

    private static let bottomID = "bottom"
    private static let historyID = "history"
    private static let pingID = "ping"

    var body: some View {
        if let node = model.node(uuid) {
            let status = model.status(uuid)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        header(node: node, status: status)
                        realtime(node: node, status: status)
                        HistoryCard(
                            node: node,
                            history: history,
                            range: $range,
                            ranges: HistoryRange.available(preserveHours: model.settings?.recordPreserveTime)
                        )
                        .id(Self.historyID)
                        PingCard(
                            status: status,
                            history: history,
                            range: range,
                            preserveHours: model.settings?.pingRecordPreserveTime
                        )
                        .id(Self.pingID)
                        runtime(status: status)
                        system(node: node)
                        billing(node: node)
                        Color.clear.frame(height: 0).id(Self.bottomID)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 28)
                    // iPad 上不要把数据块拉得太宽
                    .frame(maxWidth: 720)
                    .frame(maxWidth: .infinity)
                }
                .task {
                    // 演示模式截图用：滚到要截的位置，再通知截图脚本
                    guard model.isDemo else { return }
                    let screen = LaunchOptions.current.screen
                    try? await Task.sleep(for: .seconds(1))
                    // 构建机慢时前几次滚动可能赶在布局完成之前被忽略；滚到同一处是幂等的，多滚几次
                    for _ in 0..<4 {
                        switch screen {
                        case .detailCharts: proxy.scrollTo(Self.historyID, anchor: .top)
                        case .detailPing: proxy.scrollTo(Self.pingID, anchor: .center)
                        case .detailBottom: proxy.scrollTo(Self.bottomID, anchor: .bottom)
                        default: break
                        }
                        try? await Task.sleep(for: .seconds(0.5))
                    }
                    LaunchOptions.signalReady()
                }
            }
            .background(Palette.background)
            .navigationTitle(node.displayName)
            .toolbar {
                if admin != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("编辑") { editing = true }
                    }
                }
            }
            .navigationDestination(isPresented: $editing) {
                if let admin {
                    ServerEditorView(admin: admin, uuid: uuid)
                }
            }
            .task(id: range) {
                await history.load(uuid: uuid, range: range, dashboard: model)
            }
            .refreshable {
                async let latest: Void = model.refresh(full: false)
                async let past: Void = history.load(uuid: uuid, range: range, dashboard: model)
                _ = await (latest, past)
            }
        } else if !model.hasLoaded {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Palette.background)
        } else {
            ContentUnavailableView {
                Label("找不到这台服务器", systemImage: "server.rack")
            } description: {
                Text("它可能已经从面板里移除了。")
            }
        }
    }

    // MARK: - 头部

    private func header(node: Node, status: NodeStatus?) -> some View {
        HStack(spacing: 8) {
            StatusCapsule(online: status?.isOnline ?? false)
            Text(headerText(node: node, status: status))
                .font(Typo.secondaryBody)
                .foregroundStyle(Palette.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 4)
        .motion(Motion.standard, value: status?.isOnline)
    }

    private func headerText(node: Node, status: NodeStatus?) -> String {
        var parts: [String] = []
        if let region = node.region, !region.isEmpty { parts.append(region) }
        if let status, status.isOnline, let uptime = status.uptime {
            parts.append("已运行 \(KomariFormat.duration(uptime))")
        } else if let time = status?.time, time.isMeaningful {
            parts.append("最后上报 \(time.formatted(.relative(presentation: .named)))")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - 实时

    @ViewBuilder
    private func realtime(node: Node, status: NodeStatus?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    MetricTile(
                        title: "CPU",
                        value: KomariFormat.percent(status?.cpu ?? 0),
                        detail: node.cpuCores.map { "\($0) 核" },
                        fraction: (status?.cpu ?? 0) / 100
                    )
                    MetricTile(
                        title: "内存",
                        value: KomariFormat.percent(fraction: status?.ramFraction ?? 0),
                        detail: usageDetail(status?.ram, status?.ramTotal ?? node.memTotal),
                        fraction: status?.ramFraction ?? 0
                    )
                }
                GridRow {
                    MetricTile(
                        title: "硬盘",
                        value: KomariFormat.percent(fraction: status?.diskFraction ?? 0),
                        detail: usageDetail(status?.disk, status?.diskTotal ?? node.diskTotal),
                        fraction: status?.diskFraction ?? 0
                    )
                    MetricTile(
                        title: "负载",
                        value: KomariFormat.load(status?.load ?? 0),
                        detail: "5 分钟 \(KomariFormat.load(status?.load5 ?? 0)) · 15 分钟 \(KomariFormat.load(status?.load15 ?? 0))",
                        fraction: loadFraction(status?.load, cores: node.cpuCores)
                    )
                }
                GridRow {
                    MetricTile(
                        title: "上传",
                        value: KomariFormat.speed(status?.netOut ?? 0),
                        detail: "累计 \(KomariFormat.bytes(status?.netTotalUp ?? 0))"
                    )
                    MetricTile(
                        title: "下载",
                        value: KomariFormat.speed(status?.netIn ?? 0),
                        detail: "累计 \(KomariFormat.bytes(status?.netTotalDown ?? 0))"
                    )
                }
            }

            if let usage = node.trafficUsage(up: status?.netTotalUp ?? 0, down: status?.netTotalDown ?? 0) {
                TrafficCard(usage: usage)
            }
        }
    }

    /// 负载按核数折算成占用比例：负载等于核数时算满。
    private func loadFraction(_ load: Double?, cores: Int?) -> Double? {
        guard let load, let cores, cores > 0 else { return nil }
        return min(load / Double(cores), 1)
    }

    private func usageDetail(_ used: Double?, _ total: Double?) -> String? {
        guard let total, total > 0 else { return nil }
        return "\(KomariFormat.bytes(used ?? 0)) / \(KomariFormat.bytes(total))"
    }

    // MARK: - 运行状态

    @ViewBuilder
    private func runtime(status: NodeStatus?) -> some View {
        if let status, status.isOnline {
            GroupCard(title: "运行状态") {
                InfoRows(items: runtimeItems(status))
            }
        }
    }

    private func runtimeItems(_ status: NodeStatus) -> [(String, String)] {
        var items: [(String, String)] = [
            ("进程", KomariFormat.count(status.process ?? 0)),
            ("TCP 连接", KomariFormat.count(status.connections ?? 0)),
            ("UDP 连接", KomariFormat.count(status.connectionsUdp ?? 0)),
        ]
        if let total = status.swapTotal, total > 0 {
            items.append(("交换", "\(KomariFormat.bytes(status.swap ?? 0)) / \(KomariFormat.bytes(total))"))
        }
        if let temp = status.temp, temp > 0 {
            items.append(("温度", String(format: "%.0f °C", temp)))
        }
        if let gpu = status.gpu, gpu > 0 {
            items.append(("GPU", KomariFormat.percent(gpu)))
        }
        return items
    }

    // MARK: - 系统

    @ViewBuilder
    private func system(node: Node) -> some View {
        let items = systemItems(node)
        if !items.isEmpty {
            GroupCard(title: "系统") {
                InfoRows(items: items)
            }
        }
    }

    private func systemItems(_ node: Node) -> [(String, String)] {
        var items: [(String, String)] = []
        func add(_ label: String, _ value: String?) {
            guard let value = value?.trimmingCharacters(in: .whitespaces), !value.isEmpty else { return }
            items.append((label, value))
        }
        add("系统", node.os)
        add("内核", node.kernelVersion)
        add("架构", node.arch)
        add("虚拟化", node.virtualization)
        if let cpu = node.cpuName {
            add("处理器", node.cpuCores.map { "\(cpu) · \($0) 核" } ?? cpu)
        }
        if let gpu = node.gpuName, gpu.lowercased() != "none" { add("显卡", gpu) }
        if let mem = node.memTotal, mem > 0 { add("内存", KomariFormat.bytes(mem)) }
        if let disk = node.diskTotal, disk > 0 { add("硬盘", KomariFormat.bytes(disk)) }
        if !node.tagList.isEmpty { add("标签", node.tagList.joined(separator: "、")) }
        return items
    }

    // MARK: - 账单

    @ViewBuilder
    private func billing(node: Node) -> some View {
        let items = billingItems(node)
        if !items.isEmpty {
            GroupCard(title: "账单") {
                InfoRows(items: items)
            }
        }
    }

    private func billingItems(_ node: Node) -> [(String, String)] {
        var items: [(String, String)] = []
        if let price = node.price {
            if price < 0 {
                items.append(("价格", "免费"))
            } else if price > 0 {
                let cycle = KomariFormat.billingCycle(days: node.billingCycle ?? 0)
                let text = KomariFormat.price(price, currency: node.currency)
                items.append(("价格", cycle == "一次性" ? text : "\(text) / \(cycle)"))
            }
        }
        if let expiry = node.expiredAt, expiry.isMeaningful, ServerDraft.isLongTerm(expiry) {
            items.append(("到期", "长期"))
        } else if let expiry = node.expiredAt, expiry.isMeaningful {
            let days = Int((expiry.timeIntervalSinceNow / 86_400).rounded(.up))
            let date = expiry.formatted(.dateTime.year().month().day())
            let remaining = days >= 0 ? "还有 \(days) 天" : "已过期 \(-days) 天"
            items.append(("到期", "\(date)（\(remaining)）"))
            if let renew = node.autoRenewal {
                items.append(("自动续费", renew ? "开" : "关"))
            }
        }
        return items
    }
}

// MARK: - 流量限额

private struct TrafficCard: View {
    var usage: TrafficUsage

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("流量限额")
                    .font(Typo.caption)
                    .foregroundStyle(Palette.secondary)
                Spacer()
                Text(usage.kindName)
                    .font(Typo.caption)
                    .foregroundStyle(Palette.secondary)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(KomariFormat.bytes(usage.used))
                    .font(Typo.tileValue)
                    .foregroundStyle(Palette.text)
                Text("/ \(KomariFormat.bytes(usage.limit))")
                    .font(Typo.secondaryStrong)
                    .foregroundStyle(Palette.secondary)
                Spacer()
                Text(KomariFormat.percent(fraction: usage.fraction))
                    .font(Typo.secondaryStrong)
                    .foregroundStyle(Palette.usage(usage.fraction))
            }
            UsageBar(fraction: usage.fraction)
                .frame(height: 6)
        }
        .padding(16)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("流量限额，\(usage.kindName)")
        .accessibilityValue("已用 \(KomariFormat.bytes(usage.used))，共 \(KomariFormat.bytes(usage.limit))，\(KomariFormat.percent(fraction: usage.fraction))")
    }
}
