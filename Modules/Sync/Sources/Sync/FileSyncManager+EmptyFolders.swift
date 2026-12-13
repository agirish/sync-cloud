import Foundation

/// The two questions every step that leaves folders behind asks: is this folder empty, and take it
/// away if it is. Shared by filing, Ask Claude's plans, Reorganize and the undo of New Folder.
extension FileSyncManager {

    /// Removes each of `folders`, deepest first, that holds nothing but Finder's `.DS_Store`, which
    /// is view settings Finder writes into any folder it shows, never the user's data: a folder
    /// kept for it alone would be the empty folder this removal exists to take away. The removal
    /// is `rmdir` (`removeEmptyDirectory`), never a recursive delete, so an item that lands between
    /// the listing and the removal keeps its folder. A folder that can't be listed is kept.
    nonisolated static func removeIfEmpty(_ folders: [String],
                                          fileManager fm: FileManaging = FileManager.default) {
        for f in folders.sorted(by: { $0.count > $1.count }) {
            let folder = URL(fileURLWithPath: f)
            guard let items = directoryNames(at: f, fm: fm),
                  items.allSatisfy({ $0 == ".DS_Store" }) else { continue }
            if !items.isEmpty {
                let store = folder.appendingPathComponent(".DS_Store")
                var isDirectory: ObjCBool = false
                guard fm.fileExists(atPath: store.path, isDirectory: &isDirectory),
                      !isDirectory.boolValue else { continue }
                try? fm.removeItem(at: store)
            }
            try? fm.removeEmptyDirectory(at: folder)
        }
    }

    /// How many files sit anywhere beneath `path`; empty folders and OS noise don't count. The
    /// removal step's "still empty": a drained folder holding only drained folders goes to the
    /// Trash whole, so ``RestructureLedger/emptiedFolders(of:)`` can stay shallowest-only.
    ///
    /// nil when the walk couldn't see everything: an unopenable folder is unknown, never empty,
    /// or the removal step would trash contents it never saw. Callers treat nil as "not empty".
    nonisolated public static func visibleFileCount(atPath path: String,
                                                    fm: FileManaging) -> Int? {
        // Not `.skipsHiddenFiles`: it prunes hidden folders whole, so `Old/.git/…` would read
        // "still empty" over a full repository. Hidden contents are content.
        //
        // Only OS noise is ignorable, not every dotted name. `.env`, `.gitignore` or an
        // office lock file is real content; counted as empty, the folder would be trashed and its
        // `create-dir` inverse would bring it back without them. The skipped names are
        // `ItemIdentity.deepIdentityIgnoredNames`, as New Folder's undo uses; a directory among
        // them (`.Trashes`) is skipped whole.
        //
        // A folder whose contents aren't on this Mac is asked for first, bounded. This runs in
        // the file queue, and the enumerator would hang forever on a cloud-only folder whose app
        // has stopped, wedging everything queued behind it. The root and every folder met are
        // asked through `DatalessFolderReads` before the walk reads them (the enumerator descends
        // on the next call); one that doesn't answer makes the count nil, so the folder is kept.
        guard fm.waitForContentsBlocking(of: URL(fileURLWithPath: path)) else { return nil }
        var sawError = false
        guard let walker = fm.enumerator(at: URL(fileURLWithPath: path),
                                         includingPropertiesForKeys: [.isDirectoryKey],
                                         options: [],
                                         errorHandler: { _, _ in sawError = true; return false })
        else { return nil }
        var files = 0
        for case let url as URL in walker {
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if ItemIdentity.deepIdentityIgnoredNames.contains(url.lastPathComponent) {
                if isDir { walker.skipDescendants() }
                continue
            }
            // `hasDirectoryPath` too: the enumerator's own word, since a test disk's folders answer
            // no resource values.
            if isDir || url.hasDirectoryPath, !fm.waitForContentsBlocking(of: url) { return nil }
            if !isDir { files += 1 }
        }
        return sawError ? nil : files
    }
}
