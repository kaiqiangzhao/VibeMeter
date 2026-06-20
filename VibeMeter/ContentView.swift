import Charts
import SwiftUI

struct ContentView: View {
    private let launchAgentManager: LaunchAgentManager

    @State private var snapshot = AIMessageSnapshotStore.load()
    @State private var selectedRange: VibeMeterDisplayRange = .sevenDays
    @State private var isRefreshing = false
    @State private var hoveredChartPointByTitle: [String: ChartPoint] = [:]

    private let refreshTimer = Timer.publish(every: 3 * 60, on: .main, in: .common).autoconnect()

    init(launchAgentManager: LaunchAgentManager = LaunchAgentManager()) {
        self.launchAgentManager = launchAgentManager
    }

    private var displayedSnapshot: AIMessageSnapshot {
        snapshot.recentWindow(dayCount: selectedRange.dayCount)
    }

    var body: some View {
        ZStack {
            LinearTheme.canvas.ignoresSafeArea()

            GeometryReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 30) {
                        topBar
                        todaySection
                        usageTrendSection
                    }
                    .padding(28)
                    .frame(width: min(proxy.size.width, 1240), alignment: .topLeading)
                    .frame(maxWidth: .infinity, alignment: .top)
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            refresh()
            enableBackgroundRefresh()
        }
        .onReceive(refreshTimer) { _ in
            refresh()
        }
    }

    private var topBar: some View {
        ViewThatFits(in: .horizontal) {
            horizontalTopBar
            compactTopBar
        }
    }

    private var horizontalTopBar: some View {
        HStack(spacing: 18) {
            brandLockup
            Spacer(minLength: 18)
            refreshButton
        }
    }

    private var compactTopBar: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                brandLockup
                Spacer(minLength: 12)
                refreshButton
            }
        }
    }

    private var brandLockup: some View {
        HStack(spacing: 10) {
            Image("ProductLogo")
                .resizable()
                .scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 8))
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 2) {
                Text(AppText.appName)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(LinearTheme.ink)
                    .lineLimit(1)
                Text(AppText.updated(relativeUpdatedAt))
                    .font(.caption)
                    .foregroundStyle(LinearTheme.inkSubtle)
                    .lineLimit(1)
            }
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    private var refreshButton: some View {
        Button {
            refresh()
        } label: {
            Label(isRefreshing ? AppText.refreshing : AppText.refresh, systemImage: "arrow.clockwise")
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .buttonStyle(LinearPrimaryButtonStyle())
        .disabled(isRefreshing)
        .opacity(isRefreshing ? 0.68 : 1)
    }

    private var todaySection: some View {
        VStack(alignment: .leading, spacing: 14) {
            DashboardSectionTitle(title: AppText.today, badge: todayBadgeText)
            todayMetrics
        }
    }

    private var todayMetrics: some View {
        responsiveMetricGrid {
            MetricTile(title: AppText.messages, value: (snapshot.today?.total ?? 0).formatted(.number))
            MetricTile(title: AppText.tokens, value: formatTokenCount(snapshot.today?.combinedTokenTotal ?? 0))
            MetricTile(title: AppText.tokensPerMsg, value: formatTokenAxisCount(todayTokenPerMessage))
            SourcePairTile(
                codexMessages: (snapshot.today?.codex ?? 0).formatted(.number),
                codexTokens: formatTokenCount(snapshot.today?.codexTokenTotal ?? 0),
                claudeMessages: (snapshot.today?.claudeCode ?? 0).formatted(.number),
                claudeTokens: formatTokenCount(snapshot.today?.claudeCodeTokenTotal ?? 0)
            )
        }
    }

    private var usageTrendSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            trendHeader
            rangeOverviewPanel
            chartsPanel
            dailyGrid
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var trendHeader: some View {
        HStack(alignment: .center, spacing: 16) {
            DashboardSectionTitle(title: AppText.trend, badge: rangeDateLabel)
                .layoutPriority(1)
            Spacer(minLength: 16)
            rangePicker
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var rangeOverviewPanel: some View {
        responsiveMetricGrid {
            MetricTile(
                title: AppText.dayMessages(selectedRange.dayCount),
                value: displayedSnapshot.total.formatted(.number)
            )
            MetricTile(
                title: AppText.dayTokens(selectedRange.dayCount),
                value: formatTokenCount(displayedSnapshot.tokenTotal)
            )
            MetricTile(
                title: AppText.dayTokensPerMsg(selectedRange.dayCount),
                value: formatTokenAxisCount(tokenPerMessageAverage)
            )
            SourcePairTile(
                codexMessages: displayedSnapshot.codexTotal.formatted(.number),
                codexTokens: formatTokenCount(displayedSnapshot.codexTokenTotal),
                claudeMessages: displayedSnapshot.claudeTotal.formatted(.number),
                claudeTokens: formatTokenCount(displayedSnapshot.claudeTokenTotal)
            )
        }
    }

    private func responsiveMetricGrid<Content: View>(
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        let spacing: CGFloat = 14
        let wideColumnMinimum: CGFloat = 220
        let compactColumnMinimum: CGFloat = 200

        return ViewThatFits(in: .horizontal) {
            LazyVGrid(columns: fixedMetricColumns(count: 4, minimum: wideColumnMinimum), spacing: spacing) {
                content()
            }
            .frame(minWidth: minimumGridWidth(columns: 4, minimum: wideColumnMinimum, spacing: spacing))

            LazyVGrid(columns: fixedMetricColumns(count: 2, minimum: compactColumnMinimum), spacing: spacing) {
                content()
            }
            .frame(minWidth: minimumGridWidth(columns: 2, minimum: compactColumnMinimum, spacing: spacing))
        }
    }

    private func fixedMetricColumns(count: Int, minimum: CGFloat) -> [GridItem] {
        Array(
            repeating: GridItem(.flexible(minimum: minimum), spacing: 14),
            count: count
        )
    }

    private func minimumGridWidth(columns: Int, minimum: CGFloat, spacing: CGFloat) -> CGFloat {
        (minimum * CGFloat(columns)) + (spacing * CGFloat(columns - 1))
    }

    private var rangePicker: some View {
        Picker(AppText.rangePicker, selection: $selectedRange) {
            ForEach(VibeMeterDisplayRange.allCases) { range in
                Text(range.pickerTitle).tag(range)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize(horizontal: true, vertical: false)
        .tint(LinearTheme.primary)
    }

    private var chartsPanel: some View {
        LazyVGrid(columns: [
            GridItem(.adaptive(minimum: 560), spacing: 14)
        ], spacing: 14) {
            chartCard(
                title: AppText.messages,
                valueLabel: AppText.totalValue(displayedSnapshot.total.formatted(.number)),
                values: displayedSnapshot.days.map { day in
                    ChartPoint(day: day, value: Double(day.total))
                },
                formatAxis: { formatWholeNumberAxis($0) }
            )

            chartCard(
                title: AppText.tokens,
                valueLabel: formatTokenCount(displayedSnapshot.tokenTotal),
                values: displayedSnapshot.days.map { day in
                    ChartPoint(day: day, value: Double(day.combinedTokenTotal))
                },
                formatAxis: { formatTokenAxisCount($0) }
            )

            chartCard(
                title: AppText.tokensPerMsg,
                valueLabel: formatTokenAxisCount(tokenPerMessageAverage),
                values: displayedSnapshot.days.map { day in
                    ChartPoint(day: day, value: tokenPerMessage(for: day))
                },
                formatAxis: { formatTokenAxisCount($0) }
            )
        }
    }

    private var dailyGrid: some View {
        LazyVGrid(columns: [
            GridItem(.adaptive(minimum: 560), spacing: 14)
        ], spacing: 14) {
            dailyTable(
                title: AppText.dailyMessages(),
                rows: displayedSnapshot.days.map { day in
                    DailyTableRow(
                        date: shortDate(day.date),
                        codex: day.codex.formatted(.number),
                        claude: day.claudeCode.formatted(.number),
                        total: day.total.formatted(.number)
                    )
                }
            )

            dailyTable(
                title: AppText.dailyTokens(),
                rows: displayedSnapshot.days.map { day in
                    DailyTableRow(
                        date: shortDate(day.date),
                        codex: formatTokenCount(day.codexTokenTotal),
                        claude: formatTokenCount(day.claudeCodeTokenTotal),
                        total: formatTokenCount(day.combinedTokenTotal)
                    )
                }
            )
        }
    }

    private func chartCard(
        title: String,
        valueLabel: String,
        values: [ChartPoint],
        formatAxis: @escaping (Double) -> String
    ) -> some View {
        LinearPanel(cornerRadius: 12, padding: 0) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(LinearTheme.ink)
                    Spacer()
                    Text(valueLabel)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(LinearTheme.inkSubtle)
                }

                if values.isEmpty {
                    Text(AppText.noData)
                        .font(.callout)
                        .foregroundStyle(LinearTheme.inkSubtle)
                        .frame(height: 172)
                        .frame(maxWidth: .infinity)
                } else {
                    Chart {
                        ForEach(values) { point in
                            if let date = chartDate(from: point.day.date) {
                                LineMark(
                                    x: .value("Date", date),
                                    y: .value(title, point.value)
                                )
                                .interpolationMethod(.catmullRom)
                                .foregroundStyle(LinearTheme.primary)

                                PointMark(
                                    x: .value("Date", date),
                                    y: .value(title, point.value)
                                )
                                .symbolSize(18)
                                .foregroundStyle(LinearTheme.primaryHover)
                            }
                        }

                    }
                    .chartYScale(domain: yScaleDomain(for: values.map(\.value)))
                    .chartXScale(domain: chartXScaleDomain(for: values))
                    .chartXAxis {
                        AxisMarks(values: visibleXAxisDates(for: values)) { value in
                            AxisGridLine().foregroundStyle(LinearTheme.hairline.opacity(0.6))
                            AxisTick().foregroundStyle(LinearTheme.hairlineStrong.opacity(0.7))
                            if let date = value.as(Date.self) {
                                AxisValueLabel {
                                    Text(shortChartDate(date))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(LinearTheme.inkTertiary)
                                }
                            }
                        }
                    }
                    .chartYAxis {
                        AxisMarks(position: .leading) { value in
                            AxisGridLine().foregroundStyle(LinearTheme.hairline.opacity(0.6))
                            AxisTick().foregroundStyle(LinearTheme.hairlineStrong)
                            if let raw = axisDoubleValue(value) {
                                AxisValueLabel(formatAxis(raw))
                                    .foregroundStyle(LinearTheme.inkTertiary)
                            }
                        }
                    }
                    .chartOverlay { proxy in
                        GeometryReader { geometry in
                            chartHoverOverlay(
                                title: title,
                                values: values,
                                formatAxis: formatAxis,
                                proxy: proxy,
                                geometry: geometry
                            )
                        }
                    }
                    .frame(height: 172)
                }
            }
            .padding(18)
        }
    }

    private func dailyTable(title: String, rows: [DailyTableRow]) -> some View {
        LinearPanel(cornerRadius: 12, padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                SectionHeader(title: title, subtitle: AppText.dayDetail(selectedRange.dayCount))
                    .padding(18)

                LinearDivider()

                tableRow(date: AppText.date, codex: "Codex", claude: "Claude", total: AppText.total, isHeader: true)
                LinearDivider()

                ForEach(rows) { row in
                    tableRow(
                        date: row.date,
                        codex: row.codex,
                        claude: row.claude,
                        total: row.total,
                        isHeader: false
                    )
                    LinearDivider()
                }
            }
        }
    }

    private func tableRow(date: String, codex: String, claude: String, total: String, isHeader: Bool) -> some View {
        HStack(spacing: 12) {
            Text(date)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(codex)
                .frame(width: 74, alignment: .trailing)
            Text(claude)
                .frame(width: 74, alignment: .trailing)
            Text(total)
                .frame(width: 74, alignment: .trailing)
                .foregroundStyle(isHeader ? LinearTheme.inkSubtle : LinearTheme.ink)
        }
        .font(isHeader ? .caption.weight(.medium) : .system(size: 13, weight: .regular, design: .monospaced))
        .foregroundStyle(isHeader ? LinearTheme.inkSubtle : LinearTheme.inkMuted)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }

    private func refresh() {
        guard !isRefreshing else {
            return
        }
        isRefreshing = true

        DispatchQueue.global(qos: .utility).async {
            do {
                let newSnapshot = try AIMessageSnapshotRefresher.refresh()
                DispatchQueue.main.async {
                    snapshot = newSnapshot
                    isRefreshing = false
                }
            } catch {
                DispatchQueue.main.async {
                    print("[VibeMeter] Refresh failed: \(error.localizedDescription)")
                    isRefreshing = false
                }
            }
        }
    }

    private func enableBackgroundRefresh() {
        DispatchQueue.global(qos: .utility).async {
            do {
                try launchAgentManager.setEnabled(true)
            } catch {
                print("[VibeMeter] Background refresh setup failed: \(error.localizedDescription)")
            }
        }
    }

    private var relativeUpdatedAt: String {
        guard snapshot.updatedAt != Date.distantPast else {
            return AppText.never
        }
        return snapshot.updatedAt.formatted(date: .omitted, time: .shortened)
    }

    private var todayBadgeText: String? {
        guard let today = snapshot.today else {
            return nil
        }
        return monthDay(today.date)
    }

    private var rangeDateLabel: String? {
        guard
            let firstDay = displayedSnapshot.days.first,
            let lastDay = displayedSnapshot.days.last,
            let firstDate = chartDate(from: firstDay.date),
            let lastDate = chartDate(from: lastDay.date)
        else {
            return nil
        }

        let firstLabel = Self.monthDayDateFormatter.string(from: firstDate)
        let lastLabel = Self.monthDayDateFormatter.string(from: lastDate)
        let yearLabel = Self.yearDateFormatter.string(from: lastDate)

        if firstDay.date == lastDay.date {
            return "\(lastLabel), \(yearLabel)"
        }
        return "\(firstLabel) - \(lastLabel), \(yearLabel)"
    }

    private var tokenPerMessageAverage: Double {
        guard displayedSnapshot.total > 0 else {
            return 0
        }
        return Double(displayedSnapshot.tokenTotal) / Double(displayedSnapshot.total)
    }

    private var todayTokenPerMessage: Double {
        guard let today = snapshot.today, today.total > 0 else {
            return 0
        }
        return Double(today.combinedTokenTotal) / Double(today.total)
    }

    private func shortDate(_ value: String) -> String {
        let parts = value.split(separator: "-")
        guard parts.count == 3 else {
            return value
        }
        return "\(parts[1])-\(parts[2])"
    }

    private func xAxisDayStride(for pointCount: Int) -> Int {
        switch pointCount {
        case 0...7:
            return 1
        case 8...14:
            return 2
        default:
            return 4
        }
    }

    private func visibleXAxisDates(for values: [ChartPoint]) -> [Date] {
        let dates = values.compactMap { chartDate(from: $0.day.date) }
        let step = xAxisDayStride(for: dates.count)
        return dates.enumerated().compactMap { index, date in
            index.isMultiple(of: step) ? date : nil
        }
    }

    private func chartDate(from value: String) -> Date? {
        Self.chartDateFormatter.date(from: value)
    }

    private func shortChartDate(_ date: Date) -> String {
        Self.shortChartDateFormatter.string(from: date)
    }

    private func monthDay(_ value: String) -> String {
        guard let date = chartDate(from: value) else {
            return value
        }
        return Self.monthDayDateFormatter.string(from: date)
    }

    private func chartXScaleDomain(for values: [ChartPoint]) -> ClosedRange<Date> {
        let dates = values.compactMap { chartDate(from: $0.day.date) }
        guard let first = dates.first, let last = dates.last else {
            let now = Date()
            return now...now.addingTimeInterval(1)
        }

        let halfDay: TimeInterval = 12 * 60 * 60
        return first.addingTimeInterval(-halfDay)...last.addingTimeInterval(halfDay)
    }

    private func chartHoverOverlay(
        title: String,
        values: [ChartPoint],
        formatAxis: @escaping (Double) -> String,
        proxy: ChartProxy,
        geometry: GeometryProxy
    ) -> some View {
        ZStack(alignment: .topLeading) {
            if let hoveredPoint = hoveredChartPointByTitle[title],
               let hoveredDate = chartDate(from: hoveredPoint.day.date),
               let plotFrame = proxy.plotFrame,
               let xPosition = proxy.position(forX: hoveredDate),
               let yPosition = proxy.position(forY: hoveredPoint.value) {
                let plotRect = geometry[plotFrame]
                let x = plotRect.origin.x + xPosition
                let y = plotRect.origin.y + yPosition

                Path { path in
                    path.move(to: CGPoint(x: x, y: plotRect.minY))
                    path.addLine(to: CGPoint(x: x, y: plotRect.maxY))
                }
                .stroke(LinearTheme.hairlineStrong, style: StrokeStyle(lineWidth: 1, dash: [4, 4]))

                Circle()
                    .fill(LinearTheme.primaryHover)
                    .frame(width: 8, height: 8)
                    .position(x: x, y: y)

                ChartHoverLabel(
                    date: shortDate(hoveredPoint.day.date),
                    value: formatAxis(hoveredPoint.value)
                )
                .position(
                    x: min(max(x, plotRect.minX + 46), plotRect.maxX - 46),
                    y: max(plotRect.minY + 24, y - 34)
                )
            }

            Rectangle()
                .fill(.clear)
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let location):
                        updateHoveredChartPoint(
                            for: title,
                            values: values,
                            location: location,
                            proxy: proxy,
                            geometry: geometry
                        )
                    case .ended:
                        hoveredChartPointByTitle[title] = nil
                    }
                }
        }
    }

    private func updateHoveredChartPoint(
        for title: String,
        values: [ChartPoint],
        location: CGPoint,
        proxy: ChartProxy,
        geometry: GeometryProxy
    ) {
        guard let plotFrame = proxy.plotFrame else {
            hoveredChartPointByTitle[title] = nil
            return
        }

        let plotRect = geometry[plotFrame]
        guard plotRect.contains(location) else {
            hoveredChartPointByTitle[title] = nil
            return
        }

        let relativeX = location.x - plotRect.origin.x
        guard let hoveredDate = proxy.value(atX: relativeX, as: Date.self),
              let nearestPoint = nearestChartPoint(to: hoveredDate, in: values) else {
            hoveredChartPointByTitle[title] = nil
            return
        }

        hoveredChartPointByTitle[title] = nearestPoint
    }

    private func nearestChartPoint(to date: Date, in values: [ChartPoint]) -> ChartPoint? {
        values.min { first, second in
            guard let firstDate = chartDate(from: first.day.date),
                  let secondDate = chartDate(from: second.day.date) else {
                return false
            }
            return abs(firstDate.timeIntervalSince(date)) < abs(secondDate.timeIntervalSince(date))
        }
    }

    private func yScaleDomain(for values: [Double]) -> ClosedRange<Double> {
        let maximum = values.max() ?? 1
        return 0...max(maximum, 1)
    }

    private func tokenPerMessage(for day: DailyMessageCount) -> Double {
        guard day.total > 0 else {
            return 0
        }
        return Double(day.combinedTokenTotal) / Double(day.total)
    }

    private func formatTokenCount(_ value: Int) -> String {
        if value >= 1_000_000 {
            return String(format: "%.1fM", Double(value) / 1_000_000)
        }
        if value >= 1_000 {
            return String(format: "%.1fK", Double(value) / 1_000)
        }
        return "\(value)"
    }

    private func formatWholeNumberAxis(_ value: Double) -> String {
        let rounded = Int(value.rounded())
        if rounded >= 1_000 {
            return "\(Int((Double(rounded) / 1_000).rounded()))K"
        }
        return "\(rounded)"
    }

    private func formatTokenAxisCount(_ value: Double) -> String {
        let rounded = Int(value.rounded())
        if rounded >= 1_000_000_000 {
            return String(format: "%.1fB", Double(rounded) / 1_000_000_000)
        }
        if rounded >= 1_000_000 {
            return "\(Int((Double(rounded) / 1_000_000).rounded()))M"
        }
        if rounded >= 1_000 {
            return "\(Int((Double(rounded) / 1_000).rounded()))K"
        }
        return "\(rounded)"
    }

    private func axisDoubleValue(_ value: AxisValue) -> Double? {
        if let doubleValue = value.as(Double.self) {
            return doubleValue
        }
        if let intValue = value.as(Int.self) {
            return Double(intValue)
        }
        return nil
    }
}

private extension ContentView {
    static let chartDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static let shortChartDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "M/d"
        return formatter
    }()

    static let monthDayDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "M/d"
        return formatter
    }()

    static let yearDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy"
        return formatter
    }()
}

private enum LinearTheme {
    static let canvas = Color(hex: 0x010102)
    static let surface1 = Color(hex: 0x0B0C10)
    static let surface2 = Color(hex: 0x111318)
    static let surface3 = Color(hex: 0x171A21)
    static let hairline = Color(hex: 0x23252A)
    static let hairlineStrong = Color(hex: 0x343844)
    static let primary = Color(hex: 0x5E6AD2)
    static let primaryHover = Color(hex: 0x828FFF)
    static let ink = Color(hex: 0xF7F8F8)
    static let inkMuted = Color(hex: 0xD0D6E0)
    static let inkSubtle = Color(hex: 0x8A8F98)
    static let inkTertiary = Color(hex: 0x62666D)
}

private struct LinearPanel<Content: View>: View {
    let cornerRadius: CGFloat
    let padding: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(padding)
            .background(LinearTheme.surface1, in: RoundedRectangle(cornerRadius: cornerRadius))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius)
                    .stroke(LinearTheme.hairline, lineWidth: 1)
            }
    }
}

private struct LinearDivider: View {
    var body: some View {
        Rectangle()
            .fill(LinearTheme.hairline)
            .frame(height: 1)
    }
}

private struct SectionHeader: View {
    let title: String
    let subtitle: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(LinearTheme.ink)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(LinearTheme.inkSubtle)
            }
            Spacer()
        }
    }
}

private struct DashboardSectionTitle: View {
    let title: String
    let badge: String?

    var body: some View {
        HStack(spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(LinearTheme.inkSubtle)

            if let badge {
                Text(badge)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(LinearTheme.inkMuted)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(LinearTheme.surface2, in: Capsule())
                    .overlay {
                        Capsule().stroke(LinearTheme.hairline)
                    }
            }
        }
    }
}

private struct MetricTile: View {
    private let cardCornerRadius: CGFloat = 10

    let title: String
    let value: String
    let subtitle: String?
    let accent: Color?

    init(title: String, value: String, subtitle: String? = nil, accent: Color? = nil) {
        self.title = title
        self.value = value
        self.subtitle = subtitle
        self.accent = accent
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                if let accent {
                    Circle()
                        .fill(accent)
                        .frame(width: 6, height: 6)
                }

                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(LinearTheme.inkSubtle)
                    .lineLimit(1)
            }

            Text(value)
                .font(.system(size: 36, weight: .semibold, design: .rounded))
                .foregroundStyle(LinearTheme.ink)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.56)

            if let subtitle {
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(LinearTheme.inkSubtle)
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 84, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(LinearTheme.surface2, in: RoundedRectangle(cornerRadius: cardCornerRadius))
        .overlay {
            RoundedRectangle(cornerRadius: cardCornerRadius)
                .stroke(LinearTheme.hairline, lineWidth: 1)
        }
    }
}

private struct SourcePairTile: View {
    private let cardCornerRadius: CGFloat = 10
    private let sourceNameColumnWidth: CGFloat = 48
    private let sourceMessageColumnWidth: CGFloat = 24
    private let sourceSeparatorColumnWidth: CGFloat = 6

    let codexMessages: String
    let codexTokens: String
    let claudeMessages: String
    let claudeTokens: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(AppText.agents)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(LinearTheme.inkSubtle)
                .lineLimit(1)

            VStack(alignment: .leading, spacing: 2) {
                sourceRow(title: "Codex", messages: codexMessages, tokens: codexTokens)
                sourceRow(title: "Claude", messages: claudeMessages, tokens: claudeTokens)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 84, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(LinearTheme.surface2, in: RoundedRectangle(cornerRadius: cardCornerRadius))
        .overlay {
            RoundedRectangle(cornerRadius: cardCornerRadius)
                .stroke(LinearTheme.hairline, lineWidth: 1)
        }
    }

    private func sourceRow(title: String, messages: String, tokens: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(LinearTheme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .frame(width: sourceNameColumnWidth, alignment: .leading)

            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(messages)
                    .monospacedDigit()
                    .frame(width: sourceMessageColumnWidth, alignment: .trailing)

                Text("|")
                    .frame(width: sourceSeparatorColumnWidth, alignment: .center)

                Text(tokens)
                    .monospacedDigit()
            }
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .foregroundStyle(LinearTheme.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.68)

            Spacer(minLength: 0)
        }
    }
}

private struct ChartHoverLabel: View {
    let date: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(date)
                .font(.caption2)
                .foregroundStyle(LinearTheme.inkSubtle)
            Text(value)
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(LinearTheme.ink)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(LinearTheme.surface2, in: RoundedRectangle(cornerRadius: 7))
        .overlay {
            RoundedRectangle(cornerRadius: 7)
                .stroke(LinearTheme.hairlineStrong)
        }
    }
}

private struct LinearPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(
                configuration.isPressed ? LinearTheme.primary.opacity(0.82) : LinearTheme.primary,
                in: RoundedRectangle(cornerRadius: 8)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .stroke(LinearTheme.primaryHover.opacity(configuration.isPressed ? 0.45 : 0.25))
            }
    }
}

private struct ChartPoint: Identifiable {
    let day: DailyMessageCount
    let value: Double

    var id: String {
        "\(day.id)-\(value)"
    }
}

private struct DailyTableRow: Identifiable {
    let date: String
    let codex: String
    let claude: String
    let total: String

    var id: String {
        "\(date)-\(codex)-\(claude)-\(total)"
    }
}

private extension Color {
    init(hex: Int) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0
        )
    }
}
