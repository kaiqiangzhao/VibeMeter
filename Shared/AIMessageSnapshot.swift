import Foundation

struct DailyTokenUsage: Codable, Hashable {
    let input: Int
    let cacheRead: Int
    let cacheCreation: Int
    let output: Int

    static let zero = DailyTokenUsage(input: 0, cacheRead: 0, cacheCreation: 0, output: 0)

    var total: Int {
        input + cacheRead + cacheCreation + output
    }

    static func + (lhs: DailyTokenUsage, rhs: DailyTokenUsage) -> DailyTokenUsage {
        DailyTokenUsage(
            input: lhs.input + rhs.input,
            cacheRead: lhs.cacheRead + rhs.cacheRead,
            cacheCreation: lhs.cacheCreation + rhs.cacheCreation,
            output: lhs.output + rhs.output
        )
    }
}

struct DailyMessageCount: Codable, Hashable, Identifiable {
    var id: String { date }

    let date: String
    let codex: Int
    let claudeCode: Int
    let codexTokens: DailyTokenUsage
    let claudeCodeTokens: DailyTokenUsage

    init(
        date: String,
        codex: Int,
        claudeCode: Int,
        codexTokens: DailyTokenUsage = .zero,
        claudeCodeTokens: DailyTokenUsage = .zero
    ) {
        self.date = date
        self.codex = codex
        self.claudeCode = claudeCode
        self.codexTokens = codexTokens
        self.claudeCodeTokens = claudeCodeTokens
    }

    private enum CodingKeys: String, CodingKey {
        case date
        case codex
        case claudeCode
        case codexTokens
        case claudeCodeTokens
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        date = try container.decode(String.self, forKey: .date)
        codex = try container.decode(Int.self, forKey: .codex)
        claudeCode = try container.decode(Int.self, forKey: .claudeCode)
        codexTokens = try container.decodeIfPresent(DailyTokenUsage.self, forKey: .codexTokens) ?? .zero
        claudeCodeTokens = try container.decodeIfPresent(DailyTokenUsage.self, forKey: .claudeCodeTokens) ?? .zero
    }

    var total: Int {
        codex + claudeCode
    }

    var totalTokens: DailyTokenUsage {
        codexTokens + claudeCodeTokens
    }

    var codexTokenTotal: Int {
        codexTokens.input + codexTokens.output
    }

    var claudeCodeTokenTotal: Int {
        claudeCodeTokens.total
    }

    var combinedTokenTotal: Int {
        codexTokenTotal + claudeCodeTokenTotal
    }
}

enum VibeMeterDisplayRange: Int, CaseIterable, Identifiable {
    case sevenDays = 7
    case fourteenDays = 14
    case thirtyDays = 30

    static let maximumDayCount = 30

    var id: Int {
        rawValue
    }

    var dayCount: Int {
        rawValue
    }

    var title: String {
        "\(rawValue) Day"
    }

    var pickerTitle: String {
        "\(rawValue)d"
    }
}

struct AIMessageSnapshot: Codable, Hashable {
    let updatedAt: Date
    let days: [DailyMessageCount]

    static var empty: AIMessageSnapshot {
        AIMessageSnapshot(updatedAt: Date.distantPast, days: [])
    }

    var today: DailyMessageCount? {
        days.last
    }

    func recentWindow(dayCount: Int) -> AIMessageSnapshot {
        guard dayCount > 0 else {
            return AIMessageSnapshot(updatedAt: updatedAt, days: [])
        }

        return AIMessageSnapshot(updatedAt: updatedAt, days: Array(days.suffix(dayCount)))
    }

    var total: Int {
        days.reduce(0) { $0 + $1.total }
    }

    var codexTotal: Int {
        days.reduce(0) { $0 + $1.codex }
    }

    var claudeTotal: Int {
        days.reduce(0) { $0 + $1.claudeCode }
    }

    var tokenTotal: Int {
        days.reduce(0) { $0 + $1.combinedTokenTotal }
    }

    var codexTokenTotal: Int {
        days.reduce(0) { $0 + $1.codexTokenTotal }
    }

    var claudeTokenTotal: Int {
        days.reduce(0) { $0 + $1.claudeCodeTokenTotal }
    }

    var sevenDayTotal: Int {
        recentWindow(dayCount: 7).total
    }

    var sevenDayCodexTotal: Int {
        recentWindow(dayCount: 7).codexTotal
    }

    var sevenDayClaudeTotal: Int {
        recentWindow(dayCount: 7).claudeTotal
    }

    var sevenDayTokenTotal: Int {
        recentWindow(dayCount: 7).tokenTotal
    }

    var sevenDayCodexTokenTotal: Int {
        recentWindow(dayCount: 7).codexTokenTotal
    }

    var sevenDayClaudeTokenTotal: Int {
        recentWindow(dayCount: 7).claudeTokenTotal
    }
}

enum AIMessageSnapshotStore {
    static var appGroupID: String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "VibeMeterAppGroupIdentifier") as? String else {
            return nil
        }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("$(") else {
            return nil
        }
        return trimmed
    }

    static let fileName = "ai-message-counts.json"
    static let parsedFileCacheName = "ai-message-parsed-file-cache.json"

    static var snapshotURL: URL {
        let manager = FileManager.default
        if let appGroupID, let appGroupURL = manager.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) {
            return appGroupURL.appendingPathComponent(fileName)
        }

        let fallback = manager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent("VibeMeter", isDirectory: true)
        try? manager.createDirectory(at: fallback, withIntermediateDirectories: true)
        return fallback.appendingPathComponent(fileName)
    }

    static var parsedFileCacheURL: URL {
        snapshotURL.deletingLastPathComponent().appendingPathComponent(parsedFileCacheName)
    }

    static func load() -> AIMessageSnapshot {
        do {
            let data = try Data(contentsOf: snapshotURL)
            return try JSONDecoder.vibeMeter.decode(AIMessageSnapshot.self, from: data)
        } catch {
            return .empty
        }
    }

    static func save(_ snapshot: AIMessageSnapshot) throws {
        let url = snapshotURL
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder.vibeMeter.encode(snapshot)
        try data.write(to: url, options: [.atomic])
    }
}

extension JSONEncoder {
    static var vibeMeter: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}

extension JSONDecoder {
    static var vibeMeter: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
