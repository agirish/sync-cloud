//
//  OneWaySyncRecord.swift
//  SyncCloud
//

import Foundation

/// The one-way sync's memory of the last state both sides agreed on, syncing iCloud Drive ▸
/// Documents to Dropbox ▸ Documents.
///
/// Each side is diffed against this record, never against the other side, so it is the only
/// thing that can tell "deleted in iCloud" from "added in Dropbox". It is tied to this Mac and
/// these accounts and this disk (`binding`): a record carried anywhere else would read every
/// difference as a change to apply, so any mismatch means a new first run, which the user starts.
///
/// Paths are relative to each side's parent folder, `/`-separated, and start with the synced
/// folder's name ("Finance/2026/W-2.pdf"). Dates are whole seconds since 1970, because the design
/// compares dates to the second.
public struct OneWaySyncRecord: Codable, Equatable, Sendable {
    /// The layout this build writes. Version 1 (before change times and refused files) and 2
    /// (before Dropbox's own dates and uploads not yet reported) are read and carried forward; a
    /// record of any other version is never read as this one, so a build that doesn't know a field
    /// can't drop it by writing the record back.
    ///
    /// Version 4 adds `looseFiles`, and is written only while they sync: a build before it would
    /// read their records as files moved out of the synced folders and remove Dropbox's copies.
    /// Without them the record is written as version 3, which every build since reads.
    public static let currentVersion = 4
    static let readableVersions: Set<Int> = [1, 2, 3, currentVersion]
    /// The version written for a record with no loose files.
    static let versionWithoutLooseFiles = 3

    public var version: Int
    public var binding: OneWaySyncBinding
    public var iCloudParent: OneWaySyncParentRecord
    public var dropboxParent: OneWaySyncParentRecord
    /// The folders directly inside both parents that the user ticked.
    public var syncedFolders: [OneWaySyncFolderRecord]
    /// The files directly in both parents, when the user ticked them: synced as if a folder of
    /// their own, with a key for the removal limit and a first run of their own. Nil when they
    /// don't sync, and then the lister never lists them.
    public var looseFiles: OneWaySyncLooseFiles?
    /// Folders below the synced folders, followed by their own IDs so a renamed or moved folder
    /// becomes one move in Dropbox rather than a move per file.
    public var subfolders: [OneWaySyncFolderRecord]
    public var files: [OneWaySyncFileRecord]
    /// Files SyncCloud moved to Dropbox ▸ SyncCloud Removed because iCloud deleted them. If the
    /// iCloud ID turns up again, the file is moved back rather than uploaded again.
    public var removed: [OneWaySyncRemovedFile]
    /// iCloud files whose copy Dropbox refused: never counted as synced, listed as skipped,
    /// and tried again only once the file changes in iCloud.
    public var refused: [OneWaySyncRefusedFile]
    /// Copies SyncCloud wrote whose upload Dropbox hadn't reported by the pass's deadline: recorded
    /// as synced, and read again at the next pass, which lists a refused one as skipped and
    /// stops at once while Dropbox still reports the account full.
    public var pendingUploads: [OneWaySyncPendingUpload]
    /// The next unused `key`, shared by folder and file records.
    public var nextKey: UInt64

    public init(
        version: Int = OneWaySyncRecord.currentVersion,
        binding: OneWaySyncBinding,
        iCloudParent: OneWaySyncParentRecord,
        dropboxParent: OneWaySyncParentRecord,
        syncedFolders: [OneWaySyncFolderRecord] = [],
        looseFiles: OneWaySyncLooseFiles? = nil,
        subfolders: [OneWaySyncFolderRecord] = [],
        files: [OneWaySyncFileRecord] = [],
        removed: [OneWaySyncRemovedFile] = [],
        refused: [OneWaySyncRefusedFile] = [],
        pendingUploads: [OneWaySyncPendingUpload] = [],
        nextKey: UInt64 = 1
    ) {
        self.version = version
        self.binding = binding
        self.iCloudParent = iCloudParent
        self.dropboxParent = dropboxParent
        self.syncedFolders = syncedFolders
        self.looseFiles = looseFiles
        self.subfolders = subfolders
        self.files = files
        self.removed = removed
        self.refused = refused
        self.pendingUploads = pendingUploads
        self.nextKey = nextKey
    }

    /// Reads every field; `refused`, which version 1 didn't have, `pendingUploads`, which
    /// versions 1 and 2 didn't, and `looseFiles`, which only version 4 has, read as none.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        binding = try container.decode(OneWaySyncBinding.self, forKey: .binding)
        iCloudParent = try container.decode(OneWaySyncParentRecord.self, forKey: .iCloudParent)
        dropboxParent = try container.decode(OneWaySyncParentRecord.self, forKey: .dropboxParent)
        syncedFolders = try container.decode([OneWaySyncFolderRecord].self, forKey: .syncedFolders)
        looseFiles = try container.decodeIfPresent(OneWaySyncLooseFiles.self, forKey: .looseFiles)
        subfolders = try container.decode([OneWaySyncFolderRecord].self, forKey: .subfolders)
        files = try container.decode([OneWaySyncFileRecord].self, forKey: .files)
        removed = try container.decode([OneWaySyncRemovedFile].self, forKey: .removed)
        refused = try container.decodeIfPresent([OneWaySyncRefusedFile].self, forKey: .refused) ?? []
        pendingUploads = try container.decodeIfPresent([OneWaySyncPendingUpload].self, forKey: .pendingUploads) ?? []
        nextKey = try container.decode(UInt64.self, forKey: .nextKey)
    }

    /// Writes every field, with version 4 only while loose files sync, so a build before them
    /// still reads a record without any.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(looseFiles == nil ? Self.versionWithoutLooseFiles : Self.currentVersion, forKey: .version)
        try container.encode(binding, forKey: .binding)
        try container.encode(iCloudParent, forKey: .iCloudParent)
        try container.encode(dropboxParent, forKey: .dropboxParent)
        try container.encode(syncedFolders, forKey: .syncedFolders)
        try container.encodeIfPresent(looseFiles, forKey: .looseFiles)
        try container.encode(subfolders, forKey: .subfolders)
        try container.encode(files, forKey: .files)
        try container.encode(removed, forKey: .removed)
        try container.encode(refused, forKey: .refused)
        try container.encode(pendingUploads, forKey: .pendingUploads)
        try container.encode(nextKey, forKey: .nextKey)
    }

    enum CodingKeys: String, CodingKey {
        case version, binding, iCloudParent, dropboxParent, syncedFolders, looseFiles, subfolders, files, removed, refused,
             pendingUploads, nextKey
    }
}

/// What a record belongs to. Any field differing from the running Mac's means a new first run.
public struct OneWaySyncBinding: Codable, Equatable, Sendable {
    public var hardwareID: String
    public var iCloudAccount: String
    /// The Dropbox account folder's path, which names the account (`~/Library/CloudStorage/Dropbox`).
    public var dropboxAccountFolder: String
    public var dataVolumeUUID: String

    public init(hardwareID: String, iCloudAccount: String, dropboxAccountFolder: String, dataVolumeUUID: String) {
        self.hardwareID = hardwareID
        self.iCloudAccount = iCloudAccount
        self.dropboxAccountFolder = dropboxAccountFolder
        self.dataVolumeUUID = dataVolumeUUID
    }

    /// Why a record bound to `self` can't be used on `current`, or nil when it can. An empty
    /// field on either side is a mismatch: a value that couldn't be read can't confirm anything.
    public func mismatch(with current: OneWaySyncBinding) -> OneWaySyncNewFirstRunReason? {
        func differs(_ a: String, _ b: String) -> Bool { a.isEmpty || b.isEmpty || a != b }
        if differs(hardwareID, current.hardwareID) { return .otherMac }
        if differs(iCloudAccount, current.iCloudAccount) { return .otherICloudAccount }
        if differs(dropboxAccountFolder, current.dropboxAccountFolder) { return .otherDropboxAccount }
        if differs(dataVolumeUUID, current.dataVolumeUUID) { return .otherDisk }
        return nil
    }
}

/// A parent folder as set up: its path, and the link it goes through, if any, with that link's
/// target. The parent's own link is followed once and remembered; if it changes, the sync stops.
public struct OneWaySyncParentRecord: Codable, Equatable, Sendable {
    public var path: String
    public var link: String?
    public var linkTarget: String?

    public init(path: String, link: String? = nil, linkTarget: String? = nil) {
        self.path = path
        self.link = link
        self.linkTarget = linkTarget
    }
}

/// A folder's own identity on one side: its inode, which the lister reads, and room for a
/// provider's item ID, which nothing fills yet (the lister reads only `lstat`).
public struct OneWaySyncFolderID: Codable, Hashable, Sendable {
    public var inode: UInt64?
    public var providerItemID: String?

    public init(inode: UInt64? = nil, providerItemID: String? = nil) {
        self.inode = inode
        self.providerItemID = providerItemID
    }

    /// The key a recorded folder is looked up by: the provider's item ID when there is one, which
    /// survives a rename made on another device, else the inode. Nil when neither is set, since
    /// an empty ID is never used.
    var lookupKey: String? {
        if let providerItemID, !providerItemID.isEmpty { return "p:" + providerItemID }
        if let inode, inode != 0 { return "i:\(inode)" }
        return nil
    }

    /// Every key a folder on disk can be found by.
    var allKeys: [String] {
        var keys: [String] = []
        if let providerItemID, !providerItemID.isEmpty { keys.append("p:" + providerItemID) }
        if let inode, inode != 0 { keys.append("i:\(inode)") }
        return keys
    }
}

/// The files directly in both parents, synced as one more scope beside the synced folders.
public struct OneWaySyncLooseFiles: Codable, Equatable, Sendable {
    /// From the record's `nextKey`, like a synced folder's: what the removal limit counts by.
    public var key: UInt64
    /// False until their first run is applied. Ticked again after Stop Syncing, a first run again.
    public var firstRunCompleted: Bool

    public init(key: UInt64, firstRunCompleted: Bool) {
        self.key = key
        self.firstRunCompleted = firstRunCompleted
    }
}

public struct OneWaySyncFolderRecord: Codable, Equatable, Sendable {
    public var key: UInt64
    public var iCloudPath: String
    public var dropboxPath: String
    public var iCloudID: OneWaySyncFolderID?
    public var dropboxID: OneWaySyncFolderID?
    /// Read only for a synced folder: false until its first run is applied. A folder synced again
    /// after Stop Syncing starts over with a first run. No default: a folder recorded without
    /// saying would skip its first run.
    public var firstRunCompleted: Bool

    public init(
        key: UInt64, iCloudPath: String, dropboxPath: String,
        iCloudID: OneWaySyncFolderID? = nil, dropboxID: OneWaySyncFolderID? = nil,
        firstRunCompleted: Bool
    ) {
        self.key = key
        self.iCloudPath = iCloudPath
        self.dropboxPath = dropboxPath
        self.iCloudID = iCloudID
        self.dropboxID = dropboxID
        self.firstRunCompleted = firstRunCompleted
    }

    func path(on side: OneWaySyncSide) -> String { side == .iCloud ? iCloudPath : dropboxPath }
    func id(on side: OneWaySyncSide) -> OneWaySyncFolderID? { side == .iCloud ? iCloudID : dropboxID }
}

public struct OneWaySyncFileRecord: Codable, Equatable, Sendable {
    public var key: UInt64
    public var iCloudPath: String
    public var dropboxPath: String
    /// Document IDs. Never 0: an empty ID is never recorded.
    public var iCloudID: UInt64?
    public var dropboxID: UInt64?
    public var size: Int64
    /// Modification date in whole seconds since 1970: iCloud's file's, and Dropbox's copy's unless
    /// `dropboxModified` says otherwise.
    public var modified: Int64
    /// Dropbox's copy's own date, when it differs from iCloud's: a pair adopted as identical
    /// whose two files carry different dates. Nil when Dropbox's copy has iCloud's date.
    public var dropboxModified: Int64?
    /// iCloud's change time (`st_ctimespec`) in nanoseconds since 1970, when the file was on this
    /// Mac as recorded; nil while it was offloaded, or unknown (a version 1 record). An edit that
    /// keeps the size and date moves it, and so do tags, attributes and offloading.
    public var changed: Int64?
    public var tags: [String]
    public var contentHash: String?
    /// When SyncCloud first saw the file gone from iCloud, in seconds. It is removed from Dropbox
    /// only once it has been gone 30 minutes and is still gone at a later full check.
    public var iCloudGoneSince: Int64?
    /// When SyncCloud last put iCloud's version back after the file was deleted, renamed or moved
    /// in Dropbox. A second such change within a day waits for the user.
    public var matchedICloudAt: Int64?
    /// The iCloud folder someone else shared with you that holds the file, by its path when the file
    /// was last there; nil for any other file. If the whole folder goes, its removals wait for you.
    public var sharedWithYouIn: String?

    public init(
        key: UInt64, iCloudPath: String, dropboxPath: String,
        iCloudID: UInt64?, dropboxID: UInt64?,
        size: Int64, modified: Int64, dropboxModified: Int64? = nil, changed: Int64? = nil, tags: [String] = [],
        contentHash: String? = nil, iCloudGoneSince: Int64? = nil, matchedICloudAt: Int64? = nil,
        sharedWithYouIn: String? = nil
    ) {
        self.key = key
        self.iCloudPath = iCloudPath
        self.dropboxPath = dropboxPath
        self.iCloudID = iCloudID
        self.dropboxID = dropboxID
        self.size = size
        self.modified = modified
        self.dropboxModified = dropboxModified
        self.changed = changed
        self.tags = tags
        self.contentHash = contentHash
        self.iCloudGoneSince = iCloudGoneSince
        self.matchedICloudAt = matchedICloudAt
        self.sharedWithYouIn = sharedWithYouIn
    }

    func path(on side: OneWaySyncSide) -> String { side == .iCloud ? iCloudPath : dropboxPath }
    func id(on side: OneWaySyncSide) -> UInt64? { side == .iCloud ? iCloudID : dropboxID }

    /// The date the copy on `side` had when the two last agreed.
    public func modified(on side: OneWaySyncSide) -> Int64 { side == .iCloud ? modified : dropboxModified ?? modified }

    /// Whether `item`, on `side`, differs from the file as recorded: by size or date, or by a hash
    /// both have. The planner and the record keeper ask the same question.
    func differs(from item: OneWaySyncItem, on side: OneWaySyncSide) -> Bool {
        if item.size != size || item.second != modified(on: side) { return true }
        if let hash = item.contentHash, let recorded = contentHash { return hash != recorded }
        return false
    }

    /// Takes iCloud's file as what both sides now hold: its size, date, change time, tags and
    /// hash, with Dropbox's copy dated `dropboxSecond` (its own date, for a pair adopted as
    /// identical; iCloud's, for a copy SyncCloud wrote).
    mutating func take(_ i: OneWaySyncItem, dropboxSecond: Int64?, hash: String?) {
        size = i.size
        modified = i.second
        dropboxModified = dropboxSecond.flatMap { $0 == i.second ? nil : $0 }
        changed = i.isDownloaded ? i.changed : nil
        tags = i.tags
        contentHash = i.contentHash ?? hash
    }
}

public struct OneWaySyncRemovedFile: Codable, Equatable, Sendable {
    /// The file as it was synced when SyncCloud removed it.
    public var file: OneWaySyncFileRecord
    /// Where it went, relative to the Dropbox parent's account folder (`SyncCloud Removed/…`).
    public var removedPath: String

    public init(file: OneWaySyncFileRecord, removedPath: String) {
        self.file = file
        self.removedPath = removedPath
    }
}

/// A copy SyncCloud wrote whose upload Dropbox hadn't reported by the pass's deadline.
public struct OneWaySyncPendingUpload: Codable, Equatable, Sendable {
    /// The file record it was recorded as.
    public var record: UInt64
    /// Where it is in Dropbox, relative to the Dropbox parent.
    public var dropboxPath: String
    /// A copy of a file Dropbox had no copy of before; false for a replace or a move back.
    public var wasNew: Bool
    /// The copy's size and date (whole seconds) as written: a copy since changed is no longer
    /// SyncCloud's, and its upload says nothing about this one.
    public var size: Int64
    public var modified: Int64
    public var writtenAt: Int64

    public init(record: UInt64, dropboxPath: String, wasNew: Bool, size: Int64, modified: Int64, writtenAt: Int64) {
        self.record = record
        self.dropboxPath = dropboxPath
        self.wasNew = wasNew
        self.size = size
        self.modified = modified
        self.writtenAt = writtenAt
    }
}

/// An iCloud file whose copy Dropbox refused: an upload error naming the file (its name, or a
/// kind Dropbox never syncs) or Dropbox's ignore mark. Never adopted as synced, however alike the
/// two copies look; it stays listed as skipped until iCloud's file changes (its name, size, date,
/// or a change time that moved with different contents), and is then written again.
public struct OneWaySyncRefusedFile: Codable, Equatable, Sendable {
    /// iCloud's file as it was when its copy was refused.
    public var iCloudPath: String
    public var iCloudID: UInt64?
    public var size: Int64
    /// Whole seconds since 1970.
    public var modified: Int64
    /// Change time in nanoseconds, when the file was on this Mac.
    public var changed: Int64?
    /// Where SyncCloud put the copy Dropbox refused, relative to the Dropbox parent, and its size
    /// and date (whole seconds) as written: a retry writes over that copy, a later pass never reads
    /// it as Dropbox's own file, and once iCloud's file is gone it goes to SyncCloud Removed.
    public var dropboxPath: String
    public var copySize: Int64
    public var copyModified: Int64
    /// The file's record, for an edit whose replace was refused; nil for a file never synced.
    public var record: UInt64?
    /// Dropbox's words, for the log.
    public var why: String
    public var refusedAt: Int64

    public init(iCloudPath: String, iCloudID: UInt64?, size: Int64, modified: Int64, changed: Int64?,
                dropboxPath: String, copySize: Int64? = nil, copyModified: Int64? = nil,
                record: UInt64?, why: String, refusedAt: Int64) {
        self.iCloudPath = iCloudPath
        self.iCloudID = iCloudID
        self.size = size
        self.modified = modified
        self.changed = changed
        self.dropboxPath = dropboxPath
        self.copySize = copySize ?? size
        self.copyModified = copyModified ?? modified
        self.record = record
        self.why = why
        self.refusedAt = refusedAt
    }
}

/// Why a stored record can't be used, so the sync stops with *Needs a new first run*. It never
/// runs one on its own.
public enum OneWaySyncNewFirstRunReason: Equatable, Sendable {
    case noRecord
    case unreadable
    case unsupportedVersion(Int)
    case otherMac
    case otherICloudAccount
    case otherDropboxAccount
    case otherDisk
    /// The record is fine but Dropbox holds no marker naming a Mac (`OneWaySyncMacMarker`):
    /// turned off on another Mac, or the marker was lost, so this Mac can't tell it still owns
    /// the sync.
    case noMarker
}

public enum OneWaySyncRecordLoad: Equatable, Sendable {
    case ready(OneWaySyncRecord)
    case needsNewFirstRun(OneWaySyncNewFirstRunReason)
}

public extension OneWaySyncRecord {

    /// Reads a stored record for the Mac and accounts described by `binding`. The version is read
    /// on its own first, so a record from a newer build is reported as such rather than as
    /// unreadable, and never half-decoded. A version 1 record reads as this version with no change
    /// times and nothing refused: the first pass records each file's change time without hashing.
    static func load(_ data: Data?, on binding: OneWaySyncBinding) -> OneWaySyncRecordLoad {
        guard let data else { return .needsNewFirstRun(.noRecord) }
        struct Header: Decodable { var version: Int }
        guard let header = try? JSONDecoder().decode(Header.self, from: data) else {
            return .needsNewFirstRun(.unreadable)
        }
        guard readableVersions.contains(header.version) else {
            return .needsNewFirstRun(.unsupportedVersion(header.version))
        }
        guard var record = try? JSONDecoder().decode(OneWaySyncRecord.self, from: data) else {
            return .needsNewFirstRun(.unreadable)
        }
        record.version = currentVersion
        if let reason = record.binding.mismatch(with: binding) { return .needsNewFirstRun(reason) }
        return .ready(record)
    }

    /// Whether a file at `path` on `side` is in the sync: below a synced folder, under its recorded
    /// name, or directly in the parent while the loose files sync.
    func covers(file path: String, on side: OneWaySyncSide) -> Bool {
        if OneWaySyncPath.isLoose(path) { return looseFiles != nil }
        let top = side.nameKey(OneWaySyncPath.top(path))
        return syncedFolders.contains { side.nameKey($0.path(on: side)) == top }
    }

    /// The stored form. Keys are sorted so an unchanged record writes the same bytes.
    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }
}
