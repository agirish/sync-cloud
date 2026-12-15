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

    // MARK: - FR61-B17: Automations and a filing's copies, as a card's filing

    private func automationRow(_ src: URL, into folder: URL, anchor: URL) -> AutomationDryRunRow {
        AutomationDryRunRow(id: src.path, fileName: src.lastPathComponent, ruleID: UUID(), ruleName: "r",
                            verdict: .wouldFile(destination: folder.lastPathComponent),
                            destinationDir: folder, destinationAnchor: anchor)
    }

    /// A rule's move that fails takes away the folders it made, as a card's filing does.
    @MainActor
    @Test func aFailedAutomationMoveTakesAwayTheFoldersItMade() async throws {
        let root = try makeCanonicalTempRoot(prefix: "AutomationFailedCleanup")
        defer { try? FileManager.default.removeItem(at: root) }
        let src = root.appendingPathComponent("Inbox/bill.pdf")
        try writeBytes(src, bytes: 64)
        let anchor = root.appendingPathComponent("Provider")
        try FileManager.default.createDirectory(at: anchor, withIntermediateDirectories: true)
        let bills = anchor.appendingPathComponent("Bills")
        let manager = FileSyncManager(fileManager: RefusingDisk(failingUnder: bills.path))

        let outcome = await manager.applyAutomationFiling(rows: [
            automationRow(src, into: bills.appendingPathComponent("2024"), anchor: anchor)])

        #expect(outcome.filed == 0 && outcome.failed == 1)
        #expect(FileManager.default.fileExists(atPath: src.path))
        #expect(!FileManager.default.fileExists(atPath: bills.path), "the rule's folders stayed behind, empty")
    }

    /// A rule whose folder is a document (a package) files nothing into it.
    @MainActor
    @Test func anAutomationNeverFilesIntoADocument() async throws {
        let root = try makeCanonicalTempRoot(prefix: "AutomationIntoPackage")
        defer { try? FileManager.default.removeItem(at: root) }
        let src = root.appendingPathComponent("Inbox/bill.pdf")
        try writeBytes(src, bytes: 64)
        let anchor = root.appendingPathComponent("Provider")
        let package = anchor.appendingPathComponent("Notes.rtfd")
        try writeBytes(package.appendingPathComponent("TXT.rtf"), bytes: 1)
        try #require(try package.resourceValues(forKeys: [.isPackageKey]).isPackage == true, "premise: a package")
        let manager = FileSyncManager(fileManager: FileManager.default)

        for folder in [package, package.appendingPathComponent("2024"), anchor.appendingPathComponent("New.rtfd")] {
            let outcome = await manager.applyAutomationFiling(rows: [automationRow(src, into: folder, anchor: anchor)])
            #expect(outcome.filed == 0, "filed into \(folder.lastPathComponent)")
            #expect(FileManager.default.fileExists(atPath: src.path))
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: package.path) == ["TXT.rtf"])
        #expect(!FileManager.default.fileExists(atPath: anchor.appendingPathComponent("New.rtfd").path))
    }

    private func statementCopy(to folder: String, account: String) -> FilingCopy {
        FilingCopy(path: folder, proposedName: nil,
                   account: FilingAccount(root: account, ending: "0012", institution: "fairmont",
                                          archived: false, kind: .statement))
    }

    /// A statement's copy to another account that fails takes away the year folder it made.
    @MainActor
    @Test func aFailedFilingCopyTakesAwayTheFolderItMade() async throws {
        let root = try makeCanonicalTempRoot(prefix: "FilingCopyFailedCleanup")
        defer { try? FileManager.default.removeItem(at: root) }
        let landed = root.appendingPathComponent("Docs/Brokerage 1746/03. Mar 2026.pdf")
        try writeBytes(landed, bytes: 40)
        let hsa = root.appendingPathComponent("Docs/HSA 0012")
        try FileManager.default.createDirectory(at: hsa, withIntermediateDirectories: true)
        let year = hsa.appendingPathComponent("2026")
        let manager = FileSyncManager(fileManager: RefusingDisk(failingUnder: year.path))

        let done = await manager.performFilingCopies(of: landed, copies: [statementCopy(to: year.path, account: hsa.path)],
                                                     providerRoot: nil)

        #expect(done.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: year.path), "the copy's folder stayed behind, empty")
        #expect(FileManager.default.fileExists(atPath: hsa.path), "the account was there before, and stays")
    }

    /// …and a copy whose folder is a document goes nowhere.
    @MainActor
    @Test func aFilingCopyNeverGoesIntoADocument() async throws {
        let root = try makeCanonicalTempRoot(prefix: "FilingCopyIntoPackage")
        defer { try? FileManager.default.removeItem(at: root) }
        let landed = root.appendingPathComponent("Docs/Brokerage 1746/03. Mar 2026.pdf")
        try writeBytes(landed, bytes: 40)
        let hsa = root.appendingPathComponent("Docs/HSA 0012")
        let package = hsa.appendingPathComponent("Notes.rtfd")
        try writeBytes(package.appendingPathComponent("TXT.rtf"), bytes: 1)
        let manager = FileSyncManager(fileManager: FileManager.default)

        let done = await manager.performFilingCopies(of: landed, copies: [statementCopy(to: package.path, account: hsa.path)],
                                                     providerRoot: nil)

        #expect(done.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: package.path) == ["TXT.rtf"])
    }
}
