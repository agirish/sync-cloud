import Testing
import Foundation
@testable import Sync

/// The folders filing makes, taken away again when nothing goes in them: a filing that fails
/// removes the ones it made, and ⌘Z's `removeIfEmpty` removes a folder only while it is empty.
/// Both by `rmdir`, so an item that lands in a folder meanwhile keeps it.
@Suite struct FilingFailedFolderCleanupTests {

    /// The real disk, except that a move or copy into `failingUnder` fails, as a full volume or
    /// a provider refusing would. Before failing it writes `arrivals`, as another app saving into
    /// a folder the filing just made would.
    private final class RefusingDisk: ForwardingFileManaging<FileManager>, @unchecked Sendable {
        let failingUnder: String
        let arrivals: [URL]
        init(failingUnder: String, arrivals: [URL] = []) {
            self.failingUnder = failingUnder
            self.arrivals = arrivals
            super.init(inner: .default)
        }
        private func refuse(_ dst: URL) throws {
            guard dst.path.hasPrefix(failingUnder + "/") else { return }
            for arrival in arrivals { try Data("x".utf8).write(to: arrival) }
            throw CocoaError(.fileWriteOutOfSpace)
        }
        override func moveItem(at s: URL, to d: URL) throws { try refuse(d); try super.moveItem(at: s, to: d) }
        override func copyItem(at s: URL, to d: URL) throws { try refuse(d); try super.copyItem(at: s, to: d) }
    }

    /// Records every `removeItem`, and lands a file in `landing` the moment one runs: the window
    /// between "it holds only a `.DS_Store`" and the folder's removal.
    private final class LandingDisk: ForwardingFileManaging<FileManager>, @unchecked Sendable {
        let landing: URL
        var removed: [String] = []
        init(landing: URL) {
            self.landing = landing
            super.init(inner: .default)
        }
        override func removeItem(at u: URL) throws {
            removed.append(u.path)
            try super.removeItem(at: u)
            try Data("x".utf8).write(to: landing)
        }
    }

    @MainActor
    private func file(_ src: URL, into dest: FilingDestination, on disk: FileManaging) async
        -> FileSyncManager.FilingApplyResult {
        let manager = FileSyncManager(fileManager: disk)
        let suggestion = FilingSuggestion(filePath: src.path, fileName: src.lastPathComponent,
                                          size: 512, modificationDate: nil, candidates: [])
        manager.filingSuggestions = [suggestion]
        return await manager.applyFilingSuggestion(suggestion, to: dest)
    }

    /// The move into a new account's year folder fails: both folders the filing made go again, the
    /// anchor it filed under (with its own file) stays, and the file is where it was.
    @MainActor
    @Test func aFailedFilingTakesAwayTheFoldersItMade() async throws {
        let root = try makeCanonicalTempRoot(prefix: "FilingFailedCleanup")
        defer { try? FileManager.default.removeItem(at: root) }
        let src = root.appendingPathComponent("Downloads/Statement.pdf")
        try writeBytes(src, bytes: 512)
        let anchor = root.appendingPathComponent("Documents/Banking")
        try writeBytes(anchor.appendingPathComponent("old.pdf"), bytes: 1)
        let account = anchor.appendingPathComponent("Checking 4821")
        let dest = FilingDestination(path: account.appendingPathComponent("2026").path,
                                     confidence: .high, reasons: [],
                                     newSegments: ["Checking 4821", "2026"])

        let result = await file(src, into: dest, on: RefusingDisk(failingUnder: account.path))

        #expect(result == .failed)
        #expect(FileManager.default.fileExists(atPath: src.path), "the file stays where it was")
        #expect(!FileManager.default.fileExists(atPath: account.path),
                "the account and year folders the failed filing made must go again")
        #expect(FileManager.default.fileExists(atPath: anchor.appendingPathComponent("old.pdf").path),
                "the folder it filed under was there before, and stays with its file")
    }

    /// Something lands in the new account folder while the filing runs: that folder stays, with
    /// what landed, and the year folder below it, holding only Finder's `.DS_Store`, still goes.
    @MainActor
    @Test func aFolderSomethingLandedInMeanwhileStays() async throws {
        let root = try makeCanonicalTempRoot(prefix: "FilingFailedCleanupKept")
        defer { try? FileManager.default.removeItem(at: root) }
        let src = root.appendingPathComponent("Downloads/Statement.pdf")
        try writeBytes(src, bytes: 512)
        let anchor = root.appendingPathComponent("Documents/Banking")
        try FileManager.default.createDirectory(at: anchor, withIntermediateDirectories: true)
        let account = anchor.appendingPathComponent("Checking 4821")
        let year = account.appendingPathComponent("2026")
        let dest = FilingDestination(path: year.path, confidence: .high, reasons: [],
                                     newSegments: ["Checking 4821", "2026"])
        let arrived = account.appendingPathComponent("Saved meanwhile.pdf")
        let disk = RefusingDisk(failingUnder: account.path,
                                arrivals: [arrived, year.appendingPathComponent(".DS_Store")])

        let result = await file(src, into: dest, on: disk)

        #expect(result == .failed)
        #expect(FileManager.default.fileExists(atPath: arrived.path),
                "a folder that is no longer empty is never removed, nor what is in it")
        #expect(!FileManager.default.fileExists(atPath: year.path),
                "a folder holding only Finder's .DS_Store counts as empty")
    }

    /// `removeIfEmpty` asks the disk it is given, not `FileManager.default`: a folder only the
    /// in-memory disk holds is removed from it.
    @Test func removeIfEmptyAsksTheDiskItIsGiven() throws {
        let mock = MockFileManager()
        let folder = "/Volumes/Nowhere-\(UUID().uuidString)/Checking 4821"
        try mock.createDirectory(at: URL(fileURLWithPath: folder), withIntermediateDirectories: false)

        FileSyncManager.removeIfEmpty([folder], fileManager: mock)

        #expect(!mock.fileExists(atPath: folder))
    }

    /// The race: a file lands after the listing found only a `.DS_Store`. The folder's removal is
    /// `rmdir`, which refuses, so the file and its folder stay. A recursive `removeItem` of the
    /// folder would delete the file with it.
    @Test func removeIfEmptyNeverDeletesWhatLandsAfterItsListing() throws {
        let root = try makeCanonicalTempRoot(prefix: "RemoveIfEmptyRace")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("2026")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("view".utf8).write(to: folder.appendingPathComponent(".DS_Store"))
        let landed = folder.appendingPathComponent("Statement.pdf")
        let disk = LandingDisk(landing: landed)

        FileSyncManager.removeIfEmpty([folder.path], fileManager: disk)

        #expect(disk.removed == [folder.appendingPathComponent(".DS_Store").path],
                "only the .DS_Store is removed as an item; the folder is never removed whole")
        #expect(FileManager.default.fileExists(atPath: landed.path),
                "what landed after the listing must survive")
    }
}
