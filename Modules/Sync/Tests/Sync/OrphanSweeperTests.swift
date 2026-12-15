import Foundation
import Testing
import Events
import EventsTestSupport
@testable import Sync

/// Pins the safety gates of the orphaned-working-file sweep: only exact `.tmp_<UUID>`
/// artifacts older than the age threshold are reaped. `.rollback_<UUID>` replacement
/// backups (possibly the only copy of a replaced file) and user files that merely look
/// similar are never touched.
@Suite struct OrphanSweeperTests {

    private let anHourAndABit: TimeInterval = OrphanSweeper.minimumAge + 60

    private func node(_ name: String, in dir: String = "/root", age: TimeInterval?, isDirectory: Bool = false, children: [FileNode]? = nil) -> FileNode {
        FileNode(
            id: dir + "/" + name,
            name: name,
            isDirectory: isDirectory,
            children: children,
            modificationDate: age.map { Date().addingTimeInterval(-$0) }
        )
    }

    // MARK: - Name pattern

    @Test func testTempArtifactNameRequiresExactUUIDSuffix() {
        #expect(OrphanSweeper.isTempArtifactName(".tmp_\(UUID().uuidString)"))
        // Lowercase round-trips through UUID(uuidString:) too — still the same artifact.
        #expect(OrphanSweeper.isTempArtifactName(".tmp_\(UUID().uuidString.lowercased())"))

        #expect(!OrphanSweeper.isTempArtifactName(".tmp_notes.txt"))
        #expect(!OrphanSweeper.isTempArtifactName(".tmp_"))
        #expect(!OrphanSweeper.isTempArtifactName(".tmp_1234"))
        #expect(!OrphanSweeper.isTempArtifactName(".tmp_\(UUID().uuidString)x"))
        #expect(!OrphanSweeper.isTempArtifactName("tmp_\(UUID().uuidString)"))
        #expect(!OrphanSweeper.isTempArtifactName(".rollback_\(UUID().uuidString)"))
    }

    /// The names the stagers make are the names the sweep knows: a staging name it would reap, a
    /// backup it never does. Fails if a stager's spelling and the sweep's drift apart.
    @Test func theNamesStagersMakeAreTheNamesTheSweepKnows() {
        let temp = OrphanSweeper.newTempName(), rollback = OrphanSweeper.newRollbackName()
        #expect(OrphanSweeper.isTempArtifactName(temp) && !OrphanSweeper.isRollbackBackupName(temp))
        #expect(OrphanSweeper.isRollbackBackupName(rollback) && !OrphanSweeper.isTempArtifactName(rollback))
        #expect(temp != OrphanSweeper.newTempName(), "each name is fresh")
    }

    // MARK: - Candidate selection from pane trees

    @Test func testRecentTempArtifactIsKept() {
        let tmp = node(".tmp_\(UUID().uuidString)", age: 60)
        let scan = OrphanSweeper.findArtifacts(inTrees: [[tmp]], olderThan: Date().addingTimeInterval(-OrphanSweeper.minimumAge))
        #expect(scan.tempPaths.isEmpty)
    }

    @Test func testUnknownModificationDateIsKept() {
        // Deleting needs proof of age; a node with no date (e.g. mock-built trees) stays.
        let tmp = node(".tmp_\(UUID().uuidString)", age: nil)
        let scan = OrphanSweeper.findArtifacts(inTrees: [[tmp]], olderThan: .distantFuture)
        #expect(scan.tempPaths.isEmpty)
    }

    @Test func testRollbackBackupsAreNeverCandidatesRegardlessOfAge() {
        let backup = node(".rollback_\(UUID().uuidString)", age: anHourAndABit * 1000)
        let scan = OrphanSweeper.findArtifacts(inTrees: [[backup]], olderThan: .distantFuture)
        #expect(scan.tempPaths.isEmpty)
        #expect(scan.rollbackCount == 1)
    }

    @Test func testNestedArtifactsAreFoundAndDuplicatesAcrossTreesCollapse() {
        let tmp = node(".tmp_\(UUID().uuidString)", in: "/root/sub", age: anHourAndABit)
        let sub = node("sub", age: nil, isDirectory: true, children: [tmp])
        // Both panes showing the same folder must not list the artifact twice.
        let scan = OrphanSweeper.findArtifacts(inTrees: [[sub], [sub]], olderThan: Date().addingTimeInterval(-OrphanSweeper.minimumAge))
        #expect(scan.tempPaths == [tmp.id])
    }

    @Test func testTempDirectoryIsSweptWholeWithoutDescendingIntoIt() {
        let dirName = ".tmp_\(UUID().uuidString)"
        let child = node("partial.bin", in: "/root/" + dirName, age: anHourAndABit)
        let tmpDir = node(dirName, age: anHourAndABit, isDirectory: true, children: [child])
        let scan = OrphanSweeper.findArtifacts(inTrees: [[tmpDir]], olderThan: Date().addingTimeInterval(-OrphanSweeper.minimumAge))
        // The directory itself, not its contents — removing it takes the children along.
        #expect(scan.tempPaths == [tmpDir.id])
    }

    // MARK: - Removal

    @Test func testRemoveRefusesPathsThatAreNotTempArtifacts() {
        let fm = MockFileManager()
        let rollback = "/root/.rollback_\(UUID().uuidString)"
        let userFile = "/root/document.txt"
        fm.virtualDisk[rollback] = .init(isDirectory: false, attributes: nil, contents: nil)
        fm.virtualDisk[userFile] = .init(isDirectory: false, attributes: nil, contents: nil)

        // Defense in depth: even if such paths were handed in, they are not deleted.
        let removed = OrphanSweeper.removeTempArtifacts(atPaths: [rollback, userFile], fileManager: fm)

        #expect(removed.isEmpty)
        #expect(fm.virtualDisk[rollback] != nil)
        #expect(fm.virtualDisk[userFile] != nil)
        #expect(fm.trashedPaths.isEmpty)
        #expect(fm.attemptedRemovePaths.isEmpty)
    }

    @Test func testRemoveNeverUnlinksWhenTrashIsUnavailable() {
        // The sweep is Trash-only: a surviving `.tmp_` can be the only copy of a consumed source
        // (`replaceDestinationByMoving`'s double failure), so a failed trash must leave it on disk
        // for the next sweep, never unlink it.
        let fm = MockFileManager()
        fm.shouldFailTrash = true
        let tmp = "/root/.tmp_\(UUID().uuidString)"
        fm.virtualDisk[tmp] = .init(isDirectory: false, attributes: nil, contents: nil)

        let removed = OrphanSweeper.removeTempArtifacts(atPaths: [tmp], fileManager: fm)

        #expect(removed.isEmpty)
        #expect(fm.virtualDisk[tmp] != nil)      // survives, recoverable
        #expect(fm.attemptedRemovePaths.isEmpty) // removeItem never even attempted
    }

    /// A staging file the Trash refuses is reported at WARN once per launch, then Debug: every scan
    /// retries it, and on a volume with no Trash it can never succeed. Debug alone would leave no
    /// trace at the shipped level of a file the sweep could not clear.
    @MainActor
    @Test func anUntrashableStagingFileIsWarnedOncePerLaunch() async {
        let fm = MockFileManager()
        fm.shouldFailTrash = true
        let tmp = "/root/.tmp_\(UUID().uuidString)"
        fm.virtualDisk[tmp] = .init(isDirectory: false, attributes: nil, contents: nil)

        let log = LogCapture()
        OrphanSweeper.removeTempArtifacts(atPaths: [tmp], fileManager: fm)
        OrphanSweeper.removeTempArtifacts(atPaths: [tmp], fileManager: fm)
        let lines = await log.entries.filter { $0.message.contains(tmp) }

        #expect(lines.map(\.level) == [.warning, .debug],
                "\(lines.map(\.level)) — a sweep that can never clear this file should say so once at WARN, then quietly")
    }

    // MARK: - End to end on a real temp directory (the production data path:
    // buildTree-provided metadata drives candidate selection, then removal).

    @Test func testSweepRemovesOnlyOldTempArtifactsOnDisk() async throws {
        let fm = FileManager.default
        // Canonical root (see makeCanonicalTempRoot) so the paths the walk reports match
        // the expectations below.
        let root = try makeCanonicalTempRoot(prefix: "OrphanSweeperTests")
        defer { try? fm.removeItem(at: root) }
        let trash = ScratchTrash(in: root)

        let oldDate = Date().addingTimeInterval(-anHourAndABit)
        func makeFile(_ name: String, old: Bool) throws -> URL {
            let url = root.appendingPathComponent(name)
            try "partial".write(to: url, atomically: true, encoding: .utf8)
            if old {
                try fm.setAttributes([.modificationDate: oldDate], ofItemAtPath: url.path)
            }
            return url
        }

        let oldTmp = try makeFile(".tmp_\(UUID().uuidString)", old: true)
        let recentTmp = try makeFile(".tmp_\(UUID().uuidString)", old: false)
        let oldRollback = try makeFile(".rollback_\(UUID().uuidString)", old: true)
        let userTmpLookalike = try makeFile(".tmp_notes.txt", old: true)

        // An orphaned staging *directory* (crashed mid-directory-copy), old.
        let oldTmpDir = root.appendingPathComponent(".tmp_\(UUID().uuidString)")
        try fm.createDirectory(at: oldTmpDir, withIntermediateDirectories: true)
        try "partial".write(to: oldTmpDir.appendingPathComponent("inner.bin"), atomically: true, encoding: .utf8)
        try fm.setAttributes([.modificationDate: oldDate], ofItemAtPath: oldTmpDir.path)

        let tree = await FileSyncManager.buildTree(url: root, sortOption: .name)
        let scan = OrphanSweeper.findArtifacts(inTrees: [tree], olderThan: Date().addingTimeInterval(-OrphanSweeper.minimumAge))

        #expect(Set(scan.tempPaths) == [oldTmp.path, oldTmpDir.path])
        #expect(scan.rollbackCount == 1)

        let removed = OrphanSweeper.removeTempArtifacts(atPaths: scan.tempPaths, fileManager: trash)

        #expect(removed.count == 2)
        #expect(trash.names == [oldTmp.lastPathComponent, oldTmpDir.lastPathComponent].sorted(),
                "the swept artifacts left the tree but never reached the test's own Trash")
        #expect(!fm.fileExists(atPath: oldTmp.path))
        #expect(!fm.fileExists(atPath: oldTmpDir.path))
        #expect(fm.fileExists(atPath: recentTmp.path))
        #expect(fm.fileExists(atPath: oldRollback.path))
        #expect(fm.fileExists(atPath: userTmpLookalike.path))
    }

    /// FR61-B22: a Replace stages the user's original as `.tmp_<UUID>` by a rename, which keeps
    /// its old content date. After a crash there, the content date says "an hour old", but the
    /// rename was just now: the sweep checks the status-change time too and leaves it.
    @Test func aJustRenamedOriginalWithAnOldContentDateIsNotSwept() async throws {
        let fm = FileManager.default
        let root = try makeCanonicalTempRoot(prefix: "sweep-ctime")
        defer { try? fm.removeItem(at: root) }
        let trash = ScratchTrash(in: root)
        let original = root.appendingPathComponent("Budget.numbers")
        try "the only copy".write(to: original, atomically: true, encoding: .utf8)
        let old = Date().addingTimeInterval(-(OrphanSweeper.minimumAge + 600))
        try fm.setAttributes([.modificationDate: old], ofItemAtPath: original.path)
        let staged = root.appendingPathComponent(OrphanSweeper.newTempName())
        try fm.moveItem(at: original, to: staged)

        let cutoff = Date().addingTimeInterval(-OrphanSweeper.minimumAge)
        let tree = await FileSyncManager.buildTree(url: root, sortOption: .name)
        let scan = OrphanSweeper.findArtifacts(inTrees: [tree], olderThan: cutoff)
        #expect(scan.tempPaths == [staged.path], "premise: its content date alone calls it old")

        let removed = OrphanSweeper.removeTempArtifacts(atPaths: scan.tempPaths, fileManager: trash, olderThan: cutoff)

        #expect(removed.isEmpty)
        #expect(fm.fileExists(atPath: staged.path))
        #expect(trash.names.isEmpty)
    }

    /// The same, through the sweep a refresh runs: it passes its cutoff down, so the disk's
    /// status-change time is read, and the file is left with a line naming it.
    @MainActor
    @Test func theRefreshSweepLeavesAJustRenamedOriginal() async throws {
        let fm = FileManager.default
        let root = try makeCanonicalTempRoot(prefix: "sweep-ctime-refresh")
        defer { try? fm.removeItem(at: root) }
        let trash = ScratchTrash(in: root)
        let original = root.appendingPathComponent("Budget.numbers")
        try "the only copy".write(to: original, atomically: true, encoding: .utf8)
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-(OrphanSweeper.minimumAge + 600))],
                             ofItemAtPath: original.path)
        let staged = root.appendingPathComponent(OrphanSweeper.newTempName())
        try fm.moveItem(at: original, to: staged)

        let manager = FileSyncManager(fileManager: trash)
        manager.rawLeftTree = await FileSyncManager.buildTree(url: root, sortOption: .name)
        let log = LogCapture()
        #expect(manager.sweepOrphanedTempArtifacts(), "premise: the sweep looked")
        // Removal runs detached; the line naming the file is the sweep's own word that it looked
        // and left it. Bounded: 200 reads of the log, 50 ms apart.
        var said = false
        for _ in 0..<200 {
            said = await log.holds(.info, containing: "Sweep left \(staged.path)")
            if said || !trash.names.isEmpty { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(said, "the sweep never said it left the file")
        #expect(fm.fileExists(atPath: staged.path))
        #expect(trash.names.isEmpty, "the only copy of the original went to the Trash")
    }
}
