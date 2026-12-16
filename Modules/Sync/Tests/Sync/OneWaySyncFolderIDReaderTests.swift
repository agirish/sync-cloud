import Darwin
import Foundation
import Testing
@testable import Sync

/// `OneWaySyncDisk.folderIDReader`: what the record keeps for each subfolder in Dropbox after a
/// pass. It reads each folder on the way once, where reading every path on its own read its
/// parents again for each one; the answers must be the ones reading each path on its own gives.
@Suite struct OneWaySyncFolderIDReaderTests {

    /// `Dropbox/A/B/C`, `Dropbox/D/B` (a second `B`), a file `A/file.txt`, a link `Link` to `A`
    /// and a link `A/LinkEnd` to `A/B`.
    struct Tree {
        let root: URL
        let base: URL

        init() throws {
            root = try makeCanonicalTempRoot(prefix: "OneWaySyncFolderIDReader")
            base = root.appendingPathComponent("Dropbox", isDirectory: true)
            let fm = FileManager.default
            for folder in ["A/B/C", "D/B"] {
                try fm.createDirectory(at: base.appendingPathComponent(folder), withIntermediateDirectories: true)
            }
            try Data("x".utf8).write(to: base.appendingPathComponent("A/file.txt"))
            try fm.createSymbolicLink(atPath: base.appendingPathComponent("Link").path, withDestinationPath: base.appendingPathComponent("A").path)
            try fm.createSymbolicLink(atPath: base.appendingPathComponent("A/LinkEnd").path,
                                      withDestinationPath: base.appendingPathComponent("A/B").path)
        }

        func inode(_ relative: String) throws -> OneWaySyncFolderID {
            var info = stat()
            try #require(lstat(base.appendingPathComponent(relative).path, &info) == 0)
            return OneWaySyncFolderID(inode: UInt64(info.st_ino))
        }

        /// The read the record keeper had before the reader: each path on its own.
        func readAlone(_ relative: String) -> OneWaySyncFolderID? {
            guard let url = try? OneWaySyncDisk.url(relative, in: base) else { return nil }
            var info = stat()
            guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return nil }
            return OneWaySyncFolderID(inode: UInt64(info.st_ino))
        }
    }

    static let folders = ["A", "A/B", "A/B/C", "D", "D/B"]
    /// A file, links (in the middle and at the end), missing paths, and paths `url(_:in:)` refuses.
    static let none = ["A/file.txt", "Link", "Link/B", "Link/B/C", "A/LinkEnd", "A/LinkEnd/C", "missing", "A/missing/x",
                       "A/file.txt/x", "", ".", "./A", "A/../D", "A//B", "A/B/", "/A"]

    @Test func eachFolderReadsAsItsOwnInode() throws {
        let tree = try Tree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let read = OneWaySyncDisk.folderIDReader(in: tree.base)
        for path in Self.folders { #expect(read(path) == (try tree.inode(path)), "\(path)") }
        // Two folders of one name are two folders.
        #expect(read("A/B") != read("D/B"))
    }

    @Test func aFileALinkAMissingOrABadPathReadsAsNone() throws {
        let tree = try Tree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        // Each read after the folders on its way were read, and by a reader that read nothing yet.
        let warm = OneWaySyncDisk.folderIDReader(in: tree.base)
        for path in Self.folders { _ = warm(path) }
        for path in Self.none {
            #expect(warm(path) == nil, "\(path)")
            #expect(OneWaySyncDisk.folderIDReader(in: tree.base)(path) == nil, "\(path)")
        }
    }

    /// In any order, one reader answers as reading each path on its own does.
    @Test func oneReaderAnswersAsEachPathReadAlone() throws {
        let tree = try Tree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let paths = Self.folders + Self.none
        for order in [paths, paths.reversed(), paths.sorted { $0.count < $1.count }, paths.sorted { $0.count > $1.count }] {
            let read = OneWaySyncDisk.folderIDReader(in: tree.base)
            for path in order { #expect(read(path) == tree.readAlone(path), "\(path)") }
        }
        // Not vacuous: the read alone finds every folder and nothing else.
        for path in Self.folders { #expect(tree.readAlone(path) != nil, "\(path)") }
        for path in Self.none { #expect(tree.readAlone(path) == nil, "\(path)") }
    }
}
