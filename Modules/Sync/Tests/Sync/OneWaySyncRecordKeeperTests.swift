import Foundation
import Testing
@testable import Sync

/// A file that waits keeps what it had in the record, whichever of its recorded paths the wait
/// names. The planner names both today; the keeper doesn't count on it.
@Suite struct OneWaySyncRecordKeeperTests {

    /// Recorded before change times were kept: a pass that agrees takes iCloud's, 2,000.
    static func world() -> OneWayWorld {
        var world = OneWayWorld(files: ["Finance/a.pdf"])
        world.record.files[0].changed = nil
        world.update(.iCloud, "Finance/a.pdf") { $0.changed = 2_000 }
        return world
    }

    /// The change time recorded after a pass with nothing to do, and `waits` added to its plan.
    func changeTime(waiting waits: [OneWaySyncWait]) throws -> Int64? {
        let world = Self.world()
        let pass = world.pass()
        var plan = OneWaySyncPlanner.plan(pass)
        #expect(plan.steps.isEmpty && plan.waits.isEmpty)
        plan.waits = waits
        let record = OneWaySyncRecordKeeper.update(world.record, pass: pass, plan: plan, outcomes: [],
                                                   dropboxFolderID: { _ in nil }, now: pass.now)
        return try #require(record.files.first).changed
    }

    @Test func aFileThatWaitsByEitherPathKeepsWhatItHad() throws {
        #expect(try changeTime(waiting: []) == 2_000)
        #expect(try changeTime(waiting: [OneWaySyncWait(subject: .file(iCloudPath: "Finance/a.pdf", dropboxPath: nil),
                                                        reason: .editedInDropbox)]) == nil)
        // Dropbox's path as Dropbox compares names: letter case aside.
        #expect(try changeTime(waiting: [OneWaySyncWait(subject: .file(iCloudPath: nil, dropboxPath: "finance/A.pdf"),
                                                        reason: .editedInDropbox)]) == nil)
    }

    /// Another file's wait, or a conflicted copy of this one, holds nothing of it.
    @Test func anotherFilesWaitOrAConflictedCopyLeavesItSyncing() throws {
        #expect(try changeTime(waiting: [OneWaySyncWait(subject: .file(iCloudPath: "Finance/b.pdf", dropboxPath: "Finance/b.pdf"),
                                                        reason: .editedInDropbox)]) == 2_000)
        #expect(try changeTime(waiting: [OneWaySyncWait(
            subject: .file(iCloudPath: nil, dropboxPath: "Finance/a (Mac's conflicted copy 2026-12-15).pdf"),
            reason: .conflictedCopy(of: "Finance/a.pdf"))]) == 2_000)
    }
}
