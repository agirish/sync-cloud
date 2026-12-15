import Foundation
import Testing
@testable import Sync

/// Compress and Expand (RD74, SC, SD): Finder's names, the zip `ditto` makes, the folder an
/// archive expands to, nothing left half-made, and one ⌘Z that trashes only an unchanged result.
/// Real disk with a `ScratchTrash`.
@MainActor
@Suite struct ArchiveItemsTests {

    private func manager() -> FileSyncManager {
        let m = FileSyncManager()
        m.undoManager = UndoManager()
        m.permanentDeleteConfirmer = { _ in false }
        m.syncHistoryStore = makeTempHistoryStore(prefix: "ArchiveItems")
        return m
    }

    private static func node(_ url: URL, folder: Bool = false) -> FileNode {
        FileNode(id: url.path, name: url.lastPathComponent, isDirectory: folder, children: folder ? [] : nil)
    }

    /// The zip's entries, without `ditto`'s `__MACOSX` sidecars.
    private static func entries(_ zip: URL) throws -> [String] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        p.arguments = ["-Z1", zip.path]
        let out = Pipe()
        p.standardOutput = out
        try p.run()
        p.waitUntilExit()
        let text = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return text.split(separator: "\n").map(String.init).filter { !$0.hasPrefix("__MACOSX") }.sorted()
    }

    /// A blocking wait, out of the async test so the compiler allows it.
    private static func signalled(_ semaphore: DispatchSemaphore, within seconds: Double) -> Bool {
        semaphore.wait(timeout: .now() + seconds) == .success
    }

    private static func leftovers(in folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasPrefix(".tmp_") }
    }

    @Test func namesAreFinders() {
        let a = FileNode(id: "/r/Report.pdf", name: "Report.pdf", isDirectory: false)
        let b = FileNode(id: "/r/b.txt", name: "b.txt", isDirectory: false)
        #expect(FileSyncManager.compressBaseName(for: [a]) == "Report.pdf.zip")
        #expect(FileSyncManager.compressBaseName(for: [a, b]) == "Archive.zip")
        #expect(FileSyncManager.compressTitle(for: [a]) == "Compress “Report.pdf”")
        #expect(FileSyncManager.compressTitle(for: [a, b]) == "Compress 2 Items")
        #expect(FileSyncManager.expandBaseName(for: "Archive.zip") == "Archive")
        #expect(FileSyncManager.isExpandableArchive(FileNode(id: "/r/x.ZIP", name: "x.ZIP", isDirectory: false)))
        #expect(!FileSyncManager.isExpandableArchive(a))
    }

    @Test func oneFolderZipsUnderItsOwnNameAndExpandsBackWithoutNesting() async throws {
        let root = try makeCanonicalTempRoot(prefix: "archive-one")
        defer { try? FileManager.default.removeItem(at: root) }
        let taxes = root.appendingPathComponent("Taxes")
        try FileManager.default.createDirectory(at: taxes, withIntermediateDirectories: true)
        try writeText("w2", taxes.appendingPathComponent("W-2.pdf"))
        let m = manager()
        defer { removeHistoryStoreFiles(m.syncHistoryStore) }
        let trash = ScratchTrash(in: root)

        let zipPath = try #require(await m.compressItems([Self.node(taxes, folder: true)], fileManager: trash))
        let zip = URL(fileURLWithPath: zipPath)
        #expect(zip.lastPathComponent == "Taxes.zip")
        #expect(try Self.entries(zip) == ["Taxes/", "Taxes/W-2.pdf"])
        #expect(Self.leftovers(in: root).isEmpty)
        #expect(m.undoManager?.undoActionName == "Compress “Taxes”")

        // "Taxes" is taken, so the folder is "Taxes 2", holding the zip's one folder's content.
        let folder = try #require(await m.expandArchive(Self.node(zip), fileManager: trash))
        #expect((folder as NSString).lastPathComponent == "Taxes 2")
        #expect(readText(URL(fileURLWithPath: folder).appendingPathComponent("W-2.pdf")) == "w2",
                "Taxes.zip expands to its content, not to Taxes 2/Taxes")
        #expect(Self.leftovers(in: root).isEmpty)
        #expect(m.undoManager?.undoActionName == "Expand “Taxes.zip”")
    }

    /// FR61-B14: a folder's name has no extension, so a taken "Photos 2024.05" expands to
    /// "Photos 2024.05 2", as Finder names it, not "Photos 2024 2.05".
    @Test func aDottedFolderExpandsBesideItselfUnderAWholeNameNumber() async throws {
        let root = try makeCanonicalTempRoot(prefix: "archive-dotted")
        defer { try? FileManager.default.removeItem(at: root) }
        let photos = root.appendingPathComponent("Photos 2024.05")
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        try writeText("p", photos.appendingPathComponent("a.jpg"))
        let m = manager()
        defer { removeHistoryStoreFiles(m.syncHistoryStore) }
        let trash = ScratchTrash(in: root)

        let zip = try #require(await m.compressItems([Self.node(photos, folder: true)], fileManager: trash))
        let folder = try #require(await m.expandArchive(Self.node(URL(fileURLWithPath: zip)), fileManager: trash))
        #expect((folder as NSString).lastPathComponent == "Photos 2024.05 2")
    }

    @Test func severalItemsZipIntoArchiveAtTheTop() async throws {
        let root = try makeCanonicalTempRoot(prefix: "archive-several")
        defer { try? FileManager.default.removeItem(at: root) }
        let a = root.appendingPathComponent("a.txt"), b = root.appendingPathComponent("b.txt")
        try writeText("a", a)
        try writeText("b", b)
        try writeText("taken", root.appendingPathComponent("Archive.zip"))
        let m = manager()
        defer { removeHistoryStoreFiles(m.syncHistoryStore) }

        let zipPath = try #require(await m.compressItems([Self.node(a), Self.node(b)], fileManager: ScratchTrash(in: root)))
        #expect((zipPath as NSString).lastPathComponent == "Archive 2.zip")
        #expect(try Self.entries(URL(fileURLWithPath: zipPath)) == ["a.txt", "b.txt"])
        #expect(readText(a) == "a" && readText(b) == "b", "the originals are never touched")
        #expect(Self.leftovers(in: root).isEmpty, "the staging folder goes")
    }

    /// Compress and Expand write Sync History (FR61 U16): a `.compress` record per item naming
    /// the zip, an `.expand` record naming the folder, each under the run the receipt hands back.
    /// Unpaired with Undo Last Run, which cannot reverse either.
    @Test func compressAndExpandAreRecordedInSyncHistory() async throws {
        let root = try makeCanonicalTempRoot(prefix: "archive-history")
        defer { try? FileManager.default.removeItem(at: root) }
        let a = root.appendingPathComponent("a.txt"), b = root.appendingPathComponent("b.txt")
        try writeText("a", a)
        try writeText("b", b)
        let m = manager()
        defer { removeHistoryStoreFiles(m.syncHistoryStore) }
        let trash = ScratchTrash(in: root)

        let zipped = SyncRunReceipt()
        let zip = try #require(await m.compressItems([Self.node(a), Self.node(b)], fileManager: trash, receipt: zipped))
        let zipRun = try #require(zipped.runId, "the receipt names the run")
        let zipRecords = m.syncHistoryStore.recordsForRun(zipRun)
        #expect(zipRecords.map(\.action) == [.compress, .compress])
        #expect(Set(zipRecords.map(\.sourcePath)) == [a.path, b.path])
        #expect(zipRecords.allSatisfy { $0.destPath == zip })
        #expect(!zipped.showedWarning)
        #expect(m.lastSyncRunUndoPreview == nil, "Undo Last Run is not offered for a zip")

        let expanded = SyncRunReceipt()
        let folder = try #require(await m.expandArchive(Self.node(URL(fileURLWithPath: zip)), fileManager: trash,
                                                        receipt: expanded))
        let expandRecords = m.syncHistoryStore.recordsForRun(try #require(expanded.runId))
        #expect(expandRecords.map(\.action) == [.expand])
        #expect(expandRecords.first?.sourcePath == zip && expandRecords.first?.destPath == folder)
    }

    @Test func undoTrashesTheZipAndRedoBringsItBack() async throws {
        let root = try makeCanonicalTempRoot(prefix: "archive-undo")
        defer { try? FileManager.default.removeItem(at: root) }
        let a = root.appendingPathComponent("a.txt")
        try writeText("a", a)
        let m = manager()
        defer { removeHistoryStoreFiles(m.syncHistoryStore) }
        let trash = ScratchTrash(in: root)

        let zip = URL(fileURLWithPath: try #require(await m.compressItems([Self.node(a)], fileManager: trash)))
        m.undoManager?.undo()
        await waitUntil("the undo drains") { !entryExists(zip) && m.activeFileOperationsCount == 0 }
        #expect(!entryExists(zip))
        #expect(m.undoManager?.canRedo == true)

        m.undoManager?.redo()
        await waitUntil("the redo drains") { entryExists(zip) && m.activeFileOperationsCount == 0 }
        #expect(try Self.entries(zip) == ["a.txt"], "one file zips alone, not inside its folder")
        #expect(m.undoManager?.undoActionName == "Compress “a.txt”", "and it can be undone again")
    }

    @Test func oneFileExpandsBackToItselfAndSeveralIntoAFolder() async throws {
        let root = try makeCanonicalTempRoot(prefix: "archive-expand")
        defer { try? FileManager.default.removeItem(at: root) }
        let a = root.appendingPathComponent("a.txt"), b = root.appendingPathComponent("b.txt")
        try writeText("a", a)
        try writeText("b", b)
        let m = manager()
        defer { removeHistoryStoreFiles(m.syncHistoryStore) }
        let trash = ScratchTrash(in: root)

        let one = try #require(await m.compressItems([Self.node(a)], fileManager: trash))
        let back = try #require(await m.expandArchive(Self.node(URL(fileURLWithPath: one)), fileManager: trash))
        #expect((back as NSString).lastPathComponent == "a 2.txt", "a.txt.zip gives back the file, not a folder")
        #expect(readText(URL(fileURLWithPath: back)) == "a")

        let both = try #require(await m.compressItems([Self.node(a), Self.node(b)], fileManager: trash))
        let folder = try #require(await m.expandArchive(Self.node(URL(fileURLWithPath: both)), fileManager: trash))
        #expect((folder as NSString).lastPathComponent == "Archive")
        #expect(readText(URL(fileURLWithPath: folder).appendingPathComponent("b.txt")) == "b")
        #expect(Self.leftovers(in: root).isEmpty)
    }

    /// ditto writes a line per file it can't read. Past the pipe's 64 KB, a reader that waits for
    /// the exit first never gets one: Compress hung, holding the file-operation queue, until Cancel.
    @Test func aFolderOfUnreadableFilesFailsRatherThanHangs() async throws {
        let root = try makeCanonicalTempRoot(prefix: "archive-unreadable")
        let locked = root.appendingPathComponent("Locked")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        // About 200 bytes of stderr each, so well past 64 KB.
        for i in 0..<700 {
            let file = locked.appendingPathComponent("a-file-whose-name-takes-room-in-ditto-s-error-line-\(i).txt")
            try writeText("x", file)
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        }
        defer {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: locked.path)) ?? [] {
                try? FileManager.default.setAttributes([.posixPermissions: 0o644],
                                                       ofItemAtPath: locked.appendingPathComponent(name).path)
            }
            try? FileManager.default.removeItem(at: root)
        }
        let m = manager()
        defer { removeHistoryStoreFiles(m.syncHistoryStore) }

        var finished = false
        let run = Task { @MainActor in
            let made = await m.compressItems([Self.node(locked, folder: true)], fileManager: ScratchTrash(in: root))
            finished = true
            return made
        }
        await waitUntil("Compress comes back without a Cancel", timeout: 60) { finished }
        if !finished { m.activeProgress?.cancel() }
        #expect(await run.value == nil)
        let message = m.currentError?.message ?? ""
        #expect(message.contains("Permission denied") && message.contains("more like it"),
                "one line and a count, not 700 lines: \(message.prefix(300))")
        #expect(message.count < 1_000)
        #expect(Self.leftovers(in: root).isEmpty)
    }

    /// ditto runs with no thread of the shared pool held: more of them at once than the pool has
    /// threads, each held open reading a named pipe, and other work still runs. Waiting for ditto
    /// on a pool thread once stalled the whole run on a three-core machine.
    @Test func dittoRunsHoldNoPoolThread() async throws {
        let root = try makeCanonicalTempRoot(prefix: "archive-pool")
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("a.txt")
        try writeText("a", file)
        let zip = root.appendingPathComponent("a.zip")
        try await FileSyncManager.runDitto(["-c", "-k", file.path, zip.path], progress: Progress(totalUnitCount: 1))
        let bytes = try Data(contentsOf: zip)

        let count = ProcessInfo.processInfo.activeProcessorCount + 1
        let pipes = (0..<count).map { root.appendingPathComponent("held-\($0).zip") }
        for pipe in pipes { #expect(mkfifo(pipe.path, 0o600) == 0) }
        let runs = pipes.enumerated().map { index, pipe in
            Task.detached {
                try await FileSyncManager.runDitto(["-x", "-k", pipe.path, root.appendingPathComponent("out-\(index)").path],
                                                   progress: Progress(totalUnitCount: 1))
            }
        }
        // Each ditto waits for the pipe's writer, which comes only after the check below. The
        // check blocks the main thread rather than polling: a poll's own sleep needs the pool, so
        // with every pool thread held it would hang instead of failing.
        let ran = DispatchSemaphore(value: 0)
        Task.detached { ran.signal() }
        #expect(Self.signalled(ran, within: 30), "work on the pool runs while every ditto is held")

        for pipe in pipes {
            DispatchQueue.global().async {
                guard let writer = FileHandle(forWritingAtPath: pipe.path) else { return }
                writer.write(bytes)
                try? writer.close()
            }
        }
        for (index, run) in runs.enumerated() {
            _ = try await run.value
            #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("out-\(index)/a.txt").path))
        }
    }

    /// Compress twice before the first is done: the second waits in the queue, then takes Finder's
    /// next name. It once named its zip before queueing, and failed on the first one's name.
    @Test func aSecondCompressQueuedBehindTheFirstTakesTheNextName() async throws {
        let root = try makeCanonicalTempRoot(prefix: "archive-twice")
        defer { try? FileManager.default.removeItem(at: root) }
        let a = root.appendingPathComponent("a.txt")
        try writeText("a", a)
        let m = manager()
        defer { removeHistoryStoreFiles(m.syncHistoryStore) }
        let trash = ScratchTrash(in: root)

        async let first = m.compressItems([Self.node(a)], fileManager: trash)
        async let second = m.compressItems([Self.node(a)], fileManager: trash)
        let names = [await first, await second].map { $0.map { ($0 as NSString).lastPathComponent } }
        #expect(Set(names.compactMap { $0 }) == ["a.txt.zip", "a.txt 2.zip"], "made: \(names)")
        #expect(m.currentError == nil, "error: \(String(describing: m.currentError?.message))")
    }

    /// Records what each move renamed from, so a test can read the working names a run used.
    private final class MoveRecorder: FileManager, @unchecked Sendable {
        private let lock = NSLock()
        nonisolated(unsafe) private var _sources: [String] = []
        var sources: [String] { lock.withLock { _sources } }
        override func moveItem(at srcURL: URL, to dstURL: URL) throws {
            lock.withLock { _sources.append(srcURL.lastPathComponent) }
            try super.moveItem(at: srcURL, to: dstURL)
        }
    }

    /// A crash mid-run leaves the working name behind; only `.tmp_<UUID>` is swept, so every
    /// working name Compress and Expand rename from must be exactly that. The zip's was once
    /// `.tmp_<UUID>.zip`, which the sweep never takes.
    @Test func workingNamesAreOnesTheOrphanSweepTakes() async throws {
        let root = try makeCanonicalTempRoot(prefix: "archive-staging")
        defer { try? FileManager.default.removeItem(at: root) }
        let a = root.appendingPathComponent("a.txt"), b = root.appendingPathComponent("b.txt")
        try writeText("a", a)
        try writeText("b", b)
        let m = manager()
        defer { removeHistoryStoreFiles(m.syncHistoryStore) }
        let recorder = MoveRecorder()

        let one = try #require(await m.compressItems([Self.node(a)], fileManager: recorder))
        let both = try #require(await m.compressItems([Self.node(a), Self.node(b)], fileManager: recorder))
        _ = try #require(await m.expandArchive(Self.node(URL(fileURLWithPath: both)), fileManager: recorder))
        _ = one
        #expect(recorder.sources.count == 3, "moves: \(recorder.sources)")
        for name in recorder.sources {
            #expect(OrphanSweeper.isTempArtifactName(name), "“\(name)” would never be swept")
        }
    }

    /// A result whose tree couldn't be read when it was made (an unreadable folder in it) records
    /// `.indeterminate`; read the same way at ⌘Z, `==` called the two equal and trashed it, edits
    /// and all. "Couldn't tell" must refuse.
    @Test func aResultThatCouldNotBeReadStaysOnUndo() async throws {
        let root = try makeCanonicalTempRoot(prefix: "archive-unreadable-undo")
        let made = root.appendingPathComponent("Expanded")
        let locked = made.appendingPathComponent("Locked")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        try writeText("mine", made.appendingPathComponent("edited since.txt"))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
            try? FileManager.default.removeItem(at: root)
        }
        let m = manager()
        defer { removeHistoryStoreFiles(m.syncHistoryStore) }
        let trash = ScratchTrash(in: root)
        #expect(ItemIdentity.deepSnapshot(at: made, fileManager: trash) == .indeterminate, "the fixture must be unreadable")

        m.registerTrashCreatedItemUndo(made, identity: .indeterminate, actionName: "Expand “Expanded.zip”", fileManager: trash)
        m.undoManager?.undo()
        await waitUntil("the undo drains") { m.banner != nil && m.activeFileOperationsCount == 0 }
        #expect(entryExists(made), "an undo that can't read what it made leaves it")
        #expect(m.banner?.message.contains("couldn’t be read") == true, "banner: \(String(describing: m.banner?.message))")
    }

    /// ditto exits 0 after skipping a folder it can't read, and the zip simply lacks it. Compress
    /// reported that as made, with nothing to say a folder was missing. Not every macOS's ditto
    /// skips: on hosted CI's image it fails outright, and then the failure alert must name it.
    @Test func aZipMissingAnUnreadableFolderSaysSo() async throws {
        let root = try makeCanonicalTempRoot(prefix: "archive-partial")
        let taxes = root.appendingPathComponent("Taxes")
        let locked = taxes.appendingPathComponent("Locked")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        try writeText("s", locked.appendingPathComponent("secret.txt"))
        try writeText("w2", taxes.appendingPathComponent("W-2.pdf"))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
            try? FileManager.default.removeItem(at: root)
        }
        let m = manager()
        defer { removeHistoryStoreFiles(m.syncHistoryStore) }

        let receipt = SyncRunReceipt()
        guard let zip = await m.compressItems([Self.node(taxes, folder: true)], fileManager: ScratchTrash(in: root),
                                              receipt: receipt) else {
            // This ditto refused rather than skipped: no zip, an alert, nothing left. What it says
            // is ditto's own words, which this machine can't show, so it is printed, not checked.
            #expect(m.currentError != nil, "no zip and no alert")
            print("aZipMissingAnUnreadableFolderSaysSo: ditto refused: \(m.currentError?.message ?? "-")")
            #expect(Self.leftovers(in: root).isEmpty)
            return
        }
        #expect(try !Self.entries(URL(fileURLWithPath: zip)).contains("Taxes/Locked/secret.txt"), "ditto skips it")
        let message = m.banner?.message ?? ""
        #expect(message.contains("leaves out what couldn’t be read") && message.contains("Locked"), "banner: \(message)")
        #expect(m.banner?.severity == .warning)
        #expect(receipt.showedWarning, "the caller is told not to cover the warning with its success line (U1)")
    }

    @Test func dittoFailureMessageKeepsTheFirstLine() {
        #expect(FileSyncManager.dittoFailureMessage("", status: 1) == "ditto stopped with status 1.")
        #expect(FileSyncManager.dittoFailureMessage("ditto: a: Permission denied\n", status: 1) == "ditto: a: Permission denied")
        #expect(FileSyncManager.dittoFailureMessage("ditto: a: x\nditto: b: x\nditto: c: x\n", status: 1)
                == "ditto: a: x (and 2 more like it)")
    }

    @Test func aResultChangedSinceStaysOnUndo() async throws {
        let root = try makeCanonicalTempRoot(prefix: "archive-changed")
        defer { try? FileManager.default.removeItem(at: root) }
        let taxes = root.appendingPathComponent("Taxes")
        try FileManager.default.createDirectory(at: taxes, withIntermediateDirectories: true)
        try writeText("w2", taxes.appendingPathComponent("W-2.pdf"))
        let m = manager()
        defer { removeHistoryStoreFiles(m.syncHistoryStore) }
        let trash = ScratchTrash(in: root)

        let zip = URL(fileURLWithPath: try #require(await m.compressItems([Self.node(taxes, folder: true)], fileManager: trash)))
        let folder = URL(fileURLWithPath: try #require(await m.expandArchive(Self.node(zip), fileManager: trash)))
        try writeText("mine", folder.appendingPathComponent("added since.txt"))
        m.undoManager?.undo()
        await waitUntil("the undo drains") { m.banner != nil && m.activeFileOperationsCount == 0 }
        #expect(entryExists(folder), "an undo never trashes work done in what it made")
        #expect(m.banner?.message.contains("was changed since") == true, "banner: \(String(describing: m.banner?.message))")
    }

    /// A Trash that refuses for a reason other than having none (a busy item) is no reason to
    /// destroy anything: the zip stays for a retry, and no permanent delete is offered.
    @Test func aBusyTrashLeavesTheZipAndAsksNothing() async throws {
        let root = try makeCanonicalTempRoot(prefix: "archive-busy")
        defer { try? FileManager.default.removeItem(at: root) }
        let a = root.appendingPathComponent("a.txt")
        try writeText("a", a)
        let m = manager()
        defer { removeHistoryStoreFiles(m.syncHistoryStore) }
        var asked = false
        m.permanentDeleteConfirmer = { _ in asked = true; return true }

        let zip = URL(fileURLWithPath: try #require(await m.compressItems([Self.node(a)], fileManager: BusyTrash())))
        m.undoManager?.undo()
        await waitUntil("the undo drains") { m.banner != nil && m.activeFileOperationsCount == 0 }
        #expect(entryExists(zip), "a busy Trash leaves the zip for a retry")
        #expect(!asked, "no permanent delete is offered for a Trash that is only busy")
    }
}

/// A Trash that refuses every item as busy (EBUSY), as a provider mid-upload can.
private final class BusyTrash: FileManager, @unchecked Sendable {
    override func trashItem(at url: URL, resultingItemURL: AutoreleasingUnsafeMutablePointer<NSURL?>?) throws {
        throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError,
                      userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(EBUSY))])
    }
}
