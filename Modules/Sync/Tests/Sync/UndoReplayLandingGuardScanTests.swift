import Foundation
import Testing

/// Every session undo and redo handler the Sync module registers checks
/// `undoReplayBlockedByLanding` first, as its doc promises (FR60.10).
///
/// A landing's re-derive holds no file-operation slot, so a handler fired then runs beside it.
/// Four of 26 checked; the rest raced the landing's walks, and a group whose parts disagreed came
/// back half undone. Read from the source because a new handler is a new closure no behavioural
/// test can know to drive: a handler's first line must be the check. `exempt` lists the ones that
/// touch nothing a landing reads, each with why. `LandingBlocksUndoGroupTests` drives two.
@Suite struct UndoReplayLandingGuardScanTests {
    static let sources = LogBufferReadScanTests.root.appendingPathComponent("Modules/Sync/Sources/Sync")

    /// Registrations per file that may skip the check.
    static let exempt: [String: Int] = [
        // Keep Separate's ⌘Z and ⇧⌘Z: the Duplicates lens's cards and kept-separate keys, which
        // no landing reads, in a step of their own.
        "FileSyncManager+Duplicates.swift": 2,
        // `dropRedo`'s throwaway: registered only to empty the redo stack, and taken out at once,
        // so its handler never runs.
        "FileSyncManager+RestructureApply.swift": 1,
    ]

    /// The line numbers in `text` of a registration whose handler doesn't check the flag first.
    static func unguarded(_ text: String) -> [Int] {
        let lines = text.components(separatedBy: "\n")
        return lines.indices.compactMap { i in
            guard lines[i].contains("registerUndo(withTarget:") else { return nil }
            let next = i + 1 < lines.count ? lines[i + 1] : ""
            return next.contains(".undoReplayBlockedByLanding(") && next.contains("guard !") ? nil : i + 1
        }
    }

    @Test func everySessionUndoHandlerChecksTheLandingFlagFirst() throws {
        let files = try FileManager.default.contentsOfDirectory(atPath: Self.sources.path).filter { $0.hasSuffix(".swift") }
        var registrations = 0
        var offenders: [String] = []
        for file in files {
            let text = try String(contentsOf: Self.sources.appendingPathComponent(file), encoding: .utf8)
            registrations += text.components(separatedBy: "registerUndo(withTarget:").count - 1
            let bare = Self.unguarded(text)
            if bare.count != Self.exempt[file, default: 0] {
                offenders += bare.map { "\(file):\($0)" }
            }
        }
        #expect(registrations >= 25, "the scan found \(registrations) registrations — it has stopped reading the sources")
        #expect(offenders.isEmpty, "\(offenders.sorted()) register an undo or redo whose handler doesn't start with `guard !….undoReplayBlockedByLanding(…)`")
    }

    /// Positive control: a guarded handler passes, a bare one doesn't.
    @Test func theScanTellsAGuardedHandlerFromABareOne() {
        #expect(Self.unguarded("""
            undoManager?.registerUndo(withTarget: self) { target in
                guard !target.undoReplayBlockedByLanding(actionName) else { return }
            """).isEmpty)
        #expect(Self.unguarded("""
            undoManager?.registerUndo(withTarget: self) { target in
                target.restoreFilingCards(cards)
                guard !target.undoReplayBlockedByLanding(actionName) else { return }
            """) == [1])
    }
}
