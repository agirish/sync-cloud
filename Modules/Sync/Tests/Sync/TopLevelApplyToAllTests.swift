import Foundation
import Testing
@testable import Sync

/// A copy or move of several items asks about file collisions once with "Apply to all", as Sync
/// All and a merge's children do (FR61 U6). Before, ten taken names were ten prompts.
@MainActor
@Suite struct TopLevelApplyToAllTests {

    private final class Asked { var single = 0; var bulk = 0 }

    private func manager(_ asked: Asked, bulk: (CollisionResolution, Bool)) -> FileSyncManager {
        let m = FileSyncManager()
        m.syncHistoryStore = makeTempHistoryStore(prefix: "TopLevelApplyToAll")
        m.collisionResolver = { _ in asked.single += 1; return .keepBoth }
        m.bulkCollisionResolver = { _ in asked.bulk += 1; return bulk }
        return m
    }

    private func fixture(_ prefix: String, files: [String], folders: [String] = []) throws -> (root: URL, nodes: [FileNode], dst: URL) {
        let root = try makeCanonicalTempRoot(prefix: prefix)
        let src = root.appendingPathComponent("src"), dst = root.appendingPathComponent("dst")
        for dir in [src, dst] { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        var nodes: [FileNode] = []
        // The folder first, so an "apply to all" that wrongly covered folders would show.
        for name in folders {
            for side in [src, dst] {
                try FileManager.default.createDirectory(at: side.appendingPathComponent(name), withIntermediateDirectories: true)
                try writeText(side.lastPathComponent, side.appendingPathComponent(name).appendingPathComponent("in.txt"))
            }
            nodes.append(FileNode(id: src.appendingPathComponent(name).path, name: name, isDirectory: true, children: []))
        }
        for name in files {
            try writeText("new", src.appendingPathComponent(name))
            try writeText("old", dst.appendingPathComponent(name))
            nodes.append(FileNode(id: src.appendingPathComponent(name).path, name: name, isDirectory: false))
        }
        return (root, nodes, dst)
    }

    @Test func severalFileCollisionsAreAskedOnceWithApplyToAll() async throws {
        let f = try fixture("apply-all", files: ["a.txt", "b.txt", "c.txt"])
        defer { try? FileManager.default.removeItem(at: f.root) }
        let asked = Asked()
        let m = manager(asked, bulk: (.keepBoth, true))
        defer { removeHistoryStoreFiles(m.syncHistoryStore) }

        let copied = await m.copyItems(nodes: f.nodes, toPath: f.dst.path, fileManager: ScratchTrash(in: f.root))
        #expect(copied.count == 3)
        #expect(asked.bulk == 1 && asked.single == 0, "bulk \(asked.bulk), single \(asked.single)")
        #expect(FileManager.default.fileExists(atPath: f.dst.appendingPathComponent("c 2.txt").path))
    }

    @Test func withoutApplyToAllEachFileIsAsked() async throws {
        let f = try fixture("apply-each", files: ["a.txt", "b.txt"])
        defer { try? FileManager.default.removeItem(at: f.root) }
        let asked = Asked()
        let m = manager(asked, bulk: (.skip, false))
        defer { removeHistoryStoreFiles(m.syncHistoryStore) }
        _ = await m.copyItems(nodes: f.nodes, toPath: f.dst.path, fileManager: ScratchTrash(in: f.root))
        #expect(asked.bulk == 2 && asked.single == 0)
    }

    @Test func aFolderStillAsksOnItsOwnAndOneItemKeepsThePlainPrompt() async throws {
        let f = try fixture("apply-folder", files: ["a.txt", "b.txt"], folders: ["Taxes"])
        defer { try? FileManager.default.removeItem(at: f.root) }
        let asked = Asked()
        let m = manager(asked, bulk: (.skip, true))
        defer { removeHistoryStoreFiles(m.syncHistoryStore) }
        _ = await m.copyItems(nodes: f.nodes, toPath: f.dst.path, fileManager: ScratchTrash(in: f.root))
        #expect(asked.single == 1, "the folder is asked on its own")
        #expect(asked.bulk == 1, "the files are asked once")

        let one = try fixture("apply-one", files: ["a.txt"])
        defer { try? FileManager.default.removeItem(at: one.root) }
        let asked1 = Asked()
        let m1 = manager(asked1, bulk: (.skip, true))
        defer { removeHistoryStoreFiles(m1.syncHistoryStore) }
        _ = await m1.copyItems(nodes: one.nodes, toPath: one.dst.path, fileManager: ScratchTrash(in: one.root))
        #expect(asked1.single == 1 && asked1.bulk == 0)
    }

    /// A folder meeting a file of its name asks on its own too: an "apply to all" given for the
    /// files never replaces a file with a whole folder unasked.
    @Test func aFolderOntoAFileIsNotCoveredByApplyToAll() async throws {
        let f = try fixture("apply-folder-on-file", files: ["a.txt", "b.txt"])
        defer { try? FileManager.default.removeItem(at: f.root) }
        let src = f.root.appendingPathComponent("src")
        try FileManager.default.createDirectory(at: src.appendingPathComponent("Notes"), withIntermediateDirectories: true)
        try writeText("in", src.appendingPathComponent("Notes/in.txt"))
        try writeText("a file", f.dst.appendingPathComponent("Notes"))
        let nodes = f.nodes + [FileNode(id: src.appendingPathComponent("Notes").path, name: "Notes", isDirectory: true, children: [])]
        let asked = Asked()
        let m = manager(asked, bulk: (.replace, true))
        defer { removeHistoryStoreFiles(m.syncHistoryStore) }
        let trash = ScratchTrash(in: f.root)
        _ = await m.copyItems(nodes: nodes, toPath: f.dst.path, fileManager: trash)
        #expect(asked.bulk == 1, "the files are asked once")
        #expect(asked.single == 1, "the folder onto a file was covered by the files' apply to all")
        #expect(trash.names == ["a (replaced).txt", "b (replaced).txt"], "the replaced files went to the test's Trash, not his")
    }
}
