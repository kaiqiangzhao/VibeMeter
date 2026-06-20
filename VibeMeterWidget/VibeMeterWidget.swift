import SwiftUI
import WidgetKit

struct AIMessageEntry: TimelineEntry {
    let date: Date
    let snapshot: AIMessageSnapshot
}

struct AIMessageProvider: TimelineProvider {
    func placeholder(in context: Context) -> AIMessageEntry {
        AIMessageEntry(date: Date(), snapshot: sampleSnapshot)
    }

    func getSnapshot(in context: Context, completion: @escaping (AIMessageEntry) -> Void) {
        completion(AIMessageEntry(date: Date(), snapshot: AIMessageSnapshotStore.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<AIMessageEntry>) -> Void) {
        let entry = AIMessageEntry(date: Date(), snapshot: AIMessageSnapshotStore.load())
        let nextRefresh = Calendar.current.date(byAdding: .minute, value: 5, to: Date()) ?? Date().addingTimeInterval(300)
        completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
    }

    private var sampleSnapshot: AIMessageSnapshot {
        AIMessageSnapshot(
            updatedAt: Date(),
            days: [
                DailyMessageCount(date: "2026-06-09", codex: 75, claudeCode: 0),
                DailyMessageCount(date: "2026-06-10", codex: 108, claudeCode: 3),
                DailyMessageCount(date: "2026-06-11", codex: 7, claudeCode: 68),
                DailyMessageCount(date: "2026-06-12", codex: 20, claudeCode: 29)
            ]
        )
    }
}

struct VibeMeterWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: AIMessageEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header

            switch family {
            case .systemSmall:
                smallBody
            case .systemLarge, .systemExtraLarge:
                largeBody(limit: 4)
            default:
                mediumBody
            }
        }
        .padding(widgetPadding)
        .containerBackground(.background, for: .widget)
    }

    private var widgetPadding: CGFloat {
        switch family {
        case .systemSmall:
            return 12
        case .systemLarge, .systemExtraLarge:
            return 20
        default:
            return 16
        }
    }

    private var header: some View {
        HStack {
            Text(AppText.widgetTitle)
                .font(family == .systemSmall ? .subheadline.weight(.semibold) : .headline)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
    }

    private var smallBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(entry.snapshot.today?.total ?? 0, format: .number)
                .font(.system(size: 36, weight: .bold, design: .rounded))
                .monospacedDigit()
            if let today = entry.snapshot.today {
                HStack(spacing: 14) {
                    compactMetric(label: "Codex", value: today.codex)
                    compactMetric(label: "Claude", value: today.claudeCode)
                }
            } else {
                Text(AppText.openAppToRefresh)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
    }

    private func compactMetric(label: String, value: Int) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
            Text(value, format: .number)
                .font(.system(size: 18, weight: .semibold, design: .rounded))
                .foregroundStyle(.primary)
                .monospacedDigit()
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    private var mediumBody: some View {
        let today = entry.snapshot.today

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                mediumSummaryStat(
                    title: AppText.messages,
                    value: (today?.total ?? 0).formatted(.number),
                    isTrailing: false
                )
                mediumSummaryStat(
                    title: AppText.tokens,
                    value: formatTokenCount(today?.combinedTokenTotal ?? 0),
                    isTrailing: true
                )
            }

            VStack(spacing: 5) {
                mediumDetailRow(
                    name: "Codex",
                    tokens: formatTokenCount(today?.codexTokenTotal ?? 0),
                    messages: today?.codex ?? 0
                )
                mediumDetailRow(
                    name: "Claude",
                    tokens: formatTokenCount(today?.claudeCodeTokenTotal ?? 0),
                    messages: today?.claudeCode ?? 0
                )
            }
        }
    }

    private func mediumSummaryStat(title: String, value: String, isTrailing: Bool) -> some View {
        VStack(alignment: isTrailing ? .trailing : .leading, spacing: 2) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 30, weight: .semibold, design: .rounded))
                .foregroundStyle(.primary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
        .frame(maxWidth: .infinity, alignment: isTrailing ? .trailing : .leading)
    }

    private func mediumDetailRow(name: String, tokens: String, messages: Int) -> some View {
        HStack(spacing: 8) {
            Text(name)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(width: 52, alignment: .leading)

            Spacer(minLength: 4)

            Text(tokens)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            Text("|")
                .font(.caption)
                .foregroundStyle(.tertiary)

            Text(messages, format: .number)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .monospacedDigit()
                .frame(minWidth: 24, alignment: .trailing)
        }
    }

    private func metric(_ title: String, _ value: Int) -> some View {
        metric(title, String(value))
    }

    private func metric(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .monospacedDigit()
        }
        .font(.caption)
    }

    private func largeBody(limit: Int) -> some View {
        let today = entry.snapshot.today

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .bottom, spacing: 12) {
                largeHeroMetric(
                    title: AppText.todayMessages,
                    value: (today?.total ?? 0).formatted(.number)
                )
                largeHeroMetric(
                    title: AppText.todayTokens,
                    value: formatTokenCount(today?.combinedTokenTotal ?? 0)
                )
            }
            .padding(.top, 2)

            HStack(spacing: 16) {
                largeSourceSummary(
                    name: "Codex",
                    tokens: formatTokenCount(today?.codexTokenTotal ?? 0),
                    messages: today?.codex ?? 0
                )
                largeSourceSummary(
                    name: "Claude",
                    tokens: formatTokenCount(today?.claudeCodeTokenTotal ?? 0),
                    messages: today?.claudeCode ?? 0
                )
            }
            .font(.caption.weight(.semibold))
            .padding(.vertical, 4)

            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(AppText.recent)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Text(AppText.messages)
                        .frame(width: 64, alignment: .trailing)
                    Text(AppText.tokens)
                        .frame(width: 76, alignment: .trailing)
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)

                ForEach(entry.snapshot.days.suffix(limit).reversed()) { day in
                    largeDailyRow(day)
                }
            }
            .padding(.top, 2)
        }
    }

    private func largeHeroMetric(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .foregroundStyle(.primary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.62)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func largeSourceSummary(name: String, tokens: String, messages: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(name)
                .foregroundStyle(.secondary)
            Text(tokens)
                .foregroundStyle(.primary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text("|")
                .foregroundStyle(.tertiary)
            Text(AppText.messageCount(messages.formatted(.number)))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func largeDailyRow(_ day: DailyMessageCount) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                Text(shortDate(day.date))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(AppText.sourceCounts(codex: day.codex.formatted(.number), claude: day.claudeCode.formatted(.number)))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(day.total, format: .number)
                .frame(width: 64, alignment: .trailing)
            Text(formatTokenCount(day.combinedTokenTotal))
                .frame(width: 76, alignment: .trailing)
        }
        .font(.caption2.monospacedDigit())
        .frame(minHeight: 28)
    }

    private func shortDate(_ value: String) -> String {
        let parts = value.split(separator: "-")
        guard parts.count == 3 else {
            return value
        }
        return "\(parts[1])-\(parts[2])"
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

}

struct VibeMeterWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "VibeMeterWidget", provider: AIMessageProvider()) { entry in
            VibeMeterWidgetView(entry: entry)
        }
        .configurationDisplayName("VibeMeter")
        .description("Shows recent Codex and Claude Code messages and token usage.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

@main
struct VibeMeterWidgetBundle: WidgetBundle {
    var body: some Widget {
        VibeMeterWidget()
    }
}
