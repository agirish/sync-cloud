import Testing
import Foundation
@testable import Sync

/// Each caller of ``FileSyncManager/trashRetryingRefusal(_:fileManager:midTransfer:)`` that
/// handles ``FileSyncManager/ParkedByTrashRetry`` itself: the merge's emptied folder, the
/// copy-undo, and the redo of a delete. The helper's own tests prove it throws the park; these
/// prove each caller tells the user where the item now is and never counts it as left in place.
/// Real disk: the park is a real rename beside the item.
@Suite struct TrashRetryParkCallSiteTests {

    /// A Trash that refuses `strand` with a permission error and refuses any move back onto it,
    /// so the retry renames it aside and cannot rename it back. Everything else goes to a scratch
    /// Trash inside the test's root.
    private final class StrandingTrash: FileManager, @unchecked Sendable {
        let trash: ScratchTrash
        private let lock = NSLock()
        nonisolated(unsafe) private var _strand: String?
        var strand: String? {
            get { lock.lock(); defer { lock.unlock() }; return _strand }
            set { lock.lock(); _strand = newValue; lock.unlock() }
        }

        init(in base: URL) {
            trash = ScratchTrash(in: base)
            super.init()
        }

        private var refusal: NSError {
            NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)
        }

        override func trashItem(at url: URL,
                                resultingItemURL: AutoreleasingUnsafeMutablePointer<NSURL?>?) throws {
            if url.path == strand { throw refusal }
            try trash.trashItem(at: url, resultingItemURL: resultingItemURL)
        }

        override func moveItem(at srcURL: URL, to dstURL: URL) throws {
            if dstURL.path == strand { throw refusal }
            try super.moveItem(at: srcURL, to: dstURL)
        }
    }

    /// The one entry beside `url` the retry parked it as, or nil.
    private func parked(beside url: URL) -> URL? {
        let folder = url.deletingLastPathComponent()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.first { $0.contains("synccloud-trash-retry") }.map { folder.appendingPathComponent($0) }
    }

    @MainActor
    private func manager() -> FileSyncManager {
        let m = FileSyncManager()
        m.undoManager = UndoManager()
        m.collisionResolver = { _ in .merge }
        m.bulkCollisionResolver = { _ in (.keepBoth, false) }
        m.permanentDeleteConfirmer = { _ in
            Issue.record("a parked item reached the permanent-delete prompt"); return false
        }
        return m
    }

    /// A merge that empties its source folder trashes it. Parked instead, the user is shown its
    /// new name, and the merged files are where the merge put them.
    @MainActor
    @Test func aMergeSaysWhereItsParkedSourceFolderIs() async throws {
        let root = try makeCanonicalTempRoot(prefix: "park-merge")
        defer { try? FileManager.default.removeItem(at: root) }
        let src = root.appendingPathComponent("src/Reports")
        let dst = root.appendingPathComponent("dst/Reports")
        try writeText("a", src.appendingPathComponent("a.txt"))
        try writeText("b", dst.appendingPathComponent("b.txt"))
        let fm = StrandingTrash(in: root)
        fm.strand = src.path
        let m = manager()

        await m.moveItems(nodes: [FileNode(id: src.path, name: "Reports", isDirectory: true)],
                          toPath: dst.deletingLastPathComponent().path, fileManager: fm)

        #expect(FileManager.default.fileExists(atPath: dst.appendingPathComponent("a.txt").path))
        let parkedFolder = try #require(parked(beside: src), "the emptied folder wasn't parked")
        let error = try #require(m.currentError, "the park reached no alert")
        #expect(error.title == "Renamed, Not Deleted")
        #expect(error.path == parkedFolder.path, "the alert names a path that doesn't hold the folder")
    }

    /// The copy-undo's Trash parks the copy: the alert names where it is, nothing is permanently
    /// deleted, and the summary counts it apart from "left in place".
    @MainActor
    @Test func aCopyUndoCountsAParkedCopyApartFromLeftInPlace() async throws {
        let root = try makeCanonicalTempRoot(prefix: "park-copy-undo")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("src/park-copy-undo.txt")
        let destDir = root.appendingPathComponent("dst")
        try writeText("copied", source)
        try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
        let fm = StrandingTrash(in: root)
        let m = manager()

        await m.copyItems(nodes: [FileNode(id: source.path, name: source.lastPathComponent, isDirectory: false)],
                          toPath: destDir.path, fileManager: fm)
        let copy = destDir.appendingPathComponent(source.lastPathComponent)
        try #require(FileManager.default.fileExists(atPath: copy.path))

        fm.strand = copy.path
        m.undoManager?.undo()
        // The alert goes up mid-undo and the summary is logged at its end, so wait for both.
        await waitUntil("the copy-undo reported the park and ended") {
            m.currentError != nil && m.activeFileOperationsCount == 0
        }

        let parkedCopy = try #require(parked(beside: copy), "the copy wasn't parked")
        #expect(m.currentError?.title == "Renamed, Not Deleted")
        #expect(m.currentError?.path == parkedCopy.path)
        #expect(try String(contentsOf: parkedCopy, encoding: .utf8) == "copied", "the parked copy lost its bytes")
        let summary = await loggedLineOnDisk(
            containing: "0 left in place (changed or busy), 1 \(FileSyncManager.undoParkedKind)")
        #expect(summary != nil, "the summary counted the parked copy as left in place, or not at all")
    }

    /// Redoing a delete trashes the restored items again. One parked instead: the user is shown
    /// its new name, it is never permanently deleted, and the other still goes. Two items, so the
    /// action isn't "Move to Trash", the label `UndoRedoLogLabelTests` asserts is absent.
    @MainActor
    @Test func aRedoOfADeleteSaysWhereItsParkedItemIs() async throws {
        let root = try makeCanonicalTempRoot(prefix: "park-redo")
        defer { try? FileManager.default.removeItem(at: root) }
        let item = root.appendingPathComponent("docs/park-redo.txt")
        let other = root.appendingPathComponent("docs/park-redo-other.txt")
        try writeText("kept", item)
        try writeText("other", other)
        let fm = StrandingTrash(in: root)
        let m = manager()

        await m.deleteItems(at: [item.path, other.path], fileManager: fm)
        try #require(!FileManager.default.fileExists(atPath: item.path))
        m.undoManager?.undo()
        await waitUntil("the undo restored both items") {
            FileManager.default.fileExists(atPath: item.path) && FileManager.default.fileExists(atPath: other.path)
        }
        await waitUntil("the redo is registered") { m.undoManager?.canRedo == true }

        fm.strand = item.path
        m.undoManager?.redo()
        await waitUntil("the redo reported the park") { m.currentError != nil }
        await waitUntil("the redo trashed the other item") { !FileManager.default.fileExists(atPath: other.path) }

        let parkedItem = try #require(parked(beside: item), "the item wasn't parked")
        #expect(m.currentError?.title == "Renamed, Not Deleted")
        #expect(m.currentError?.path == parkedItem.path)
        #expect(try String(contentsOf: parkedItem, encoding: .utf8) == "kept")
    }
}
