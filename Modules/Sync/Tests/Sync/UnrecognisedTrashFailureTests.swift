import Foundation
import Testing
@testable import Sync

/// FR60.14: only a volume with no Trash may be offered a permanent delete. A Trash failure nothing
/// here recognises, such as a File Provider's own error, keeps the item where it is as a retryable
/// failure. It used to reach "Delete permanently?", one click from destroying a file a retry would
/// have trashed.
@Suite struct UnrecognisedTrashFailureTests {

    /// An error from a domain nothing here reads: what a File Provider can throw.
    static func providerError() -> NSError {
        NSError(domain: "NSFileProviderErrorDomain", code: -1005)
    }

    // MARK: The allowlist

    @Test func onlyTheNoTrashShapesCount() {
        let unsupported = NSError(domain: NSCocoaErrorDomain, code: NSFeatureUnsupportedError)
        let enotsup = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOTSUP))
        let eopnotsupp = NSError(domain: NSPOSIXErrorDomain, code: Int(EOPNOTSUPP))
        let wrapped = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError,
                              userInfo: [NSUnderlyingErrorKey: enotsup])
        for error in [unsupported, enotsup, eopnotsupp, wrapped] {
            #expect(FileSyncManager.isNoTrashFailure(error), "\(error)")
        }
        let others: [NSError] = [
            Self.providerError(),
            NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError),
            NSError(domain: NSPOSIXErrorDomain, code: Int(EBUSY)),
            NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError),
            NSError(domain: NSPOSIXErrorDomain, code: Int(EIO)),
        ]
        for error in others {
            #expect(!FileSyncManager.isNoTrashFailure(error), "escalatable to a permanent delete: \(error)")
        }
    }

    /// Something transient anywhere in the chain wins over a no-Trash code beside it.
    @Test func aTransientCauseBesideANoTrashCodeIsNotNoTrash() {
        let busy = NSError(domain: NSPOSIXErrorDomain, code: Int(EBUSY))
        let outer = NSError(domain: NSCocoaErrorDomain, code: NSFeatureUnsupportedError,
                            userInfo: [NSUnderlyingErrorKey: busy])
        #expect(!FileSyncManager.isNoTrashFailure(outer))
    }

    // MARK: Delete

    @MainActor
    @Test func deleteKeepsAFileTheTrashRefusesForAnUnrecognisedReason() async {
        let fm = MockFileManager()
        let manager = FileSyncManager(fileManager: fm)
        fm.virtualDisk["/docs/a.pdf"] = .file(100)
        fm.trashErrorAlways = Self.providerError()
        manager.trashViaWorkspace = { _ in [:] }
        manager.permanentDeleteConfirmer = { _ in
            Issue.record("an unrecognised Trash failure reached the permanent-delete prompt")
            return true
        }

        let outcome = await manager.deleteItems(at: ["/docs/a.pdf"], fileManager: fm)

        #expect(fm.virtualDisk["/docs/a.pdf"] != nil, "the file is gone")
        #expect(!fm.attemptedRemovePaths.contains("/docs/a.pdf"), "the file was sent to removeItem")
        #expect(outcome.permanentlyDeleted == 0)
        #expect(outcome.trashed == 0)
        #expect(manager.currentError != nil, "the refusal was not reported")
    }

    /// The other direction: a real Trash-less volume still asks, the case the prompt exists for.
    @MainActor
    @Test func deleteStillAsksOnAVolumeWithNoTrash() async {
        let fm = MockFileManager()
        let manager = FileSyncManager(fileManager: fm)
        fm.virtualDisk["/net/a.pdf"] = .file(100)
        fm.trashErrorAlways = NSError(domain: NSCocoaErrorDomain, code: NSFeatureUnsupportedError)
        manager.trashViaWorkspace = { _ in [:] }
        var asked: [String] = []
        manager.permanentDeleteConfirmer = { paths in asked = paths; return false }

        let outcome = await manager.deleteItems(at: ["/net/a.pdf"], fileManager: fm)

        #expect(asked == ["/net/a.pdf"])
        #expect(outcome.declined == 1)
        #expect(fm.virtualDisk["/net/a.pdf"] != nil)
    }

    // MARK: Cross-volume move

    /// The move's source cleanup: an unrecognised refusal reverts the move instead of removing
    /// the original.
    @Test func aCrossVolumeMoveWithAnUnrecognisedTrashFailureIsReverted() throws {
        let fm = MockFileManager()
        try fm.createDirectory(at: URL(fileURLWithPath: "/src"), withIntermediateDirectories: true)
        try fm.createDirectory(at: URL(fileURLWithPath: "/dst"), withIntermediateDirectories: true)
        fm.virtualDisk["/src/data.bin"] = .file(100)
        fm.shouldFailMove = true    // EXDEV on the first rename → the copy path
        fm.trashErrorAlways = Self.providerError()

        #expect(throws: (any Error).self) {
            try FileSyncManager.safeMoveItem(at: URL(fileURLWithPath: "/src/data.bin"),
                                             to: URL(fileURLWithPath: "/dst/data.bin"), fileManager: fm)
        }
        #expect(fm.calledCopyItem, "premise: the copy path never ran")
        #expect(!fm.attemptedRemovePaths.contains("/src/data.bin"), "the original was sent to removeItem")
        #expect(fm.virtualDisk["/src/data.bin"] != nil, "the original is gone")
        #expect(fm.virtualDisk["/dst/data.bin"] == nil, "the move was not reverted")
    }

    /// The same over an item it replaces: the replaced item comes back, the original stays.
    @Test func aCrossVolumeReplaceWithAnUnrecognisedTrashFailureIsReverted() throws {
        let fm = MockFileManager()
        try fm.createDirectory(at: URL(fileURLWithPath: "/src"), withIntermediateDirectories: true)
        try fm.createDirectory(at: URL(fileURLWithPath: "/dst"), withIntermediateDirectories: true)
        fm.virtualDisk["/src/data.bin"] = .file(100)
        fm.virtualDisk["/dst/data.bin"] = .file(5)
        fm.shouldFailMove = true    // EXDEV on the first rename → the copy path
        fm.trashErrorAlways = Self.providerError()

        #expect(throws: (any Error).self) {
            try FileSyncManager.safeMoveItem(at: URL(fileURLWithPath: "/src/data.bin"),
                                             to: URL(fileURLWithPath: "/dst/data.bin"), fileManager: fm)
        }
        #expect(fm.calledCopyItem, "premise: the copy path never ran")
        #expect(!fm.attemptedRemovePaths.contains("/src/data.bin"), "the original was sent to removeItem")
        #expect(fm.virtualDisk["/src/data.bin"]?.attributes?[.size] as? Int == 100, "the original is gone")
        #expect(fm.virtualDisk["/dst/data.bin"]?.attributes?[.size] as? Int == 5,
                "the replaced item was not put back")
    }

    // MARK: Undo

    @MainActor
    @Test func copyUndoLeavesACopyTheTrashRefusesForAnUnrecognisedReason() async throws {
        let manager = FileSyncManager.forTests(collision: .replace, bulk: (.replace, false))
        let fm = MockFileManager()
        try fm.createDirectory(at: URL(fileURLWithPath: "/src"), withIntermediateDirectories: true)
        try fm.createDirectory(at: URL(fileURLWithPath: "/dst"), withIntermediateDirectories: true)
        fm.virtualDisk["/src/f.txt"] = .file(100)
        manager.permanentDeleteConfirmer = { _ in
            Issue.record("an unrecognised Trash failure reached the permanent-delete prompt")
            return true
        }

        await manager.copyItems(nodes: [FileNode(id: "/src/f.txt", name: "f.txt", isDirectory: false)],
                                toPath: "/dst", fileManager: fm)
        try #require(fm.virtualDisk["/dst/f.txt"] != nil)

        fm.trashErrorOnce = Self.providerError()
        manager.banner = nil
        manager.undoManager?.undo()
        await waitUntil("the refusal surfaces") { manager.banner?.severity == .warning }
        await waitUntil("the undo drains") { manager.activeFileOperationsCount == 0 }

        #expect(manager.banner?.message.contains("was left in place") == true,
                "banner: \(manager.banner?.message ?? "none")")
        #expect(fm.virtualDisk["/dst/f.txt"] != nil)
        #expect(!fm.attemptedRemovePaths.contains("/dst/f.txt"))
    }

    /// New Folder's undo, the other undo path: the folder stays, with no prompt.
    @MainActor
    @Test func newFolderUndoLeavesAFolderTheTrashRefusesForAnUnrecognisedReason() async throws {
        let manager = FileSyncManager.forTests(collision: .replace, bulk: (.replace, false))
        let fm = MockFileManager()
        try fm.createDirectory(at: URL(fileURLWithPath: "/dst"), withIntermediateDirectories: true)
        try fm.createDirectory(at: URL(fileURLWithPath: "/dst/New Folder"), withIntermediateDirectories: true)
        manager.permanentDeleteConfirmer = { _ in
            Issue.record("an unrecognised Trash failure reached the permanent-delete prompt")
            return true
        }
        manager.registerCreateFolderUndo(url: URL(fileURLWithPath: "/dst/New Folder"), fileManager: fm)

        fm.trashErrorOnce = Self.providerError()
        manager.banner = nil
        manager.undoManager?.undo()
        await waitUntil("the refusal surfaces") { manager.banner?.severity == .warning }
        await waitUntil("the undo drains") { manager.activeFileOperationsCount == 0 }

        #expect(manager.banner?.message.contains("was left in place") == true,
                "banner: \(manager.banner?.message ?? "none")")
        #expect(fm.virtualDisk["/dst/New Folder"] != nil)
        #expect(!fm.attemptedRemovePaths.contains("/dst/New Folder"))
    }
}
