import Testing
import Foundation
import EventsTestSupport
@testable import Sync

/// A move copies and removes its original only when the rename can't work across the boundary
/// (EXDEV). Any other refused rename fails the move with the original untouched and nothing at
/// the destination, as Finder refuses it; and a cross-volume move whose original is in use when
/// its Trash is tried, or that the Trash refuses, is reverted, never finished by a permanent
/// removal (FR60.1).
@Suite struct MoveRenameRefusalTests {

    /// Refuses every rename of `refused` with `error`; everything else goes to the mock.
    final class RenameRefusingDisk: ForwardingFileManaging<MockFileManager>, @unchecked Sendable {
        let refused: String
        let error: Error
        init(inner: MockFileManager, refusing path: String, with error: Error) {
            self.refused = path
            self.error = error
            super.init(inner: inner)
        }
        override func moveItem(at s: URL, to d: URL) throws {
            if s.path == refused { throw error }
            try inner.moveItem(at: s, to: d)
        }
    }

    private static func seeded(destinationExists: Bool) throws -> (MockFileManager, src: String, dst: String) {
        let fm = MockFileManager()
        let folder = "/dst-\(UUID().uuidString)"
        try fm.createDirectory(at: URL(fileURLWithPath: "/src"), withIntermediateDirectories: true)
        try fm.createDirectory(at: URL(fileURLWithPath: folder), withIntermediateDirectories: true)
        fm.virtualDisk["/src/data.bin"] = MockFileManager.FileStub(
            isDirectory: false, attributes: [.size: 100], contents: nil)
        if destinationExists {
            fm.virtualDisk["\(folder)/data.bin"] = MockFileManager.FileStub(
                isDirectory: false, attributes: [.size: 5], contents: nil)
        }
        return (fm, "/src/data.bin", "\(folder)/data.bin")
    }

    /// The refusals a same-volume rename can meet, each as Foundation wraps it.
    static let refusals: [(String, NSError)] = [
        ("no permission", NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError,
                                  userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))])),
        ("not permitted", NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))),
        ("busy", NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError,
                         userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(EBUSY))])),
    ]

    /// A refused rename, with and without an item to replace: the move throws that refusal, the
    /// original stays whole where it was, nothing is copied, and the destination is as it was.
    @Test(arguments: [false, true])
    func aRefusedRenameFailsTheMoveAndLeavesTheOriginal(destinationExists: Bool) throws {
        for (label, refusal) in Self.refusals {
            let (fm, src, dst) = try Self.seeded(destinationExists: destinationExists)
            let disk = RenameRefusingDisk(inner: fm, refusing: src, with: refusal)

            #expect(throws: (any Error).self, "\(label): the refused move reported success") {
                try FileSyncManager.safeMoveItem(at: URL(fileURLWithPath: src), to: URL(fileURLWithPath: dst),
                                                 fileManager: disk)
            }

            #expect(fm.virtualDisk[src]?.attributes?[.size] as? Int == 100,
                    "\(label): the original was removed by the copy fallback")
            #expect(fm.trashedPaths.isEmpty, "\(label): the original was put in the Trash")
            #expect(!fm.calledCopyItem, "\(label): a refused rename was answered with a copy")
            #expect(fm.virtualDisk[dst]?.attributes?[.size] as? Int == (destinationExists ? 5 : nil),
                    "\(label): the destination changed")
            #expect(!fm.virtualDisk.keys.contains { $0.contains(".tmp_") || $0.contains(".rollback_") },
                    "\(label): staging was left behind")
        }
    }

    /// The control: EXDEV beneath Foundation's wrapping still takes the copy path, so the test
    /// above is not passing because no fallback exists at all.
    @Test(arguments: [false, true])
    func aCrossDeviceRenameStillMovesByCopy(destinationExists: Bool) throws {
        let (fm, src, dst) = try Self.seeded(destinationExists: destinationExists)
        let exdev = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError,
                            userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(EXDEV))])
        let disk = RenameRefusingDisk(inner: fm, refusing: src, with: exdev)

        _ = try FileSyncManager.safeMoveItem(at: URL(fileURLWithPath: src), to: URL(fileURLWithPath: dst),
                                             fileManager: disk)

        #expect(fm.calledCopyItem)
        #expect(fm.virtualDisk[src] == nil)
        #expect(fm.trashedPaths.contains { $0.hasSuffix("/data.bin") }, "the original skipped the Trash")
        #expect(fm.virtualDisk[dst]?.attributes?[.size] as? Int == 100)
    }

    @Test func onlyEXDEVCountsAsACrossDeviceRename() {
        #expect(FileSyncManager.isCrossDeviceRenameFailure(POSIXError(.EXDEV)))
        #expect(FileSyncManager.isCrossDeviceRenameFailure(
            NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError,
                    userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(EXDEV))])))
        for (_, refusal) in Self.refusals {
            #expect(!FileSyncManager.isCrossDeviceRenameFailure(refusal))
        }
        #expect(!FileSyncManager.isCrossDeviceRenameFailure(CocoaError(.fileWriteFileExists)))
    }

    /// A cross-volume move whose original is in use when its Trash is tried: the original is
    /// never removed. The move fails, its copy is gone (or, for a replace, the replaced item is
    /// back), and a WARN line says it was reverted.
    @MainActor
    @Test(arguments: [false, true])
    func aCrossVolumeMoveWhoseOriginalIsBusyIsRevertedNotDeleted(destinationExists: Bool) async throws {
        let log = LogCapture()
        let (fm, src, dst) = try Self.seeded(destinationExists: destinationExists)
        fm.shouldFailMove = true    // EXDEV on the first rename → the copy path
        fm.trashErrorAlways = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError,
                                      userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(EBUSY))])

        #expect(throws: (any Error).self, "a move that left its original behind reported success") {
            try FileSyncManager.safeMoveItem(at: URL(fileURLWithPath: src), to: URL(fileURLWithPath: dst),
                                             fileManager: fm)
        }

        #expect(fm.calledCopyItem, "premise: the copy path never ran")
        #expect(!fm.attemptedRemovePaths.contains(src), "a busy original was sent to removeItem")
        #expect(fm.virtualDisk[src]?.attributes?[.size] as? Int == 100, "the original is gone")
        #expect(fm.virtualDisk[dst]?.attributes?[.size] as? Int == (destinationExists ? 5 : nil),
                "the move was not reverted at the destination")
        let line = destinationExists
            ? "Cross-volume replace of \(dst) reverted: the original at \(src) could not be moved to the Trash (in use or refused), so it was left in place and the item it replaced was put back"
            : "Cross-volume move of \(src) reverted: the original could not be moved to the Trash (in use or refused), so it was left in place and the copy at \(dst) was removed"
        #expect(await log.holds(.warning, containing: line))
    }

    /// The same for an original the Trash refuses for permission, past the re-registration retry
    /// (the park itself is refused): reverted, never permanently removed.
    @Test(arguments: [false, true])
    func aCrossVolumeMoveWhoseOriginalTheTrashRefusesIsRevertedNotDeleted(destinationExists: Bool) throws {
        let (fm, src, dst) = try Self.seeded(destinationExists: destinationExists)
        fm.shouldFailMove = true    // EXDEV on the first rename → the copy path; the park fails too
        fm.trashErrorAlways = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)

        #expect(throws: (any Error).self, "a move that left its original behind reported success") {
            try FileSyncManager.safeMoveItem(at: URL(fileURLWithPath: src), to: URL(fileURLWithPath: dst),
                                             fileManager: fm)
        }

        #expect(fm.calledCopyItem, "premise: the copy path never ran")
        // Not `attemptedRemovePaths`: the mock's move is a copy and a remove, so the retry's park
        // records one. The original still being there is what a removal would break.
        #expect(fm.virtualDisk[src]?.attributes?[.size] as? Int == 100, "the original is gone")
        #expect(fm.virtualDisk[dst]?.attributes?[.size] as? Int == (destinationExists ? 5 : nil),
                "the move was not reverted at the destination")
    }

    /// The control: a volume with no Trash still finishes a cross-volume move by removing the
    /// original, so the busy case above is told apart rather than every Trash failure reverting.
    @Test func aTrashlessVolumeStillRemovesTheOriginal() throws {
        let (fm, src, dst) = try Self.seeded(destinationExists: false)
        fm.shouldFailMove = true
        fm.shouldFailTrash = true   // ENOTSUP: no Trash here

        try FileSyncManager.safeMoveItem(at: URL(fileURLWithPath: src), to: URL(fileURLWithPath: dst),
                                         fileManager: fm)

        #expect(fm.virtualDisk[src] == nil)
        #expect(fm.virtualDisk[dst]?.attributes?[.size] as? Int == 100)
    }
}
