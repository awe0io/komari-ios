import SwiftUI
import Charts
import KomariKit

// MARK: - 历史负载

struct HistoryCard: View {
    let node: Node
    let history: NodeHistoryModel
    @Binding var range: HistoryRange
    let ranges: [HistoryRange]

    @State private var metric: LoadMetric = .cpu

    var body: some View {
        // 小结（平均、最高）用全部的点算；画图的点抽稀，但留着峰值
        let all = metric.points(from: history.records, node: node)
        let points = thinPreservingPeaks(all, limit: 360)
        GroupCard(title: "历史") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    MenuCapsule(
                        selection: $metric,
                        options: LoadMetric.allCases,
                        accessibilityTitle: "指标",
                        title: { $0.title }
                    ) {
                        Text(metric.title)
                    }
                    Spacer()
                    MenuCapsule(
                        selection: $range,
                        options: ranges,
                        accessibilityTitle: "时间范围",
                        title: { $0.title }
                    ) {
                        Text(range.title)
                    }
                }

                ZStack {
                    if points.isEmpty {
                        ChartPlaceholder(isLoading: history.isLoading, error: history.error, emptyText: "这段时间没有记录")
                    } else {
                        TimeSeriesChart(
                            points: points,
                            seriesNames: metric.seriesNames,
                            showsDate: range.showsDate,
                            upperBound: metric.isPercentage ? 100 : nil,
                            format: metric.format,
                            axisLabel: metric.axisLabel
                        )
                        .opacity(history.isLoading && history.loadedRange != range ? 0.4 : 1)
                    }
                }
                .frame(height: 180)
                // 切换时间范围：旧图先变淡，新数据到了再淡入
                .motion(Motion.standard, value: history.isLoading)
                .motion(Motion.standard, value: points.isEmpty)

                if let summary = summaryText(all) {
                    Text(summary)
                        .font(Typo.caption.monospacedDigit())
                        .foregroundStyle(Palette.secondary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 14)
        }
    }

    private func summaryText(_ points: [ChartPoint]) -> String? {
        let parts = metric.seriesNames.compactMap { name -> String? in
            guard let summary = SeriesSummary(points.filter { $0.series == name }.map(\.value)) else { return nil }
            let prefix = metric.seriesNames.count > 1 ? "\(name) " : ""
            return "\(prefix)平均 \(metric.format(summary.average)) · 最高 \(metric.format(summary.maximum))"
        }
        return parts.isEmpty ? nil : parts.joined(separator: "    ")
    }
}

// MARK: - 延迟

struct PingCard: View {
    let status: NodeStatus?
    let history: NodeHistoryModel
    let range: HistoryRange
    let preserveHours: Int?

    @State private var selectedTask: Int?

    var body: some View {
        let tasks = self.tasks
        if !tasks.isEmpty {
            let taskID = selectedTask.flatMap { id in tasks.contains { $0.id == id } ? id : nil } ?? tasks[0].id
            let points = thinPreservingPeaks(history.ping?.points(taskID: taskID) ?? [], limit: 360)
            GroupCard(title: "延迟", footer: footer) {
                VStack(alignment: .leading, spacing: 8) {
                    MenuCapsule(
                        selection: Binding(get: { taskID }, set: { selectedTask = $0 }),
                        options: tasks.map(\.id),
                        accessibilityTitle: "监测点",
                        title: { id in tasks.first { $0.id == id }?.displayName ?? "任务 \(id)" }
                    ) {
                        Text(tasks.first { $0.id == taskID }?.displayName ?? "")
                    }

                    ZStack {
                        if points.isEmpty {
                            ChartPlaceholder(isLoading: history.isLoading, error: history.pingError, emptyText: "这段时间没有延迟记录")
                        } else {
                            TimeSeriesChart(
                                points: points,
                                seriesNames: ["延迟"],
                                showsDate: pingHours > 24,
                                upperBound: nil,
                                format: KomariFormat.latency,
                                axisLabel: { "\(KomariFormat.clampedInt($0.rounded()))" }
                            )
                        }
                    }
                    .frame(height: 150)
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 12)

                RowSeparator()

                ForEach(Array(tasks.enumerated()), id: \.element.id) { index, task in
                    PingRow(
                        task: task,
                        latest: status?.ping?[String(task.id)]?.latest,
                        loss: history.ping?.lossRate(taskID: task.id) ?? status?.ping?[String(task.id)]?.loss,
                        showsSeparator: index < tasks.count - 1
                    )
                }
            }
        }
    }

    private var pingHours: Int {
        min(range.hours, preserveHours ?? range.hours)
    }

    private var footer: String? {
        guard pingHours < range.hours else { return nil }
        return "面板只保留最近 \(pingHours) 小时的延迟记录。"
    }

    /// 优先用历史接口返回的任务；还没加载出来时用实时状态里的。
    private var tasks: [PingTask] {
        if let tasks = history.ping?.tasks, !tasks.isEmpty { return tasks }
        guard let ping = status?.ping else { return [] }
        return ping.compactMap { key, summary in
            guard let id = Int(key) else { return nil }
            return PingTask(id: id, name: summary.name, avg: summary.avg, loss: summary.loss)
        }
        .sorted { $0.id < $1.id }
    }
}

private struct PingRow: View {
    var task: PingTask
    var latest: Double?
    var loss: Double?
    var showsSeparator: Bool

    /// 丢包 5% 起蓝色提醒，20% 起红色：大半丢包已经是线路出问题了
    private var lossColor: Color {
        switch loss ?? 0 {
        case 20...: return Palette.dangerText
        case 5...: return Palette.warningText
        default: return Palette.secondary
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(task.displayName)
                    .font(Typo.body)
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(latest.map(KomariFormat.latency) ?? "–")
                        .font(Typo.body.monospacedDigit())
                        .foregroundStyle(Palette.text)
                    Text(detail)
                        .font(Typo.caption.monospacedDigit())
                        .foregroundStyle(lossColor)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 9)
            .frame(minHeight: 53)
            if showsSeparator { RowSeparator() }
        }
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        var parts: [String] = []
        if let avg = task.avg { parts.append("平均 \(KomariFormat.latency(avg))") }
        parts.append("丢包 \(loss.map { String(format: "%.1f%%", $0) } ?? "–")")
        return parts.joined(separator: " · ")
    }
}

// MARK: - 通用折线图

/// 一到两条折线。单条时下方加一层淡淡的面积；两条时第二条用 50% 的强调色。
/// 按住图表拖动可以看某个时刻的数值。
struct TimeSeriesChart: View {
    var points: [ChartPoint]
    var seriesNames: [String]
    var showsDate: Bool
    /// 百分比这类有上限的指标传上限；其他按数据自动放大。
    var upperBound: Double?
    var format: (Double) -> String
    var axisLabel: (Double) -> String

    @State private var selection: Date?

    var body: some View {
        let isolated = isolatedSegments
        Chart {
            // 同一秒可能有两条记录，不拿时间当 ID
            ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                if seriesNames.count == 1 {
                    AreaMark(
                        x: .value("时间", point.time),
                        yStart: .value("起点", 0),
                        yEnd: .value("数值", point.value),
                        series: .value("段", point.segment)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Palette.accent.opacity(0.28), Palette.accent.opacity(0)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .interpolationMethod(.monotone)
                    .accessibilityHidden(true)
                }
                // 每段单独一条线：延迟图在连续丢包的地方断开，不把两头连起来
                LineMark(
                    x: .value("时间", point.time),
                    y: .value("数值", point.value),
                    series: .value("系列", "\(point.series)#\(point.segment)")
                )
                .foregroundStyle(by: .value("系列", point.series))
                .interpolationMethod(.monotone)
                .lineStyle(StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                .accessibilityLabel("\(point.series)，\(timeText(point.time))")
                .accessibilityValue(format(point.value))
                // 只有一个点的段画不出线（前后都丢包），画成一个小圆点，不然整段看着像没数据
                if isolated.contains("\(point.series)#\(point.segment)") {
                    PointMark(
                        x: .value("时间", point.time),
                        y: .value("数值", point.value)
                    )
                    .foregroundStyle(by: .value("系列", point.series))
                    .symbolSize(12)
                    .accessibilityHidden(true)
                }
            }

            if let time = selectedTime {
                RuleMark(x: .value("时间", time))
                    .foregroundStyle(Palette.tertiary.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .annotation(
                        position: .top,
                        spacing: 4,
                        overflowResolution: .init(x: .fit(to: .chart), y: .disabled)
                    ) {
                        tooltip(at: time)
                    }
            }
        }
        .chartForegroundStyleScale(domain: seriesNames, range: seriesColors)
        .chartLegend(seriesNames.count > 1 ? .visible : .hidden)
        .chartLegend(position: .top, alignment: .trailing, spacing: 6)
        .chartYScale(domain: 0...yUpper)
        .chartXSelection(value: $selection)
        // 在图表里横着拖是看数值，不是返回；从屏幕左边缘起手照常返回
        .guardsBackSwipe()
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    .foregroundStyle(Palette.separator)
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        // 固定最小宽度，上下两张图的绘图区左边对齐
                        Text(axisLabel(number))
                            .font(Typo.axis)
                            .foregroundStyle(Palette.tertiary)
                            .frame(minWidth: 30, alignment: .trailing)
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                AxisValueLabel {
                    if let date = value.as(Date.self) {
                        Text(axisTime(date))
                            .font(Typo.axis)
                            .foregroundStyle(Palette.tertiary)
                    }
                }
            }
        }
    }

    /// 只有一个点的段（“系列#段号”）。
    private var isolatedSegments: Set<String> {
        var counts: [String: Int] = [:]
        for point in points { counts["\(point.series)#\(point.segment)", default: 0] += 1 }
        return Set(counts.filter { $0.value == 1 }.keys)
    }

    private var seriesColors: [Color] {
        let steps: [Double] = [1, 0.5, 0.28]
        return seriesNames.indices.map { Palette.accent.opacity(steps[min($0, steps.count - 1)]) }
    }

    /// 纵轴上限。NaN、无穷大不算；离谱的大数乘出无穷大时退回最大有限值，0...上限才是合法区间。
    private var yUpper: Double {
        let maximum = points.map(\.value).filter(\.isFinite).max() ?? 0
        let upper: Double
        if let upperBound {
            upper = min(upperBound, max(10, maximum * 1.25))
        } else {
            upper = max(maximum * 1.2, 1)
        }
        return upper.isFinite ? upper : .greatestFiniteMagnitude
    }

    /// 选中的时刻吸附到最近的数据点。
    private var selectedTime: Date? {
        guard let selection else { return nil }
        return points.min {
            abs($0.time.timeIntervalSince(selection)) < abs($1.time.timeIntervalSince(selection))
        }?.time
    }

    private func tooltip(at time: Date) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(timeText(time))
                .font(Typo.small)
                .foregroundStyle(Palette.secondary)
            ForEach(Array(points.filter { $0.time == time }.enumerated()), id: \.offset) { _, point in
                Text(seriesNames.count > 1 ? "\(point.series) \(format(point.value))" : format(point.value))
                    .font(Typo.captionStrong)
                    .foregroundStyle(Palette.text)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Palette.surfaceElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Palette.separator, lineWidth: 1)
        )
    }

    private func timeText(_ date: Date) -> String {
        showsDate
            ? date.formatted(.dateTime.month().day().hour().minute())
            : date.formatted(.dateTime.hour().minute())
    }

    private func axisTime(_ date: Date) -> String {
        showsDate
            ? date.formatted(.dateTime.month(.defaultDigits).day())
            : date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
    }
}

/// 图表还没有数据时：加载中转圈，出错说明原因，空的时候一句话。
struct ChartPlaceholder: View {
    var isLoading: Bool
    var error: KomariError?
    var emptyText: String

    var body: some View {
        Group {
            if isLoading {
                ProgressView()
            } else if let error {
                Label(error.localizedDescription, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Palette.dangerText)
            } else {
                Text(emptyText)
                    .foregroundStyle(Palette.secondary)
            }
        }
        .font(Typo.caption)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
