import Foundation
import WidgetKit

enum AIMessageSnapshotRefresher {
    static let headlessArgument = "--refresh-snapshot"

    @discardableResult
    static func refresh(logPrefix: String = "[VibeMeter]") throws -> AIMessageSnapshot {
        let snapshot = AIMessageCounter { metrics in
            print("\(logPrefix) Refresh metrics: \(metrics.logSummary)")
        }.makeSnapshot(days: VibeMeterDisplayRange.maximumDayCount)
        try AIMessageSnapshotStore.save(snapshot)
        WidgetCenter.shared.reloadAllTimelines()
        return snapshot
    }
}
