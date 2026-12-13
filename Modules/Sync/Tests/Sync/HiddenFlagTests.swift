import Testing
import Foundation
@testable import Sync

/// The hidden flag (`chflags hidden`, `UF_HIDDEN`) hides an item as a leading dot does, as Finder
/// hides `bin`, `usr` and `private` at the top of the startup disk. Real-disk fixtures: the flag
/// is read through `.isHiddenKey`, which no mock answers.
@Suite struct HiddenFlagTests {

    private static func flag(_ url: URL) throws {
        // `lchflags`, so a link carries the flag itself, as `/etc` and `/tmp` do, never its target.
        try #require(lchflags(url.path, UInt32(UF_HIDDEN)) == 0)
    }

    private static func folder(_ name: String, in parent: URL) throws -> URL {
        let url = parent.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func file(_ name: String, in parent: URL) throws -> URL {
        let url = parent.appendingPathComponent(name)
        try Data("x".utf8).write(to: url)
        return url
    }

    /// The root of the startup disk in miniature: flagged `usr`, a flagged link `etc` to a plain
    /// folder, a plain `Users`, a dot file. The scan marks exactly the flagged two, the link on its
    /// own flag; the pane hides them and the dot file, and lists all four with Hidden Files on.
    /// Mutation: dropping `.isHiddenKey` from the scan's keys, or `hasHiddenFlag` from `isHidden`,
    /// leaves `usr` and `etc` listed.
    @Test func flaggedItemsAreMarkedByTheScanAndLeaveThePane() async throws {
        let root = try makeCanonicalTempRoot(prefix: "HiddenFlag")
        defer { try? FileManager.default.removeItem(at: root) }
        let usr = try Self.folder("usr", in: root)
        _ = try Self.file("bin-tool", in: usr)
        let privateEtc = try Self.folder("private-etc", in: root)
        try Self.flag(usr)
        let etc = root.appendingPathComponent("etc")
        try FileManager.default.createSymbolicLink(at: etc, withDestinationURL: privateEtc)
        try Self.flag(etc)
        _ = try Self.folder("Users", in: root)
        _ = try Self.file(".zshrc", in: root)
        // The target stays unflagged: what hides `etc` is the link's own flag.
        try #require((try privateEtc.resourceValues(forKeys: [.isHiddenKey])).isHidden == false)

        let tree = await FileSyncManager.buildTree(url: root, sortOption: .name,
                                                   linkedFolders: [:])
        let byName = Dictionary(uniqueKeysWithValues: tree.map { ($0.name, $0) })
        #expect(byName["usr"]?.hasHiddenFlag == true)
        #expect(byName["etc"]?.hasHiddenFlag == true)
        #expect(byName["Users"]?.hasHiddenFlag == nil)
        #expect(byName["private-etc"]?.hasHiddenFlag == nil)
        #expect(byName[".zshrc"]?.hasHiddenFlag == nil, "a dot name is hidden by its name; the flag adds nothing")
        #expect(byName["usr"]?.children?.first?.hasHiddenFlag == nil,
                "a flagged folder's children aren't flagged themselves")

        let shown = FileSyncManager.filterTree(tree, showHidden: false).map(\.name).sorted()
        #expect(shown == ["Users", "private-etc"])
        let all = FileSyncManager.filterTree(tree, showHidden: true).map(\.name).sorted()
        #expect(all == [".zshrc", "Users", "etc", "private-etc", "usr"])
    }

    /// Compare's differences hide what the pane hides: a difference at or below a flagged folder
    /// on either side, and come back with Hidden Files on. `usrx` shares `usr`'s first letters and
    /// stays: the match is by whole folder, not by prefix.
    /// Mutation: dropping the flagged-path filter keeps `usr/bin/tool` and `etc` listed.
    @Test func differencesBelowAFlaggedFolderFollowTheSwitch() {
        func diff(_ path: String) -> FileDifference {
            FileDifference(relativePath: path, leftItemPath: "/l/" + path, rightItemPath: "/r/" + path,
                           type: .missingOnRight, action: .copyToRight, description: "")
        }
        var usr = FileNode(id: "/l/usr", name: "usr", isDirectory: true,
                           children: [FileNode(id: "/l/usr/bin", name: "bin", isDirectory: true, children: [])])
        usr.hasHiddenFlag = true
        let left = [usr, FileNode(id: "/l/usrx", name: "usrx", isDirectory: true, children: [])]
        // Flagged on the right only: hidden all the same, as the right pane hides it.
        let right = [FileNode(id: "/r/etc", name: "etc", isDirectory: true, children: [], hasHiddenFlag: true)]
        let raw = [diff("usr/bin/tool"), diff("usr"), diff("etc"), diff("usrx/a"), diff("Users/me")]

        func listed(_ showHidden: Bool) -> [String] {
            FileSyncManager.computeFilteredState(
                rawLeftTree: left, rawRightTree: right, rawDifferences: raw, showHidden: showHidden,
                ignoredPaths: [], verifiedSameDifferenceIds: [], dropDriveDateNoise: false
            ).differences.map(\.relativePath)
        }
        #expect(listed(false) == ["usrx/a", "Users/me"])
        #expect(listed(true) == ["usr/bin/tool", "usr", "etc", "usrx/a", "Users/me"])
    }

    /// A flagged folder nested below plain ones is found by its full pane-relative path, and
    /// nothing below it is walked or reported.
    @Test func flaggedPathsAreRelativeToThePaneAndStopAtTheFlag() {
        let deep = FileNode(id: "/r/a/b/Library/x", name: "x", isDirectory: true, children: [],
                            hasHiddenFlag: true)
        let library = FileNode(id: "/r/a/b/Library", name: "Library", isDirectory: true,
                               children: [deep], hasHiddenFlag: true)
        let tree = [FileNode(id: "/r/a", name: "a", isDirectory: true, children: [
            FileNode(id: "/r/a/b", name: "b", isDirectory: true, children: [library]),
        ])]
        #expect(FileSyncManager.flaggedHiddenPaths(in: tree) == ["a/b/Library"])
        #expect(FileSyncManager.isUnderFlaggedPath("a/b/Library/x/y", flagged: ["a/b/Library"]))
        #expect(!FileSyncManager.isUnderFlaggedPath("a/b/Libraryx", flagged: ["a/b/Library"]))
        #expect(!FileSyncManager.isUnderFlaggedPath("a/b/Library", flagged: []))
    }

    /// iCloud Drive's `Desktop` and `Documents` are flagged links that Finder and the panes list:
    /// a list reading the disk itself keeps a linked folder, and hides any other flagged entry.
    /// Mutation: dropping the `linked` exemption hides `Documents`.
    @Test func aLinkedFolderStaysListedThoughItIsFlagged() throws {
        let root = try makeCanonicalTempRoot(prefix: "HiddenFlagLinked")
        defer { try? FileManager.default.removeItem(at: root) }
        let real = try Self.folder("real-documents", in: root)
        let documents = root.appendingPathComponent("Documents")
        try FileManager.default.createSymbolicLink(at: documents, withDestinationURL: real)
        try Self.flag(documents)
        let lock = try Self.file("~$Resume.docx", in: root)
        try Self.flag(lock)

        #expect(FileNode.isHiddenEntry(documents))
        #expect(!FileNode.isHiddenEntry(documents, linked: ["Documents": real.path]))
        #expect(FileNode.isHiddenEntry(lock, linked: ["Documents": real.path]))
        #expect(FileNode.isHiddenEntry(root.appendingPathComponent(".git")), "a dot name, even one not on disk")
        #expect(!FileNode.isHiddenEntry(real))
    }

    /// A tree cached as JSON before the flag existed still decodes, unflagged; a flagged node
    /// round-trips flagged.
    @Test func theFlagIsOptionalInJSON() throws {
        let old = #"{"id":"/a","name":"a","isDirectory":true}"#
        let decoded = try JSONDecoder().decode(FileNode.self, from: Data(old.utf8))
        #expect(decoded.hasHiddenFlag == nil && !decoded.isHidden)
        let flagged = FileNode(id: "/usr", name: "usr", isDirectory: true, hasHiddenFlag: true)
        let back = try JSONDecoder().decode(FileNode.self, from: JSONEncoder().encode(flagged))
        #expect(back.isHidden)
    }
}
