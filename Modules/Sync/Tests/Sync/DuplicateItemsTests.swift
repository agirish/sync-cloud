import Foundation
import Testing
@testable import Sync

/// Finder's Duplicate (RD73): Finder's names, beside each item, nothing asked, and one ⌘Z that
/// trashes the copies. Real disk with a `ScratchTrash`: the claims are about where things end up.
@MainActor
@Suite struct DuplicateItemsTests {

    // MARK: Names

    private static func name(_ name: String, keepsExtension: Bool = true, taken: Set<String> = []) -> String {
        FileSyncManager.duplicateName(for: name, keepsExtension: keepsExtension, isTaken: { taken.contains($0) })
    }

    @Test func aFileIsNamedAsFinderNamesIt() {
        #expect(Self.name("Report.pdf") == "Report copy.pdf")
        #expect(Self.name("Report.pdf", taken: ["Report copy.pdf"]) == "Report copy 2.pdf")
        #expect(Self.name("Report.pdf", taken: ["Report copy.pdf", "Report copy 2.pdf"]) == "Report copy 3.pdf")
    }

    @Test func aCopyOfACopyCountsOnFromIt() {
        // The copy being duplicated holds “Report copy.pdf” itself, so it is always taken.
        #expect(Self.name("Report copy.pdf", taken: ["Report copy.pdf"]) == "Report copy 2.pdf")
        #expect(Self.name("Report copy 2.pdf", taken: ["Report copy.pdf", "Report copy 2.pdf"]) == "Report copy 3.pdf")
    }

    @Test func aFolderKeepsItsWholeNameAndAPackageItsExtension() {
        #expect(Self.name("v1.2", keepsExtension: false) == "v1.2 copy")
        #expect(Self.name("Taxes", keepsExtension: false) == "Taxes copy")
        #expect(Self.name("Deck.key") == "Deck copy.key")
        #expect(Self.name(".bashrc") == ".bashrc copy")
        #expect(Self.name("copy.txt") == "copy copy.txt", "a name that is only the word keeps it")
    }

    @Test func theUndoIsNamedAsFindersIs() {
        let a = FileNode(id: "/r/a.txt", name: "a.txt", isDirectory: false)
        let b = FileNode(id: "/r/b.txt", name: "b.txt", isDirectory: false)
        #expect(FileSyncManager.duplicateActionName([a]) == "Duplicate of “a.txt”")
        #expect(FileSyncManager.duplicateActionName([a, b]) == "Duplicate of 2 Items")
    }

    // MARK: On disk

    private func manager() -> FileSyncManager {
        let m = FileSyncManager()
        m.undoManager = UndoManager()
        m.permanentDeleteConfirmer = { _ in false }
        m.syncHistoryStore = makeTempHistoryStore(prefix: "DuplicateItems")
        return m
    }

    @Test func eachCopyLandsBesideItsItemUnaskedAndOneUndoTrashesThem() async throws {
        let root = try makeCanonicalTempRoot(prefix: "duplicate-items")
        defer { try? FileManager.default.removeItem(at: root) }
        let trash = ScratchTrash(in: root)
        let sub = root.appendingPathComponent("Sub")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        let a = root.appendingPathComponent("a.txt"), b = sub.appendingPathComponent("b.txt")
        let taken = root.appendingPathComponent("a copy.txt")
        try writeText("a", a)
        try writeText("b", b)
        try writeText("already here", taken)
        let m = manager()
        defer { removeHistoryStoreFiles(m.syncHistoryStore) }
        m.transferConfirmer = { _ in Issue.record("Duplicate asked to confirm the copy"); return false }
        let nodes = [a, b].map { FileNode(id: $0.path, name: $0.lastPathComponent, isDirectory: false) }

        let copied = await m.duplicateItems(nodes, fileManager: trash)
        #expect(copied.map(\.id) == nodes.map(\.id))
        let aCopy = root.appendingPathComponent("a copy 2.txt"), bCopy = sub.appendingPathComponent("b copy.txt")
        #expect(readText(aCopy) == "a")
        #expect(readText(bCopy) == "b")
        #expect(readText(taken) == "already here", "the name already taken is left alone")
        #expect(readText(a) == "a" && readText(b) == "b")
        #expect(m.undoManager?.undoActionName == "Duplicate of 2 Items")

        m.undoManager?.undo()
        await waitUntil("the undo drains") { m.activeFileOperationsCount == 0 }
        #expect(!entryExists(aCopy) && !entryExists(bCopy))
        #expect(readText(a) == "a" && readText(b) == "b" && readText(taken) == "already here")
    }

    @Test func aFolderIsDuplicatedWhole() async throws {
        let root = try makeCanonicalTempRoot(prefix: "duplicate-folder")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("Taxes")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try writeText("w2", folder.appendingPathComponent("W-2.pdf"))
        let m = manager()
        defer { removeHistoryStoreFiles(m.syncHistoryStore) }
        m.transferConfirmer = { _ in false }

        _ = await m.duplicateItems([FileNode(id: folder.path, name: "Taxes", isDirectory: true, children: [])],
                                   fileManager: ScratchTrash(in: root))
        #expect(readText(root.appendingPathComponent("Taxes copy/W-2.pdf")) == "w2")
        #expect(m.undoManager?.undoActionName == "Duplicate of “Taxes”")
    }

    @Test func aCopyChangedSinceStaysWhereItIsOnUndo() async throws {
        let root = try makeCanonicalTempRoot(prefix: "duplicate-changed")
        defer { try? FileManager.default.removeItem(at: root) }
        let a = root.appendingPathComponent("a.txt")
        try writeText("a", a)
        let m = manager()
        defer { removeHistoryStoreFiles(m.syncHistoryStore) }
        m.transferConfirmer = { _ in false }

        _ = await m.duplicateItems([FileNode(id: a.path, name: "a.txt", isDirectory: false)],
                                   fileManager: ScratchTrash(in: root))
        let copy = root.appendingPathComponent("a copy.txt")
        try writeText("edited since", copy)
        m.undoManager?.undo()
        await waitUntil("the undo drains") { m.activeFileOperationsCount == 0 }
        #expect(readText(copy) == "edited since", "an undo never trashes work done in the copy")
    }
}
