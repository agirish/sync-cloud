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
    /// In iCloud, but the sync doesn't carry it: outside the synced folders, a file the user
    /// stopped syncing, one Dropbox refused, or a name the sync never lists.
    case notSynced

    /// The list section's title.
    public var title: String {
        switch self {
        case .toSync: return "To sync"
        case .changedInDropbox: return "Changed in Dropbox"
        case .onlyInDropbox: return "Only in Dropbox"
        case .notSynced: return "Not synced"
        }
    }

    /// The words after a count in the bar, so the bar reads as one line: "7 only in Dropbox".
    public var countLabel: String {
        switch self {
        case .toSync: return "to sync"
        case .changedInDropbox: return "changed in Dropbox"
        case .onlyInDropbox: return "only in Dropbox"
        case .notSynced: return "not synced"
        }
    }

    /// The section's note, after its count.
    public var note: String {
        switch self {
        case .toSync: return "Sync Now copies these to Dropbox, or removes them there"
        case .changedInDropbox: return "changed in Dropbox since the last sync; the sync asks which to keep"
        case .onlyInDropbox: return "yours; the sync leaves them"
        case .notSynced: return "the sync doesn’t carry these"
        }
    }

    /// A count's tooltip in the bar.
    public var help: String {
        switch self {
        case .toSync:
            return "Sync Now copies these to Dropbox, or removes them there. It syncs every synced folder, not only the ones on screen."
        case .changedInDropbox: return "Changed in Dropbox since the last sync. The sync asks which version to keep."
        case .onlyInDropbox: return "Files only in Dropbox are yours. The sync leaves them."
        case .notSynced: return "Outside the synced folders, stopped syncing, or skipped. The sync doesn’t carry these."
        }
    }

    /// The section header's glyph, in place of a folder's.
    var symbol: String {
        switch self {
        case .toSync: return "arrow.right.circle"
        case .changedInDropbox: return "exclamationmark.circle"
        case .onlyInDropbox: return "tray"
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

    public init(byID: [UUID: OneWaySyncDifferenceGroup], counts: [OneWaySyncDifferenceGroup: Int]) {
        self.byID = byID
        self.counts = counts
    }

    public func count(_ group: OneWaySyncDifferenceGroup) -> Int { counts[group, default: 0] }
    public var total: Int { counts.values.reduce(0, +) }
}

/// The sync's record, folded the way the sync folds names (`OneWaySyncSide.nameKey`), for sorting
/// Compare's rows. Built once per record, list of stopped files and settings.
struct OneWaySyncCompareIndex {
    /// Each synced folder's iCloud name.
    let syncedFolders: Set<String>
    let syncsLooseFiles: Bool
    /// Each synced file's record, by its iCloud path.
    let files: [String: OneWaySyncFileRecord]
    let dropbox: OneWaySyncDropboxKeys
    /// The iCloud paths of files and folders the user stopped syncing.
    let stopped: Set<String>
    /// The iCloud paths of files Dropbox refused.
    let refused: Set<String>
    let settings: OneWaySyncSettings

    init(record: OneWaySyncRecord, exclusions: OneWaySyncExclusions, settings: OneWaySyncSettings,
         dropbox: OneWaySyncDropboxKeys? = nil) {
        let key = OneWaySyncSide.iCloud.nameKey
        syncedFolders = Set(record.syncedFolders.map { key($0.iCloudPath) })
        syncsLooseFiles = record.looseFiles != nil
        var files: [String: OneWaySyncFileRecord] = [:]
        for file in record.files where files[key(file.iCloudPath)] == nil { files[key(file.iCloudPath)] = file }
        self.files = files
        self.dropbox = dropbox ?? OneWaySyncDropboxKeys(record)
        stopped = Set(exclusions.files.map { key($0.iCloudPath) })
        refused = Set(record.refused.map { key($0.iCloudPath) })
        self.settings = settings
    }

    /// Whether the record has a file or folder at this Dropbox path, or synced files below it:
    /// gone from iCloud, it is the sync's to remove.
    func recordsInDropbox(_ path: String) -> Bool {
        let key = OneWaySyncSide.dropbox.nameKey(path)
        return dropbox.files[key] != nil || dropbox.folders[key] != nil || dropbox.holders.contains(key)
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
        // Stopped: the item itself, or a folder above it.
        var prefix = ""
        for part in parts {
            prefix = prefix.isEmpty ? part : prefix + "/" + part
            if stopped.contains(key(prefix)) { return false }
        }
        return !refused.contains(key(path))
    }
}

/// Sorts Compare's rows into `OneWaySyncDifferenceGroup`s from the sync's record. Pure: it reads no
/// disk, so its cases are tested directly. Compare matches the two sides by path, as the sync's
/// record does, so a row's path is the same item on both sides.
struct OneWaySyncDifferenceSorter {
    /// Which pane shows iCloud's side.
    let iCloudIsLeft: Bool
    /// Each pane's folder relative to its side's parent: "" for the parent, "Finance" for a
    /// synced folder.
    let iCloudBase: String
    let dropboxBase: String
    let index: OneWaySyncCompareIndex

    /// Nil unless one root is in iCloud's parent and the other in Dropbox's. Every path is
    /// canonical (`OneWaySyncDisk.canonicalPath`), as `places(for:)` gives the parents.
    init?(index: OneWaySyncCompareIndex, iCloudParent: String, dropboxParent: String,
          leftRoot: String, rightRoot: String) {
        func relative(_ root: String, to parent: String) -> String? {
            if root == parent { return "" }
            guard root.hasPrefix(parent + "/") else { return nil }
            return String(root.dropFirst(parent.count + 1))
        }
        if let i = relative(leftRoot, to: iCloudParent), let d = relative(rightRoot, to: dropboxParent) {
            (iCloudIsLeft, iCloudBase, dropboxBase) = (true, i, d)
        } else if let i = relative(rightRoot, to: iCloudParent), let d = relative(leftRoot, to: dropboxParent) {
            (iCloudIsLeft, iCloudBase, dropboxBase) = (false, i, d)
        } else {
            return nil
        }
        self.index = index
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

    func group(of difference: FileDifference) -> OneWaySyncDifferenceGroup {
        let iCloudPath = Self.join(iCloudBase, difference.relativePath)
        let dropboxPath = Self.join(dropboxBase, difference.relativePath)
        let iCloudMissing = difference.type == (iCloudIsLeft ? .missingOnLeft : .missingOnRight)
        let dropboxMissing = difference.type == (iCloudIsLeft ? .missingOnRight : .missingOnLeft)
        let isFolder = difference.leftIsDirectory || difference.rightIsDirectory
        if iCloudMissing {
            // Synced once and gone from iCloud: the sync removes Dropbox's copy.
            return index.recordsInDropbox(dropboxPath) ? .toSync : .onlyInDropbox
        }
        guard index.carries(iCloudPath, isFolder: isFolder) else { return .notSynced }
        let file = isFolder ? nil : index.files[OneWaySyncSide.iCloud.nameKey(iCloudPath)]
        if dropboxMissing {
            // A synced file deleted in Dropbox: put back, unless the settings say to ask.
            if file != nil, index.settings.whenDeletedRenamedOrMoved == .askMe { return .changedInDropbox }
            return .toSync
        }
        // On both sides. Edited in Dropbox since the record, whatever iCloud did, waits for the
        // user while the settings say to ask (`OneWaySyncPlanner`); otherwise iCloud's wins.
        if let file, index.settings.whenEdited == .askMe {
            let size = iCloudIsLeft ? difference.rightFileSize : difference.leftFileSize
            let date = iCloudIsLeft ? difference.rightModified : difference.leftModified
            if !Self.matches(size: size, date: date, recordSize: file.size,
                             recordSecond: file.dropboxModified ?? file.modified) {
                return .changedInDropbox
            }
        }
        return .toSync
    }

    /// Whether a side's file is the one recorded: the same size, and the same second give or take
    /// one, which is as close as the two providers' dates agree.
    static func matches(size: Int?, date: Date?, recordSize: Int64, recordSecond: Int64) -> Bool {
        guard let size, let date else { return false }
        let second = Int64(date.timeIntervalSince1970.rounded(.down))
        return Int64(size) == recordSize && abs(second - recordSecond) <= 1
    }
}

/// The sorter and its answers, kept on the controller until the record, the stopped files, the
/// settings or the compared folders change.
struct OneWaySyncCompareMemo {
    let settings: OneWaySyncSettings
    let roots: [String]
    let sorter: OneWaySyncDifferenceSorter?
    var byID: [UUID: OneWaySyncDifferenceGroup] = [:]
}

extension OneWaySyncController {
    /// What the sync does with each of `differences`, or nil when they don't compare the sync's
    /// two sides (or before setup, or while another Mac syncs). Sorted rows are remembered by id,
    /// so a render asks the record once per new row.
    public func differenceGroups(_ differences: [FileDifference]) -> OneWaySyncDifferenceGroups? {
        guard let record, otherMac == nil,
              let roots = OneWaySyncDifferenceSorter.roots(of: differences) else { return nil }
        let settings = state?.settings ?? OneWaySyncSettings()
        if compareMemo?.settings != settings || compareMemo?.roots != [roots.left, roots.right] {
            let places = places(for: record)
            let index = OneWaySyncCompareIndex(record: record, exclusions: exclusions, settings: settings,
                                               dropbox: foldedDropboxKeys(record))
            let sorter = OneWaySyncDifferenceSorter(
                index: index, iCloudParent: places.iCloudParent.path, dropboxParent: places.dropboxParent.path,
                leftRoot: OneWaySyncDisk.canonicalPath(URL(fileURLWithPath: roots.left)),
                rightRoot: OneWaySyncDisk.canonicalPath(URL(fileURLWithPath: roots.right)))
            compareMemo = OneWaySyncCompareMemo(settings: settings, roots: [roots.left, roots.right], sorter: sorter)
        }
        guard var memo = compareMemo, let sorter = memo.sorter else { return nil }
        compareMemo = nil   // Unshare the dictionary while it grows.
        // A new scan's rows have new ids: forget the old scan's once they outnumber these.
        if memo.byID.count > 2 * differences.count + 1_000 { memo.byID = [:] }
        var counts: [OneWaySyncDifferenceGroup: Int] = [:]
        for difference in differences {
            let group: OneWaySyncDifferenceGroup
            if let known = memo.byID[difference.id] {
                group = known
            } else {
                group = sorter.group(of: difference)
                memo.byID[difference.id] = group
            }
            counts[group, default: 0] += 1
        }
        compareMemo = memo
        return OneWaySyncDifferenceGroups(byID: memo.byID, counts: counts)
    }

    /// What Compare's bar says of the sync, given how the rows on screen split, or nil before setup.
    public func compareVerdict(counts: [OneWaySyncDifferenceGroup: Int], total: Int, comparedAt: Date?,
                               now: Date = Date()) -> OneWaySyncCompareVerdict? {
        guard let ladder else { return nil }
        return OneWaySyncCompareVerdict.make(
            ladder: ladder, firstNeedsYou: center.oneWaySync.needsYou.first?.title, progress: passProgress,
            counts: counts, total: total, comparedAt: comparedAt,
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
    /// The group the head counts, which the bar's counts leave out.
    public let counted: OneWaySyncDifferenceGroup?
    /// What the pill in the open list's header says: the head, with the action it suggests.
    public let pillTitle: String

    /// The counts the bar shows after the verdict, in the list's order: every group with rows,
    /// less the one the head already counts.
    public func chips(_ counts: [OneWaySyncDifferenceGroup: Int]) -> [OneWaySyncDifferenceGroup] {
        OneWaySyncDifferenceGroup.allCases.filter { $0 != counted && counts[$0, default: 0] > 0 }
    }

    static func make(ladder: OneWaySyncLadder, firstNeedsYou: String?, progress: OneWaySyncPassProgress?,
                     counts: [OneWaySyncDifferenceGroup: Int], total: Int, comparedAt: Date?,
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
        case .changes, .changesMayBeWaiting, .upToDate:
            break
        }
        // What waits in the folders on screen, as Compare counts it, unless the scan is older than
        // the last sync: Compare scans again after the sync writes, so that is a moment's gap.
        let toSync = counts[.toSync, default: 0]
        let scanIsCurrent = comparedAt.map { at in lastSyncAt.map { at >= $0 } ?? true } ?? true
        if toSync > 0, scanIsCurrent {
            return verdict(.accent, toSync == 1 ? "1 change to sync" : "\(toSync.formatted()) changes to sync",
                           lastSyncAt.map { "last synced \(when($0))" }, .syncNow, counted: .toSync)
        }
        switch ladder {
        case .changes(let count, let since):
            // Changes in synced folders the panes don't show, or since the scan.
            return verdict(.accent, (count == 1 ? "1 change" : "\(count.formatted()) changes") + " since \(when(since))",
                           nil, .syncNow)
        case .changesMayBeWaiting(let since):
            return verdict(.accent, "Changes may be waiting", "last synced \(when(since))", .syncNow)
        case .upToDate(let asOf, _):
            if total == 0 {
                return verdict(.ok, "iCloud and Dropbox match", "synced \(when(asOf))", .scanAgain,
                               pill: "iCloud and Dropbox match")
            }
            return verdict(.ok, "Dropbox is up to date", "synced \(when(asOf))")
        default:
            return verdict(.quiet, ladder.title(now: now))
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
