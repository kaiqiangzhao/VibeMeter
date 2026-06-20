import XCTest
@testable import VibeMeter

final class AIMessageSnapshotRangeTests: XCTestCase {
    func testWidgetHeaderUsesVibeMeterTitle() throws {
        let testFileURL = URL(fileURLWithPath: #filePath)
        let repositoryURL = testFileURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let widgetSourceURL = repositoryURL
            .appendingPathComponent("VibeMeterWidget", isDirectory: true)
            .appendingPathComponent("VibeMeterWidget.swift")
        let appTextSourceURL = repositoryURL
            .appendingPathComponent("Shared", isDirectory: true)
            .appendingPathComponent("AppLocalization.swift")
        let widgetSource = try String(contentsOf: widgetSourceURL, encoding: .utf8)
        let appTextSource = try String(contentsOf: appTextSourceURL, encoding: .utf8)

        XCTAssertTrue(
            widgetSource.contains("Text(AppText.widgetTitle)"),
            "The widget header should use the Vibe Meter title for every family."
        )
        XCTAssertFalse(widgetSource.contains("AppText.aiShortName"))
        XCTAssertFalse(widgetSource.contains("AppText.aiMessages"))
        XCTAssertTrue(appTextSource.contains(#""Vibe Meter""#))
    }

    func testWidgetDoesNotReferenceProductLogoAsset() throws {
        let testFileURL = URL(fileURLWithPath: #filePath)
        let repositoryURL = testFileURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let widgetSourceURL = repositoryURL
            .appendingPathComponent("VibeMeterWidget", isDirectory: true)
            .appendingPathComponent("VibeMeterWidget.swift")
        let widgetSource = try String(contentsOf: widgetSourceURL, encoding: .utf8)

        XCTAssertFalse(
            widgetSource.contains(#"Image("ProductLogo")"#),
            "The widget should not render the ProductLogo asset."
        )
    }

    func testWidgetTargetDoesNotBundleSharedAssetCatalog() throws {
        let testFileURL = URL(fileURLWithPath: #filePath)
        let repositoryURL = testFileURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let projectURL = repositoryURL
            .appendingPathComponent("VibeMeter.xcodeproj", isDirectory: true)
            .appendingPathComponent("project.pbxproj")
        let project = try String(contentsOf: projectURL, encoding: .utf8)
        let widgetResourcesPhase = try XCTUnwrap(
            project.range(
                of: #"AA0000010000000000008005 /\* Resources \*/ = \{\n(?s:.*?)\n\t\t\};"#,
                options: .regularExpression
            )
        )

        XCTAssertFalse(
            project[widgetResourcesPhase].contains("Assets.xcassets in Resources"),
            "The widget extension should not bundle the shared asset catalog that contains ProductLogo."
        )
    }

    func testWidgetTargetEnablesHardenedRuntimeForDistribution() throws {
        let testFileURL = URL(fileURLWithPath: #filePath)
        let repositoryURL = testFileURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let projectURL = repositoryURL
            .appendingPathComponent("VibeMeter.xcodeproj", isDirectory: true)
            .appendingPathComponent("project.pbxproj")
        let project = try String(contentsOf: projectURL, encoding: .utf8)

        let widgetDebugConfig = try XCTUnwrap(
            project.range(
                of: #"AA000001000000000000A005 /\* Debug \*/ = \{\n(?s:.*?)\n\t\t\};"#,
                options: .regularExpression
            )
        )
        let widgetReleaseConfig = try XCTUnwrap(
            project.range(
                of: #"AA000001000000000000A006 /\* Release \*/ = \{\n(?s:.*?)\n\t\t\};"#,
                options: .regularExpression
            )
        )

        XCTAssertTrue(
            project[widgetDebugConfig].contains("ENABLE_HARDENED_RUNTIME = YES;"),
            "The widget extension Debug configuration should enable Hardened Runtime."
        )
        XCTAssertTrue(
            project[widgetReleaseConfig].contains("ENABLE_HARDENED_RUNTIME = YES;"),
            "The widget extension Release configuration should enable Hardened Runtime for notarization."
        )
    }

    func testDisplayRangesAreSevenFourteenAndThirtyDays() {
        XCTAssertEqual(VibeMeterDisplayRange.allCases.map(\.dayCount), [7, 14, 30])
        XCTAssertEqual(VibeMeterDisplayRange.maximumDayCount, 30)
    }

    func testRecentWindowKeepsMostRecentRequestedDaysAndRecalculatesTotals() {
        let snapshot = makeSnapshot(dayCount: 30)

        let window = snapshot.recentWindow(dayCount: 14)

        XCTAssertEqual(window.days.map(\.date), (17...30).map { "2026-06-\(String(format: "%02d", $0))" })
        XCTAssertEqual(window.total, (17...30).reduce(0) { $0 + $1 + ($1 * 10) })
        XCTAssertEqual(window.codexTotal, (17...30).reduce(0, +))
        XCTAssertEqual(window.claudeTotal, (17...30).reduce(0) { $0 + ($1 * 10) })
        XCTAssertEqual(window.tokenTotal, (17...30).reduce(0) { $0 + ($1 * 22) })
        XCTAssertEqual(window.codexTokenTotal, (17...30).reduce(0) { $0 + ($1 * 2) })
        XCTAssertEqual(window.claudeTokenTotal, (17...30).reduce(0) { $0 + ($1 * 20) })
    }

    func testSevenDayCompatibilityTotalsUseMostRecentSevenDays() {
        let snapshot = makeSnapshot(dayCount: 30)

        XCTAssertEqual(snapshot.sevenDayTotal, (24...30).reduce(0) { $0 + $1 + ($1 * 10) })
        XCTAssertEqual(snapshot.sevenDayCodexTotal, (24...30).reduce(0, +))
        XCTAssertEqual(snapshot.sevenDayClaudeTotal, (24...30).reduce(0) { $0 + ($1 * 10) })
        XCTAssertEqual(snapshot.sevenDayTokenTotal, (24...30).reduce(0) { $0 + ($1 * 22) })
        XCTAssertEqual(snapshot.sevenDayCodexTokenTotal, (24...30).reduce(0) { $0 + ($1 * 2) })
        XCTAssertEqual(snapshot.sevenDayClaudeTokenTotal, (24...30).reduce(0) { $0 + ($1 * 20) })
    }

    func testUnchangedCodexSessionReusesParsedFileCache() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("VibeMeterTests-\(UUID().uuidString)", isDirectory: true)
        let home = root.appendingPathComponent("home", isDirectory: true)
        let cacheURL = root.appendingPathComponent("cache.json")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: root)
        }

        let today = DateFormatting.dayString(from: Date())
        let parts = today.split(separator: "-").map(String.init)
        let sessionDirectory = home
            .appendingPathComponent(".codex", isDirectory: true)
            .appendingPathComponent("sessions", isDirectory: true)
            .appendingPathComponent(parts[0], isDirectory: true)
            .appendingPathComponent(parts[1], isDirectory: true)
            .appendingPathComponent(parts[2], isDirectory: true)
        try FileManager.default.createDirectory(at: sessionDirectory, withIntermediateDirectories: true)

        let timestamp = ISO8601DateFormatter().string(from: Date())
        let session = sessionDirectory.appendingPathComponent("session.jsonl")
        let lines = [
            #"{"type":"session_meta","timestamp":"\#(timestamp)","payload":{"session_id":"session-1"}}"#,
            #"{"type":"event_msg","timestamp":"\#(timestamp)","payload":{"type":"user_message","client_id":"client-1","message":"hello"}}"#,
            #"{"type":"event_msg","timestamp":"\#(timestamp)","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":10,"cached_input_tokens":2,"output_tokens":4}}}}"#
        ]
        try lines.joined(separator: "\n").write(to: session, atomically: true, encoding: .utf8)

        var firstMetrics: AIMessageCounterMetrics?
        let first = AIMessageCounter(homeURL: home, cacheURL: cacheURL) {
            firstMetrics = $0
        }.makeSnapshot(days: 1)

        XCTAssertEqual(first.today?.codex, 1)
        XCTAssertEqual(first.today?.codexTokenTotal, 14)
        XCTAssertGreaterThan(firstMetrics?.jsonlFilesParsed ?? 0, 0)
        XCTAssertFalse(try String(contentsOf: cacheURL, encoding: .utf8).contains("hello"))

        var secondMetrics: AIMessageCounterMetrics?
        let second = AIMessageCounter(homeURL: home, cacheURL: cacheURL) {
            secondMetrics = $0
        }.makeSnapshot(days: 1)

        XCTAssertEqual(second.days, first.days)
        XCTAssertEqual(secondMetrics?.jsonlFilesParsed, 0)
        XCTAssertGreaterThan(secondMetrics?.jsonlFileCacheHits ?? 0, 0)
    }

    func testDuplicateCachedCodexSessionIDsResolveDeterministically() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("VibeMeterTests-\(UUID().uuidString)", isDirectory: true)
        let home = root.appendingPathComponent("home", isDirectory: true)
        let cacheURL = root.appendingPathComponent("cache.json")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: root)
        }

        let oldParentDirectory = home
            .appendingPathComponent(".codex", isDirectory: true)
            .appendingPathComponent("sessions", isDirectory: true)
            .appendingPathComponent("2000", isDirectory: true)
            .appendingPathComponent("01", isDirectory: true)
            .appendingPathComponent("01", isDirectory: true)
        try FileManager.default.createDirectory(at: oldParentDirectory, withIntermediateDirectories: true)
        let emptyParent = oldParentDirectory.appendingPathComponent("a-parent.jsonl")
        let inheritedParent = oldParentDirectory.appendingPathComponent("z-parent.jsonl")
        try #"{"type":"session_meta","timestamp":"2026-01-01T00:00:00Z","payload":{"session_id":"parent-session"}}"#
            .write(to: emptyParent, atomically: true, encoding: .utf8)
        try [
            #"{"type":"session_meta","timestamp":"2026-01-01T00:00:00Z","payload":{"session_id":"parent-session"}}"#,
            #"{"type":"event_msg","timestamp":"2026-01-01T00:00:01Z","payload":{"type":"user_message","client_id":"parent-client","message":"inherited prompt"}}"#
        ].joined(separator: "\n").write(to: inheritedParent, atomically: true, encoding: .utf8)

        let today = DateFormatting.dayString(from: Date())
        let parts = today.split(separator: "-").map(String.init)
        let childDirectory = home
            .appendingPathComponent(".codex", isDirectory: true)
            .appendingPathComponent("sessions", isDirectory: true)
            .appendingPathComponent(parts[0], isDirectory: true)
            .appendingPathComponent(parts[1], isDirectory: true)
            .appendingPathComponent(parts[2], isDirectory: true)
        try FileManager.default.createDirectory(at: childDirectory, withIntermediateDirectories: true)
        let child = childDirectory.appendingPathComponent("child.jsonl")
        let childTimestamp = ISO8601DateFormatter().string(from: Date())
        try [
            #"{"type":"session_meta","timestamp":"\#(childTimestamp)","payload":{"session_id":"child-session","forked_from_id":"parent-session","timestamp":"2026-01-01T00:00:02Z"}}"#,
            #"{"type":"event_msg","timestamp":"2026-01-01T00:00:01Z","payload":{"type":"user_message","client_id":"child-inherited","message":"inherited prompt"}}"#,
            #"{"type":"event_msg","timestamp":"\#(childTimestamp)","payload":{"type":"user_message","client_id":"child-new","message":"new prompt"}}"#
        ].joined(separator: "\n").write(to: child, atomically: true, encoding: .utf8)

        try writeParsedCache(
            cacheURL: cacheURL,
            files: [
                cachedParentFile(path: emptyParent, messages: []),
                cachedParentFile(path: inheritedParent, messages: [
                    (timestamp: "2026-01-01T00:00:01Z", text: "inherited prompt")
                ])
            ]
        )

        for _ in 0..<8 {
            let snapshot = AIMessageCounter(homeURL: home, cacheURL: cacheURL).makeSnapshot(days: 1)
            XCTAssertEqual(snapshot.today?.codex, 1)
        }
    }

    func testCachedCodexSessionIndexDoesNotOverrideCurrentRolloutPaths() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("VibeMeterTests-\(UUID().uuidString)", isDirectory: true)
        let home = root.appendingPathComponent("home", isDirectory: true)
        let cacheURL = root.appendingPathComponent("cache.json")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: root)
        }

        let cachedDuplicateDirectory = home
            .appendingPathComponent(".codex", isDirectory: true)
            .appendingPathComponent("sessions", isDirectory: true)
            .appendingPathComponent("9999", isDirectory: true)
            .appendingPathComponent("12", isDirectory: true)
            .appendingPathComponent("31", isDirectory: true)
        try FileManager.default.createDirectory(at: cachedDuplicateDirectory, withIntermediateDirectories: true)
        let cachedDuplicateParent = cachedDuplicateDirectory.appendingPathComponent("cached-parent.jsonl")
        try #"{"type":"session_meta","timestamp":"2026-01-01T00:00:00Z","payload":{"session_id":"parent-session"}}"#
            .write(to: cachedDuplicateParent, atomically: true, encoding: .utf8)

        let today = DateFormatting.dayString(from: Date())
        let parts = today.split(separator: "-").map(String.init)
        let currentDirectory = home
            .appendingPathComponent(".codex", isDirectory: true)
            .appendingPathComponent("sessions", isDirectory: true)
            .appendingPathComponent(parts[0], isDirectory: true)
            .appendingPathComponent(parts[1], isDirectory: true)
            .appendingPathComponent(parts[2], isDirectory: true)
        try FileManager.default.createDirectory(at: currentDirectory, withIntermediateDirectories: true)

        let child = currentDirectory.appendingPathComponent("a-child.jsonl")
        let currentParent = currentDirectory.appendingPathComponent("z-parent.jsonl")
        let childTimestamp = ISO8601DateFormatter().string(from: Date())
        try [
            #"{"type":"session_meta","timestamp":"\#(childTimestamp)","payload":{"session_id":"child-session","forked_from_id":"parent-session","timestamp":"2026-01-01T00:00:02Z"}}"#,
            #"{"type":"event_msg","timestamp":"2026-01-01T00:00:01Z","payload":{"type":"user_message","client_id":"child-inherited","message":"inherited prompt"}}"#,
            #"{"type":"event_msg","timestamp":"\#(childTimestamp)","payload":{"type":"user_message","client_id":"child-new","message":"new prompt"}}"#
        ].joined(separator: "\n").write(to: child, atomically: true, encoding: .utf8)
        try [
            #"{"type":"session_meta","timestamp":"2026-01-01T00:00:00Z","payload":{"session_id":"parent-session"}}"#,
            #"{"type":"event_msg","timestamp":"2026-01-01T00:00:01Z","payload":{"type":"user_message","client_id":"parent-client","message":"inherited prompt"}}"#
        ].joined(separator: "\n").write(to: currentParent, atomically: true, encoding: .utf8)

        try writeParsedCache(
            cacheURL: cacheURL,
            files: [
                cachedParentFile(path: cachedDuplicateParent, messages: [])
            ]
        )

        let snapshot = AIMessageCounter(homeURL: home, cacheURL: cacheURL).makeSnapshot(days: 1)

        XCTAssertEqual(snapshot.today?.codex, 1)
    }

    private func makeSnapshot(dayCount: Int) -> AIMessageSnapshot {
        AIMessageSnapshot(
            updatedAt: Date(timeIntervalSince1970: 0),
            days: (1...dayCount).map { day in
                DailyMessageCount(
                    date: "2026-06-\(String(format: "%02d", day))",
                    codex: day,
                    claudeCode: day * 10,
                    codexTokens: DailyTokenUsage(input: day, cacheRead: 100, cacheCreation: 100, output: day),
                    claudeCodeTokens: DailyTokenUsage(input: day * 10, cacheRead: 0, cacheCreation: 0, output: day * 10)
                )
            }
        )
    }

    private func cachedParentFile(
        path: URL,
        messages: [(timestamp: String, text: String)]
    ) throws -> (String, [String: Any]) {
        let values = try path.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let parsedMessages = messages.enumerated().map { index, message in
            [
                "timestamp": message.timestamp,
                "timestampSeconds": ISODateParser.date(from: message.timestamp)?.timeIntervalSince1970 as Any,
                "day": DateFormatting.dayString(from: ISODateParser.date(from: message.timestamp)!),
                "clientID": "parent-client-\(index)",
                "fingerprint": MessagePrivacy.fingerprint(message.text)
            ] as [String: Any]
        }
        return (
            path.path,
            [
                "signature": [
                    "size": values.fileSize ?? 0,
                    "modifiedAt": values.contentModificationDate?.timeIntervalSince1970 ?? 0
                ],
                "parsed": [
                    "codexMetadata": [
                        "sessionID": "parent-session",
                        "forkedFromID": NSNull(),
                        "forkTimestamp": NSNull()
                    ],
                    "codexMessages": parsedMessages,
                    "codexTokenEvents": [],
                    "claudeMessages": [],
                    "claudeTokenRows": []
                ]
            ]
        )
    }

    private func writeParsedCache(cacheURL: URL, files: [(String, [String: Any])]) throws {
        var cacheFiles: [String: Any] = [:]
        for (path, value) in files {
            cacheFiles[path] = value
        }
        let cache: [String: Any] = [
            "version": 4,
            "files": cacheFiles
        ]
        let data = try JSONSerialization.data(withJSONObject: cache, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: cacheURL)
    }
}
