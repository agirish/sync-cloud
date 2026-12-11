import Testing
import Foundation
@testable import Sync

/// `deleteItems` drops every path inside another before trashing, keeping the (child, ancestor)
/// pairs for its removal gate. Pinned here by result, and by time: the pruning runs on the main
/// actor, and it used to scan every kept path for each path (FR60.11).
@Suite struct DeletePruningTests {

    private static func pairs(_ swallowed: [(path: String, ancestor: String)]) -> Set<[String]> {
        Set(swallowed.map { [$0.path, $0.ancestor] })
    }

    @Test func nestedPathsGoToTheirOutermostKeptAncestor() {
        let (kept, swallowed) = FileSyncManager.pruneNestedRemovalPaths(
            ["/a/b/c", "/x", "/a", "/a/b", "/x/y.txt"])
        #expect(Set(kept) == ["/a", "/x"])
        #expect(kept.count == 2)
        #expect(Self.pairs(swallowed) == [["/a/b", "/a"], ["/a/b/c", "/a"], ["/x/y.txt", "/x"]])
    }

    @Test func siblingsAreAllKept() {
        let (kept, swallowed) = FileSyncManager.pruneNestedRemovalPaths(["/a/c", "/a/b", "/a/d.txt"])
        #expect(Set(kept) == ["/a/b", "/a/c", "/a/d.txt"])
        #expect(kept.count == 3)
        #expect(swallowed.isEmpty)
    }

    /// `/a/bc` starts with `/a/b` but is not inside it.
    @Test func aSharedPrefixIsNotAnAncestor() {
        let (kept, swallowed) = FileSyncManager.pruneNestedRemovalPaths(["/a/bc", "/a/b", "/a/b/c", "/a/bc/d"])
        #expect(Set(kept) == ["/a/b", "/a/bc"])
        #expect(Self.pairs(swallowed) == [["/a/b/c", "/a/b"], ["/a/bc/d", "/a/bc"]])
    }

    /// The same path twice is kept twice, as before: neither is inside the other.
    @Test func aRepeatedPathIsKeptEachTime() {
        let (kept, swallowed) = FileSyncManager.pruneNestedRemovalPaths(["/a", "/a"])
        #expect(kept == ["/a", "/a"])
        #expect(swallowed.isEmpty)
    }

    /// `String` equality is canonical, so an NFD folder encloses its NFC child. The ancestor comes
    /// back spelled as the caller gave it, the key the gate's pairs are grouped under, not as the
    /// child's prefix happens to be spelled.
    @Test func theAncestorKeepsItsOwnSpelling() throws {
        let nfd = "/Cafe\u{301}"
        let nfc = "/Caf\u{e9}/menu.pdf"
        let (kept, swallowed) = FileSyncManager.pruneNestedRemovalPaths([nfc, nfd])
        #expect(kept.count == 1)
        let pair = try #require(swallowed.first)
        #expect(swallowed.count == 1)
        #expect(pair.path.utf8.elementsEqual(nfc.utf8))
        #expect(pair.ancestor.utf8.elementsEqual(nfd.utf8),
                "the ancestor came back as the child's spelling, not the one the caller gave")
    }

    @Test func enclosingDirectoryAnswersAsIsInsideDirectoryDoes() {
        let set: Set<String> = ["/a", "/a/b/c", "/q"]
        for path in ["/a/x", "/a/b/c/d", "/ab/c", "/q", "/q/", "/z/a", "", "/"] {
            #expect((path.enclosingDirectory(in: set) != nil) == path.isInsideDirectory(anyOf: set), "\(path)")
        }
        #expect("/a/b/c/d".enclosingDirectory(in: set) == "/a", "not the shallowest enclosing member")
        #expect("/ab/c".enclosingDirectory(in: set) == nil)
    }

    /// 10,000 paths, half of them folders and half a file in each: every folder is kept, so the
    /// old per-path scan of the kept set made about 37 million single-member sets. Well under a
    /// second now; the bound leaves room for a loaded machine.
    @Test func tenThousandPathsPruneQuickly() {
        var paths: [String] = []
        for i in 0..<5_000 {
            paths.append("/root/folder-\(i)")
            paths.append("/root/folder-\(i)/file.txt")
        }
        let clock = ContinuousClock()
        var result: (kept: [String], swallowed: [(path: String, ancestor: String)]) = ([], [])
        let elapsed = clock.measure { result = FileSyncManager.pruneNestedRemovalPaths(paths) }
        #expect(result.kept.count == 5_000)
        #expect(result.swallowed.count == 5_000)
        #expect(result.swallowed.allSatisfy { $0.path == $0.ancestor + "/file.txt" })
        #expect(elapsed < .seconds(2), "pruning 10,000 paths took \(elapsed)")
    }
}
