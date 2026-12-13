import Testing
import Foundation
@testable import SyncCloud

/// ⌘Q during one-way sync's pass or answer: neither is in the sync manager's count, so the guard
/// adds it, and the warning names one-way sync.
@Suite struct OneWaySyncQuitGuardTests {
    @Test func aOneWayPassOrAnswerCountsAsAnOperationInFlight() {
        #expect(SyncCloudAppDelegate.oneWaySyncAQuitWouldInterrupt(isRunning: true, isAnswering: false))
        #expect(SyncCloudAppDelegate.oneWaySyncAQuitWouldInterrupt(isRunning: false, isAnswering: true))
        #expect(!SyncCloudAppDelegate.oneWaySyncAQuitWouldInterrupt(isRunning: false, isAnswering: false))

        #expect(SyncCloudAppDelegate.operationsAQuitWouldInterrupt(fileOperations: 0, oneWaySyncBusy: true) == 1)
        #expect(SyncCloudAppDelegate.operationsAQuitWouldInterrupt(fileOperations: 2, oneWaySyncBusy: true) == 3)
        #expect(SyncCloudAppDelegate.operationsAQuitWouldInterrupt(fileOperations: 0, oneWaySyncBusy: false) == 0)

        // With nothing else in flight, a one-way pass alone now asks before quitting.
        let count = SyncCloudAppDelegate.operationsAQuitWouldInterrupt(fileOperations: 0, oneWaySyncBusy: true)
        #expect(SyncCloudAppDelegate.quitDecision(activeOperations: count, warnBeforeQuit: true)
                == .warn(activeOperations: 1, hasUnsavedDocument: false))
    }

    @Test func theWarningNamesOneWaySync() {
        let alone = SyncCloudAppDelegate.quitWarningWords(fileOperations: 0, oneWaySyncBusy: true)
        #expect(alone.message == "One-Way Sync in Progress")
        #expect(alone.informative == "Quitting now stops one-way sync partway through the changes it is making.")

        let both = SyncCloudAppDelegate.quitWarningWords(fileOperations: 2, oneWaySyncBusy: true)
        #expect(both.message == "File Operations in Progress")
        #expect(both.informative == "Quitting now may cause data corruption or partial synchronization, "
                + "and stops one-way sync partway through the changes it is making.")

        // Unchanged when one-way sync is idle.
        let files = SyncCloudAppDelegate.quitWarningWords(fileOperations: 2, oneWaySyncBusy: false)
        #expect(files.message == "File Operations in Progress")
        #expect(files.informative == "Quitting now may cause data corruption or partial synchronization.")
    }

    /// The guard itself uses these: a pure helper nothing calls would pass forever.
    @Test func theQuitGuardCountsOneWaySync() throws {
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("MacApp/SyncCloudApp.swift"), encoding: .utf8)
        let start = try #require(source.range(of: "func applicationShouldTerminate(_ sender: NSApplication)"))
        let body = source[start.upperBound...]
        let busy = try #require(body.range(of: "oneWaySyncAQuitWouldInterrupt(isRunning: oneWaySync.isRunning, isAnswering: oneWaySync.isAnswering)"))
        let counted = try #require(body.range(of: "operationsAQuitWouldInterrupt(fileOperations: fileOperations, oneWaySyncBusy: oneWaySyncBusy)"))
        let decided = try #require(body.range(of: "Self.quitDecision(activeOperations: activeOperations"))
        let worded = try #require(body.range(of: "quitWarningWords(fileOperations: fileOperations, oneWaySyncBusy: oneWaySyncBusy)"))
        #expect(busy.lowerBound < counted.lowerBound && counted.lowerBound < decided.lowerBound && decided.lowerBound < worded.lowerBound)
    }
}
