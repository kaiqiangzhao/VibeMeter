import Foundation
import CryptoKit
import SQLite3

struct AIMessageCounterMetrics {
    var phaseDurations: [String: TimeInterval] = [:]
    var jsonlFilesParsed = 0
    var jsonlFileCacheHits = 0

    var totalDuration: TimeInterval {
        phaseDurations.values.reduce(0, +)
    }

    var logSummary: String {
        let phases = phaseDurations
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\(String(format: "%.3fs", $0.value))" }
            .joined(separator: ", ")
        return "parsed=\(jsonlFilesParsed), cacheHits=\(jsonlFileCacheHits), \(phases)"
    }
}

enum MessagePrivacy {
    static func fingerprint(_ text: String) -> String {
        let normalized = normalize(text)
        let digest = SHA256.hash(data: Data(normalized.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func normalize(_ text: String) -> String {
        let compact = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return compact == "exit" ? "/exit" : compact
    }
}

struct CountRecord {
    let source: String
    let sessionID: String
    let timestamp: Date
    let fingerprint: String

    var day: String {
        DateFormatting.dayString(from: timestamp)
    }
}

struct DayAccumulator {
    var codex = 0
    var claudeCode = 0
}

struct DailySourceStats {
    var messages: [String: Int] = [:]
    var tokens: [String: DailyTokenUsage] = [:]
}

private struct CodexSessionMetadata: Codable {
    let sessionID: String?
    let forkedFromID: String?
    let forkTimestamp: String?
}

private struct CodexTimestampedTokenUsage {
    let timestamp: String
    let date: Date?
    let day: String?
    let tokens: DailyTokenUsage
}

private struct CodexTimestampedMessage {
    let timestamp: String
    let date: Date?
    let day: String?
    let clientID: String?
    let fingerprint: String
}

private struct CodexTokenEvent: Codable {
    let timestamp: String
    let timestampSeconds: TimeInterval?
    let day: String?
    let total: DailyTokenUsage?
    let last: DailyTokenUsage?
}

private struct ClaudeTokenRow: Codable {
    let day: String
    let key: String?
    let tokens: DailyTokenUsage
}

private struct ClaudeMessageRow: Codable {
    let sessionID: String
    let timestamp: String
    let timestampSeconds: TimeInterval?
    let day: String
    let fingerprint: String
}

private struct ParsedJSONLFile: Codable {
    var codexMetadata: CodexSessionMetadata?
    var codexMessages: [CodexTimestampedMessageCache] = []
    var codexTokenEvents: [CodexTokenEvent] = []
    var claudeMessages: [ClaudeMessageRow] = []
    var claudeTokenRows: [ClaudeTokenRow] = []
}

private struct CodexTimestampedMessageCache: Codable {
    let timestamp: String
    let timestampSeconds: TimeInterval?
    let day: String?
    let clientID: String?
    let fingerprint: String
}

private struct CachedFileSignature: Codable, Equatable {
    let size: Int64
    let modifiedAt: TimeInterval
}

private struct CachedParsedJSONLFile: Codable {
    let signature: CachedFileSignature
    let parsed: ParsedJSONLFile
}

private struct ParsedJSONLFileCache: Codable {
    static let currentVersion = 5

    var version = currentVersion
    var files: [String: CachedParsedJSONLFile] = [:]
}

private final class ParsedJSONLFileCacheStore {
    private let url: URL
    private let fileManager: FileManager
    private var cache: ParsedJSONLFileCache
    private var touchedPaths = Set<String>()

    init(url: URL, fileManager: FileManager) {
        self.url = url
        self.fileManager = fileManager
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder.vibeMeter.decode(ParsedJSONLFileCache.self, from: data),
           decoded.version == ParsedJSONLFileCache.currentVersion {
            cache = decoded
        } else {
            cache = ParsedJSONLFileCache()
        }
    }

    func parsedFile(
        for fileURL: URL,
        onCacheHit: () -> Void,
        onParse: () -> Void,
        parser: () -> ParsedJSONLFile
    ) -> ParsedJSONLFile {
        let path = fileURL.path
        touchedPaths.insert(path)
        guard let signature = fileSignature(for: fileURL) else {
            return ParsedJSONLFile()
        }

        if let cached = cache.files[path], cached.signature == signature {
            onCacheHit()
            return cached.parsed
        }

        onParse()
        let parsed = parser()
        cache.files[path] = CachedParsedJSONLFile(signature: signature, parsed: parsed)
        return parsed
    }

    func save() {
        cache.files = cache.files.filter { touchedPaths.contains($0.key) }
        do {
            try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder.vibeMeter.encode(cache)
            try data.write(to: url, options: [.atomic])
        } catch {
            print("[VibeMeter] Failed to save parsed file cache: \(error.localizedDescription)")
        }
    }

    func cachedCodexSessionFileURLs() -> [String: URL] {
        var result: [String: URL] = [:]
        for (path, cached) in cache.files.sorted(by: { $0.key < $1.key }) {
            guard let sessionID = cached.parsed.codexMetadata?.sessionID,
                  !sessionID.isEmpty,
                  fileManager.fileExists(atPath: path),
                  fileSignature(for: URL(fileURLWithPath: path)) == cached.signature else {
                continue
            }
            result[sessionID] = URL(fileURLWithPath: path)
        }
        return result
    }

    private func fileSignature(for fileURL: URL) -> CachedFileSignature? {
        guard let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let fileSize = values.fileSize,
              let modifiedAt = values.contentModificationDate else {
            return nil
        }
        return CachedFileSignature(size: Int64(fileSize), modifiedAt: modifiedAt.timeIntervalSince1970)
    }
}

private enum CodexForkBaseline {
    case resolved(DailyTokenUsage?)
    case unresolved
}

private final class CodexSessionFileIndex {
    private let files: [URL]
    private let filePaths: Set<String>
    private let roots: [URL]
    private let fileManager: FileManager
    private let metadataForFile: (URL) -> CodexSessionMetadata
    private var nextUnindexedFile = 0
    private var didIndexRoots = false
    private var fileURLBySessionID: [String: URL] = [:]
    private var cachedFileURLBySessionID: [String: URL] = [:]
    private var missingSessionIDs = Set<String>()

    init(
        files: [URL],
        roots: [URL],
        fileManager: FileManager,
        knownFileURLBySessionID: [String: URL] = [:],
        metadataForFile: @escaping (URL) -> CodexSessionMetadata
    ) {
        self.files = files
        self.filePaths = Set(files.map(\.path))
        self.roots = roots
        self.fileManager = fileManager
        self.metadataForFile = metadataForFile
        self.cachedFileURLBySessionID = knownFileURLBySessionID
    }

    func remember(fileURL: URL, sessionID: String?) {
        guard let sessionID, !sessionID.isEmpty else {
            return
        }
        fileURLBySessionID[sessionID] = fileURL
    }

    func fileURL(for sessionID: String) -> URL? {
        if let cached = fileURLBySessionID[sessionID] {
            return cached
        }
        if missingSessionIDs.contains(sessionID) {
            return nil
        }

        while nextUnindexedFile < files.count {
            let fileURL = files[nextUnindexedFile]
            nextUnindexedFile += 1
            guard let indexedSessionID = metadataForFile(fileURL).sessionID else {
                continue
            }
            fileURLBySessionID[indexedSessionID] = fileURL
            if indexedSessionID == sessionID {
                return fileURL
            }
        }

        if let cached = cachedFileURLBySessionID[sessionID] {
            fileURLBySessionID[sessionID] = cached
            return cached
        }

        if !didIndexRoots {
            indexRoots()
            if let indexed = fileURLBySessionID[sessionID] {
                return indexed
            }
        }

        missingSessionIDs.insert(sessionID)
        return nil
    }

    private func indexRoots() {
        didIndexRoots = true
        for root in roots {
            guard let enumerator = fileManager.enumerator(
                at: root,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else {
                continue
            }

            var discovered: [URL] = []
            while let fileURL = enumerator.nextObject() as? URL {
                guard fileURL.pathExtension.lowercased() == "jsonl",
                      !filePaths.contains(fileURL.path) else {
                    continue
                }
                discovered.append(fileURL)
            }

            for fileURL in discovered.sorted(by: { $0.path < $1.path }) {
                guard let indexedSessionID = metadataForFile(fileURL).sessionID else {
                    continue
                }
                fileURLBySessionID[indexedSessionID] = fileURL
            }
        }
    }
}

enum DateFormatting {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        return calendar
    }()

    static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static func dayString(from date: Date) -> String {
        dayFormatter.string(from: date)
    }

    static func recentDays(count: Int, today: Date = Date()) -> [String] {
        let startOfToday = calendar.startOfDay(for: today)
        return stride(from: count - 1, through: 0, by: -1).compactMap { offset in
            calendar.date(byAdding: .day, value: -offset, to: startOfToday).map(dayString)
        }
    }

    static func dateRange(for days: [String]) -> (start: Date, endExclusive: Date)? {
        guard let first = days.first, let last = days.last,
              let start = dayFormatter.date(from: first),
              let end = dayFormatter.date(from: last).flatMap({ calendar.date(byAdding: .day, value: 1, to: $0) }) else {
            return nil
        }
        return (start, end)
    }
}

final class AIMessageCounter {
    private let fileManager: FileManager
    private let homeURL: URL
    private let cacheStore: ParsedJSONLFileCacheStore
    private let onMetrics: ((AIMessageCounterMetrics) -> Void)?
    private var metrics = AIMessageCounterMetrics()
    private var parsedFiles: [String: ParsedJSONLFile] = [:]
    private var codexUserMessagesByPath: [String: [CodexTimestampedMessage]] = [:]
    private var codexTokenSnapshotsByPath: [String: [CodexTimestampedTokenUsage]] = [:]

    init(
        fileManager: FileManager = .default,
        homeURL: URL = FileManager.default.homeDirectoryForCurrentUser,
        cacheURL: URL? = nil,
        onMetrics: ((AIMessageCounterMetrics) -> Void)? = nil
    ) {
        self.fileManager = fileManager
        self.homeURL = homeURL
        self.cacheStore = ParsedJSONLFileCacheStore(
            url: cacheURL ?? AIMessageSnapshotStore.parsedFileCacheURL,
            fileManager: fileManager
        )
        self.onMetrics = onMetrics
    }

    func makeSnapshot(days: Int = 7) -> AIMessageSnapshot {
        let refreshStartedAt = Date()
        metrics = AIMessageCounterMetrics()
        parsedFiles.removeAll(keepingCapacity: true)
        codexUserMessagesByPath.removeAll(keepingCapacity: true)
        codexTokenSnapshotsByPath.removeAll(keepingCapacity: true)
        let targetDays = DateFormatting.recentDays(count: days)
        let codex = collectCodexStats(targetDays: targetDays)
        let claude = collectClaudeCodeStats(targetDays: targetDays)

        let daily = targetDays.map { day in
            DailyMessageCount(
                date: day,
                codex: codex.messages[day, default: 0],
                claudeCode: claude.messages[day, default: 0],
                codexTokens: codex.tokens[day, default: .zero],
                claudeCodeTokens: claude.tokens[day, default: .zero]
            )
        }
        let snapshot = AIMessageSnapshot(updatedAt: Date(), days: daily)
        measure("cache-save") {
            cacheStore.save()
        }
        metrics.phaseDurations["total"] = Date().timeIntervalSince(refreshStartedAt)
        onMetrics?(metrics)
        return snapshot
    }

    private func measure<T>(_ phase: String, _ body: () -> T) -> T {
        let start = Date()
        let result = body()
        metrics.phaseDurations[phase, default: 0] += Date().timeIntervalSince(start)
        return result
    }

    private func collectCodexStats(targetDays: [String]) -> DailySourceStats {
        let codexHome = homeURL.appendingPathComponent(".codex", isDirectory: true)
        let paths = measure("codex.paths") {
            codexRolloutPaths(codexHome: codexHome, targetDays: targetDays)
        }
        let sessionFileIndex = measure("codex.index") {
            makeCodexSessionFileIndex(codexHome: codexHome, paths: paths)
        }

        return DailySourceStats(
            messages: measure("codex.messages") {
                countCodexMessages(
                    targetDays: targetDays,
                    codexHome: codexHome,
                    paths: paths,
                    sessionFileIndex: sessionFileIndex
                )
            },
            tokens: measure("codex.tokens") {
                countCodexTokens(
                    targetDays: targetDays,
                    paths: paths,
                    sessionFileIndex: sessionFileIndex
                )
            }
        )
    }

    private func countCodexMessages(
        targetDays: [String],
        codexHome: URL,
        paths: [URL],
        sessionFileIndex: CodexSessionFileIndex
    ) -> [String: Int] {
        var records: [CountRecord] = []

        for row in readJSONLines(codexHome.appendingPathComponent("history.jsonl")) {
            guard let timestamp = row["ts"] as? TimeInterval,
                  let text = row["text"] as? String,
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                continue
            }
            let date = Date(timeIntervalSince1970: timestamp)
            guard targetDays.contains(DateFormatting.dayString(from: date)) else {
                continue
            }
            records.append(CountRecord(
                source: "history",
                sessionID: row["session_id"] as? String ?? "",
                timestamp: date,
                fingerprint: MessagePrivacy.fingerprint(text)
            ))
        }

        var seenClientIDs = Set<String>()
        var parentMessageCounts: [String: [String: Int]] = [:]

        func inheritedMessageCounts(parentSessionID: String, forkedAt: String) -> [String: Int]? {
            guard !forkedAt.isEmpty else {
                return nil
            }
            if let cached = parentMessageCounts[parentSessionID] {
                return cached
            }
            guard let parentPath = sessionFileIndex.fileURL(for: parentSessionID) else {
                return nil
            }

            let cutoffDate = ISODateParser.date(from: forkedAt)
            var counts: [String: Int] = [:]
            for message in codexUserMessages(in: parentPath) {
                let isAtOrBefore: Bool
                if let messageDate = message.date, let cutoffDate {
                    isAtOrBefore = messageDate <= cutoffDate
                } else {
                    isAtOrBefore = message.timestamp <= forkedAt
                }
                guard isAtOrBefore else {
                    continue
                }
                counts[message.fingerprint, default: 0] += 1
            }

            parentMessageCounts[parentSessionID] = counts
            return counts
        }

        for path in paths {
            let metadata = codexSessionMetadata(in: path)
            sessionFileIndex.remember(fileURL: path, sessionID: metadata.sessionID)
            let forkTimestamp = metadata.forkTimestamp ?? ""
            let forkDate = ISODateParser.date(from: forkTimestamp)
            var inheritedCounts = metadata.forkedFromID.flatMap {
                inheritedMessageCounts(parentSessionID: $0, forkedAt: forkTimestamp)
            }

            for message in codexUserMessages(in: path) {
                guard let clientID = message.clientID,
                      !seenClientIDs.contains(clientID),
                      let date = message.date else {
                    continue
                }
                let timestampString = message.timestamp
                let fingerprint = message.fingerprint

                seenClientIDs.insert(clientID)
                if var counts = inheritedCounts {
                    let isAtOrBeforeFork: Bool
                    if let forkDate {
                        isAtOrBeforeFork = date <= forkDate
                    } else {
                        isAtOrBeforeFork = !forkTimestamp.isEmpty && timestampString <= forkTimestamp
                    }

                    if isAtOrBeforeFork {
                        _ = consumeCodexMessage(fingerprint, from: &counts)
                        inheritedCounts = counts.isEmpty ? nil : counts
                        continue
                    }

                    if consumeCodexMessage(fingerprint, from: &counts) {
                        inheritedCounts = counts.isEmpty ? nil : counts
                        continue
                    }

                    inheritedCounts = nil
                }

                guard targetDays.contains(message.day ?? DateFormatting.dayString(from: date)) else {
                    continue
                }
                records.append(CountRecord(source: "client", sessionID: "", timestamp: date, fingerprint: fingerprint))
            }
        }

        var unique: [String: CountRecord] = [:]
        for record in records {
            let key = "\(Int(record.timestamp.timeIntervalSince1970.rounded()))|\(record.fingerprint)"
            if unique[key] == nil {
                unique[key] = record
            }
        }

        return countByDay(unique.values)
    }

    private func countCodexTokens(
        targetDays: [String],
        paths: [URL],
        sessionFileIndex: CodexSessionFileIndex
    ) -> [String: DailyTokenUsage] {
        var totals: [String: DailyTokenUsage] = [:]
        var parentSnapshots: [String: [CodexTimestampedTokenUsage]] = [:]

        func resolveForkBaseline(parentSessionID: String, forkedAt: String) -> CodexForkBaseline {
            guard !forkedAt.isEmpty else {
                return .unresolved
            }

            let snapshots: [CodexTimestampedTokenUsage]
            if let cached = parentSnapshots[parentSessionID] {
                snapshots = cached
            } else {
                guard let parentPath = sessionFileIndex.fileURL(for: parentSessionID) else {
                    return .unresolved
                }
                let parsed = codexTokenSnapshots(in: parentPath)
                parentSnapshots[parentSessionID] = parsed
                snapshots = parsed
            }

            let cutoffDate = ISODateParser.date(from: forkedAt)
            var inherited: DailyTokenUsage?
            for snapshot in snapshots {
                let isAtOrBefore: Bool
                if let snapshotDate = snapshot.date, let cutoffDate {
                    isAtOrBefore = snapshotDate <= cutoffDate
                } else {
                    isAtOrBefore = snapshot.timestamp <= forkedAt
                }

                if isAtOrBefore {
                    inherited = snapshot.tokens
                }
            }
            return .resolved(inherited)
        }

        for path in paths {
            let metadata = codexSessionMetadata(in: path)
            sessionFileIndex.remember(fileURL: path, sessionID: metadata.sessionID)
            var previousTotal: DailyTokenUsage?
            var inheritedTotals: DailyTokenUsage?
            var remainingInheritedTotals: DailyTokenUsage?
            var hasUnresolvedForkBaseline = false
            var unresolvedForkTotalWatermark: DailyTokenUsage?
            var rawTotalsBaseline: DailyTokenUsage?
            var sawDivergentTotals = false

            if let forkedFromID = metadata.forkedFromID {
                switch resolveForkBaseline(parentSessionID: forkedFromID, forkedAt: metadata.forkTimestamp ?? "") {
                case .resolved(let baseline):
                    inheritedTotals = baseline
                    remainingInheritedTotals = baseline
                case .unresolved:
                    hasUnresolvedForkBaseline = true
                }
            }

            func adjustedLastDelta(_ rawDelta: DailyTokenUsage) -> DailyTokenUsage {
                guard let remaining = remainingInheritedTotals else {
                    return rawDelta
                }

                let adjusted = DailyTokenUsage(
                    input: max(0, rawDelta.input - remaining.input),
                    cacheRead: max(0, rawDelta.cacheRead - remaining.cacheRead),
                    cacheCreation: 0,
                    output: max(0, rawDelta.output - remaining.output)
                )
                let nextRemaining = DailyTokenUsage(
                    input: max(0, remaining.input - rawDelta.input),
                    cacheRead: max(0, remaining.cacheRead - rawDelta.cacheRead),
                    cacheCreation: 0,
                    output: max(0, remaining.output - rawDelta.output)
                )
                remainingInheritedTotals = nextRemaining.total == 0 ? nil : nextRemaining
                return adjusted
            }

            for event in parsedJSONLFile(in: path).codexTokenEvents {
                guard let date = parsedTimestamp(event.timestamp, seconds: event.timestampSeconds) else {
                    continue
                }
                let total = event.total
                let last = event.last
                var delta: DailyTokenUsage?

                let handledUnresolvedForkTotal = hasUnresolvedForkBaseline && total != nil
                if hasUnresolvedForkBaseline, let total {
                    defer {
                        unresolvedForkTotalWatermark = total
                    }
                    guard let last, let watermark = unresolvedForkTotalWatermark else {
                        continue
                    }

                    let rawTotalDelta = codexTotalDelta(from: watermark, to: total)
                    let adjustedDelta = codexMinTotals(last, rawTotalDelta)
                    delta = adjustedDelta
                    previousTotal = (previousTotal ?? .zero) + adjustedDelta
                    rawTotalsBaseline = previousTotal
                }

                if !handledUnresolvedForkTotal, let total, metadata.forkedFromID != nil, !hasUnresolvedForkBaseline {
                    let currentTotal = codexAdjustedTotal(total, inheritedTotals: inheritedTotals)
                    let adjustedDelta = sawDivergentTotals
                        ? codexDivergentTotalDelta(rawBaseline: rawTotalsBaseline, countedBaseline: previousTotal, current: currentTotal)
                        : codexTotalDelta(from: rawTotalsBaseline, to: currentTotal)
                    delta = adjustedDelta
                    previousTotal = (previousTotal ?? .zero) + adjustedDelta
                    rawTotalsBaseline = currentTotal
                    if !codexTotalsEqual(rawTotalsBaseline, previousTotal) {
                        sawDivergentTotals = true
                    }
                    remainingInheritedTotals = nil
                } else if !handledUnresolvedForkTotal, let last {
                    let hadRemainingInheritedTotals = remainingInheritedTotals != nil
                    var adjustedDelta = adjustedLastDelta(last)

                    if let total, !hasUnresolvedForkBaseline {
                        let currentTotal = codexAdjustedTotal(total, inheritedTotals: inheritedTotals)
                        let totalDelta = codexTotalDelta(from: rawTotalsBaseline, to: currentTotal)
                        if !hadRemainingInheritedTotals,
                           codexShouldPreferTotalDelta(
                               rawBaseline: rawTotalsBaseline,
                               currentTotal: currentTotal,
                               totalDelta: totalDelta,
                               lastDelta: last,
                               sawDivergentTotals: sawDivergentTotals
                           ) {
                            adjustedDelta = totalDelta
                            remainingInheritedTotals = nil
                        }
                        let countedTotal = (previousTotal ?? .zero) + adjustedDelta
                        previousTotal = countedTotal
                        rawTotalsBaseline = currentTotal
                        if !codexTotalsEqual(currentTotal, countedTotal) {
                            sawDivergentTotals = true
                        }
                    } else {
                        let countedTotal = (previousTotal ?? .zero) + adjustedDelta
                        previousTotal = countedTotal
                        rawTotalsBaseline = countedTotal
                    }
                    delta = adjustedDelta
                } else if !handledUnresolvedForkTotal, let total {
                    let currentTotal = codexAdjustedTotal(total, inheritedTotals: inheritedTotals)
                    let adjustedDelta = sawDivergentTotals
                        ? codexDivergentTotalDelta(rawBaseline: rawTotalsBaseline, countedBaseline: previousTotal, current: currentTotal)
                        : codexTotalDelta(from: rawTotalsBaseline, to: currentTotal)
                    delta = adjustedDelta
                    previousTotal = (previousTotal ?? .zero) + adjustedDelta
                    rawTotalsBaseline = currentTotal
                    if !codexTotalsEqual(rawTotalsBaseline, previousTotal) {
                        sawDivergentTotals = true
                    }
                    remainingInheritedTotals = nil
                }

                guard let delta, delta.total > 0 else {
                    continue
                }
                let day = event.day ?? DateFormatting.dayString(from: date)
                guard targetDays.contains(day) else {
                    continue
                }
                let clamped = DailyTokenUsage(
                    input: delta.input,
                    cacheRead: min(delta.cacheRead, delta.input),
                    cacheCreation: 0,
                    output: delta.output
                )
                totals[day, default: .zero] = totals[day, default: .zero] + clamped
            }
        }

        return totals
    }

    private func codexRolloutPaths(codexHome: URL, targetDays: [String]) -> [URL] {
        var paths = Set<URL>()

        for day in targetDays {
            let parts = day.split(separator: "-").map(String.init)
            guard parts.count == 3 else {
                continue
            }
            let directory = codexHome
                .appendingPathComponent("sessions", isDirectory: true)
                .appendingPathComponent(parts[0], isDirectory: true)
                .appendingPathComponent(parts[1], isDirectory: true)
                .appendingPathComponent(parts[2], isDirectory: true)
            paths.formUnion(jsonlFiles(in: directory))

            let archive = codexHome.appendingPathComponent("archived_sessions", isDirectory: true)
            paths.formUnion(jsonlFiles(in: archive).filter { $0.lastPathComponent.hasPrefix("rollout-\(day)") })
        }

        if let range = DateFormatting.dateRange(for: targetDays) {
            paths.formUnion(codexStateRolloutPaths(codexHome: codexHome, start: range.start, endExclusive: range.endExclusive))
        }

        return Array(paths)
            .filter { fileManager.fileExists(atPath: $0.path) }
            .sorted { $0.path < $1.path }
    }

    private func makeCodexSessionFileIndex(codexHome: URL, paths: [URL]) -> CodexSessionFileIndex {
        CodexSessionFileIndex(
            files: paths,
            roots: [
                codexHome.appendingPathComponent("sessions", isDirectory: true),
                codexHome.appendingPathComponent("archived_sessions", isDirectory: true)
            ],
            fileManager: fileManager,
            knownFileURLBySessionID: cacheStore.cachedCodexSessionFileURLs(),
            metadataForFile: { [weak self] path in
                self?.codexSessionMetadata(in: path) ?? CodexSessionMetadata(sessionID: nil, forkedFromID: nil, forkTimestamp: nil)
            }
        )
    }

    private func codexStateRolloutPaths(codexHome: URL, start: Date, endExclusive: Date) -> [URL] {
        let databaseURL = codexHome.appendingPathComponent("state_5.sqlite")
        guard fileManager.fileExists(atPath: databaseURL.path) else {
            return []
        }

        var database: OpaquePointer?
        guard sqlite3_open_v2(databaseURL.path, &database, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
            return []
        }
        defer { sqlite3_close(database) }

        let sql = """
        select rollout_path
        from threads
        where updated_at >= ?
          and created_at < ?
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else {
            return []
        }
        defer { sqlite3_finalize(statement) }

        sqlite3_bind_int64(statement, 1, sqlite3_int64(start.timeIntervalSince1970))
        sqlite3_bind_int64(statement, 2, sqlite3_int64(endExclusive.timeIntervalSince1970))

        var paths: [URL] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            if let text = sqlite3_column_text(statement, 0) {
                paths.append(URL(fileURLWithPath: String(cString: text)))
            }
        }
        return paths
    }

    private func parsedJSONLFile(in path: URL) -> ParsedJSONLFile {
        let key = path.path
        if let cached = parsedFiles[key] {
            return cached
        }

        let parsed = cacheStore.parsedFile(
            for: path,
            onCacheHit: { metrics.jsonlFileCacheHits += 1 },
            onParse: { metrics.jsonlFilesParsed += 1 },
            parser: { parseJSONLFile(in: path) }
        )
        parsedFiles[key] = parsed
        return parsed
    }

    private func parseJSONLFile(in path: URL) -> ParsedJSONLFile {
        var parsed = ParsedJSONLFile()
        scanJSONLines(in: path) { row in
            if row["type"] as? String == "session_meta" {
                let payload = row["payload"] as? [String: Any]
                parsed.codexMetadata = CodexSessionMetadata(
                    sessionID: stringValue(payload?["session_id"])
                        ?? stringValue(payload?["sessionId"])
                        ?? stringValue(payload?["id"])
                        ?? stringValue(row["session_id"])
                        ?? stringValue(row["sessionId"])
                        ?? stringValue(row["id"]),
                    forkedFromID: codexForkParentID(from: payload),
                    forkTimestamp: stringValue(payload?["timestamp"]) ?? stringValue(row["timestamp"])
                )
            }

            if row["type"] as? String == "event_msg",
               let payload = row["payload"] as? [String: Any],
               payload["type"] as? String == "user_message",
               let timestamp = row["timestamp"] as? String,
               let text = payload["message"] as? String,
               !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let date = ISODateParser.date(from: timestamp)
                parsed.codexMessages.append(CodexTimestampedMessageCache(
                    timestamp: timestamp,
                    timestampSeconds: date?.timeIntervalSince1970,
                    day: date.map(DateFormatting.dayString),
                    clientID: payload["client_id"] as? String,
                    fingerprint: MessagePrivacy.fingerprint(text)
                ))
            }

            if row["type"] as? String == "event_msg",
               let payload = row["payload"] as? [String: Any],
               payload["type"] as? String == "token_count",
               let timestamp = row["timestamp"] as? String,
               let info = payload["info"] as? [String: Any] {
                let date = ISODateParser.date(from: timestamp)
                parsed.codexTokenEvents.append(CodexTokenEvent(
                    timestamp: timestamp,
                    timestampSeconds: date?.timeIntervalSince1970,
                    day: date.map(DateFormatting.dayString),
                    total: tokenUsage(info["total_token_usage"]),
                    last: tokenUsage(info["last_token_usage"])
                ))
            }

            if row["type"] as? String == "user",
               row["isMeta"] as? Bool != true,
               row["isSidechain"] as? Bool != true,
               let message = row["message"] as? [String: Any],
               message["role"] as? String == "user",
               let timestampString = row["timestamp"] as? String,
               let date = ISODateParser.date(from: timestampString) {
                let text = manualClaudeText(messageContentText(message["content"]))
                if !text.isEmpty {
                    parsed.claudeMessages.append(ClaudeMessageRow(
                        sessionID: row["sessionId"] as? String ?? "",
                        timestamp: timestampString,
                        timestampSeconds: date.timeIntervalSince1970,
                        day: DateFormatting.dayString(from: date),
                        fingerprint: MessagePrivacy.fingerprint(text)
                    ))
                }
            }

            if row["type"] as? String == "assistant",
               let timestampString = row["timestamp"] as? String,
               let date = ISODateParser.date(from: timestampString),
               let message = row["message"] as? [String: Any],
               let usage = message["usage"] as? [String: Any] {
                let tokens = tokenUsage(usage)
                if tokens.total > 0 {
                    let key: String?
                    if let messageID = message["id"] as? String,
                       let requestID = row["requestId"] as? String {
                        key = "\(messageID):\(requestID)"
                    } else {
                        key = nil
                    }
                    parsed.claudeTokenRows.append(ClaudeTokenRow(
                        day: DateFormatting.dayString(from: date),
                        key: key,
                        tokens: tokens
                    ))
                }
            }

            return true
        }
        return parsed
    }

    private func codexSessionMetadata(in path: URL) -> CodexSessionMetadata {
        parsedJSONLFile(in: path).codexMetadata ?? CodexSessionMetadata(sessionID: nil, forkedFromID: nil, forkTimestamp: nil)
    }

    private func codexForkParentID(from payload: [String: Any]?) -> String? {
        guard let payload else {
            return nil
        }
        for key in ["forked_from_id", "forkedFromId", "parent_session_id", "parentSessionId"] {
            guard let value = stringValue(payload[key])?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty else {
                continue
            }
            return value
        }
        return nil
    }

    private func codexUserMessages(in path: URL) -> [CodexTimestampedMessage] {
        let key = path.path
        if let cached = codexUserMessagesByPath[key] {
            return cached
        }

        let messages = parsedJSONLFile(in: path).codexMessages.map {
            CodexTimestampedMessage(
                timestamp: $0.timestamp,
                date: parsedTimestamp($0.timestamp, seconds: $0.timestampSeconds),
                day: $0.day,
                clientID: $0.clientID,
                fingerprint: $0.fingerprint
            )
        }
        codexUserMessagesByPath[key] = messages
        return messages
    }

    private func consumeCodexMessage(_ fingerprint: String, from counts: inout [String: Int]) -> Bool {
        guard let count = counts[fingerprint], count > 0 else {
            return false
        }
        if count == 1 {
            counts.removeValue(forKey: fingerprint)
        } else {
            counts[fingerprint] = count - 1
        }
        return true
    }

    private func codexTokenSnapshots(in path: URL) -> [CodexTimestampedTokenUsage] {
        let key = path.path
        if let cached = codexTokenSnapshotsByPath[key] {
            return cached
        }

        var snapshots: [CodexTimestampedTokenUsage] = []
        var runningTotal: DailyTokenUsage?

        for event in parsedJSONLFile(in: path).codexTokenEvents {
            if let total = event.total {
                runningTotal = total
            } else if let last = event.last {
                runningTotal = (runningTotal ?? .zero) + last
            }

            if let runningTotal {
                snapshots.append(CodexTimestampedTokenUsage(
                    timestamp: event.timestamp,
                    date: parsedTimestamp(event.timestamp, seconds: event.timestampSeconds),
                    day: event.day,
                    tokens: runningTotal
                ))
            }
        }

        codexTokenSnapshotsByPath[key] = snapshots
        return snapshots
    }

    private func codexAdjustedTotal(_ raw: DailyTokenUsage, inheritedTotals: DailyTokenUsage?) -> DailyTokenUsage {
        guard let inheritedTotals else {
            return raw
        }
        return DailyTokenUsage(
            input: max(0, raw.input - inheritedTotals.input),
            cacheRead: max(0, raw.cacheRead - inheritedTotals.cacheRead),
            cacheCreation: 0,
            output: max(0, raw.output - inheritedTotals.output)
        )
    }

    private func codexTotalsEqual(_ lhs: DailyTokenUsage?, _ rhs: DailyTokenUsage?) -> Bool {
        lhs?.input == rhs?.input
            && lhs?.cacheRead == rhs?.cacheRead
            && lhs?.output == rhs?.output
    }

    private func codexTotalsAtLeast(_ lhs: DailyTokenUsage, _ rhs: DailyTokenUsage) -> Bool {
        lhs.input >= rhs.input && lhs.cacheRead >= rhs.cacheRead && lhs.output >= rhs.output
    }

    private func codexTotalsAtMost(_ lhs: DailyTokenUsage, _ rhs: DailyTokenUsage) -> Bool {
        lhs.input <= rhs.input && lhs.cacheRead <= rhs.cacheRead && lhs.output <= rhs.output
    }

    private func codexShouldPreferTotalDelta(
        rawBaseline: DailyTokenUsage?,
        currentTotal: DailyTokenUsage,
        totalDelta: DailyTokenUsage,
        lastDelta: DailyTokenUsage,
        sawDivergentTotals: Bool
    ) -> Bool {
        guard !sawDivergentTotals, let rawBaseline else {
            return false
        }
        return codexTotalsAtLeast(currentTotal, rawBaseline)
            && codexTotalsAtMost(totalDelta, lastDelta)
    }

    private func codexMinTotals(_ lhs: DailyTokenUsage, _ rhs: DailyTokenUsage) -> DailyTokenUsage {
        DailyTokenUsage(
            input: min(lhs.input, rhs.input),
            cacheRead: min(lhs.cacheRead, rhs.cacheRead),
            cacheCreation: 0,
            output: min(lhs.output, rhs.output)
        )
    }

    private func codexTotalDelta(from baseline: DailyTokenUsage?, to current: DailyTokenUsage) -> DailyTokenUsage {
        let baseline = baseline ?? .zero
        return DailyTokenUsage(
            input: max(0, current.input - baseline.input),
            cacheRead: max(0, current.cacheRead - baseline.cacheRead),
            cacheCreation: 0,
            output: max(0, current.output - baseline.output)
        )
    }

    private func codexDivergentTotalDelta(
        rawBaseline: DailyTokenUsage?,
        countedBaseline: DailyTokenUsage?,
        current: DailyTokenUsage
    ) -> DailyTokenUsage {
        let rawBaseline = rawBaseline ?? .zero
        let countedBaseline = countedBaseline ?? .zero

        func delta(raw: Int, counted: Int, current: Int) -> Int {
            if current >= raw {
                return max(0, current - raw)
            }
            return max(0, current - counted)
        }

        return DailyTokenUsage(
            input: delta(raw: rawBaseline.input, counted: countedBaseline.input, current: current.input),
            cacheRead: delta(raw: rawBaseline.cacheRead, counted: countedBaseline.cacheRead, current: current.cacheRead),
            cacheCreation: 0,
            output: delta(raw: rawBaseline.output, counted: countedBaseline.output, current: current.output)
        )
    }

    private func collectClaudeCodeStats(targetDays: [String]) -> DailySourceStats {
        DailySourceStats(
            messages: measure("claude.messages") {
                countClaudeCodeMessages(targetDays: targetDays)
            },
            tokens: measure("claude.tokens") {
                countClaudeCodeTokens(targetDays: targetDays)
            }
        )
    }

    private func countClaudeCodeMessages(targetDays: [String]) -> [String: Int] {
        let claudeHome = homeURL.appendingPathComponent(".claude", isDirectory: true)
        var records: [CountRecord] = []

        for row in readJSONLines(claudeHome.appendingPathComponent("history.jsonl")) {
            guard let milliseconds = row["timestamp"] as? TimeInterval,
                  let text = row["display"] as? String,
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                continue
            }
            let date = Date(timeIntervalSince1970: milliseconds / 1000)
            guard targetDays.contains(DateFormatting.dayString(from: date)) else {
                continue
            }
            records.append(CountRecord(
                source: "history",
                sessionID: row["sessionId"] as? String ?? "",
                timestamp: date,
                fingerprint: MessagePrivacy.fingerprint(text)
            ))
        }

        let projects = claudeHome.appendingPathComponent("projects", isDirectory: true)
        for path in recursiveJSONLFiles(in: projects) {
            for row in parsedJSONLFile(in: path).claudeMessages {
                guard targetDays.contains(row.day),
                      let date = parsedTimestamp(row.timestamp, seconds: row.timestampSeconds) else {
                    continue
                }
                records.append(CountRecord(
                    source: "project",
                    sessionID: row.sessionID,
                    timestamp: date,
                    fingerprint: row.fingerprint
                ))
            }
        }

        records.sort {
            ($0.sessionID, $0.fingerprint, $0.timestamp) < ($1.sessionID, $1.fingerprint, $1.timestamp)
        }

        var unique: [CountRecord] = []
        var lastByKey: [String: CountRecord] = [:]
        for record in records {
            let key = "\(record.sessionID)|\(record.fingerprint)"
            if let previous = lastByKey[key], abs(record.timestamp.timeIntervalSince(previous.timestamp)) <= 60 {
                if previous.source == "history", record.source == "project",
                   let index = unique.firstIndex(where: { $0.sessionID == previous.sessionID && $0.timestamp == previous.timestamp && $0.fingerprint == previous.fingerprint }) {
                    unique[index] = record
                    lastByKey[key] = record
                }
                continue
            }
            unique.append(record)
            lastByKey[key] = record
        }

        return countByDay(unique)
    }

    private func countClaudeCodeTokens(targetDays: [String]) -> [String: DailyTokenUsage] {
        var totals: [String: DailyTokenUsage] = [:]

        for root in claudeProjectRoots() {
            for path in recursiveJSONLFiles(in: root) {
                var keyedRows: [String: (day: String, tokens: DailyTokenUsage)] = [:]
                var unkeyedRows: [(day: String, tokens: DailyTokenUsage)] = []

                for row in parsedJSONLFile(in: path).claudeTokenRows {
                    guard targetDays.contains(row.day) else {
                        continue
                    }

                    if let key = row.key {
                        keyedRows[key] = (row.day, row.tokens)
                    } else {
                        unkeyedRows.append((row.day, row.tokens))
                    }
                }

                for row in keyedRows.values {
                    totals[row.day, default: .zero] = totals[row.day, default: .zero] + row.tokens
                }
                for row in unkeyedRows {
                    totals[row.day, default: .zero] = totals[row.day, default: .zero] + row.tokens
                }
            }
        }

        return totals
    }

    private func countByDay<S: Sequence>(_ records: S) -> [String: Int] where S.Element == CountRecord {
        var counts: [String: Int] = [:]
        for record in records {
            counts[record.day, default: 0] += 1
        }
        return counts
    }

    private func claudeProjectRoots() -> [URL] {
        [
            homeURL
                .appendingPathComponent(".config", isDirectory: true)
                .appendingPathComponent("claude", isDirectory: true)
                .appendingPathComponent("projects", isDirectory: true),
            homeURL
                .appendingPathComponent(".claude", isDirectory: true)
                .appendingPathComponent("projects", isDirectory: true)
        ]
    }

    private func tokenUsage(_ value: Any?) -> DailyTokenUsage? {
        guard let usage = value as? [String: Any] else {
            return nil
        }
        return tokenUsage(usage)
    }

    private func tokenUsage(_ usage: [String: Any]) -> DailyTokenUsage {
        DailyTokenUsage(
            input: max(0, intValue(usage["input_tokens"])),
            cacheRead: max(0, intValue(usage["cached_input_tokens"] ?? usage["cache_read_input_tokens"])),
            cacheCreation: max(0, intValue(usage["cache_creation_input_tokens"])),
            output: max(0, intValue(usage["output_tokens"]))
        )
    }

    private func tokenDelta(from previous: DailyTokenUsage?, to current: DailyTokenUsage) -> DailyTokenUsage {
        let previous = previous ?? .zero
        return DailyTokenUsage(
            input: max(0, current.input - previous.input),
            cacheRead: max(0, current.cacheRead - previous.cacheRead),
            cacheCreation: max(0, current.cacheCreation - previous.cacheCreation),
            output: max(0, current.output - previous.output)
        )
    }

    private func intValue(_ value: Any?) -> Int {
        if let number = value as? NSNumber {
            return number.intValue
        }
        if let integer = value as? Int {
            return integer
        }
        return 0
    }

    private func stringValue(_ value: Any?) -> String? {
        if let string = value as? String {
            return string
        }
        if let number = value as? NSNumber {
            return number.stringValue
        }
        return nil
    }

    private func parsedTimestamp(_ timestamp: String, seconds: TimeInterval?) -> Date? {
        if let seconds {
            return Date(timeIntervalSince1970: seconds)
        }
        return ISODateParser.date(from: timestamp)
    }

    @discardableResult
    private func scanJSONLines(in url: URL, _ body: ([String: Any]) -> Bool) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return true
        }
        defer {
            try? handle.close()
        }

        var buffer = Data()
        let newline = Data([0x0A])

        func parseLine(_ lineData: Data) -> Bool {
            guard !lineData.isEmpty else {
                return true
            }
            return autoreleasepool {
                guard let object = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                    return true
                }
                return body(object)
            }
        }

        do {
            while let chunk = try handle.read(upToCount: 64 * 1024), !chunk.isEmpty {
                buffer.append(chunk)
                while let newlineRange = buffer.range(of: newline) {
                    let lineData = buffer.subdata(in: 0..<newlineRange.lowerBound)
                    buffer.removeSubrange(0..<newlineRange.upperBound)
                    guard parseLine(lineData) else {
                        return false
                    }
                }
            }
        } catch {
            return true
        }

        guard buffer.isEmpty || parseLine(buffer) else {
            return false
        }
        return true
    }

    private func readJSONLines(_ url: URL) -> [[String: Any]] {
        guard let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8) else {
            return []
        }
        return text.split(separator: "\n").compactMap { line in
            guard let lineData = String(line).data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                return nil
            }
            return object
        }
    }

    private func jsonlFiles(in directory: URL) -> [URL] {
        guard let urls = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else {
            return []
        }
        return urls.filter { $0.pathExtension == "jsonl" }.sorted { $0.path < $1.path }
    }

    private func recursiveJSONLFiles(in directory: URL) -> [URL] {
        guard let enumerator = fileManager.enumerator(at: directory, includingPropertiesForKeys: nil) else {
            return []
        }
        return enumerator.compactMap { item in
            guard let url = item as? URL, url.pathExtension == "jsonl" else {
                return nil
            }
            return url
        }.sorted { $0.path < $1.path }
    }

    private func messageContentText(_ content: Any?) -> String {
        if let text = content as? String {
            return text
        }
        if let array = content as? [[String: Any]] {
            return array.compactMap { $0["text"] as? String }.joined()
        }
        return ""
    }

    private func manualClaudeText(_ text: String) -> String {
        guard !text.isEmpty, !text.hasPrefix("<local-command-") else {
            return ""
        }

        if text.hasPrefix("<command-name>") {
            let command = firstMatch(in: text, pattern: #"<command-name>(.*?)</command-name>"#)
            let arguments = firstMatch(in: text, pattern: #"<command-args>(.*?)</command-args>"#)
            return [command, arguments].compactMap { value in
                let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed?.isEmpty == false ? trimmed : nil
            }.joined(separator: " ")
        }

        let cleaned = text.replacingOccurrences(
            of: #"<ide_(?:opened_file|selection)>.*?</ide_(?:opened_file|selection)>"#,
            with: "",
            options: .regularExpression
        ).trimmingCharacters(in: .whitespacesAndNewlines)

        return cleaned.hasPrefix("<") ? "" : cleaned
    }

    private func firstMatch(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[range])
    }
}

enum ISODateParser {
    static func date(from value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) {
            return date
        }

        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: value)
    }
}
