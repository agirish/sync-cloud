import Testing
import Foundation
import Events
import EventsTestSupport
@testable import Sync

/// A ⌘Z fired while a reorganization lands refuses its whole group, not just the move-undos that
/// checked before (FR60.10): a copy-undo and a delete-undo in one step leave the disk alone, claim
/// no file-operation slot, leave nothing to redo, and say so once, in one WARN line naming the
/// step and one banner. `UndoReplayLandingGuardScanTests` holds every handler to the check.
@Suite struct LandingBlocksUndoGroupTests {

    @MainActor
    @Test func aStepFiredMidLandingRefusesWholeAndSaysSoOnce() async throws {
        let log = LogCapture()
        let mockFM = MockFileManager()
        // Default event grouping: the redo registration inside undo() needs the event group.
        let manager = FileSyncManager.forTests(fileManager: mockFM)
        let undo = try #require(manager.undoManager)
        try mockFM.createDirectory(at: URL(fileURLWithPath: "/dst"), withIntermediateDirectories: true)
        try mockFM.createDirectory(at: URL(fileURLWithPath: "/trash"), withIntermediateDirectories: true)
        mockFM.virtualDisk["/dst/landing-copy.txt"] = .file(5)
        mockFM.virtualDisk["/trash/landing-deleted.txt"] = .file(7)

        // One step: a copy and a delete, as one ⌘Z.
        let copyArmed = manager.registerCopyUndo(
            items: [(source: URL(fileURLWithPath: "/src/landing-copy.txt"),
                     destination: URL(fileURLWithPath: "/dst/landing-copy.txt"), overwritten: nil)],
            actionName: "Landing Guard Step", fileManager: mockFM)
        let restoreArmed = manager.registerRestoreItems(
            urls: [URL(fileURLWithPath: "/dst/landing-deleted.txt")],
            trashedItems: [URL(fileURLWithPath: "/trash/landing-deleted.txt")],
            actionName: "Landing Guard Step", fileManager: mockFM)
        await copyArmed.value
        await restoreArmed.value
        await closeTheUndoEventGroup(undo)
        #expect(undo.undoActionName == "Landing Guard Step")

        manager.banner = nil
        manager.restructureLandingInProgress = true
        undo.undo()
        manager.restructureLandingInProgress = false

        #expect(manager.activeFileOperationsCount == 0, "a handler queued work while the landing ran")
        #expect(!undo.canRedo, "a refused step left something to redo")
        // A stray task gets a bounded beat to prove the point on disk (none should exist).
        await waitUntil("any stray undo work drains") { manager.activeFileOperationsCount == 0 }
        #expect(mockFM.virtualDisk["/dst/landing-copy.txt"] != nil, "the copy-undo removed the copy mid-landing")
        #expect(mockFM.virtualDisk["/dst/landing-deleted.txt"] == nil, "the delete-undo restored mid-landing")
        #expect(mockFM.virtualDisk["/trash/landing-deleted.txt"] != nil)

        let refusals = await log.entries.filter {
            $0.level == .warning && $0.message.contains("Undo (Landing Guard Step) fired while a reorganization is landing")
        }
        #expect(refusals.count == 1, "one ⌘Z, one line — got \(refusals.count)")
        #expect(manager.banner?.message
                == "Undo didn’t run while a reorganization was landing — that step is no longer in the undo history")
    }
}
