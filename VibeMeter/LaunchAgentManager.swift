import Foundation

struct LaunchAgentConfiguration {
    static var defaultLabel: String {
        if let bundleIdentifier = Bundle.main.bundleIdentifier,
           !bundleIdentifier.isEmpty {
            return "\(bundleIdentifier).refresh"
        }
        return "com.example.vibemeter.refresh"
    }

    static let defaultIntervalSeconds = 5 * 60

    var label = Self.defaultLabel
    let executableURL: URL
    let homeURL: URL
    var intervalSeconds = defaultIntervalSeconds

    var logsDirectoryURL: URL {
        homeURL
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Logs", isDirectory: true)
            .appendingPathComponent("VibeMeter", isDirectory: true)
    }

    func plistData() throws -> Data {
        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [
                executableURL.path,
                AIMessageSnapshotRefresher.headlessArgument
            ],
            "StartInterval": intervalSeconds,
            "RunAtLoad": true,
            "KeepAlive": false,
            "StandardOutPath": logsDirectoryURL.appendingPathComponent("refresh.log").path,
            "StandardErrorPath": logsDirectoryURL.appendingPathComponent("refresh-error.log").path
        ]

        return try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    }
}

enum LaunchAgentError: LocalizedError {
    case executableUnavailable
    case launchctlFailed(arguments: [String], output: String)

    var errorDescription: String? {
        switch self {
        case .executableUnavailable:
            return "Cannot find the app executable."
        case .launchctlFailed(let arguments, let output):
            let command = (["launchctl"] + arguments).joined(separator: " ")
            return "\(command) failed: \(output)"
        }
    }
}

final class LaunchAgentManager: @unchecked Sendable {
    private let executableURL: URL
    private let homeURL: URL
    private let fileManager: FileManager
    private let label: String

    init(
        executableURL: URL? = Bundle.main.executableURL,
        homeURL: URL = FileManager.default.homeDirectoryForCurrentUser,
        fileManager: FileManager = .default,
        label: String = LaunchAgentConfiguration.defaultLabel
    ) {
        self.executableURL = executableURL ?? URL(fileURLWithPath: "")
        self.homeURL = homeURL
        self.fileManager = fileManager
        self.label = label
    }

    var plistURL: URL {
        homeURL
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("LaunchAgents", isDirectory: true)
            .appendingPathComponent("\(label).plist")
    }

    var isEnabled: Bool {
        fileManager.fileExists(atPath: plistURL.path)
    }

    func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try install()
        } else {
            try uninstall()
        }
    }

    func install() throws {
        guard !executableURL.path.isEmpty else {
            throw LaunchAgentError.executableUnavailable
        }

        let configuration = LaunchAgentConfiguration(label: label, executableURL: executableURL, homeURL: homeURL)
        try fileManager.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fileManager.createDirectory(at: configuration.logsDirectoryURL, withIntermediateDirectories: true)
        try configuration.plistData().write(to: plistURL, options: [.atomic])

        _ = try? runLaunchctl(["bootout", serviceTarget])
        try runLaunchctl(["bootstrap", "gui/\(getuid())", plistURL.path])
    }

    func uninstall() throws {
        _ = try? runLaunchctl(["bootout", serviceTarget])
        if fileManager.fileExists(atPath: plistURL.path) {
            try fileManager.removeItem(at: plistURL)
        }
    }

    private var serviceTarget: String {
        "gui/\(getuid())/\(label)"
    }

    private func runLaunchctl(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments

        let outputPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = outputPipe

        try process.run()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            let data = outputPipe.fileHandleForReading.readDataToEndOfFile()
            let output = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw LaunchAgentError.launchctlFailed(arguments: arguments, output: output)
        }
    }
}
