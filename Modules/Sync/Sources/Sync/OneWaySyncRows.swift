//
//  OneWaySyncRows.swift
//  SyncCloud
//

import Foundation

/// What stops the whole sync before or instead of a pass. Each is one row under *Needs you*.
public enum OneWaySyncStopReason: Equatable, Sendable {
    case dropboxNotRunning
    case dropboxNeverQuiet
    /// A file SyncCloud put in Dropbox hasn't uploaded for 30 minutes.
    case dropboxNotUploading
    /// Dropbox reports the account is full. `removedBytes` is what SyncCloud Removed holds.
    case dropboxFull(removedBytes: Int64?)
    /// A parent can't be read, or written: no access, or an access prompt unanswered.
    case noAccess(folder: String)
    /// A parent moved, was renamed, or its link now leads elsewhere.
    case parentMoved(String)
    case iCloudSignedOut
    case needsNewFirstRun(OneWaySyncNewFirstRunReason)
    case twoMacsClaim
    case markerUnavailable
    /// `replacements` of `count` are edits waiting to go over Dropbox's copies, not removals.
    case overRemovalLimitAcrossFolders(count: Int, replacements: Int = 0)
    case lowDiskSpace(needed: Int64, free: Int64)
    /// Dropbox files in the synced folders not on this Mac (online-only): unsupported.
    case dropboxFilesNotHere(count: Int)
    /// Anything else that stopped a pass, in words: a save that failed, say.
    case failed(String)
}

/// One-way sync's rows above Activity ▸ Events, from what a pass found: the page's *What waits*
/// table, row by row, with its buttons. Pure; the app raises them and clears what no longer holds.
///
/// Every id starts with `prefix`. A whole-sync stop is `ows:stop:…`; a folder's row
/// `ows:folder:<name>:…`; a file's `ows:file:<path>`; an information row `ows:info:…`.
public enum OneWaySyncRows {
    public static let prefix = "ows:"
    public static let stopPrefix = "ows:stop:"

    // MARK: A folder answer that didn't go through

    /// The line a folder's rows lead their detail with while its last answer (Make in Dropbox,
    /// Rename There Too, Move to SyncCloud Removed, Match iCloud) didn't go through.
    public static let answerFailurePrefix = "Didn’t go through: "

    /// What an answer that couldn't start because a pass or another answer was running says. It
    /// is said on the row while that runs, and taken off when the pass ends (``keptAnswerFailures``).
    public static let busyAnswerRefusal = "Wait for the sync that is running to finish"

    /// A folder answer that didn't go through: the button answered, and why.
    public struct AnswerFailure: Equatable, Sendable {
        public let button: OneWaySyncNoticeButton
        public let why: String
        public init(_ button: OneWaySyncNoticeButton, _ why: String) {
            self.button = button
            self.why = why
        }
    }

    /// `rows` with each folder row's failure line set from `failures` (by folder), or taken off:
    /// one line, first, whatever line a raise before put there. Only a row offering the button
    /// that failed carries it: a notice raised since for the same folder asks something else, and
    /// "Move to SyncCloud Removed didn't go through" on a row with no such button misleads.
    public static func noting(answerFailures failures: [String: AnswerFailure], on rows: [OneWaySyncNotice]) -> [OneWaySyncNotice] {
        rows.map { row in
            guard case .folder(let folder) = row.scope, !row.buttons.isEmpty else { return row }
            var row = row
            var base = row.detail
            if let detail = base, detail.hasPrefix(answerFailurePrefix) {
                let rest = detail.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).dropFirst().first
                base = rest.map(String.init)
            }
            if let failure = failures[folder], row.buttons.contains(failure.button) {
                let line = answerFailurePrefix + failure.why
                row.detail = base.map { "\(line)\n\($0)" } ?? line
            } else {
                row.detail = base
            }
            return row
        }
    }

    /// The failures still worth saying once a pass has raised `rows`: each needs a row of its
    /// folder that still offers the button that failed, and a refusal because something was
    /// running ends with the pass that was running.
    public static func keptAnswerFailures(_ failures: [String: AnswerFailure],
                                          rows: [OneWaySyncNotice]) -> [String: AnswerFailure] {
        failures.filter { folder, failure in
            failure.why != busyAnswerRefusal && rows.contains { row in
                if case .folder(let f) = row.scope { return f == folder && row.buttons.contains(failure.button) }
                return false
            }
        }
    }

    /// After a pass raised `raised`, with `leftUp` the rows it left up from passes before (a new
    /// folder's): the failures still worth saying, and every one of those rows with its line said
    /// again or taken off. A left-up row is said again too, or a line its failure no longer has (a
    /// busy refusal, over with the pass) stays on it.
    public static func afterPass(_ failures: [String: AnswerFailure], raised: [OneWaySyncNotice],
                                 leftUp: [OneWaySyncNotice]) -> (failures: [String: AnswerFailure], rows: [OneWaySyncNotice]) {
        let kept = keptAnswerFailures(failures, rows: raised + leftUp)
        return (kept, noting(answerFailures: kept, on: raised + leftUp))
    }

    // MARK: Stops

    public static func stop(_ reason: OneWaySyncStopReason, at now: Date) -> OneWaySyncNotice {
        func row(_ id: String, _ title: String, _ detail: String?, _ buttons: [OneWaySyncNoticeButton]) -> OneWaySyncNotice {
            OneWaySyncNotice(id: stopPrefix + id, kind: .needsYou, scope: .wholeSync, title: title, detail: detail,
                             buttons: buttons, raisedAt: now)
        }
        switch reason {
        case .dropboxNotRunning:
            return row("dropbox", "Sync stopped: the Dropbox app isn’t running",
                       "SyncCloud syncs only while Dropbox runs, so Dropbox’s copies here are current.", [.openDropbox, .retry])
        case .dropboxNeverQuiet:
            return row("busy", "Sync stopped: Dropbox hasn’t been quiet for 30 minutes",
                       "Changes keep arriving in what syncs, so SyncCloud waits rather than write over them.", [.retry])
        case .dropboxNotUploading:
            return row("uploading", "Sync stopped: Dropbox hasn’t uploaded a changed file for 30 minutes",
                       "Dropbox’s copies here may not be reaching Dropbox. SyncCloud waits rather than add to them.",
                       [.openDropbox, .retry])
        case .dropboxFull(let removed):
            return row("full", "Sync stopped: Dropbox reports it’s full",
                       removed.map { "SyncCloud Removed holds \(bytes($0)). Empty some of it, or make room in Dropbox." }
                           ?? "Make room in Dropbox, then try again.",
                       [.chooseItemsToEmpty, .retry])
        case .noAccess(let folder):
            return row("access", "Sync stopped: no access to \(folder)",
                       "macOS hasn’t given SyncCloud access to the folder, or a prompt asking is still open.", [.grantAccess, .retry])
        case .parentMoved(let why):
            return row("parent", "Sync stopped: \(why)", "Nothing is re-created; find the folder, or turn one-way sync off.",
                       [.findFolder, .turnOff])
        case .iCloudSignedOut:
            return row("icloud", "Sync stopped: iCloud is signed out, or iCloud Drive is off",
                       "Nothing syncs until iCloud Drive is back.", [.openICloudSettings, .retry])
        case .needsNewFirstRun(let why):
            return row("first-run", "Needs a new first run", firstRunReason(why), [.reviewFirstRun])
        case .twoMacsClaim:
            return row("two-macs", "Two Macs both claim this sync",
                       "Dropbox holds a conflicted copy of the sync’s marker. Every Mac stops until one takes the sync over.",
                       [.syncFromThisMacInstead])
        case .markerUnavailable:
            return row("marker", "Sync stopped: Dropbox’s marker for this sync couldn’t be read",
                       "It says which Mac syncs. SyncCloud tries again at the next sync.", [.retry])
        case .overRemovalLimitAcrossFolders(let count, let replacements):
            return row("limit", "\(count.formatted()) \(limitWhat(removals: count - replacements, replacements: replacements)) "
                       + "\(count == 1 ? "waits" : "wait") for you, across folders",
                       "Over the removal limit across all folders: nothing syncs until you review them.", [.review])
        case .lowDiskSpace(let needed, let free):
            return row("disk", "Sync stopped: this Mac is low on space",
                       "This sync needs \(bytes(needed)); \(bytes(free)) is free.", [.retry])
        case .dropboxFilesNotHere(let count):
            return row("online-only", count == 1 ? "Sync stopped: a Dropbox file isn’t on this Mac" : "Sync stopped: \(count) Dropbox files aren’t on this Mac",
                       "One-way sync works from the files on this Mac. Make them available offline in Dropbox.",
                       [.showThem, .retry])
        case .failed(let why):
            return row("failed", "Sync stopped: \(why)", nil, [.retry])
        }
    }

    static func firstRunReason(_ reason: OneWaySyncNewFirstRunReason) -> String {
        switch reason {
        case .noRecord, .unreadable: return "The sync’s saved data is missing or unreadable."
        case .unsupportedVersion: return "The sync was saved by a newer SyncCloud."
        case .otherMac: return "The sync was set up on another Mac."
        case .otherICloudAccount: return "iCloud is signed in to a different account."
        case .otherDropboxAccount: return "Dropbox is signed in to a different account."
        case .otherDisk: return "The sync was set up on a different disk."
        case .noMarker: return "Dropbox no longer says which Mac syncs: it was turned off on another Mac, or the marker was lost."
        }
    }

    /// SyncCloud Removed past a tenth of this Mac's free space is an information row with one
    /// notification; nil below it.
    public static let removedSpaceID = "ows:info:removed-space"

    public static func removedSpace(holding bytes: Int64, free: Int64, at now: Date) -> OneWaySyncNotice? {
        guard free > 0, bytes * 10 > free else { return nil }
        return OneWaySyncNotice(
            id: removedSpaceID, kind: .information, scope: .wholeSync,
            title: "SyncCloud Removed holds \(Self.bytes(bytes)), more than a tenth of this Mac’s free space",
            detail: "Dropbox keeps a copy of it here. Empty what you no longer need; it goes to Dropbox’s own deleted files.",
            buttons: [.chooseItemsToEmpty], raisedAt: now, notifiesOnce: true)
    }

    /// The whole-sync stop rows among `ids` whose cause has cleared by `now`, as the cloud app
    /// status reads it: Dropbox running again, its uploads caught up, iCloud back. They go at once
    /// rather than at the next pass; the rest wait for a pass to say.
    public static func stopsCleared(_ ids: [String], status: CloudAppStatusModel, dropboxParent: String?, now: Date) -> [String] {
        ids.filter { id in
            switch id {
            case stopPrefix + "dropbox": return status.missingSince[.dropbox] == nil && status.runningSince[.dropbox] != nil
            case stopPrefix + "uploading": return dropboxParent.map { status.notUploading(within: $0, now: now) == nil } ?? false
            case stopPrefix + "icloud": return status.iCloudAvailable
            default: return false
            }
        }
    }

    // MARK: A pass

    public static let takeoverID = "ows:takeover"

    /// The rows a look raises: what waits, folder by folder and file by file, and what is only
    /// for your information. `knownUnsynced` are iCloud folders already announced or declined.
    /// `takenOver`: this Mac took the sync over and hasn't answered for the Dropbox-only files yet.
    public static func rows(for look: OneWaySyncLook, knownUnsynced: Set<String>, knownLooseFiles: Set<String> = [],
                            takenOver: Bool = false, at now: Date) -> [OneWaySyncNotice] {
        var rows: [OneWaySyncNotice] = []
        let plan = look.plan
        let parent = parentName(look.pass.record)
        /// A synced folder's name, or for the loose files (`""`) "Files directly in Documents": the
        /// parent's name alone would read as all of it, and clash with a synced folder of that name.
        func named(_ folder: String) -> String { folder.isEmpty ? "Files directly in \(parent)" : folder }
        if case .overRemovalLimitAcrossFolders(let count) = plan.stop {
            let replaced = Set(OneWaySyncAnswers.pendingRemovals(in: look, folder: nil).filter { $0.kind == .replaced }.map(\.record)).count
            rows.append(stop(.overRemovalLimitAcrossFolders(count: count, replacements: min(count, replaced)), at: now))
        }

        // Over the limit in one folder: one row per folder, its removals listed in Review.
        // Counted as Review lists them, so the row and the sheet agree on what each one is.
        var overLimit: [String: (removals: Int, replacements: Int)] = [:]
        if plan.stop == nil {
            let dropboxPath = Dictionary(look.pass.record.files.map { ($0.key, $0.dropboxPath) }, uniquingKeysWith: { a, _ in a })
            let shared = Set(goneShares(plan).flatMap { OneWaySyncAnswers.pendingRemovals(in: look, folder: $0) }.map(\.record))
            for pending in OneWaySyncAnswers.pendingRemovals(in: look, folder: nil) where !shared.contains(pending.record) {
                let folder = OneWaySyncPath.scope(ofFile: dropboxPath[pending.record] ?? pending.iCloudPath)
                var count = overLimit[folder] ?? (0, 0)
                if pending.kind == .replaced { count.replacements += 1 } else { count.removals += 1 }
                overLimit[folder] = count
            }
        }
        for (folder, count) in overLimit.sorted(by: { $0.key < $1.key }) {
            let total = count.removals + count.replacements
            let what = limitWhat(removals: count.removals, replacements: count.replacements)
            let over = folder.isEmpty ? "the files directly in \(parent)" : folder
            // "…for Legal in 24 hours" would read "…directly in Documents in 24 hours".
            rows.append(OneWaySyncNotice(
                id: "ows:folder:\(folder):limit", kind: .needsYou, scope: .folder(folder),
                title: "\(named(folder)): \(total.formatted()) \(what) \(total == 1 ? "waits" : "wait") for you",
                detail: "Over the 24-hour removal limit for \(over). Everything else keeps syncing.",
                buttons: [.review], raisedAt: now))
        }

        // One row per folder shared with you that is gone. While the whole sync is stopped for its
        // limit, that row's Review lists these too.
        if plan.stop == nil {
            for share in goneShares(plan) {
                rows.append(goneShareRow(share, files: OneWaySyncAnswers.pendingRemovals(in: look, folder: share).count, at: now))
            }
        }

        for wait in plan.waits where wait.reason.needsYou && !waitsInReview(wait.reason) {
            switch wait.subject {
            case .folder(let name):
                rows.append(folderRow(name, wait.reason, at: now))
            case .file(let iCloudPath, let dropboxPath):
                rows.append(fileRow(iCloudPath: iCloudPath, dropboxPath: dropboxPath, wait.reason, parentName: parent, at: now))
            }
        }

        let iCloudIncomplete = Set(look.pass.iCloud.incompleteFolders.map(OneWaySyncSide.iCloud.nameKey))
        for folder in plan.notFullyListed {
            if folder.isEmpty {
                // A file directly in the parent couldn't be read, on one side or the other.
                rows.append(OneWaySyncNotice(
                    id: "ows:folder:" + listingSuffix, kind: .needsYou, scope: .folder(folder),
                    title: "The files directly in \(parent) couldn’t all be read",
                    detail: OneWaySyncPass.iCloudParentLooksEmptied(record: look.pass.record, iCloud: look.pass.iCloud)
                        ? "iCloud’s \(parent) reads as if emptied all at once. None of them syncs, and nothing anywhere is removed, until it reads normally."
                        : "One isn’t on this Mac, or can’t be read. None of them syncs, and nothing anywhere is removed, until it can.",
                    buttons: [.retry], raisedAt: now))
            } else if iCloudIncomplete.contains(OneWaySyncSide.iCloud.nameKey(folder)) {
                rows.append(OneWaySyncNotice(
                    id: "ows:folder:\(folder)" + listingSuffix, kind: .needsYou, scope: .folder(folder),
                    title: "iCloud hasn’t listed \(folder) fully on this Mac",
                    detail: "Nothing in it syncs, and nothing anywhere is removed, until it has.",
                    buttons: [.downloadFolderList], raisedAt: now))
            } else {
                // Dropbox's side: a folder in it that couldn't be read, or isn't on this Mac.
                rows.append(OneWaySyncNotice(
                    id: "ows:folder:\(folder)" + listingSuffix, kind: .needsYou, scope: .folder(folder),
                    title: "Dropbox’s \(folder) couldn’t be read fully on this Mac",
                    detail: "Part of it isn’t on this Mac, or can’t be read. Nothing in it syncs, and nothing anywhere is removed, until it can.",
                    buttons: [.retry], raisedAt: now))
            }
        }

        // After a takeover, the Dropbox-only files may be removals that waited on the other Mac.
        if takenOver, !plan.dropboxOnly.isEmpty {
            let count = plan.dropboxOnly.count
            rows.append(OneWaySyncNotice(
                id: takeoverID, kind: .needsYou, scope: .wholeSync,
                title: count == 1 ? "1 file is only in Dropbox — deleted in iCloud?" : "\(count.formatted()) files are only in Dropbox — deleted in iCloud?",
                detail: "This Mac took the sync over; the other Mac may have had their removal waiting. Nothing moves until you review them.",
                buttons: [.reviewDropboxOnly], raisedAt: now))
        }

        // For your information.
        if !plan.dropboxOnly.isEmpty, !takenOver {
            let count = plan.dropboxOnly.count
            rows.append(OneWaySyncNotice(
                id: "ows:info:dropbox-only", kind: .information, scope: .wholeSync,
                title: count == 1 ? "1 file is only in Dropbox" : "\(count) files are only in Dropbox",
                detail: dropboxOnlyWhere(plan.dropboxOnly, parent: parent) + " · left alone", buttons: [.showThem], raisedAt: now))
        }
        // Files directly in the parent, while they don't sync: told once, and again for a new one.
        let loose = look.iCloud.looseFilesNotSynced
        if look.pass.record.looseFiles == nil, !loose.isEmpty,
           loose.contains(where: { !knownLooseFiles.contains(OneWaySyncSide.iCloud.nameKey($0)) }) {
            rows.append(looseFilesRow(names: loose, parent: parent, at: now))
        }
        let dropboxTops = Set(look.pass.dropbox.items.filter { $0.kind == .folder && OneWaySyncPath.depth($0.path) == 1 }
            .map { OneWaySyncSide.dropbox.nameKey($0.path) })
        let known = Set(knownUnsynced.map(OneWaySyncSide.iCloud.nameKey))
        for folder in plan.unsyncedICloudFolders where !known.contains(OneWaySyncSide.iCloud.nameKey(folder)) {
            let inDropbox = dropboxTops.contains(OneWaySyncSide.dropbox.nameKey(folder))
            rows.append(OneWaySyncNotice(
                id: "ows:info:new-folder:\(folder)", kind: .information, scope: .folder(folder),
                title: "\(folder) is new in iCloud",
                detail: inDropbox ? "Not synced. Dropbox has a \(folder) folder too." : "Not synced. Dropbox has no \(folder) folder.",
                buttons: [.createInDropboxAndSync], raisedAt: now))
        }
        let unread = look.unread
        if !unread.isEmpty {
            rows.append(OneWaySyncNotice(
                id: "ows:info:unread", kind: .information, scope: .wholeSync,
                title: unread.count == 1 ? "1 file couldn’t be read to compare" : "\(unread.count) files couldn’t be read to compare",
                detail: "Each waits until SyncCloud can read it; it tries again at every sync.", buttons: [.showThem], raisedAt: now))
        }
        let skipped = look.skipped
        if !skipped.isEmpty {
            rows.append(OneWaySyncNotice(
                id: "ows:info:skipped", kind: .information, scope: .wholeSync,
                title: skipped.count == 1 ? "1 item skipped" : "\(skipped.count) items skipped",
                detail: skippedDetail(skipped), buttons: [.showThem], raisedAt: now))
        }
        return rows
    }

    /// "Icon file and desktop.ini (Dropbox won’t take them), 1 symlink · nothing else waits".
    static func skippedDetail(_ skipped: [OneWaySyncSkippedItem]) -> String {
        var parts: [String] = []
        let refused = skipped.filter { $0.reason == OneWaySyncSkippedItem.dropboxWontTakeIt }
        if !refused.isEmpty {
            let names = Array(Set(refused.map { OneWaySyncPath.name($0.path) == "Icon\r" ? "Icon file" : OneWaySyncPath.name($0.path) })).sorted()
            parts.append(names.joined(separator: " and ") + (refused.count == 1 ? " (Dropbox won’t take it)" : " (Dropbox won’t take them)"))
        }
        let links = skipped.filter { $0.reason == "a symlink" }.count
        if links > 0 { parts.append(links == 1 ? "1 symlink" : "\(links) symlinks") }
        let libraries = skipped.filter { $0.reason == "a live library" }.count
        if libraries > 0 { parts.append(libraries == 1 ? "1 live library" : "\(libraries) live libraries") }
        let packages = skipped.filter { $0.reason == OneWaySyncSkippedItem.holdsSymlink }.count
        if packages > 0 { parts.append(packages == 1 ? "1 package holding a symlink" : "\(packages) packages holding symlinks") }
        let others = skipped.count - refused.count - links - libraries - packages
        if others > 0 { parts.append("\(others) more") }
        return parts.joined(separator: ", ") + " · nothing else waits"
    }

    static func folderRow(_ name: String, _ reason: OneWaySyncWaitReason, at now: Date) -> OneWaySyncNotice {
        let id = "ows:folder:\(name):\(reasonKey(reason))"
        switch reason {
        case .syncedFolderRenamedInICloud(let to):
            return OneWaySyncNotice(id: id, kind: .needsYou, scope: .folder(name), title: "\(name) was renamed to \(to) in iCloud",
                                    detail: "\(name) waits. Nothing copied or removed meanwhile.",
                                    buttons: [.renameDropboxsToo, .stopSyncing], raisedAt: now)
        case .syncedFolderMovedOrDeletedInICloud:
            return OneWaySyncNotice(id: id, kind: .needsYou, scope: .folder(name), title: "\(name) was moved or deleted in iCloud",
                                    detail: "\(name) waits. Removing it moves only synced files; it stays while it holds files only in Dropbox.",
                                    buttons: [.moveToSyncCloudRemoved, .stopSyncing], raisedAt: now)
        default:
            return OneWaySyncNotice(id: id, kind: .needsYou, scope: .folder(name),
                                    title: "\(name) was renamed, moved or deleted in Dropbox",
                                    detail: "\(name) waits. Match iCloud puts it back as it is in iCloud.",
                                    buttons: [.matchICloud, .stopSyncing], raisedAt: now)
        }
    }

    /// The row for files directly in the parent that don't sync.
    public static let looseFilesID = "ows:info:loose-files"

    /// The row names the files, so one replaced by a new name says something new: a row you
    /// dismissed comes back for it, as a dismissed row does once its words change.
    public static func looseFilesRow(names: [String], parent: String, at now: Date) -> OneWaySyncNotice {
        let count = names.count
        let shown = names.prefix(2).joined(separator: ", ") + (count > 2 ? " and \((count - 2).formatted()) more" : "")
        return OneWaySyncNotice(
            id: looseFilesID, kind: .information, scope: .wholeSync,
            title: count == 1 ? "1 file directly in \(parent) isn’t synced" : "\(count.formatted()) files directly in \(parent) aren’t synced",
            detail: shown + (count == 1 ? " is" : " are") + " outside every synced folder.",
            buttons: [.showThem, .addLooseFiles], raisedAt: now)
    }

    /// The folders shared with you that are gone whole, with files waiting for an answer.
    static func goneShares(_ plan: OneWaySyncPlan) -> [String] {
        Array(Set(plan.waits.compactMap { wait -> String? in
            if case .folderSharedWithYouGone(let share) = wait.reason { return share } else { return nil }
        })).sorted()
    }

    /// Whether *Review…* lists it, under a row of its folder rather than one of its own.
    static func waitsInReview(_ reason: OneWaySyncWaitReason) -> Bool {
        switch reason {
        case .overRemovalLimit, .overRemovalLimitAcrossFolders, .folderSharedWithYouGone: return true
        default: return false
        }
    }

    static func goneShareRow(_ share: String, files: Int, at now: Date) -> OneWaySyncNotice {
        OneWaySyncNotice(
            id: "ows:folder:\(share):share-gone", kind: .needsYou, scope: .folder(share),
            title: "\(OneWaySyncPath.name(share)) is gone from iCloud",
            detail: "A folder shared with you: it was deleted, or sharing stopped. Dropbox keeps its \(files == 1 ? "file" : "\(files.formatted()) files") until you review \(files == 1 ? "it" : "them").",
            buttons: [.review], raisedAt: now)
    }

    static let listingSuffix = ":listing"

    /// Whether the row says something couldn't be read fully, which stops every removal.
    public static func isListingRow(_ id: String) -> Bool { id.hasPrefix("ows:folder:") && id.hasSuffix(listingSuffix) }

    /// What waits over the removal limit: "removals", "1 replacement", "removals and replacements".
    static func limitWhat(removals: Int, replacements: Int) -> String {
        if replacements == 0 { return removals == 1 ? "removal" : "removals" }
        if removals == 0 { return replacements == 1 ? "replacement" : "replacements" }
        return "removals and replacements"
    }

    /// Where the Dropbox-only files are, as their row says it.
    static func dropboxOnlyWhere(_ paths: [String], parent: String) -> String {
        let loose = paths.filter(OneWaySyncPath.isLoose).count
        if loose == 0 { return "Inside synced folders" }
        return loose == paths.count ? "Directly in \(parent)" : "In synced folders or directly in \(parent)"
    }

    /// The parent's name as rows say it: "Documents".
    /// "Documents", or "iCloud Drive" for its root, as the setup sheet says it.
    public static func parentName(_ record: OneWaySyncRecord) -> String {
        let name = URL(fileURLWithPath: record.iCloudParent.path).lastPathComponent
        return name == "com~apple~CloudDocs" ? "iCloud Drive" : name
    }

    static func fileRow(iCloudPath: String?, dropboxPath: String?, _ reason: OneWaySyncWaitReason, parentName: String = "Documents",
                        at now: Date) -> OneWaySyncNotice {
        // A conflicted copy is its own row, by the copy's path: the synced file it was made from
        // can wait on something else at the same time.
        let isCopy: Bool
        if case .conflictedCopy = reason { isCopy = true } else { isCopy = false }
        let path = (isCopy ? dropboxPath ?? iCloudPath : iCloudPath ?? dropboxPath) ?? ""
        let name = OneWaySyncPath.name(isCopy ? iCloudPath ?? path : path)
        // A loose file's scope is `""`, and its rows name the parent.
        let folder = OneWaySyncPath.scope(ofFile: path)
        let scope = OneWaySyncNotice.Scope.file(folder: folder, path: path)
        let place = folder.isEmpty ? "Directly in \(parentName)" : folder
        let rest = "\(place) · this file waits; the rest keeps syncing"
        func row(_ title: String, _ detail: String, _ buttons: [OneWaySyncNoticeButton]) -> OneWaySyncNotice {
            OneWaySyncNotice(id: "ows:file:\(path)", kind: .needsYou, scope: scope, title: title, detail: detail,
                             buttons: buttons, raisedAt: now)
        }
        switch reason {
        case .editedInDropbox:
            return row("\(name) was edited in Dropbox", rest, [.chooseAVersion])
        case .editedOnBothSides:
            return row("\(name) was edited in iCloud and in Dropbox", rest, [.chooseAVersion])
        case .deletedInICloudEditedInDropbox:
            return row("\(name) was deleted in iCloud but edited in Dropbox", rest, [.chooseAVersion])
        case .conflictedCopy:
            return row("Dropbox made a conflicted copy of \(name)", rest, [.chooseAVersion])
        case .dropboxNewerOnFirstRun:
            return row("\(name) is newer in Dropbox", "\(place) · first run · this file waits", [.chooseAVersion])
        case .sameDateOnFirstRun, .futureDateOnFirstRun:
            return row("\(name) differs, and which is newer is unclear", "\(place) · first run · this file waits", [.chooseAVersion])
        case .deletedOrMovedInDropbox:
            return row("\(name) was deleted, renamed or moved in Dropbox", rest, [.matchICloud, .stopSyncingThisFile])
        case .changedInDropboxAgainToday:
            return row("\(name) was changed in Dropbox again today", "\(place) · SyncCloud put it back once already; this file waits",
                       [.matchICloud, .stopSyncingThisFile])
        case .changedOnBothSides:
            return row("\(name) was changed in iCloud and in Dropbox", rest, [.matchICloud, .stopSyncingThisFile])
        case .nameTakenByDropboxOnlyFile(let other), .nameTaken(let other):
            return row("\(name)’s name is taken in Dropbox", "\(place) · \(OneWaySyncPath.name(other)) is there with other contents · this file waits",
                       [.showBoth, .renameIClouds])
        default:
            return row("\(name) waits", rest, [.syncNow])
        }
    }

    static func reasonKey(_ reason: OneWaySyncWaitReason) -> String {
        switch reason {
        case .syncedFolderRenamedInICloud: return "renamed"
        case .syncedFolderMovedOrDeletedInICloud: return "gone"
        case .syncedFolderChangedInDropbox: return "dropbox"
        default: return "waits"
        }
    }

    static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }
}
