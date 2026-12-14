import Testing
import Foundation
@testable import Sync

/// Direct coverage for two FileOperations helpers: `generateUniqueURL` (keep-both numbering) and
/// `ensureParentDirectoryExists` (the cloud placeholder guard). Both are pure functions over
/// `FileManaging`, so the mock disk suffices.
@Suite struct FileOperationsHelperTests {

    // MARK: generateUniqueURL

    /// Keep-both numbering:
    /// - it increments past existing numbered copies;
    /// - with no extension, " 2" is appended without a trailing dot;
    /// - only the last path extension is split off, so the numbering lands before ".gz";
    /// - a free name comes back unchanged.
    @Test(arguments: [
        (["report.pdf", "report 2.pdf", "report 3.pdf"], "report.pdf", "/dst/report 4.pdf"),
        (["README"], "README", "/dst/README 2"),
        (["archive.tar.gz"], "archive.tar.gz", "/dst/archive.tar 2.gz"),
        ([], "fresh.txt", "/dst/fresh.txt"),
    ])
    func testGenerateUniqueURL(existing: [String], input: String, expected: String) throws {
        let mockFM = MockFileManager()
        try mockFM.createDirectory(at: URL(fileURLWithPath: "/dst"), withIntermediateDirectories: true)
        for name in existing {
            mockFM.virtualDisk["/dst/\(name)"] = MockFileManager.FileStub(isDirectory: false, attributes: nil, contents: nil)
        }

        let unique = FileSyncManager.generateUniqueURL(for: URL(fileURLWithPath: "/dst/\(input)"), fileManager: mockFM)
        #expect(unique.path == expected)
    }

    // MARK: ensureParentDirectoryExists

    @Test func testEnsureParentThrowsWhenParentIsAFile() throws {
        let mockFM = MockFileManager()
        try mockFM.createDirectory(at: URL(fileURLWithPath: "/dst"), withIntermediateDirectories: true)
        // Cloud placeholder: the package folder arrived as a plain file.
        mockFM.virtualDisk["/dst/pkg"] = MockFileManager.FileStub(isDirectory: false, attributes: nil, contents: nil)

        #expect(throws: FileSyncManager.FileOperationError.parentExistsAsFile(parentName: "pkg")) {
            try FileSyncManager.ensureParentDirectoryExists(
                for: URL(fileURLWithPath: "/dst/pkg/Previews"), fileManager: mockFM)
        }
    }

    @Test func testEnsureParentCreatesMissingParent() throws {
        let mockFM = MockFileManager()
        try mockFM.createDirectory(at: URL(fileURLWithPath: "/dst"), withIntermediateDirectories: true)

        try FileSyncManager.ensureParentDirectoryExists(
            for: URL(fileURLWithPath: "/dst/newdir/child.txt"), fileManager: mockFM)

        var isDir: ObjCBool = false
        #expect(mockFM.fileExists(atPath: "/dst/newdir", isDirectory: &isDir))
        #expect(isDir.boolValue)
    }

    @Test func testEnsureParentIsNoOpWhenParentIsDirectory() throws {
        let mockFM = MockFileManager()
        try mockFM.createDirectory(at: URL(fileURLWithPath: "/dst/existing"), withIntermediateDirectories: true)

        // Already a directory -> must not throw and must not disturb it.
        try FileSyncManager.ensureParentDirectoryExists(
            for: URL(fileURLWithPath: "/dst/existing/child.txt"), fileManager: mockFM)
        #expect(mockFM.fileExists(atPath: "/dst/existing"))
    }

    /// A dangling link is a taken name: `fileExists` follows it and says free, and a move onto it
    /// then fails. Keep-both numbering and New Folder with Selection both step past it.
    @Test func aDanglingLinkIsATakenName() {
        let fm = MockFileManager()
        fm.virtualDisk["/d/a.pdf"] = .file(1)
        fm.danglingSymlinks = ["/d/a.pdf"]
        #expect(FileSyncManager.generateUniqueURL(for: URL(fileURLWithPath: "/d/a.pdf"), fileManager: fm).path
                == "/d/a 2.pdf")
        #expect(FileSyncManager.entryExists(atPath: "/d/a.pdf", fileManager: fm))
        fm.virtualDisk["/d/New Folder With Items"] = .file(1)
        fm.danglingSymlinks.insert("/d/New Folder With Items")
        #expect(FileSyncManager.newFolderWithSelectionName(in: "/d", fileManager: fm) == "New Folder With Items 2")
    }

    /// Past the numbering cap the name is still free: a caller writes onto what this returns, so a
    /// taken name would be replaced rather than kept beside. Reserved names stand in for 10,000
    /// files on disk.
    @Test func theNumberingCapNeverHandsBackATakenName() {
        let fm = MockFileManager()
        fm.virtualDisk["/d/a.pdf"] = .file(1)
        let reserved = Set((2...10_001).map { "/d/a \($0).pdf" })
        let url = FileSyncManager.generateUniqueURL(for: URL(fileURLWithPath: "/d/a.pdf"), fileManager: fm,
                                                    reserved: reserved)
        #expect(url.path != "/d/a.pdf" && !reserved.contains(url.path), "handed back \(url.path)")
        #expect(url.pathExtension == "pdf" && url.lastPathComponent.hasPrefix("a "))
    }

    /// The planner's and Ask Claude's folder names follow the app's one rule, `validateItemName`;
    /// Ask Claude adds only its own refusal of a hidden name.
    @Test func folderNameRulesAreTheAppRule() {
        let long = String(repeating: "é", count: 200)        // 400 UTF-16 units decomposed
        for name in ["a/b", "..", long] {
            #expect(!RestructurePlanner.isValidTargetName(name), "\(name.prefix(8)) passed the planner")
            #expect(AskClaudePlan.folderNameProblem(name) != nil, "\(name.prefix(8)) passed Ask Claude")
        }
        #expect(AskClaudePlan.folderNameProblem("  ") == "A folder needs a name.")
        #expect(AskClaudePlan.folderNameProblem(".hidden") == "A name starting with “.” would hide the folder.")
        #expect(RestructurePlanner.isValidTargetName(".hidden"))
        #expect(AskClaudePlan.folderNameProblem("2016 Taxes") == nil)
    }
}
