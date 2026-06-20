import XCTest
@testable import VibeMeter

final class LaunchAgentManagerTests: XCTestCase {
    func testLaunchAgentPlistRunsHeadlessRefreshEveryFiveMinutes() throws {
        let executableURL = URL(fileURLWithPath: "/Applications/VibeMeter.app/Contents/MacOS/VibeMeter")
        let homeURL = URL(fileURLWithPath: "/Users/tester", isDirectory: true)

        let data = try LaunchAgentConfiguration(
            label: "com.example.vibemeter.refresh",
            executableURL: executableURL,
            homeURL: homeURL
        ).plistData()

        let plist = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        )
        XCTAssertEqual(plist["Label"] as? String, "com.example.vibemeter.refresh")
        XCTAssertEqual(plist["StartInterval"] as? Int, 300)
        XCTAssertEqual(plist["RunAtLoad"] as? Bool, true)
        XCTAssertEqual(plist["KeepAlive"] as? Bool, false)
        XCTAssertEqual(
            plist["ProgramArguments"] as? [String],
            [
                "/Applications/VibeMeter.app/Contents/MacOS/VibeMeter",
                "--refresh-snapshot"
            ]
        )
        XCTAssertEqual(
            plist["StandardOutPath"] as? String,
            "/Users/tester/Library/Logs/VibeMeter/refresh.log"
        )
        XCTAssertEqual(
            plist["StandardErrorPath"] as? String,
            "/Users/tester/Library/Logs/VibeMeter/refresh-error.log"
        )
    }

    func testLaunchAgentManagerUsesUserLaunchAgentsDirectory() {
        let homeURL = URL(fileURLWithPath: "/Users/tester", isDirectory: true)
        let manager = LaunchAgentManager(
            executableURL: URL(fileURLWithPath: "/Applications/VibeMeter.app/Contents/MacOS/VibeMeter"),
            homeURL: homeURL,
            label: "com.example.vibemeter.refresh"
        )

        XCTAssertEqual(
            manager.plistURL.path,
            "/Users/tester/Library/LaunchAgents/com.example.vibemeter.refresh.plist"
        )
    }
}
