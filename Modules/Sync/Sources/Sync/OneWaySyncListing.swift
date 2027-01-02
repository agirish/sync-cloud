//
//  OneWaySyncListing.swift
//  SyncCloud
//

import Foundation

/// One side of the one-way sync.
public enum OneWaySyncSide: Sendable, CaseIterable {
    case iCloud
    case dropbox

    /// The form two names are compared in on this side. iCloud tells letter case apart and
    /// Dropbox does not; Unicode form (NFC or NFD) counts on neither.
    ///
    /// Swift's `==` already ignores Unicode form, so the NFC step changes no comparison; it makes
    /// the key's bytes stable, which a key written anywhere relies on.
    public func nameKey(_ path: String) -> String {
        let nfc = path.precomposedStringWithCanonicalMapping
        switch self {
        case .iCloud: return nfc
        case .dropbox: return nfc.folding(options: .caseInsensitive, locale: nil).precomposedStringWithCanonicalMapping
        }
    }
}

/// An item seen on one side during a pass. The lister fills it; nothing here reads the disk.
public struct OneWaySyncItem: Equatable, Sendable {
    public enum Kind: Sendable {
        case file
        case folder
    }

    /// Relative to the side's parent, `/`-separated; the first component is the folder directly
    /// in the parent. A package is one file.
    public var path: String
    public var kind: Kind
    /// A file's document ID; nil or 0 when it has none.
    public var documentID: UInt64?
    /// A folder's inode and provider item ID.
    public var folderID: OneWaySyncFolderID?
    public var size: Int64
    public var modified: Date
    /// The change time (`st_ctimespec`) in nanoseconds since 1970: for a package, the latest of
    /// anything inside it. Nil when not read.
    public var changed: Int64?
    public var tags: [String]
    /// The contents hash, when the lister had a reason to compute it (the change time moved, or a
    /// first run compares contents). Nil means not read, never "empty".
    public var contentHash: String?
    /// False for an iCloud file offloaded from this Mac; it is compared by size and date and
    /// downloaded only to copy.
    public var isDownloaded: Bool
    /// Inside a shared folder, a symlink, or otherwise skipped. Never synced; an ID found here
    /// means the file was moved out of the synced folders.
    public var isExcluded: Bool

    public init(
        path: String, kind: Kind = .file,
        documentID: UInt64? = nil, folderID: OneWaySyncFolderID? = nil,
        size: Int64 = 0, modified: Date = Date(timeIntervalSince1970: 0), changed: Int64? = nil, tags: [String] = [],
        contentHash: String? = nil, isDownloaded: Bool = true, isExcluded: Bool = false
    ) {
        self.path = path
        self.kind = kind
        self.documentID = documentID
        self.folderID = folderID
        self.size = size
        self.modified = modified
        self.changed = changed
        self.tags = tags
        self.contentHash = contentHash
        self.isDownloaded = isDownloaded
        self.isExcluded = isExcluded
    }

    /// The modification date to the second, the precision every comparison uses.
    var second: Int64 { Int64(modified.timeIntervalSince1970.rounded(.down)) }
}

/// Everything one side holds, from one full check: each folder directly in the parent, with the
/// contents of the synced ones. Items outside the synced folders may be included; they are used
/// only to tell a file moved out from a file deleted.
public struct OneWaySyncListing: Equatable, Sendable {
    public var items: [OneWaySyncItem]
    /// Synced folders (by name) that could not be read completely this pass. Nothing in them is
    /// matched or acted on, and nothing anywhere is called gone, on either side, while any are
    /// listed.
    public var incompleteFolders: Set<String>
    /// iCloud packages in the synced folders that iCloud offloaded from this Mac: their size can't
    /// be read without downloading them, so they aren't in `items`. Each waits on its own, and so
    /// does whatever a record or Dropbox holds at its path or under its ID; everything else in its
    /// folder syncs, and removals elsewhere go ahead.
    public var offloadedPackages: [OneWaySyncOffloadedPackage]
    /// iCloud folders below the synced ones that someone else shared with you, the outermost of
    /// each: it can disappear because they stopped sharing it, with nothing deleted by you.
    public var foldersSharedWithYou: [String]

    public init(items: [OneWaySyncItem], incompleteFolders: Set<String> = [], offloadedPackages: [OneWaySyncOffloadedPackage] = [],
                foldersSharedWithYou: [String] = []) {
        self.items = items
        self.incompleteFolders = incompleteFolders
        self.offloadedPackages = offloadedPackages
        self.foldersSharedWithYou = foldersSharedWithYou
    }
}

/// An iCloud package the lister found offloaded and didn't read, with the document ID it has, if
/// any, so a record of it is held under a new name too.
public struct OneWaySyncOffloadedPackage: Equatable, Sendable {
    public var path: String
    public var documentID: UInt64?

    public init(path: String, documentID: UInt64? = nil) {
        self.path = path
        self.documentID = documentID
    }
}

/// Path arithmetic on the relative, `/`-separated paths the sync works in.
public enum OneWaySyncPath {
    public static func components(_ path: String) -> [String] {
        path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
    }

    public static func depth(_ path: String) -> Int { components(path).count }

    public static func top(_ path: String) -> String { components(path).first ?? "" }

    /// Whether a file's path is directly in the parent, outside every folder: one of the loose
    /// files (`OneWaySyncRecord.looseFiles`).
    public static func isLoose(_ path: String) -> Bool { depth(path) == 1 }

    /// The synced folder a file's path is in, by name, or `OneWaySyncLister.looseFilesName` (`""`)
    /// for a loose file: what holding and first runs go by. Only for a file's path; a folder's is
    /// always its `top`.
    public static func scope(ofFile path: String) -> String { isLoose(path) ? OneWaySyncLister.looseFilesName : top(path) }

    public static func parent(_ path: String) -> String { components(path).dropLast().joined(separator: "/") }

    public static func name(_ path: String) -> String { components(path).last ?? "" }

    public static func join(_ parent: String, _ name: String) -> String { parent.isEmpty ? name : parent + "/" + name }

    /// Whether moving the Dropbox item at `current` to `desired` changes anything Dropbox shows.
    /// The folder part compares as Dropbox does, ignoring case; the last component compares
    /// exactly, so a change of letter case alone is a rename in place. Unicode form never counts.
    public static func needsMove(from current: String, to desired: String) -> Bool {
        let side = OneWaySyncSide.dropbox
        if side.nameKey(parent(current)) != side.nameKey(parent(desired)) { return true }
        return name(current).precomposedStringWithCanonicalMapping != name(desired).precomposedStringWithCanonicalMapping
    }
}
