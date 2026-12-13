import Combine
import Testing
import Foundation
@testable import Sync

/// Re-entrancy for the File All batch (`applyFilingBatch`).
///
/// Every sibling pass that writes files owns an in-flight latch: `isBulkSyncRunning` (`syncAll`,
/// `bulkCopyDifferencesLeftToRight`), `isApplyingRenames` (`applyRenamePlans`), `mergingGroupIDs`
/// (`mergeDuplicateGroup`), `filingRefineInFlight` / `filingTryAnotherInFlight` (the two Filing
/// round-trips). `isVerifyAllRunning` is a different pass's guard and says nothing about a second
/// batch.
///
/// The overlap is one gesture away: the File All sheet's button is one click from a second one
/// while the first batch waits on the file-operation queue, and both invocations file the same
/// ticked cards. A second run finds every source already moved,
/// fails `performFiling`'s source-exists guard, and reports "Couldn't file this item; it was left
/// in place" about files that were filed.
@Suite @MainActor struct FilingBatchReentrancyTests {

    /// Two loose files, each with a high-confidence filename-derived home: Matched, the kind File
    /// All files. Built by hand rather than scanned so eligibility is a property of the
    /// fixture and not of the router's current scoring.
    private func fixture(_ name: String) throws -> (root: URL, suggestions: [FilingSuggestion]) {
        let root = try makeCanonicalTempRoot(prefix: "FilingBatchReentrancy-\(name)")
        try writeBytes(root.appendingPathComponent("Documents/Vehicles/.keep"), bytes: 1)
        var suggestions: [FilingSuggestion] = []
        for file in ["Toyota Policy.pdf", "Toyota Registration.pdf"] {
            let src = root.appendingPathComponent("Downloads/\(file)")
            try writeBytes(src, bytes: 4096)
            let dest = FilingDestination(
                path: root.appendingPathComponent("Documents/Vehicles/Toyota").path,
                confidence: .high, reasons: ["name"], newSegments: ["Toyota"])
            suggestions.append(FilingSuggestion(filePath: src.path, fileName: file, size: 4096,
                                                modificationDate: nil, candidates: [dest],
                                                providerRoot: root.path))
        }
        #expect(suggestions.allSatisfy { $0.isMatched },
                "the fixture is not Matched, so this suite would never enter the batch at all")
        return (root, suggestions)
    }

    private func filed(_ root: URL, _ name: String) -> Bool {
        FileManager.default.fileExists(
            atPath: root.appendingPathComponent("Documents/Vehicles/Toyota/\(name)").path)
    }

    /// A second "File all" while the first is still running must be refused, not re-run.
    ///
    /// The overlap is forced rather than raced: an operation parked on the shared file-operation
    /// queue holds the first batch inside its very first move, so the second invocation is
    /// guaranteed to enter mid-batch. Without a latch it walks the same array, finds every source
    /// already moved, and reports each one as a failure that left the file in place.
    @Test func aSecondFileAllWhileTheFirstIsRunningIsRefused() async throws {
        let (root, suggestions) = try fixture("double")
        defer { try? FileManager.default.removeItem(at: root) }
        let m = FileSyncManager()
        m.filingSuggestions = suggestions

        // Every move the batch orders chains behind this park, so the first batch cannot finish
        // before the second one has entered.
        let gate = Flag(), gateTimedOut = Flag()
        let park = Task { @MainActor in
            await m.enqueueFileOperation { await parkUntilReleased(gate, timedOut: gateTimedOut) }
        }
        // The park is claimed on the main actor inside `enqueueFileOperation`; let it get there.
        await waitUntil("the parking operation claimed the file-operation queue") {
            m.activeFileOperationsCount > 0
        }

        // Whether each invocation found a batch already latched when it entered, compared as
        // "exactly one" because `async let` fixes no order. It proves the two overlapped; without
        // it a run where they didn't would look like one the latch refused.
        let firstSawLatch = Flag(), secondSawLatch = Flag()
        let entered = CallCounter()
        async let first: Void = { @MainActor in
            _ = entered.next()
            firstSawLatch.value = m.isFilingBatchRunning
            await m.applyFilingBatch(suggestions.map(FilingCardItem.single))
        }()
        async let second: Void = { @MainActor in
            _ = entered.next()
            secondSawLatch.value = m.isFilingBatchRunning
            await m.applyFilingBatch(suggestions.map(FilingCardItem.single))
        }()
        // Both invocations have entered, and one is inside its first move, queued behind the park.
        // Waited for, not pumped: a fixed count of main-actor turns under load can outlast the
        // park's ten seconds.
        await waitUntil("both batches entered and one queued its first move behind the park") {
            entered.value == 2 && m.activeFileOperationsCount >= 2
        }
        gate.value = true
        _ = await (first, second)
        _ = await park.value
        #expect(!gateTimedOut.value, "the parked operation timed out, so nothing was held open")

        #expect(filed(root, "Toyota Policy.pdf"))
        #expect(filed(root, "Toyota Registration.pdf"))
        let reported = m.currentError.map(String.init(describing:)) ?? "none"
        #expect(m.currentError == nil,
                "a file that was filed was reported as left in place: \(reported)")
        let banner = try #require(m.banner)
        #expect(banner.severity == .success,
                "the batch reported a failure it did not have: “\(banner.message)”")
        #expect(!banner.message.lowercased().contains("couldn’t be filed"),
                "the banner counts files that were filed as failures: “\(banner.message)”")
        let sawLatch = (firstSawLatch.value, secondSawLatch.value)
        #expect(firstSawLatch.value != secondSawLatch.value,
                "exactly one invocation should have found the other already running, but they saw \(sawLatch) — they never overlapped, so this test proved nothing")
    }

    /// The release covers the no-move exit too. `applyFilingBatch` returns early, above both
    /// banner assignments, when the batch produced no moves. Fails if the release moves out of its
    /// `defer` to after the banner: the latch leaks and "File all" is disabled for the session.
    @Test func aBatchThatMovedNothingStillReleasesTheLatch() async throws {
        let (root, suggestions) = try fixture("nomove")
        defer { try? FileManager.default.removeItem(at: root) }
        let m = FileSyncManager()
        m.filingSuggestions = suggestions

        // A destination that IS the file's current folder: `performFiling` answers `.noMoveNeeded`,
        // so the batch collects no moves and returns early, saying only that the files were
        // already home, a banner the no-move exit alone sets.
        let inPlace = suggestions.map { s in
            s.replacingCandidates([FilingDestination(
                path: URL(fileURLWithPath: s.filePath).deletingLastPathComponent().path,
                confidence: .high, reasons: ["name"], newSegments: [])])
        }
        try #require(inPlace.allSatisfy { $0.isMatched })
        // Listed as the sheet showed them: the batch files only cards the list still holds.
        m.filingSuggestions = inPlace
        await m.applyFilingBatch(inPlace.map(FilingCardItem.single))
        m.filingSuggestions = suggestions
        try #require(m.banner?.message.hasSuffix("already in place — nothing to move.") == true,
                     "the fixture took a move's banner path, so it is not the no-move exit: \(m.banner?.message ?? "none")")
        #expect(!m.isFilingBatchRunning, "a batch that moved nothing kept the latch")

        // …and the session is not disabled: a real batch still files.
        await m.applyFilingBatch(suggestions.map(FilingCardItem.single))
        #expect(filed(root, "Toyota Policy.pdf"),
                "the next batch was refused by a latch the no-move exit never released")
        #expect(filed(root, "Toyota Registration.pdf"))
        #expect(!m.isFilingBatchRunning, "the latch outlived the batch that took it")
        #expect(m.banner?.severity == .success)
        #expect(m.currentError == nil)
    }

    /// And the early exits must not take the latch either: a refused or empty batch leaves nothing
    /// behind. `isVerifyAllRunning` is the refusal the batch already had; an empty scope is the
    /// other pre-latch return.
    @Test func aRefusedOrEmptyBatchLeavesNoLatchBehind() async throws {
        let (root, suggestions) = try fixture("earlyexit")
        defer { try? FileManager.default.removeItem(at: root) }
        let m = FileSyncManager()
        m.filingSuggestions = suggestions

        await m.applyFilingBatch([])
        #expect(!m.isFilingBatchRunning)

        m.isVerifyAllRunning = true
        await m.applyFilingBatch(suggestions.map(FilingCardItem.single))
        #expect(m.banner?.severity == .warning)
        #expect(!m.isFilingBatchRunning)
        m.isVerifyAllRunning = false

        // Proof the two refusals above did not simply disarm the batch: it still files.
        await m.applyFilingBatch(suggestions.map(FilingCardItem.single))
        #expect(filed(root, "Toyota Policy.pdf"))
        #expect(filed(root, "Toyota Registration.pdf"))
    }

    // MARK: FR61 U7 — one alert for the batch's failures, and Stop between files

    /// Each failure used to replace the last alert, so only the last file was named.
    @Test func aBatchsFailuresAreSaidOnceAndAllNamed() async throws {
        let (root, suggestions) = try fixture("failures")
        defer { try? FileManager.default.removeItem(at: root) }
        for s in suggestions { try FileManager.default.removeItem(atPath: s.filePath) }
        let m = FileSyncManager()
        m.filingSuggestions = suggestions
        // Every alert the batch raised, in order: one, not one per file each replacing the last.
        var shown: [String] = []
        let watch = m.$currentError.sink { if let e = $0 { shown.append(e.message) } }
        defer { watch.cancel() }
        await m.applyFilingBatch(suggestions.map(FilingCardItem.single))
        let error = try #require(m.currentError)
        #expect(error.message == "Couldn’t file 2 files: “Toyota Policy.pdf”, “Toyota Registration.pdf”. They were left in place.")
        #expect(shown == [error.message], "alerts raised: \(shown)")
        #expect(m.banner?.message.hasPrefix("Couldn’t file 2 files") == true)
        #expect(m.activeProgress == nil, "the batch's progress outlived it")
    }

    @Test func theFailureAlertCapsItsList() {
        let error = SyncError.filingBatchFailed(names: (1...7).map { "\($0).pdf" }, firstPath: nil, firstReason: "gone")
        #expect(error.message == "Couldn’t file 7 files: “1.pdf”, “2.pdf”, “3.pdf”, “4.pdf”, “5.pdf” and 2 more. They were left in place.")
    }

    /// The batch shows progress with Stop, and Stop ends it between files: the first file, already
    /// on its way, lands; the second is never touched, and the banner says so.
    @Test func stopEndsTheBatchBetweenFiles() async throws {
        let (root, suggestions) = try fixture("stop")
        defer { try? FileManager.default.removeItem(at: root) }
        let m = FileSyncManager()
        m.filingSuggestions = suggestions
        let gate = Flag(), gateTimedOut = Flag()
        let park = Task { @MainActor in
            await m.enqueueFileOperation { await parkUntilReleased(gate, timedOut: gateTimedOut) }
        }
        await waitUntil("the park claimed the queue") { m.activeFileOperationsCount > 0 }
        let batch = Task { @MainActor in await m.applyFilingBatch(suggestions.map(FilingCardItem.single)) }
        await waitUntil("the first file queued behind the park") { m.activeFileOperationsCount >= 2 }
        let progress = try #require(m.activeProgress, "the batch shows no progress, so nothing offers Stop")
        #expect(progress.isCancellable)
        progress.cancel()
        gate.value = true
        await batch.value
        _ = await park.value
        #expect(!gateTimedOut.value)
        #expect(filed(root, "Toyota Policy.pdf"), "the file under way lands")
        #expect(!filed(root, "Toyota Registration.pdf"), "Stop didn't end the batch")
        #expect(m.banner?.message.hasSuffix("; stopped before 1 file") == true, "banner: \(m.banner?.message ?? "-")")
        #expect(m.activeProgress == nil)
    }

    /// A run already holding the capsule keeps it, and its Stop: the batch files beside it rather
    /// than taking the Stop that belongs to the run.
    @Test func aBatchLeavesAnotherRunsStopAlone() async throws {
        let (root, suggestions) = try fixture("other-run")
        defer { try? FileManager.default.removeItem(at: root) }
        let m = FileSyncManager()
        m.filingSuggestions = suggestions
        let running = Progress(totalUnitCount: 10)
        m.activeProgress = running
        await m.applyFilingBatch(suggestions.map(FilingCardItem.single))
        #expect(m.activeProgress === running, "the batch took the running copy's Stop")
        #expect(filed(root, "Toyota Policy.pdf") && filed(root, "Toyota Registration.pdf"))
        m.activeProgress = nil
    }
}
