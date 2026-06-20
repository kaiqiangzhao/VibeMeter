import Darwin
import AppKit
import SwiftUI

@main
struct VibeMeterApp: App {
    init() {
        if ProcessInfo.processInfo.arguments.contains(AIMessageSnapshotRefresher.headlessArgument) {
            Self.refreshSnapshotAndExit()
        }
        Self.refreshSnapshotOnLaunch()
    }

    var body: some Scene {
        WindowGroup(AppText.appName) {
            ContentView()
                .frame(minWidth: 520, minHeight: 420)
                .background(WindowTitleHider())
        }
        .defaultSize(width: 1240, height: 900)
    }

    private static func refreshSnapshotOnLaunch() {
        DispatchQueue.global(qos: .utility).async {
            do {
                try AIMessageSnapshotRefresher.refresh(logPrefix: "[VibeMeter] Launch")
            } catch {
                print("[VibeMeter] Launch refresh failed: \(error.localizedDescription)")
            }
        }
    }

    private static func refreshSnapshotAndExit() -> Never {
        do {
            try AIMessageSnapshotRefresher.refresh(logPrefix: "[VibeMeter] Background")
            exit(0)
        } catch {
            fputs("[VibeMeter] Background refresh failed: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }
}

private struct WindowTitleHider: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            view.window?.titleVisibility = .hidden
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            nsView.window?.titleVisibility = .hidden
        }
    }
}
