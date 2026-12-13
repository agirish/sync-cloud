import Testing
import Foundation
import AppKit
import Sync
import Settings
@testable import Dashboard

/// What the pane's verbs say on screen (FR61): a rename that refuses a taken name while the prompt
/// is still open, a ⌘V with nothing usable, and a Compress that left something out.
@MainActor
@Suite struct FileActionHandlerMessageTests {

    private func tempDir(_ label: String) throws -> URL {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("handler-messages-\(label)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: U5 — Rename refuses a taken name in the prompt

    @Test func theRenameCheckRefusesATakenNameButNotTheItemsOwn() throws {
        let dir = try tempDir("rename")
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data("a".utf8).write(to: dir.appendingPathComponent("Report.pdf"))
        try Data("b".utf8).write(to: dir.appendingPathComponent("Taken.pdf"))
        let node = FileNode(id: dir.appendingPathComponent("Report.pdf").path, name: "Report.pdf", isDirectory: false)

        let insensitive = FileActionHandler.renameNameCheck(for: node, fileManager: FileManager.default,
                                                            caseSensitiveVolume: false)
        #expect(insensitive("Taken.pdf") == "An item named “Taken.pdf” already exists in this folder.")
        #expect(insensitive("Report.pdf") == nil, "its own name is no change")
        #expect(insensitive("REPORT.pdf") == nil, "a change of case alone finds only itself")
        #expect(insensitive("Fresh.pdf") == nil)
        #expect(insensitive("a/b") != nil, "the app's name rule still runs")
        // Where case counts, a case variant is another item.
        let sensitive = FileActionHandler.renameNameCheck(for: node, fileManager: FileManager.default,
                                                          caseSensitiveVolume: true)
        #expect(sensitive("Taken.pdf") != nil)
    }

    /// The call site: the prompt gets the check that knows the folder, not the bare name rule,
    /// so a taken name is refused while what was typed is still in the field.
    @Test func renameHandsThePromptTheTakenNameCheck() throws {
        let dir = try tempDir("rename-site")
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data("a".utf8).write(to: dir.appendingPathComponent("Report.pdf"))
        try Data("b".utf8).write(to: dir.appendingPathComponent("Taken.pdf"))
        let node = FileNode(id: dir.appendingPathComponent("Report.pdf").path, name: "Report.pdf", isDirectory: false)
        var said: String??
        let handler = scratchHandler(FileSyncManager(), renamePrompter: { _, check in
            said = check("Taken.pdf")
            return nil
        })
        handler.beginRename(node)
        #expect(said == .some("An item named “Taken.pdf” already exists in this folder."))
    }

    // MARK: U15 — ⌘V with nothing usable says so

    @Test func pastingFilesThatAreGoneSaysSo() throws {
        let dir = try tempDir("paste-gone")
        defer { try? FileManager.default.removeItem(at: dir) }
        let board = scratchPasteboard("paste-gone")
        board.clearContents()
        let gone = dir.appendingPathComponent("gone.txt")
        try Data("x".utf8).write(to: gone)
        board.writeObjects([gone as NSURL])
        try FileManager.default.removeItem(at: gone)
        let manager = FileSyncManager()
        let handler = FileActionHandler(syncManager: manager, settings: scratchSettings(providers: []),
                                        defaults: ScratchDefaults("FileActionHandler"), pasteboard: board)
        handler.pasteClipboard(toPath: dir.path)
        #expect(manager.banner?.message == "The copied files are no longer there")
        #expect(manager.banner?.isRefusal == true)
    }

    @Test func pastingWithNothingCopiedSaysSo() {
        let board = scratchPasteboard("paste-none")
        board.clearContents()
        let manager = FileSyncManager()
        let handler = FileActionHandler(syncManager: manager, settings: scratchSettings(providers: []),
                                        defaults: ScratchDefaults("FileActionHandler"), pasteboard: board)
        handler.pasteClipboard(toPath: NSTemporaryDirectory())
        #expect(manager.banner?.message == "Nothing to paste")
    }

    // MARK: U1 — Compress keeps its partial-zip warning

    /// ditto exits 0 after skipping a folder it can't read; Compress warns, and the handler's
    /// success line used to replace the warning a moment later.
    @Test func aZipThatLeftSomethingOutKeepsItsWarning() async throws {
        let dir = try tempDir("compress-partial")
        let taxes = dir.appendingPathComponent("Taxes")
        let locked = taxes.appendingPathComponent("Locked")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        try Data("s".utf8).write(to: locked.appendingPathComponent("secret.txt"))
        try Data("w2".utf8).write(to: taxes.appendingPathComponent("W-2.pdf"))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
            try? FileManager.default.removeItem(at: dir)
        }
        let manager = FileSyncManager()
        manager.undoManager = UndoManager()
        let handler = scratchHandler(manager)
        handler.compress([FileNode(id: taxes.path, name: "Taxes", isDirectory: true, children: [])])
        await waitUntil("Compress to finish", timeout: 60) {
            manager.banner != nil || manager.currentError != nil
        }
        guard manager.currentError == nil else {
            // This macOS's ditto refused rather than skipped (hosted CI's image): no zip to warn about.
            print("aZipThatLeftSomethingOutKeepsItsWarning: ditto refused: \(manager.currentError?.message ?? "-")")
            return
        }
        // No wait needed for the success line: `compressItems` sets the warning and returns to the
        // handler's task with no suspension between, so any line it writes is already written.
        #expect(manager.banner?.severity == .warning, "banner: \(manager.banner?.message ?? "-")")
        #expect(manager.banner?.message.contains("leaves out what couldn’t be read") == true)
    }

    // MARK: U14 — the picker's recents hear only of a transfer that landed

    /// The destination picker records a recent from `onLanded`, so a transfer that lands nothing
    /// must never call it, and one that lands must. A copy of a file gone since the pick fails;
    /// the copy queued after it lands, and since file operations run one at a time, its `onLanded`
    /// comes after the failed one's would have.
    @Test func onLandedRunsOnlyForATransferThatLanded() async throws {
        let dir = try tempDir("landed")
        defer { try? FileManager.default.removeItem(at: dir) }
        let dst = dir.appendingPathComponent("dst")
        try FileManager.default.createDirectory(at: dst, withIntermediateDirectories: true)
        let real = dir.appendingPathComponent("real.txt")
        try Data("r".utf8).write(to: real)
        let gone = FileNode(id: dir.appendingPathComponent("gone.txt").path, name: "gone.txt", isDirectory: false)
        let here = FileNode(id: real.path, name: "real.txt", isDirectory: false)
        let manager = FileSyncManager()
        let handler = scratchHandler(manager)
        var landed: [String] = []

        handler.pasteItems([gone], toPath: dst.path, isCut: false, onLanded: { landed.append("gone") })
        handler.pasteItems([here], toPath: dst.path, isCut: false, onLanded: { landed.append("real") })
        await waitUntil("the landed copy to report", timeout: 30) { landed.contains("real") }
        #expect(landed == ["real"], "a copy that landed nothing told the picker it landed")
        #expect(FileManager.default.fileExists(atPath: dst.appendingPathComponent("real.txt").path))
    }
}
