import Foundation
import Testing
@testable import Sync

/// The warm scan's "folders not read" list: every unread folder named, the pane's own folder
/// included, which is keyed "" and once printed as a blank entry.
struct UnreadFolderNamesTests {
    private func folder(_ path: String, unexplored: Bool) -> FileDiffEngine.FileInfo {
        FileDiffEngine.FileInfo(url: URL(fileURLWithPath: path), modificationDate: nil, fileSize: nil,
                 isDirectory: true, isUnexplored: unexplored)
    }

    @Test func theFolderItselfIsNamedAndReadFoldersAreNot() {
        let info: [String: FileDiffEngine.FileInfo] = [
            "": folder("/r", unexplored: true),
            "Locked": folder("/r/Locked", unexplored: true),
            "Open": folder("/r/Open", unexplored: false),
            "file.txt": FileDiffEngine.FileInfo(url: URL(fileURLWithPath: "/r/file.txt"), modificationDate: nil, fileSize: 1,
                                 isDirectory: false, isUnexplored: false),
        ]
        let names = FileSyncManager.unreadFolderNames(info).sorted()
        #expect(names == ["(the folder itself)", "Locked"])
        #expect(!names.contains(""))
    }
}
