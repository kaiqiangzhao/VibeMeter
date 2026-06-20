import Foundation

enum AppText {
    private static var isChinese: Bool {
        Locale.autoupdatingCurrent.language.languageCode?.identifier.lowercased().hasPrefix("zh") == true
    }

    static var appName: String {
        "VibeMeter"
    }

    static var widgetTitle: String {
        "Vibe Meter"
    }

    static var aiShortName: String {
        "AI"
    }

    static var aiMessages: String {
        isChinese ? "AI 消息" : "AI Messages"
    }

    static var agents: String {
        "Agents"
    }

    static var today: String {
        isChinese ? "今日" : "Today"
    }

    static var trend: String {
        isChinese ? "趋势" : "Trend"
    }

    static var messages: String {
        isChinese ? "消息" : "Messages"
    }

    static var tokens: String {
        isChinese ? "Tokens" : "Tokens"
    }

    static var tokensPerMsg: String {
        isChinese ? "Tokens / 消息" : "Tokens / Message"
    }

    static var todayMessages: String {
        isChinese ? "今日消息" : "Today Messages"
    }

    static var todayTokens: String {
        isChinese ? "今日 Tokens" : "Today Tokens"
    }

    static var refresh: String {
        isChinese ? "刷新" : "Refresh"
    }

    static var refreshing: String {
        isChinese ? "刷新中" : "Refreshing"
    }

    static var rangePicker: String {
        isChinese ? "范围" : "Range"
    }

    static var date: String {
        isChinese ? "日期" : "Date"
    }

    static var total: String {
        isChinese ? "总计" : "Total"
    }

    static var recent: String {
        isChinese ? "最近" : "Recent"
    }

    static var noData: String {
        isChinese ? "暂无数据" : "No data yet"
    }

    static var never: String {
        isChinese ? "从未" : "never"
    }

    static var openAppToRefresh: String {
        isChinese ? "打开应用刷新" : "Open app to refresh"
    }

    static var widgetDescription: String {
        isChinese ? "展示最近的 Codex 和 Claude Code 消息与 Token 统计。" : "Shows recent Codex and Claude Code messages and token usage."
    }

    static func updated(_ value: String) -> String {
        isChinese ? "更新于 \(value)" : "Updated \(value)"
    }

    static func dayTitle(_ dayCount: Int) -> String {
        isChinese ? "\(dayCount)日" : "\(dayCount) Day"
    }

    static func dayMessages(_ dayCount: Int) -> String {
        isChinese ? "\(dayCount)日消息" : "\(dayCount)-Day Messages"
    }

    static func dayTokens(_ dayCount: Int) -> String {
        isChinese ? "\(dayCount)日 Tokens" : "\(dayCount)-Day Tokens"
    }

    static func dayTokensPerMsg(_ dayCount: Int) -> String {
        isChinese ? "\(dayCount)日 Tokens / 消息" : "\(dayCount)-Day Tokens / Message"
    }

    static func dailyMessages(_ dayCount: Int? = nil) -> String {
        isChinese ? "每日消息" : "Daily Messages"
    }

    static func dailyTokens(_ dayCount: Int? = nil) -> String {
        isChinese ? "每日 Tokens" : "Daily Tokens"
    }

    static func dayDetail(_ dayCount: Int) -> String {
        isChinese ? "\(dayCount)日详情" : "\(dayCount)-Day Detail"
    }

    static func totalValue(_ value: String) -> String {
        isChinese ? "总计 \(value)" : "\(value) total"
    }

    static func tokensValue(_ value: String) -> String {
        isChinese ? "\(value) Tokens" : "\(value) tokens"
    }

    static func messageCount(_ value: String) -> String {
        isChinese ? "\(value) 条消息" : "\(value) messages"
    }

    static func sourceCounts(codex: String, claude: String) -> String {
        "Codex \(codex) | Claude \(claude)"
    }
}
