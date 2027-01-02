//
//  OneWaySyncLister.swift
//  SyncCloud
//

import CryptoKit
import Darwin
import Foundation

/// Something the lister left out on purpose, which Now lists as skipped: a symlink, a live
/// library, a package holding a symlink, or a name Dropbox won't take.
public struct OneWaySyncSkippedItem: Equatable, Sendable {
    /// The reason for a name Dropbox never syncs, and for a copy Dropbox refused.
    public static let dropboxWontTakeIt = "Dropbox won’t take it"
    /// The reason for an iCloud package with a symlink inside (an app's `Versions/Current`): no
    /// symlink is copied, so it can't go whole.
    public static let holdsSymlink = "holds a symlink"
    /// The reason for a folder below a synced one that macOS reports as shared in Dropbox, listed
    /// once for everything in it: a copy there would reach everyone in it.
    public static let sharedFolder = "a shared folder"

    public var path: String
    public var reason: String

    public init(path: String, reason: String) {
        self.path = path
        self.reason = reason
    }
}

/// One side as the lister read it.
public struct OneWaySyncSideListing: Equatable, Sendable {
    public var listing: OneWaySyncListing
    public var skipped: [OneWaySyncSkippedItem]
    /// Folders directly in Dropbox's parent that macOS reports as shared: never offered, never
    /// synced. Always empty for iCloud, whose shared folders sync like any other.
    public var sharedFolders: [String]
    /// Files a swap of names parked under a temporary name and never put back (the app quit
    /// mid-swap), relative to the parent: what the next pass puts back first.
    public var parked: [String]
    /// The files directly in the parent, by name, while they aren't listed (the loose files don't
    /// sync): the ones that would sync if they did, for setup's count and *not synced* row.
    public var looseFilesNotSynced: [String]

    public init(listing: OneWaySyncListing, skipped: [OneWaySyncSkippedItem] = [], sharedFolders: [String] = [], parked: [String] = [],
                looseFilesNotSynced: [String] = []) {
        self.listing = listing
        self.skipped = skipped
        self.sharedFolders = sharedFolders
        self.parked = parked
        self.looseFilesNotSynced = looseFilesNotSynced
    }
}

/// Reads one side of the one-way sync from disk into what the planner diffs: every folder directly
/// in the parent, and everything inside the synced folders, each with the ID the provider keeps on
/// it. It only reads: no file is opened, so an offloaded iCloud file stays offloaded.
///
/// - Every path is read with `lstat`; no symlink is followed or listed. Symlinks are skipped,
///   and so is an iCloud package holding one.
/// - A package is one file: its size and date are totals over what is inside it, as
///   `OneWaySyncDisk.state` reports them, so the writer's re-check reads the same numbers.
/// - A folder shared in iCloud syncs like any other. One someone shared with you is named in
///   `foldersSharedWithYou`, so its disappearing whole can be asked about.
/// - A Dropbox folder macOS reports as shared, at any depth, is listed with everything in it
///   excluded: an ID found there means the file was moved into it, which counts as a move out.
/// - A synced folder holding a folder still cloud-only (iCloud hasn't listed it here) is
///   incomplete: nothing in it is decided, and nothing anywhere is called gone.
/// - An iCloud package offloaded from this Mac is listed apart, in `offloadedPackages`, and waits
///   alone: to the sync a package is one file, so it hides nothing else from the listing.
/// - Finder's and Dropbox's own files, Office lock files and SyncCloud's temporary names are
///   never listed.
public struct OneWaySyncLister: Sendable {
    public let side: OneWaySyncSide
    /// Canonical: the parent's own link already followed.
    public let parent: URL
    /// Whether macOS reports a Dropbox folder as shared. A test's way in; the real one reads
    /// `ubiquitousItemIsShared`. Never asked of iCloud's.
    public var isShared: @Sendable (URL) -> Bool = OneWaySyncLister.reportsShared
    /// Whether an iCloud folder is someone else's, shared with you. A test's way in; the real one
    /// reads the share's role. Never asked of Dropbox's.
    public var isSharedWithYou: @Sendable (URL) -> Bool = OneWaySyncLister.reportsSharedWithYou
    public var isCancelled: @Sendable () -> Bool = { false }
    /// Whether the item is offloaded (dataless), from its `lstat` flags. A test's way in; the real
    /// one reads the flags.
    var isDataless: @Sendable (_ url: URL, _ flags: UInt32) -> Bool = { MaterializationStatus.isDataless(flags: $1) }

    public init(side: OneWaySyncSide, parent: URL) {
        self.side = side
        self.parent = URL(fileURLWithPath: OneWaySyncDisk.canonicalPath(parent), isDirectory: true)
    }

    /// Names never listed, anywhere: the system's and Dropbox's own files.
    public static let ignoredNames: Set<String> = [
        ".DS_Store", ".localized", "Thumbs.db", ".Trashes", ".dropbox", ".dropbox.attr", ".dropbox.cache",
        ".TemporaryItems", ".Spotlight-V100", ".fseventsd",
    ]
    /// Names Dropbox won't take: listed as skipped.
    public static let refusedByDropbox: Set<String> = ["Icon\r", "desktop.ini"]
    /// Folders Dropbox makes and manages itself, never offered for sync.
    public static let dropboxManagedNames: Set<String> = [
        "Apps", "Camera Uploads", "Screenshots", "Backup", "Backups", "Vault", "Family Room", OneWaySyncRemovedStore.folderName,
    ]
    /// Packages whose app writes inside them while it runs: a copy would be torn.
    public static let liveLibraryExtensions: Set<String> = ["photoslibrary", "musiclibrary", "tvlibrary", "aplibrary", "photolibrary"]

    /// Whether a name is one the sync never lists: ignored, temporary, or one of SyncCloud's own
    /// (the marker, and the conflicted copies Dropbox makes of it).
    public static func isNeverListed(_ name: String) -> Bool {
        ignoredNames.contains(name) || name.hasPrefix(OneWaySyncPlanner.temporaryNamePrefix)
            || name.hasPrefix("~$") || name.hasPrefix(".~lock.") || name == OneWaySyncMarkerFile.fileName
            || !OneWaySyncMarkerFile.conflictedCopies(in: [name]).isEmpty
    }

    /// Lists the parent: each folder directly in it, and the contents of `syncedFolders` (names as
    /// they are on this side). `alsoInside` names folders outside the sync whose contents are
    /// listed as excluded, so a file moved there reads as moved out rather than deleted.
    /// `looseFiles` lists the files directly in the parent too, as the folders' contents are
    /// listed; a file there that can't be read leaves `""` not fully listed.
    public func list(syncedFolders: Set<String>, alsoInside: Set<String> = [], looseFiles: Bool = false) -> OneWaySyncSideListing {
        var listed = Listed()
        let syncedKeys = Set(syncedFolders.map(side.nameKey))
        let alsoKeys = Set(alsoInside.map(side.nameKey))

        // The parent unreadable: every synced folder reads as gone, which holds it; the loose
        // files are held as not fully listed, never read as deleted.
        let names = names(in: parent.path)
        if names == nil, looseFiles { listed.incomplete.insert(Self.looseFilesName) }
        for name in names ?? [] {
            // Always: a swap parked here before the loose files stopped syncing is still put back.
            if OneWaySyncPlanner.parkedOriginal(name) != nil { listed.parked.append(name) }
            guard !Self.isNeverListed(name) else { continue }
            let url = parent.appendingPathComponent(name)
            var info = stat()
            guard lstat(url.path, &info) == 0 else {
                if looseFiles { listed.incomplete.insert(Self.looseFilesName) }
                continue
            }
            guard info.st_mode & S_IFMT == S_IFDIR, !OneWaySyncDisk.isPackage(url) else {
                if looseFiles {
                    if side == .dropbox, info.st_mode & S_IFMT == S_IFDIR, isDataless(url, info.st_flags) {
                        // An online-only package of Dropbox's own beside the loose files: listed as a
                        // file not on this Mac, which is left alone unless the sync has it
                        // (`OneWaySyncLook.dropboxNotHere`), rather than holding every loose file.
                        listed.items.append(fileItem(name, url: url, size: Int64(info.st_size),
                                                     modifiedNanoseconds: OneWaySyncDisk.nanoseconds(info.st_mtimespec),
                                                     changedNanoseconds: OneWaySyncDisk.nanoseconds(info.st_ctimespec),
                                                     flags: info.st_flags | MaterializationStatus.datalessFlag, excluded: false))
                    } else if !list(name, url: url, info: info, excluded: false, into: &listed) {
                        listed.incomplete.insert(Self.looseFilesName)
                    }
                } else if side == .iCloud {
                    // Read as if they synced, to name the ones that would (the row about them
                    // counts iCloud's), and listed as outside the sync, as an unsynced folder's
                    // files are: a synced file moved here reads as moved out, not deleted, and
                    // one moved from here into a synced folder as moved in.
                    var would = Listed()
                    if info.st_mode & S_IFMT == S_IFDIR {
                        // A package: named and its ID kept, without reading inside it every pass
                        // (its size, a symlink in it) only to say it would sync.
                        if !Self.liveLibraryExtensions.contains((name as NSString).pathExtension.lowercased()) {
                            would.items.append(fileItem(name, url: url, size: Int64(info.st_size),
                                                        modifiedNanoseconds: OneWaySyncDisk.nanoseconds(info.st_mtimespec),
                                                        changedNanoseconds: OneWaySyncDisk.nanoseconds(info.st_ctimespec),
                                                        flags: info.st_flags, excluded: false))
                        }
                    } else {
                        _ = list(name, url: url, info: info, excluded: false, into: &would)
                    }
                    if !would.items.isEmpty || !would.offloaded.isEmpty { listed.notSynced.append(name) }
                    listed.items += would.items.map { item in
                        var item = item
                        item.isExcluded = true
                        return item
                    }
                }
                continue
            }
            let isSharedFolder = side == .dropbox && isShared(url)
            if isSharedFolder { listed.shared.append(name) }
            let managed = side == .dropbox && Self.dropboxManagedNames.contains(name)
            listed.items.append(folderItem(name, info: info, excluded: isSharedFolder || managed))
            let key = side.nameKey(name)
            guard !managed else { continue }
            if isDataless(url, info.st_flags) {
                if syncedKeys.contains(key) { listed.incomplete.insert(name) }
            } else if syncedKeys.contains(key) {
                if !walk(name, excluded: isSharedFolder, into: &listed) { listed.incomplete.insert(name) }
            } else if alsoKeys.contains(key) {
                var ignored = Listed()
                _ = walk(name, excluded: true, into: &ignored)
                listed.items += ignored.items
            }
        }
        return OneWaySyncSideListing(
            listing: OneWaySyncListing(items: listed.items, incompleteFolders: listed.incomplete, offloadedPackages: listed.offloaded,
                                       foldersSharedWithYou: listed.sharedWithYou.sorted()),
            skipped: listed.skipped, sharedFolders: listed.shared.sorted(), parked: side == .dropbox ? listed.parked.sorted() : [],
            looseFilesNotSynced: listed.notSynced.sorted { $0.localizedStandardCompare($1) == .orderedAscending })
    }

    /// How `notFullyListed` and `incompleteFolders` name the files directly in the parent.
    public static let looseFilesName = ""

    /// What a listing gathers as it goes.
    private struct Listed {
        var items: [OneWaySyncItem] = []
        var skipped: [OneWaySyncSkippedItem] = []
        var shared: [String] = []
        var sharedWithYou: [String] = []
        var parked: [String] = []
        var offloaded: [OneWaySyncOffloadedPackage] = []
        var incomplete = Set<String>()
        var notSynced: [String] = []
    }

    /// Lists `relative`'s contents into `listed`. False when the folder couldn't be read whole: a
    /// read failed, a folder below is still cloud-only, Dropbox holds an offloaded package, or the
    /// pass was cancelled.
    private func walk(_ relative: String, excluded: Bool, into listed: inout Listed) -> Bool {
        var complete = true
        // `insideShared`: in a folder shared with you, whose own folders answer as shared too; only
        // the outermost is the share. Not asked below a folder outside the sync. A synced folder
        // that is itself the share needs no naming: gone, it waits for you as a whole.
        let isShare = side == .iCloud && !excluded && isSharedWithYou(parent.appendingPathComponent(relative))
        var pending = [(folder: relative, excluded: excluded, insideShared: isShare)]
        while let (folder, folderExcluded, insideShared) = pending.popLast() {
            if isCancelled() { return false }
            let folderURL = parent.appendingPathComponent(folder)
            guard let children = try? FileManager.default.contentsOfDirectory(atPath: folderURL.path) else {
                complete = false
                continue
            }
            for name in children.sorted() {
                if OneWaySyncPlanner.parkedOriginal(name) != nil { listed.parked.append(folder + "/" + name) }
                guard !Self.isNeverListed(name) else { continue }
                let path = folder + "/" + name
                let url = folderURL.appendingPathComponent(name)
                var info = stat()
                guard lstat(url.path, &info) == 0 else {
                    complete = false
                    continue
                }
                if Self.refusedByDropbox.contains(name) {
                    if !folderExcluded { listed.skipped.append(OneWaySyncSkippedItem(path: path, reason: OneWaySyncSkippedItem.dropboxWontTakeIt)) }
                    continue
                }
                if info.st_mode & S_IFMT == S_IFDIR, !OneWaySyncDisk.isPackage(url) {
                    // A folder iCloud hasn't listed here yet: reading it would download its listing,
                    // and until then what it holds is unknown.
                    // Never read, even outside the sync.
                    if isDataless(url, info.st_flags) {
                        if !folderExcluded { complete = false }
                        listed.items.append(folderItem(path, info: info, excluded: folderExcluded))
                        continue
                    }
                    let isSharedFolder = side == .dropbox && !folderExcluded && isShared(url)
                    if isSharedFolder { listed.skipped.append(OneWaySyncSkippedItem(path: path, reason: OneWaySyncSkippedItem.sharedFolder)) }
                    let sharedHere = folderExcluded || isSharedFolder
                    listed.items.append(folderItem(path, info: info, excluded: sharedHere))
                    let startsShare = side == .iCloud && !insideShared && !sharedHere && isSharedWithYou(url)
                    if startsShare { listed.sharedWithYou.append(path) }
                    pending.append((path, sharedHere, insideShared || startsShare))
                } else if !list(path, url: url, info: info, excluded: folderExcluded, into: &listed) {
                    complete = false
                }
            }
        }
        return complete
    }

    /// Lists one item that isn't a folder: a file, a package, or a symlink or a name Dropbox
    /// won't take, listed as skipped. False when it couldn't be read whole.
    private func list(_ path: String, url: URL, info: stat, excluded: Bool, into listed: inout Listed) -> Bool {
        let name = OneWaySyncPath.name(path)
        if Self.refusedByDropbox.contains(name) {
            if !excluded { listed.skipped.append(OneWaySyncSkippedItem(path: path, reason: OneWaySyncSkippedItem.dropboxWontTakeIt)) }
            return true
        }
        switch info.st_mode & S_IFMT {
        case S_IFLNK:
            if !excluded { listed.skipped.append(OneWaySyncSkippedItem(path: path, reason: "a symlink")) }
        case S_IFDIR where isDataless(url, info.st_flags):
            // An offloaded package: its size can't be read without reading inside it. In
            // iCloud it waits alone; Dropbox keeps every file on this Mac, so one there
            // leaves the folder not fully listed.
            guard !excluded else { return true }
            if side == .iCloud {
                let id = (try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.documentIdentifierKey]))?
                    .documentIdentifier.flatMap { $0 > 0 ? UInt64($0) : nil }
                listed.offloaded.append(OneWaySyncOffloadedPackage(path: path, documentID: id))
            } else {
                return false
            }
        case S_IFDIR:
            if Self.liveLibraryExtensions.contains((name as NSString).pathExtension.lowercased()) {
                if !excluded { listed.skipped.append(OneWaySyncSkippedItem(path: path, reason: "a live library")) }
                return true
            }
            // Its copy would always be refused, pass after pass. Dropbox's item of its name
            // is set aside too (`OneWaySyncRun.look`), so nothing is written for it.
            if side == .iCloud, !excluded, OneWaySyncDisk.firstSymlink(inside: url.path) != nil {
                listed.skipped.append(OneWaySyncSkippedItem(path: path, reason: OneWaySyncSkippedItem.holdsSymlink))
                return true
            }
            guard let state = try? OneWaySyncDisk.state(at: url.path) else { return false }
            listed.items.append(fileItem(path, url: url, size: state.size, modifiedNanoseconds: state.modified,
                                         changedNanoseconds: state.changed, flags: info.st_flags, excluded: excluded))
        case S_IFREG:
            listed.items.append(fileItem(path, url: url, size: Int64(info.st_size),
                                         modifiedNanoseconds: OneWaySyncDisk.nanoseconds(info.st_mtimespec),
                                         changedNanoseconds: OneWaySyncDisk.nanoseconds(info.st_ctimespec),
                                         flags: info.st_flags, excluded: excluded))
        default:
            break
        }
        return true
    }

    /// Nil when the folder can't be read.
    private func names(in path: String) -> [String]? {
        (try? FileManager.default.contentsOfDirectory(atPath: path))?.sorted()
    }

    private func folderItem(_ path: String, info: stat, excluded: Bool) -> OneWaySyncItem {
        OneWaySyncItem(
            path: path, kind: .folder, folderID: OneWaySyncFolderID(inode: UInt64(info.st_ino)),
            modified: Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec)), isExcluded: excluded)
    }

    private func fileItem(_ path: String, url: URL, size: Int64, modifiedNanoseconds: Int64, changedNanoseconds: Int64,
                          flags: UInt32, excluded: Bool) -> OneWaySyncItem {
        // A fresh URL each time: a URL caches its resource values.
        let values = try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.documentIdentifierKey, .tagNamesKey])
        let id = values?.documentIdentifier.flatMap { $0 > 0 ? UInt64($0) : nil }
        let seconds = modifiedNanoseconds >= 0 ? modifiedNanoseconds / 1_000_000_000 : (modifiedNanoseconds - 999_999_999) / 1_000_000_000
        return OneWaySyncItem(
            path: path, kind: .file, documentID: id, size: size,
            modified: Date(timeIntervalSince1970: TimeInterval(seconds)), changed: changedNanoseconds, tags: values?.tagNames ?? [],
            isDownloaded: !MaterializationStatus.isDataless(flags: flags), isExcluded: excluded)
    }

    /// Whether macOS reports the folder as shared. Dropbox's sharing is not known to be reported,
    /// so setup asks instead.
    public static let reportsShared: @Sendable (URL) -> Bool = { url in
        let values = try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.ubiquitousItemIsSharedKey])
        return values?.ubiquitousItemIsShared == true
    }

    /// Whether the folder is shared in iCloud by someone else. One you own and share is yours like
    /// any other. Shared with no role reported counts as someone else's: asked about, not assumed.
    public static let reportsSharedWithYou: @Sendable (URL) -> Bool = { url in
        // The role only of a shared one: this is asked of every iCloud folder, at each look.
        guard reportsShared(url) else { return false }
        let values = try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.ubiquitousSharedItemCurrentUserRoleKey])
        return isSomeoneElses(isShared: true, role: values?.ubiquitousSharedItemCurrentUserRole)
    }

    static func isSomeoneElses(isShared: Bool?, role: URLUbiquitousSharedItemRole?) -> Bool {
        isShared == true && role != .owner
    }
}

// MARK: - Contents

/// The contents hash the record keeps: SHA-256 of a file's bytes, read 4 MB at a time, or for a
/// package, of each file inside it in path order with its relative path. Nil when it can't be
/// read whole, an offloaded file would have to download and `download` is false, or `isCancelled`
/// (Stop) turned true, while it downloaded too.
public enum OneWaySyncContents {
    public static func hash(at path: String, download: Bool = false, deadline: TimeInterval = 10 * 60,
                            isCancelled: @escaping @Sendable () -> Bool = { false }) -> String? {
        hash(at: path, download: download, deadline: deadline, isCancelled: isCancelled,
             isCloudOnly: { MaterializationStatus.isCloudOnly(atPath: $0) })
    }

    /// `isCloudOnly` is a test's way in: no test can offload a file.
    static func hash(at path: String, download: Bool, deadline: TimeInterval, isCancelled: @escaping @Sendable () -> Bool,
                     isCloudOnly: (String) -> Bool) -> String? {
        guard let kind = OneWaySyncDisk.kind(at: path), kind != .symlink else { return nil }
        let url = URL(fileURLWithPath: path)
        let dataless = isCloudOnly(path)
        if dataless && !download { return nil }
        func read() -> String? {
            var hasher = SHA256()
            if kind == .file {
                guard add(path, to: &hasher, isCancelled: isCancelled) else { return nil }
            } else {
                var children: [String] = []
                for case let child as String in FileManager.default.enumerator(atPath: path) ?? NSEnumerator() {
                    children.append(child)
                }
                for child in children.sorted() {
                    let full = path + "/" + child
                    guard let childKind = OneWaySyncDisk.kind(at: full), childKind != .symlink else { return nil }
                    hasher.update(data: Data(child.precomposedStringWithCanonicalMapping.utf8))
                    hasher.update(data: Data([0]))
                    if childKind == .file, !add(full, to: &hasher, isCancelled: isCancelled) { return nil }
                }
            }
            return HexEncoding.string(hasher.finalize())
        }
        guard dataless else { return read() }
        // Downloaded inside a coordinated read, only to compare, then offloaded again. Stop gives
        // up the wait for the download at once.
        let result = try? OneWaySyncDisk.coordinatedRead(url, deadline: deadline, isCancelled: isCancelled) { _ in read() }
        try? FileManager.default.evictUbiquitousItem(at: url)
        return result ?? nil
    }

    private static func add(_ path: String, to hasher: inout SHA256, isCancelled: @Sendable () -> Bool) -> Bool {
        guard let handle = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? handle.close() }
        while true {
            if isCancelled() { return false }
            // Nil, or empty, at the end of the file.
            let chunk: Data?
            do { chunk = try handle.read(upToCount: 4 * 1024 * 1024) } catch { return false }
            guard let chunk, !chunk.isEmpty else { return true }
            hasher.update(data: chunk)
        }
    }
}
