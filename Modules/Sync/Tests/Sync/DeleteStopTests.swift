import Foundation
import Testing
@testable import Sync

/// A delete stopped midway asks nothing more (FR61 U11): before, the items it had found with no
/// Trash still brought up "Delete permanently?" after the user pressed Stop.
@MainActor
@Suite struct DeleteStopTests {

    /// A volume with no Trash, whose first refusal is followed by a Stop, as the user's click
    /// lands while the delete runs. The Stop is queued on the main queue, so it lands before the
    /// loop's next turn reads it (the loop hops to the main actor after each item).
    private final class NoTrashThenStop: FileManager, @unchecked Sendable {
        nonisolated(unsafe) var stop: (@Sendable () -> Void)?
        override func trashItem(at url: URL,
                                resultingItemURL: AutoreleasingUnsafeMutablePointer<NSURL?>?) throws {
            if let stop { self.stop = nil; DispatchQueue.main.async(execute: stop) }
            throw NSError(domain: NSCocoaErrorDomain, code: NSFeatureUnsupportedError)
        }
    }

    private final class Box: @unchecked Sendable { var manager: FileSyncManager? }

    @Test func aStoppedDeleteDoesNotAskToDeletePermanently() async throws {
        let root = try makeCanonicalTempRoot(prefix: "delete-stop")
        defer { try? FileManager.default.removeItem(at: root) }
        let a = root.appendingPathComponent("a.txt"), b = root.appendingPathComponent("b.txt")
        try writeText("a", a)
        try writeText("b", b)
        let m = FileSyncManager()
        m.syncHistoryStore = makeTempHistoryStore(prefix: "DeleteStop")
        defer { removeHistoryStoreFiles(m.syncHistoryStore) }
        var asked = 0
        m.permanentDeleteConfirmer = { _ in asked += 1; return true }
        let fm = NoTrashThenStop()
        let box = Box()
        box.manager = m
        fm.stop = { MainActor.assumeIsolated { box.manager?.activeProgress?.cancel() } }

        let outcome = await m.deleteItems(at: [a.path, b.path], fileManager: fm)
        #expect(outcome.stoppedShort, "the fixture's Stop never landed, so this proves nothing")
        #expect(asked == 0, "Stop was pressed, and the permanent delete was still asked")
        #expect(FileManager.default.fileExists(atPath: a.path) && FileManager.default.fileExists(atPath: b.path))
        #expect(m.banner?.message == "Stopped. One item that can’t be moved to the Trash was left where it is")
    }

    /// The control: unstopped, the same volume still asks, as before.
    @Test func anUnstoppedDeleteStillAsks() async throws {
        let root = try makeCanonicalTempRoot(prefix: "delete-nostop")
        defer { try? FileManager.default.removeItem(at: root) }
        let a = root.appendingPathComponent("a.txt")
        try writeText("a", a)
        let m = FileSyncManager()
        m.syncHistoryStore = makeTempHistoryStore(prefix: "DeleteStop")
        defer { removeHistoryStoreFiles(m.syncHistoryStore) }
        var asked = 0
        m.permanentDeleteConfirmer = { _ in asked += 1; return false }
        _ = await m.deleteItems(at: [a.path], fileManager: NoTrashThenStop())
        #expect(asked == 1)
    }
}
