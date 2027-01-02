import Foundation
import Sync

// MARK: - What the sync does with each difference (VW14b, VW15)

/// What one-way sync does with one of Compare's differences, while the panes show the sync's two
/// sides. Compare's count is split by it, so the parts add up to the differences on screen. The
/// sync's own count ("3 changes since …") measured something else: every synced folder, against
/// its record, live; shown beside Compare's, the two read as one number contradicting itself.
public enum OneWaySyncDifferenceGroup: String, CaseIterable, Sendable {
    /// Sync Now copies it to Dropbox, or removes Dropbox's copy.
    case toSync
    /// Edited or deleted in Dropbox since the last sync, where the sync's settings say to ask:
    /// the sync waits for the user.
    case changedInDropbox
    /// In Dropbox alone, and never synced: the user's own, which the sync leaves alone.
    case onlyInDropbox
    /// Synced, and neither side changed since: the same file, whose two copies differ only in
    /// their dates (setup matched it, and Dropbox kept its own). The sync leaves it.
    case alreadySynced
    /// In iCloud, but the sync doesn't carry it: outside the synced folders, a file the user
    /// stopped syncing, one Dropbox refused, or a name the sync never lists.
    case notSynced

    /// The list section's title.
    public var title: String {
        switch self {
        case .toSync: return "To sync"
        case .changedInDropbox: return "Changed in Dropbox"
        case .onlyInDropbox: return "Only in Dropbox"
        case .alreadySynced: return "Already synced"
        case .notSynced: return "Not synced"
        }
    }

    /// The words after a count in the bar, so the bar reads as one line: "7 only in Dropbox".
    public var countLabel: String {
        switch self {
        case .toSync: return "to sync"
        case .changedInDropbox: return "changed in Dropbox"
        case .onlyInDropbox: return "only in Dropbox"
        case .alreadySynced: return "already synced"
        case .notSynced: return "not synced"
        }
    }

    /// The section's note, after its count.
    public var note: String {
        switch self {
        case .toSync: return "Sync Now copies these to Dropbox, or removes them there"
        case .changedInDropbox: return "changed in Dropbox since the last sync, or held for you; the sync asks first"
        case .onlyInDropbox: return "yours; the sync leaves them"
        case .alreadySynced: return "the same file on both sides; only the dates differ"
        case .notSynced: return "the sync doesn’t carry these"
        }
    }

    /// A count's tooltip in the bar.
    public var help: String {
        switch self {
        case .toSync:
            return "Sync Now copies these to Dropbox, or removes them there once they’ve been gone from iCloud 30 minutes. It syncs every synced folder, not only the ones on screen."
        case .changedInDropbox: return "Changed in Dropbox since the last sync, or held for you, such as a synced folder renamed, or a file of Dropbox’s own at a synced name. The sync asks before it touches these."
        case .onlyInDropbox: return "Files only in Dropbox are yours. The sync leaves them."
        case .alreadySynced:
            return "Synced files whose two copies differ only in their dates: Dropbox kept its own when setup matched them. The sync leaves them."
        case .notSynced: return "Outside the synced folders, stopped syncing, skipped, in a folder you share in iCloud, or a kind the sync never copies, such as a Photos library. The sync doesn’t carry these."
        }
    }

    /// The section header's glyph, in place of a folder's.
    var symbol: String {
        switch self {
        case .toSync: return "arrow.right.circle"
        case .changedInDropbox: return "exclamationmark.circle"
        case .onlyInDropbox: return "tray"
        case .alreadySynced: return "checkmark.circle"
        case .notSynced: return "minus.circle"
        }
    }

    /// The key its list section folds under. A top-level folder's name never starts with "/"
    /// (`DifferenceGrouping` drops empty components), so it can't collide with one.
    var sectionKey: String { "/sync:" + rawValue }

    /// The group a section key names, or nil for a folder's section.
    static func ofSectionKey(_ key: String) -> OneWaySyncDifferenceGroup? {
        guard key.hasPrefix("/sync:") else { return nil }
        return OneWaySyncDifferenceGroup(rawValue: String(key.dropFirst("/sync:".count)))
    }
}

/// Compare's rows sorted by what the sync does with them: each row's group by id, and how many
/// of the rows asked about are in each.
public struct OneWaySyncDifferenceGroups: Equatable {
    /// Every row sorted so far, by id. May hold rows a copy has since consumed; asking by a row's
    /// id is what matters.
    public let byID: [UUID: OneWaySyncDifferenceGroup]
    public let counts: [OneWaySyncDifferenceGroup: Int]
    /// The rows of `.toSync` a sync can't carry yet: gone from iCloud less than 30 minutes.
    public let notDue: Int

    public init(byID: [UUID: OneWaySyncDifferenceGroup], counts: [OneWaySyncDifferenceGroup: Int], notDue: Int = 0) {
        self.byID = byID
        self.counts = counts
        self.notDue = notDue
    }

    public func count(_ group: OneWaySyncDifferenceGroup) -> Int { counts[group, default: 0] }
    public var total: Int { counts.values.reduce(0, +) }
}

/// The sync's record, folded the way the sync folds names (`OneWaySyncSide.nameKey`), for sorting
/// Compare's rows. Built once per record, list of stopped files and settings.
struct OneWaySyncCompareIndex {
    /// Each synced folder's iCloud name.
    let syncedFolders: Set<String>
    /// Each synced folder's Dropbox name, by its iCloud name's key.
    let syncedFolderDropbox: [String: String]
    /// Each synced folder's Dropbox name, as a key.
    let syncedDropboxTops: Set<String>
    /// The synced folders whose first run hasn't finished, by iCloud name key.
    let firstRunTops: Set<String>
    let syncsLooseFiles: Bool
    let looseFirstRun: Bool
    /// Each synced file's record, by its iCloud path.
    let files: [String: OneWaySyncFileRecord]
    let dropbox: OneWaySyncDropboxKeys
    /// The iCloud paths of files and folders the user stopped syncing.
    let stopped: Set<String>
    /// The iCloud paths of files Dropbox refused.
    let refused: Set<String>
    /// The folders shared in iCloud below a synced one, by iCloud path, as the last look found them.
    let shared: Set<String>
    let settings: OneWaySyncSettings

    init(record: OneWaySyncRecord, exclusions: OneWaySyncExclusions, settings: OneWaySyncSettings,
         shared: [String] = [], dropbox: OneWaySyncDropboxKeys? = nil) {
        let key = OneWaySyncSide.iCloud.nameKey
        syncedFolders = Set(record.syncedFolders.map { key($0.iCloudPath) })
        syncedFolderDropbox = Self.syncedFolderDropbox(record)
        syncedDropboxTops = Set(record.syncedFolders.map { OneWaySyncSide.dropbox.nameKey($0.dropboxPath) })
        firstRunTops = Set(record.syncedFolders.filter { !$0.firstRunCompleted }.map { key($0.iCloudPath) })
        syncsLooseFiles = record.looseFiles != nil
        looseFirstRun = record.looseFiles.map { !$0.firstRunCompleted } ?? false
        var files: [String: OneWaySyncFileRecord] = [:]
        for file in record.files where files[key(file.iCloudPath)] == nil { files[key(file.iCloudPath)] = file }
        self.files = files
        self.dropbox = dropbox ?? OneWaySyncDropboxKeys(record)
        stopped = Set(exclusions.files.map { key($0.iCloudPath) })
        refused = Set(record.refused.map { key($0.iCloudPath) })
        self.shared = Set(shared.map(key))
        self.settings = settings
    }

    /// Each synced folder's Dropbox name, by its iCloud name's key; the first of a key wins.
    static func syncedFolderDropbox(_ record: OneWaySyncRecord) -> [String: String] {
        Dictionary(record.syncedFolders.map { (OneWaySyncSide.iCloud.nameKey($0.iCloudPath), $0.dropboxPath) },
                   uniquingKeysWith: { first, _ in first })
    }

    /// Whether the record has a file or folder at this Dropbox path, or synced files below it:
    /// gone from iCloud, it is the sync's to remove.
    func recordsInDropbox(_ path: String) -> Bool {
        let key = OneWaySyncSide.dropbox.nameKey(path)
        return dropbox.files[key] != nil || dropbox.folders[key] != nil || dropbox.holders.contains(key)
    }

    /// The synced file at this iCloud path, or the package it is inside: the sync records a
    /// package as one file, so a file inside one is decided by the package's record.
    func recordedFile(iCloud path: String) -> (file: OneWaySyncFileRecord, inside: Bool)? {
        let key = OneWaySyncSide.iCloud.nameKey
        var prefix = ""
        let parts = path.split(separator: "/").map(String.init)
        for (index, part) in parts.enumerated() {
            prefix = prefix.isEmpty ? part : prefix + "/" + part
            if let file = files[key(prefix)] { return (file, index < parts.count - 1) }
        }
        return nil
    }

    /// The same, by a Dropbox path: the synced file there, or the package it is inside.
    func recordedFile(dropbox path: String) -> (file: OneWaySyncFileRecord, inside: Bool)? {
        let key = OneWaySyncSide.dropbox.nameKey
        var prefix = ""
        let parts = path.split(separator: "/").map(String.init)
        for (index, part) in parts.enumerated() {
            prefix = prefix.isEmpty ? part : prefix + "/" + part
            if let iCloudPath = dropbox.files[key(prefix)], let file = files[OneWaySyncSide.iCloud.nameKey(iCloudPath)] {
                return (file, index < parts.count - 1)
            }
        }
        return nil
    }

    /// Whether the files at this iCloud path still have their first run ahead: different files at
    /// one name then go by which is newer, where later they wait.
    func isFirstRun(_ path: String) -> Bool {
        guard let top = path.split(separator: "/").first else { return false }
        if !path.contains("/") { return looseFirstRun }
        return firstRunTops.contains(OneWaySyncSide.iCloud.nameKey(String(top)))
    }

    /// Whether the sync carries an iCloud item at `path`: inside a synced folder (or directly in
    /// the parent, while those files sync), not stopped, not refused, and a name it lists.
    func carries(_ path: String, isFolder: Bool) -> Bool {
        let parts = path.split(separator: "/").map(String.init)
        guard let top = parts.first else { return false }
        for part in parts {
            if OneWaySyncLister.isNeverListed(part) || OneWaySyncLister.refusedByDropbox.contains(part)
                || OneWaySyncLister.liveLibraryExtensions.contains((part as NSString).pathExtension.lowercased()) {
                return false
            }
        }
        let key = OneWaySyncSide.iCloud.nameKey
        if parts.count == 1, !isFolder {
            guard syncsLooseFiles else { return false }
        } else if !syncedFolders.contains(key(top)) {
            return false
        }
        // Stopped or shared: the item itself, or a folder above it.
        var prefix = ""
        for part in parts {
            prefix = prefix.isEmpty ? part : prefix + "/" + part
            if stopped.contains(key(prefix)) || shared.contains(key(prefix)) { return false }
        }
        return !refused.contains(key(path))
    }
}

/// Sorts Compare's rows into `OneWaySyncDifferenceGroup`s from the sync's record, by the rules the
/// sync's planner (`OneWaySyncPlanner`) decides each file by. Pure: it reads no disk, so its cases
/// are tested directly. Compare matches the two sides by path, as the record does, and the panes
/// show the same place on both sides, so a row's path is the same item on both.
///
/// What it can't see, it can't sort as the sync would: a file renamed or moved in Dropbox (the
/// sync finds it by its ID; here it is a file only in Dropbox, and a synced one gone from
/// Dropbox), an iCloud file offloaded from this Mac, an edit that kept the size and date, or a
/// second change in Dropbox within a day of the sync undoing the first.
struct OneWaySyncDifferenceSorter {
    /// Which pane shows iCloud's side.
    let iCloudIsLeft: Bool
    /// Each pane's folder relative to its side's parent: "" for the parent, "Finance" for a
    /// synced folder.
    let iCloudBase: String
    let dropboxBase: String
    /// The panes' folders as the rows spell them, so each side's name is read off its own path:
    /// Compare pairs names that differ only in letter case, and iCloud's names keep their case.
    let rowRoots: (left: String, right: String)?
    let index: OneWaySyncCompareIndex

    /// Nil unless one root is in iCloud's parent and the other in Dropbox's, at the same place:
    /// both parents, or one synced folder (or a folder in it) on both sides. Every root is
    /// canonical (`OneWaySyncDisk.canonicalPath`), as `places(for:)` gives the parents; `rowRoots`
    /// are the same folders as the rows spell them.
    init?(index: OneWaySyncCompareIndex, iCloudParent: String, dropboxParent: String,
          leftRoot: String, rightRoot: String, rowRoots: (left: String, right: String)? = nil) {
        guard let bases = Self.bases(iCloudParent: iCloudParent, dropboxParent: dropboxParent,
                                     leftRoot: leftRoot, rightRoot: rightRoot,
                                     syncedFolderDropbox: index.syncedFolderDropbox) else { return nil }
        (iCloudIsLeft, iCloudBase, dropboxBase) = bases
        self.rowRoots = rowRoots
        self.index = index
    }

    /// Which root is iCloud's, and each relative to its parent, when the two are the same place on
    /// the sync's two sides (VW5): both parents, or the same synced folder or a folder inside it,
    /// by Dropbox's names. Nil for any other pair, such as iCloud's Finance against Dropbox's
    /// Taxes, or against Finance/2026.
    static func bases(iCloudParent: String, dropboxParent: String, leftRoot: String, rightRoot: String,
                      syncedFolderDropbox: [String: String]) -> (iCloudIsLeft: Bool, iCloud: String, dropbox: String)? {
        func relative(_ root: String, to parent: String) -> String? {
            if root == parent { return "" }
            guard root.hasPrefix(parent + "/") else { return nil }
            return String(root.dropFirst(parent.count + 1))
        }
        let found: (Bool, String, String)
        if let i = relative(leftRoot, to: iCloudParent), let d = relative(rightRoot, to: dropboxParent) {
            found = (true, i, d)
        } else if let i = relative(rightRoot, to: iCloudParent), let d = relative(leftRoot, to: dropboxParent) {
            found = (false, i, d)
        } else {
            return nil
        }
        let (iCloudIsLeft, i, d) = found
        if i.isEmpty || d.isEmpty { return i.isEmpty && d.isEmpty ? found : nil }
        let parts = i.split(separator: "/").map(String.init)
        guard let dropboxTop = syncedFolderDropbox[OneWaySyncSide.iCloud.nameKey(parts[0])] else { return nil }
        let counterpart = ([dropboxTop] + parts.dropFirst()).joined(separator: "/")
        guard OneWaySyncSide.dropbox.nameKey(counterpart) == OneWaySyncSide.dropbox.nameKey(d) else { return nil }
        return (iCloudIsLeft, i, d)
    }

    /// The compared folders, read off the rows: each row's absolute path less its relative one.
    /// Nil when no row has both (an empty list, or only rows whose names Compare matched across
    /// an invisible difference).
    static func roots(of differences: [FileDifference]) -> (left: String, right: String)? {
        for difference in differences {
            let suffix = "/" + difference.relativePath
            guard !difference.relativePath.isEmpty,
                  difference.leftItemPath.hasSuffix(suffix), difference.rightItemPath.hasSuffix(suffix) else { continue }
            return (String(difference.leftItemPath.dropLast(suffix.count)),
                    String(difference.rightItemPath.dropLast(suffix.count)))
        }
        return nil
    }

    static func join(_ base: String, _ path: String) -> String {
        base.isEmpty ? path : base + "/" + path
    }

    /// One side of a row: whether it has the item, whether that is a folder, and its size and
    /// date in whole seconds, as the sync reads them.
    struct Side {
        let present: Bool
        let isFolder: Bool
        let size: Int?
        let second: Int64?

        /// Whether this side's file is not the one recorded on `side`: another size or second.
        func differs(from file: OneWaySyncFileRecord, on side: OneWaySyncSide) -> Bool {
            guard present, !isFolder, let size, let second else { return present }
            return Int64(size) != file.size || second != file.modified(on: side)
        }
    }

    /// What the sync does with a row, before the bar names it.
    enum Fate: Equatable {
        /// Sync Now copies, replaces, moves back or removes it in Dropbox.
        case copies
        /// The sync holds it until the user says which to keep.
        case waits
        /// Synced, and neither side has changed since: the two differ only in their dates.
        case unchanged
        /// In Dropbox alone, and never synced.
        case dropboxOwn
        /// In iCloud, and not the sync's to carry.
        case notCarried

        var group: OneWaySyncDifferenceGroup {
            switch self {
            case .copies: return .toSync
            case .waits: return .changedInDropbox
            case .unchanged: return .alreadySynced
            case .dropboxOwn: return .onlyInDropbox
            case .notCarried: return .notSynced
            }
        }
    }

    func group(of difference: FileDifference) -> OneWaySyncDifferenceGroup { fate(of: difference).group }

    /// When a row in Dropbox alone can go, once a sync has seen its every file gone from iCloud.
    func removalDue(_ difference: FileDifference) -> Date? {
        guard difference.type == (iCloudIsLeft ? .missingOnLeft : .missingOnRight) else { return nil }
        return index.dropbox.goneSince(OneWaySyncSide.dropbox.nameKey(paths(of: difference).dropbox))
            .map(OneWaySyncDeletionsWaiting.due(goneSince:))
    }

    /// Each side's path below its parent, in its own spelling.
    func paths(of difference: FileDifference) -> (iCloud: String, dropbox: String) {
        func own(_ itemPath: String, _ root: String?) -> String {
            guard let root, itemPath.hasPrefix(root + "/") else { return difference.relativePath }
            return String(itemPath.dropFirst(root.count + 1))
        }
        let left = own(difference.leftItemPath, rowRoots?.left)
        let right = own(difference.rightItemPath, rowRoots?.right)
        let (i, d) = iCloudIsLeft ? (left, right) : (right, left)
        return (Self.join(iCloudBase, i), Self.join(dropboxBase, d))
    }

    func fate(of difference: FileDifference) -> Fate {
        let (iCloudPath, dropboxPath) = paths(of: difference)
        func side(_ left: Bool) -> Side {
            let missing = difference.type == (left ? .missingOnLeft : .missingOnRight)
            let date = left ? difference.leftModified : difference.rightModified
            return Side(present: !missing, isFolder: left ? difference.leftIsDirectory : difference.rightIsDirectory,
                        size: left ? difference.leftFileSize : difference.rightFileSize,
                        second: date.map { Int64($0.timeIntervalSince1970.rounded(.down)) })
        }
        let i = side(iCloudIsLeft), d = side(!iCloudIsLeft)
        let settings = index.settings
        let isTop = !iCloudPath.contains("/")

        if !i.present {
            // A synced folder gone from iCloud, renamed or moved there, waits as a whole.
            if isTop, d.isFolder, index.syncedDropboxTops.contains(OneWaySyncSide.dropbox.nameKey(dropboxPath)) {
                return .waits
            }
            if let (file, inside) = index.recordedFile(dropbox: dropboxPath) {
                // Gone from iCloud: removed once it has been gone 30 minutes, unless Dropbox's
                // copy changed since and the settings say to ask. Inside a package, Dropbox's copy
                // has a file iCloud's lacks: either side's change.
                if inside { return packageFate(file, i: i, d: d) }
                if d.differs(from: file, on: .dropbox), settings.whenEdited == .askMe { return .waits }
                return .copies
            }
            if index.recordsInDropbox(dropboxPath) { return .copies }
            // A conflicted copy Dropbox made of a synced file waits as an edit.
            if let original = OneWaySyncPlanner.conflictedCopyOriginal(dropboxPath),
               index.recordedFile(dropbox: original)?.inside == false {
                return .waits
            }
            return .dropboxOwn
        }
        guard index.carries(iCloudPath, isFolder: i.isFolder) else { return .notCarried }
        let recorded = index.recordedFile(iCloud: iCloudPath)

        if !d.present {
            // A synced folder gone from Dropbox, renamed or moved there, waits as a whole.
            if isTop, i.isFolder, index.syncedFolders.contains(OneWaySyncSide.iCloud.nameKey(iCloudPath)) {
                return .waits
            }
            if let (file, inside) = recorded {
                if inside { return packageFate(file, i: i, d: d) }
                // Deleted, renamed or moved in Dropbox: put back, unless the settings say to ask.
                return settings.whenDeletedRenamedOrMoved == .askMe ? .waits : .copies
            }
            // A folder holding synced files, deleted in Dropbox: each file is put back or waits.
            if i.isFolder, index.dropbox.holders.contains(OneWaySyncSide.dropbox.nameKey(dropboxPath))
                || index.dropbox.folders[OneWaySyncSide.dropbox.nameKey(dropboxPath)] != nil {
                return settings.whenDeletedRenamedOrMoved == .askMe ? .waits : .copies
            }
            // Never synced: copied.
            return .copies
        }

        // On both sides.
        if let (file, inside) = recorded {
            if inside { return packageFate(file, i: i, d: d) }
            return pairFate(iEdited: i.differs(from: file, on: .iCloud), dEdited: d.differs(from: file, on: .dropbox))
        }
        // Not recorded, on both sides: Dropbox's own file at a name iCloud has. The same size, the
        // sync reads both and takes them as one file if they are. Otherwise, before the folder's
        // first run finishes the newer goes; after, Dropbox's is never overwritten, and it waits.
        if !i.isFolder, !d.isFolder {
            if let size = i.size, size == d.size { return .copies }
            if index.isFirstRun(iCloudPath), let iSecond = i.second, let dSecond = d.second, iSecond > dSecond {
                return .copies
            }
        }
        return .waits
    }

    /// A synced file on both sides: edited in Dropbox since the record, whatever iCloud did, goes
    /// by the *Edited* setting; else an edit in iCloud is copied; else the sync leaves it.
    func pairFate(iEdited: Bool, dEdited: Bool) -> Fate {
        if dEdited { return index.settings.whenEdited == .askMe ? .waits : .copies }
        return iEdited ? .copies : .unchanged
    }

    /// A row inside a synced package, decided by the package: a side changed it when its file there
    /// is newer than that side's recorded date, or when it lacks a file the other side has kept
    /// unchanged since.
    func packageFate(_ file: OneWaySyncFileRecord, i: Side, d: Side) -> Fate {
        func newer(_ side: Side, than second: Int64) -> Bool { side.second.map { $0 > second } ?? false }
        let iSecond = file.modified(on: .iCloud), dSecond = file.modified(on: .dropbox)
        let iEdited = i.present ? newer(i, than: iSecond) : d.present && !newer(d, than: dSecond)
        let dEdited = d.present ? newer(d, than: dSecond) : i.present && !newer(i, than: iSecond)
        return pairFate(iEdited: iEdited, dEdited: dEdited)
    }
}

/// The sorter and its answers, kept on the controller until the record, the stopped files, the
/// settings or the compared folders change.
struct OneWaySyncCompareMemo {
    let settings: OneWaySyncSettings
    let shared: [String]
    let roots: [String]
    let sorter: OneWaySyncDifferenceSorter?
    var byID: [UUID: OneWaySyncDifferenceGroup] = [:]
    /// When each row a sync has seen gone from iCloud can go.
    var dueByID: [UUID: Date] = [:]
    /// Started from the rows sorted before the record changed, for a scan older than the last
    /// sync; dropped once a newer scan is asked about.
    var fromCarry = false
}

extension OneWaySyncController {
    /// What the sync does with each of `differences`, or nil when they don't compare the sync's
    /// two sides (or before setup, or while another Mac syncs). Sorted rows are remembered by id,
    /// so a render asks the record once per new row. `scannedAt` is when the rows' folders were
    /// read (`FileSyncManager.lastScanReadAt`).
    public func differenceGroups(_ differences: [FileDifference], scannedAt: Date? = nil, now: Date = Date()) -> OneWaySyncDifferenceGroups? {
        guard let record, otherMac == nil,
              let roots = OneWaySyncDifferenceSorter.roots(of: differences) else { return nil }
        let settings = state?.settings ?? OneWaySyncSettings()
        // Rows read before the last sync keep the groups they had before it changed the record:
        // sorted against what it just wrote, an edit it copied would read as one made in Dropbox.
        // Compare scans again once the sync has written, and that scan's rows are sorted afresh.
        let scanPredatesSync = scannedAt.flatMap { at in
            state?.lastSyncAt.map { at.timeIntervalSince1970 < TimeInterval($0) }
        } ?? false
        if !scanPredatesSync { compareCarry = nil }
        let shared = lastLook.map(Self.sharedFolders) ?? state?.sharedFolders ?? []
        if compareMemo?.settings != settings || compareMemo?.shared != shared || compareMemo?.roots != [roots.left, roots.right]
            || (compareMemo?.fromCarry == true && !scanPredatesSync) {
            let places = places(for: record)
            let index = OneWaySyncCompareIndex(record: record, exclusions: exclusions, settings: settings,
                                               shared: shared, dropbox: foldedDropboxKeys(record))
            let sorter = OneWaySyncDifferenceSorter(
                index: index, iCloudParent: places.iCloudParent.path, dropboxParent: places.dropboxParent.path,
                leftRoot: OneWaySyncDisk.canonicalPath(URL(fileURLWithPath: roots.left)),
                rightRoot: OneWaySyncDisk.canonicalPath(URL(fileURLWithPath: roots.right)), rowRoots: roots)
            compareSorterBuilds += 1
            var memo = OneWaySyncCompareMemo(settings: settings, shared: shared, roots: [roots.left, roots.right], sorter: sorter)
            if scanPredatesSync, compareMemo == nil, let carry = compareCarry {
                memo.byID = carry
                memo.fromCarry = true
            }
            compareMemo = memo
        }
        guard var memo = compareMemo, let sorter = memo.sorter else { return nil }
        compareMemo = nil   // Unshare the dictionary while it grows.
        // A new scan's rows have new ids: forget the old scan's once they outnumber these.
        if memo.byID.count > 2 * differences.count + 1_000 { memo.byID = [:]; memo.dueByID = [:] }
        var counts: [OneWaySyncDifferenceGroup: Int] = [:]
        var notDue = 0
        for difference in differences {
            let group: OneWaySyncDifferenceGroup
            if let known = memo.byID[difference.id] {
                group = known
            } else {
                group = sorter.group(of: difference)
                memo.byID[difference.id] = group
                if group == .toSync { memo.dueByID[difference.id] = sorter.removalDue(difference) }
            }
            if let due = memo.dueByID[difference.id], due > now { notDue += 1 }
            counts[group, default: 0] += 1
        }
        compareMemo = memo
        return OneWaySyncDifferenceGroups(byID: memo.byID, counts: counts, notDue: notDue)
    }

    /// Whether two folders are the same place on the sync's two sides, either way round (VW5):
    /// both parents, or one synced folder, or a folder in it, on both. Only then does Compare
    /// compare what the sync copies, and its bar speak for the sync.
    public func showsCounterparts(_ left: String, _ right: String) -> Bool {
        guard let record, otherMac == nil else { return false }
        let places = places(for: record)
        func canonical(_ path: String) -> String {
            OneWaySyncDisk.canonicalPath(URL(fileURLWithPath: (path as NSString).expandingTildeInPath))
        }
        return OneWaySyncDifferenceSorter.bases(
            iCloudParent: places.iCloudParent.path, dropboxParent: places.dropboxParent.path,
            leftRoot: canonical(left), rightRoot: canonical(right),
            syncedFolderDropbox: OneWaySyncCompareIndex.syncedFolderDropbox(record)) != nil
    }

    /// What Compare's bar says of the sync, given how the rows on screen split, or nil before setup.
    public func compareVerdict(counts: [OneWaySyncDifferenceGroup: Int], total: Int, notDue: Int = 0, comparedAt: Date?,
                               now: Date = Date()) -> OneWaySyncCompareVerdict? {
        guard let ladder else { return nil }
        return OneWaySyncCompareVerdict.make(
            ladder: ladder, firstNeedsYou: center.oneWaySync.needsYou.first?.title, progress: passProgress,
            counts: counts, total: total, notDue: notDue, comparedAt: comparedAt,
            lastSyncAt: state?.lastSyncAt.map { Date(timeIntervalSince1970: TimeInterval($0)) }, now: now)
    }
}

// MARK: - What the bar says (VW14b)

/// Compare's bar, while the panes show the sync's two sides: a verdict leading with its count
/// ("3 changes to sync"), then the rest of Compare's count by what the sync does with it, the
/// scan's age, and the one action that fits. Pure, so every rung's words are tested.
public struct OneWaySyncCompareVerdict: Equatable, Sendable {
    public enum Mark: Equatable, Sendable {
        case ok, accent, hold, spinner, quiet
    }

    public enum Action: Equatable, Sendable {
        case syncNow, review, showSync, resume, scanAgain

        public var title: String {
            switch self {
            case .syncNow: return "Sync Now"
            case .review: return "Review…"
            case .showSync: return "Show Sync"
            case .resume: return "Resume…"
            case .scanAgain: return "Scan Again"
            }
        }
    }

    public let mark: Mark
    /// The verdict, leading with its count when it has one: "3 changes to sync".
    public let head: String
    /// After the head, quieter: "last synced yesterday, 9:45 PM".
    public let detail: String?
    public let action: Action?
    /// The group the bar's counts leave out: the one the head counts, or the rows to sync of a
    /// scan older than the last sync, which the sync's own words then overtake.
    public let counted: OneWaySyncDifferenceGroup?
    /// What the pill in the open list's header says: the head, with the action it suggests.
    public let pillTitle: String

    /// The counts the bar shows after the verdict, in the list's order: every group with rows,
    /// less the one the head already counts.
    public func chips(_ counts: [OneWaySyncDifferenceGroup: Int]) -> [OneWaySyncDifferenceGroup] {
        OneWaySyncDifferenceGroup.allCases.filter { $0 != counted && counts[$0, default: 0] > 0 }
    }

    static func make(ladder: OneWaySyncLadder, firstNeedsYou: String?, progress: OneWaySyncPassProgress?,
                     counts: [OneWaySyncDifferenceGroup: Int], total: Int, notDue: Int = 0, comparedAt: Date?,
                     lastSyncAt: Date?, now: Date) -> OneWaySyncCompareVerdict {
        func when(_ date: Date) -> String { OneWaySyncWords.when(date, now: now) }
        func verdict(_ mark: Mark, _ head: String, _ detail: String? = nil, _ action: Action? = nil,
                     counted: OneWaySyncDifferenceGroup? = nil, pill: String? = nil) -> OneWaySyncCompareVerdict {
            let suggested = action == .syncNow || action == .review ? " · " + (action?.title ?? "") : ""
            return OneWaySyncCompareVerdict(mark: mark, head: head, detail: detail, action: action,
                                            counted: counted, pillTitle: pill ?? head + suggested)
        }
        switch ladder {
        case .stopped(let why):
            let prefix = "Sync stopped: "
            let reason = why.hasPrefix(prefix) ? String(why.dropFirst(prefix.count)) : why
            return verdict(.hold, "Sync stopped", reason == "Sync stopped" ? nil : reason, .showSync, pill: why)
        case .needsYou(let count):
            let head = count == 1 ? firstNeedsYou ?? "1 needs you" : "\(count.formatted()) need you"
            return verdict(.hold, head, nil, .review)
        case .paused(let since):
            return verdict(.quiet, "Sync paused", "since \(when(since))", .resume)
        case .syncing:
            let left: String?
            switch progress {
            case .syncing(let done, let of)?: left = "\(max(0, of - done).formatted()) left"
            case .comparing?: left = "comparing"
            case nil: left = nil
            }
            return verdict(.spinner, "Syncing to Dropbox", left)
        case .notYetSynced:
            return verdict(.accent, "Not synced yet", nil, .syncNow)
        case .syncedByAnotherMac(let last):
            return verdict(.quiet, "Synced by another Mac", last.map { "synced \(when($0))" })
        case .changes, .changesMayBeWaiting, .deletions, .upToDate:
            break
        }
        // What waits in the folders on screen, as Compare counts it, unless the scan is older than
        // the last sync: Compare scans again after the sync writes, so that is a moment's gap.
        // Less the deletions still inside their 30 minutes, which Sync Now wouldn't carry.
        let toSync = counts[.toSync, default: 0] - notDue
        let scanIsCurrent = comparedAt.map { at in lastSyncAt.map { at >= $0 } ?? true } ?? true
        if toSync > 0, scanIsCurrent {
            return verdict(.accent, toSync == 1 ? "1 change to sync" : "\(toSync.formatted()) changes to sync",
                           lastSyncAt.map { "last synced \(when($0))" }, .syncNow, counted: .toSync)
        }
        // Rows to sync from a scan older than the last sync were most likely synced by it: no
        // count of them beside the sync's own words, which would read as one contradicting them.
        let stale: OneWaySyncDifferenceGroup? = toSync + notDue > 0 ? .toSync : nil
        switch ladder {
        case .changes(let count, let since):
            // Changes in synced folders the panes don't show, or since the scan.
            return verdict(.accent, (count == 1 ? "1 change" : "\(count.formatted()) changes") + " since \(when(since))",
                           nil, .syncNow, counted: stale)
        case .changesMayBeWaiting(let since):
            return verdict(.accent, "Changes may be waiting", "last synced \(when(since))", .syncNow, counted: stale)
        case .deletions(_, let after):
            return verdict(.accent, ladder.title(now: now), nil, now >= after ? .syncNow : nil, counted: stale)
        case .upToDate(let asOf, _):
            if total == 0 {
                return verdict(.ok, "iCloud and Dropbox match", "synced \(when(asOf))", .scanAgain,
                               pill: "iCloud and Dropbox match")
            }
            return verdict(.ok, "Dropbox is up to date", "synced \(when(asOf))", counted: stale)
        default:
            return verdict(.quiet, ladder.title(now: now), counted: stale)
        }
    }
}

/// What Compare's differences list needs from one-way sync while the panes show its two sides.
public struct OneWaySyncCompareHookup {
    let controller: OneWaySyncController
    let center: ActivityCenter

    @MainActor public init(controller: OneWaySyncController = .shared, center: ActivityCenter = .shared) {
        self.controller = controller
        self.center = center
    }
}
