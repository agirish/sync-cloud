import Combine
import Testing
import Foundation
import Events
import EventsTestSupport
@testable import Sync

/// A bulk Sync run's ⌘Z is ONE operation: one registration for the whole run, so one queue slot,
/// one post-operation refresh of both panes and one capped `UndoRunLog` with one summary line, not
/// one of each per file (FR60.2). Its ⇧⌘Z is one operation too. Asserted per manager (the refresh
/// count) and by a summary only a single handler covering every item can write ("23 of 23"), so a
/// sibling suite's logging can't satisfy it.
@MainActor
@Suite(.serialized) struct BulkSyncUndoRegistrationTests {

    /// More than `UndoRunLog`'s 20-line cap, and odd, so the summary's count is this run's.
    static let count = 23

    private func makeRun(prefix: String) throws -> (FileSyncManager, MockFileManager, [String]) {
        let mockFM = MockFileManager()
        let manager = FileSyncManager.forTests(fileManager: mockFM, historyPrefix: prefix)
        try mockFM.createDirectory(at: URL(fileURLWithPath: "/src"), withIntermediateDirectories: true)
        try mockFM.createDirectory(at: URL(fileURLWithPath: "/dst"), withIntermediateDirectories: true)
        let names = (1...Self.count).map { "\(prefix)-\($0).txt" }
        for n in names { mockFM.virtualDisk["/src/\(n)"] = .file(10) }
        manager.differences = names.map { n in
            FileDifference(relativePath: n, leftItemPath: "/src/\(n)", rightItemPath: "/dst/\(n)",
                           type: .missingOnRight, action: .copyToRight, description: "Missing on right",
                           leftFileSize: 10)
        }
        return (manager, mockFM, names)
    }

    /// Counts `manager`'s pane refreshes from now on.
    private final class RefreshCount { var value = 0; var sink: AnyCancellable? }
    private func countRefreshes(of manager: FileSyncManager) -> RefreshCount {
        let count = RefreshCount()
        count.sink = manager.refreshSubject.sink { _ in count.value += 1 }
        return count
    }

    @Test func aBulkCopyRunUndoesAndRedoesAsOneOperation() async throws {
        let (manager, mockFM, names) = try makeRun(prefix: "BulkCopyUndoOne")
        defer { removeHistoryStoreFiles(manager.syncHistoryStore) }
        await manager.syncAll(direction: .copyToRight)
        for n in names { #expect(mockFM.virtualDisk["/dst/\(n)"] != nil) }
        func copiesLeft() -> Int { names.filter { mockFM.virtualDisk["/dst/\($0)"] != nil }.count }

        let log = LogCapture()
        let refreshes = countRefreshes(of: manager)
        manager.undoManager?.undo()
        #expect(manager.undoManager?.canUndo == false, "the run was registered as more than one step")
        await waitUntil("every copy removed") { copiesLeft() == 0 }
        await waitUntil("the undo's operation drains") { manager.activeFileOperationsCount == 0 }
        #expect(refreshes.value == 1, "one undo, one refresh — got \(refreshes.value)")
        #expect(await log.holds(.info, containing:
            "Undo (Sync run): removed \(Self.count) of \(Self.count) copied item(s)"))

        let redoLog = LogCapture()
        refreshes.value = 0
        manager.undoManager?.redo()
        await waitUntil("every copy made again") { copiesLeft() == Self.count }
        await waitUntil("the redo's operation drains") { manager.activeFileOperationsCount == 0 }
        #expect(refreshes.value == 1, "one redo, one refresh — got \(refreshes.value)")
        #expect(await redoLog.holds(.info, containing:
            "Redo (Sync run): copied \(Self.count) of \(Self.count) item(s)"))
        #expect(manager.undoManager?.canUndo == true, "the redo re-arms the run's undo")
    }

    @Test func aBulkMoveRunUndoesAndRedoesAsOneOperation() async throws {
        let (manager, mockFM, names) = try makeRun(prefix: "BulkMoveUndoOne")
        defer { removeHistoryStoreFiles(manager.syncHistoryStore) }
        await manager.syncAll(direction: .copyToRight, isMove: true, confirmed: true)
        func atSource() -> Int { names.filter { mockFM.virtualDisk["/src/\($0)"] != nil }.count }
        func atDestination() -> Int { names.filter { mockFM.virtualDisk["/dst/\($0)"] != nil }.count }
        #expect(atDestination() == Self.count)
        #expect(atSource() == 0)

        let log = LogCapture()
        let refreshes = countRefreshes(of: manager)
        manager.undoManager?.undo()
        #expect(manager.undoManager?.canUndo == false, "the run was registered as more than one step")
        await waitUntil("every item moved back") { atSource() == Self.count }
        await waitUntil("the undo's operation drains") { manager.activeFileOperationsCount == 0 }
        #expect(atDestination() == 0)
        #expect(refreshes.value == 1, "one undo, one refresh — got \(refreshes.value)")
        #expect(await log.holds(.info, containing:
            "Undo (Sync run): moved \(Self.count) of \(Self.count) item(s) back to source"))

        let redoLog = LogCapture()
        refreshes.value = 0
        manager.undoManager?.redo()
        await waitUntil("every item moved again") { atDestination() == Self.count }
        await waitUntil("the redo's operation drains") { manager.activeFileOperationsCount == 0 }
        #expect(atSource() == 0)
        #expect(refreshes.value == 1, "one redo, one refresh — got \(refreshes.value)")
        #expect(await redoLog.holds(.info, containing:
            "Redo (Sync run): moved \(Self.count) of \(Self.count) item(s)"))
    }
}
