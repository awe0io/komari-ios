import SwiftUI
import WidgetKit
import ActivityKit
import AppIntents

@main
struct KomariWidgets: WidgetBundle {
    var body: some Widget {
        StatusWidget()
        ExecLiveActivity()
    }
}

// MARK: - 服务器状态小组件

/// 编辑小组件时选的面板。列表来自 App 写进 App Group 的快照。
struct PanelEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "面板"
    static var defaultQuery = PanelQuery()

    var id: String
    var name: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }
}

struct PanelQuery: EntityQuery {
    func entities(for identifiers: [PanelEntity.ID]) async throws -> [PanelEntity] {
        all().filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [PanelEntity] {
        all()
    }

    private func all() -> [PanelEntity] {
        SnapshotStore.panels().map { PanelEntity(id: $0.id, name: $0.name) }
    }
}

struct StatusConfiguration: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "服务器状态"
    static var description = IntentDescription("选一个面板；不选就跟着 App 里的当前面板。")

    @Parameter(title: "面板")
    var panel: PanelEntity?
}

struct StatusEntry: TimelineEntry {
    var date: Date
    var snapshot: PanelSnapshot?
    /// 编辑小组件时选的面板；还没有它的快照时，点小组件也要打开它
    var panelID: String?

    /// 按这个条目的时刻看的快照：过期了就显示“数据没有更新”。
    var current: PanelSnapshot? {
        guard var snapshot else { return nil }
        snapshot.asOf = date
        return snapshot
    }
}

struct StatusProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> StatusEntry {
        StatusEntry(date: Date(), snapshot: .preview)
    }

    func snapshot(for configuration: StatusConfiguration, in context: Context) async -> StatusEntry {
        let snapshot = SnapshotStore.load(panel: configuration.panel?.id)
        return StatusEntry(date: Date(), snapshot: context.isPreview ? (snapshot ?? .preview) : snapshot,
                           panelID: configuration.panel?.id)
    }

    func timeline(for configuration: StatusConfiguration, in context: Context) async -> Timeline<StatusEntry> {
        // 数据来自 App 写的快照；App 在前台刷新和后台刷新时都会让小组件重新读
        let now = Date()
        let snapshot = SnapshotStore.load(panel: configuration.panel?.id)
        var entries = [StatusEntry(date: now, snapshot: snapshot, panelID: configuration.panel?.id)]
        // App 一直没来得及写新快照时，到点自己换成“数据没有更新”
        if let snapshot {
            let staleAt = snapshot.updatedAt.addingTimeInterval(PanelSnapshot.staleAfter + 1)
            if staleAt > now {
                entries.append(StatusEntry(date: staleAt, snapshot: snapshot, panelID: configuration.panel?.id))
            }
        }
        return Timeline(entries: entries, policy: .after(now.addingTimeInterval(30 * 60)))
    }
}

struct StatusWidgetView: View {
    var entry: StatusEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if let snapshot = entry.current {
                switch family {
                case .systemMedium: MediumStatusView(snapshot: snapshot)
                case .systemLarge: LargeStatusView(snapshot: snapshot)
                case .accessoryCircular: CircularStatusView(snapshot: snapshot)
                case .accessoryRectangular: RectangularStatusView(snapshot: snapshot)
                case .accessoryInline:
                    Text("\(snapshot.onlineCount)/\(snapshot.servers.count) 在线 · \(snapshot.headline?.text ?? snapshot.panelName)")
                default: SmallStatusView(snapshot: snapshot)
                }
            } else {
                switch family {
                case .accessoryCircular, .accessoryRectangular, .accessoryInline:
                    Text("打开 Komari")
                default:
                    WidgetEmptyView()
                }
            }
        }
        // 点空白处打开这个面板的首页；中号、大号里点某台服务器直达它的详情
        .widgetURL(DeepLink.panel(entry.snapshot?.panelID ?? entry.panelID).url)
        .containerBackground(for: .widget) {
            Color(uiColor: .systemBackground)
        }
    }
}

struct StatusWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "status", intent: StatusConfiguration.self, provider: StatusProvider()) { entry in
            StatusWidgetView(entry: entry)
        }
        .configurationDisplayName("服务器状态")
        .description("一眼看到服务器在不在线、有没有异常。")
        .supportedFamilies([
            .systemSmall, .systemMedium, .systemLarge,
            .accessoryCircular, .accessoryRectangular, .accessoryInline,
        ])
    }
}

// MARK: - 执行命令的实时活动

struct ExecLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ExecActivityAttributes.self) { context in
            ExecLockScreenView(attributes: context.attributes, state: context.state)
                .padding(16)
                .activityBackgroundTint(Color.black.opacity(0.6))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    ExecSymbol(state: state)
                        .font(.system(size: 22, weight: .semibold))
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("\(state.finished)/\(state.total)")
                        .font(.system(size: 20, weight: .bold).monospacedDigit())
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(ExecText.title(state))
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(context.attributes.command)
                            .font(.system(size: 13, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            // 命令里常带密码、令牌：锁着屏时打码
                            .privacySensitive()
                        ProgressView(value: Double(state.finished), total: Double(max(state.total, 1)))
                            .tint(ExecText.tint(state))
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                ExecSymbol(state: state)
            } compactTrailing: {
                Text("\(state.finished)/\(state.total)")
                    .font(.system(size: 14, weight: .semibold).monospacedDigit())
                    .foregroundStyle(ExecText.tint(state))
            } minimal: {
                ExecSymbol(state: state)
            }
        }
    }
}

private enum ExecText {
    static func title(_ state: ExecActivityAttributes.ContentState) -> String {
        if !state.isDone { return "正在执行命令" }
        if state.failed > 0 { return "\(state.failed) 台执行失败" }
        if state.finished < state.total { return "\(state.total - state.finished) 台没有回应" }
        return "全部执行完成"
    }

    static func tint(_ state: ExecActivityAttributes.ContentState) -> Color {
        if !state.isDone { return Palette.accent }
        return succeeded(state) ? Palette.success : Palette.danger
    }

    static func symbol(_ state: ExecActivityAttributes.ContentState) -> String {
        if !state.isDone { return "apple.terminal" }
        return succeeded(state) ? "checkmark.circle.fill" : "exclamationmark.circle.fill"
    }

    private static func succeeded(_ state: ExecActivityAttributes.ContentState) -> Bool {
        state.failed == 0 && state.finished >= state.total
    }
}

private struct ExecSymbol: View {
    var state: ExecActivityAttributes.ContentState

    var body: some View {
        Image(systemName: ExecText.symbol(state))
            .foregroundStyle(ExecText.tint(state))
    }
}

private struct ExecLockScreenView: View {
    var attributes: ExecActivityAttributes
    var state: ExecActivityAttributes.ContentState

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            ExecSymbol(state: state)
                .font(.system(size: 28, weight: .semibold))
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(ExecText.title(state))
                        .font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Text("\(state.finished)/\(state.total) 台")
                        .font(.system(size: 15, weight: .semibold).monospacedDigit())
                }
                Text(attributes.command)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    // 命令里常带密码、令牌：锁着屏时打码
                    .privacySensitive()
                ProgressView(value: Double(state.finished), total: Double(max(state.total, 1)))
                    .tint(ExecText.tint(state))
            }
        }
        .foregroundStyle(.white)
    }
}
