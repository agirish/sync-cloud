import AppKit
import Events
import Foundation
import Sync

/// The buttons of one-way sync's rows above Events, each answered here: the sheets they open, and the one-step answers that run at
/// once and then sync.
extension OneWaySyncController {

    /// Answers one of those buttons for `row`; any sheet it opens goes over `host`'s window.
    public func perform(_ button: OneWaySyncNoticeButton, row: OneWaySyncNoticeRow, from host: OneWaySyncSheetHost = .main) {
        // The row's button is disabled then too; this holds for every other way in (the group
        // sheet, a notification's click).
        if let why = answerRefusal(for: button) {
            Logger.shared.info("One-way sync: \(button.title) not answered: \(why)")
            return
        }
        sheetHost = host
        let notice = row.members.first
        switch button {
        case .openDropbox:
            CloudAppMonitor.shared.open(.dropbox)
        case .openICloudSettings:
            CloudAppMonitor.shared.openICloudSettings()
        case .retry, .syncNow:
            syncNow()
        case .showThem:
            show(row)
        case .grantAccess:
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
                NSWorkspace.shared.open(url)
            }
        case .chooseItemsToEmpty:
            sheet = .chooseItemsToEmpty
        case .reviewDropboxOnly:
            sheet = .reviewDropboxOnly
        case .addLooseFiles:
            chooseFoldersForLooseFiles = true
            open(.chooseFolders, from: host)
        case .review:
            if row.id.hasPrefix("group:") {
                sheet = .group(String(row.id.dropFirst("group:".count)))
            } else if case .folder(let folder) = notice?.scope {
                sheet = .review(folder: folder)
            } else {
                sheet = .review(folder: nil)
            }
        case .findFolder:
            findFolder()
        case .turnOff:
            confirmTurnOff()
        case .reviewFirstRun:
            sheet = .setup(replacing: true)
        case .syncFromThisMacInstead:
            confirmSyncFromThisMacInstead(from: host)
        case .renameDropboxsToo, .moveToSyncCloudRemoved, .stopSyncing, .downloadFolderList, .createInDropboxAndSync:
            guard case .folder(let folder) = notice?.scope else { return }
            Task { await answerFolder(button, folder: folder) }
        case .matchICloud:
            if case .folder(let folder) = notice?.scope {
                Task { await answerFolder(button, folder: folder) }
            } else if let path = filePath(of: notice) {
                Task { await answerFile(button, path: path) }
            }
        case .chooseAVersion, .stopSyncingThisFile, .showBoth, .renameIClouds:
            guard let path = filePath(of: notice) else { return }
            Task { await answerFile(button, path: path) }
        }
    }

    func filePath(of notice: OneWaySyncNotice?) -> String? {
        if case .file(_, let path) = notice?.scope { return path }
        return nil
    }

    /// The wait a file row is about, in a fresh look.
    func subject(forFile path: String, in look: OneWaySyncLook) -> OneWaySyncWait.Subject? {
        look.plan.waits.first { wait in
            guard case .file(let i, let d) = wait.subject else { return false }
            return i == path || d == path
        }?.subject
    }

    // MARK: Files

    func answerFile(_ button: OneWaySyncNoticeButton, path: String) async {
        guard let look = await freshLook(), let subject = subject(forFile: path, in: look),
              let versions = OneWaySyncAnswers.versions(for: subject, in: look) else {
            // The cause cleared since: the next pass clears the row.
            syncNow()
            return
        }
        switch button {
        case .chooseAVersion:
            sheet = .chooseVersion(subject)
        case .renameIClouds:
            sheet = .renameICloud(subject)
        case .showBoth:
            guard let record else { return }
            let places = places(for: record)
            var urls: [URL] = []
            if let i = versions.iCloud { urls.append(places.iCloudParent.appendingPathComponent(i.path)) }
            if let d = versions.dropbox { urls.append(places.dropboxParent.appendingPathComponent(d.path)) }
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        case .matchICloud:
            let name = OneWaySyncPath.name(versions.iCloudPath)
            _ = await answer(versions.iCloud == nil ? "move Dropbox’s \(name) to SyncCloud Removed, as it was deleted in iCloud"
                             : "put \(name) back as it is in iCloud") { writer in
                try OneWaySyncAnswers.matchICloud(versions, writer: writer)
            }
        case .stopSyncingThisFile:
            stopSyncingFile(versions)
        default:
            break
        }
    }

    /// Returns why it didn't, said too through `onProblem` (a file's row has no line for it), or nil.
    @discardableResult
    public func stopSyncingFile(_ versions: OneWaySyncVersions) -> String? {
        guard let record else { return nil }
        // FR61-B7: an answer writing now saves its record after this one, which would bring the
        // file back into the record.
        if isAnswering {
            onProblem("“\(OneWaySyncPath.name(versions.iCloudPath))” is still synced", Self.answeringRefusal)
            return Self.answeringRefusal
        }
        let (newRecord, newExclusions) = OneWaySyncAnswers.stopSyncingFile(versions, record: record, exclusions: exclusions, now: Date())
        // FR61-B18: once the exclusion is saved the file is no longer synced, whatever the record
        // save does after it, so the alert says which half failed.
        var stopped = false
        do {
            try save(newExclusions)
            stopped = true
            try save(newRecord)
        } catch {
            Logger.shared.error("One-way sync: couldn’t \(stopped ? "update the record after stopping" : "stop") syncing "
                                + "\(versions.iCloudPath): \(LogError.describe(error))")
            let why = OneWaySyncRun.describe(error)
            let name = OneWaySyncPath.name(versions.iCloudPath)
            if stopped {
                onProblem("“\(name)” is no longer synced, but its record wasn’t updated",
                          "SyncCloud stopped syncing it, then couldn’t save the sync record: \(why)")
            } else {
                onProblem("“\(name)” is still synced", "SyncCloud couldn’t stop syncing it: \(why)")
            }
            return why
        }
        Logger.shared.info("One-way sync: stopped syncing \(versions.iCloudPath)")
        syncNow()
        return nil
    }

    /// *Sync Again…* for a file you stopped syncing.
    public func syncAgain(_ exclusion: OneWaySyncExclusion) {
        guard saving("sync \(exclusion.iCloudPath) again", { try save(OneWaySyncAnswers.syncAgain(exclusion, exclusions: exclusions)) }) else { return }
        Logger.shared.info("One-way sync: syncing \(exclusion.iCloudPath) again")
        syncNow()
    }

    /// *Use iCloud’s* in *Choose a Version…*.
    public func useICloudsVersion(_ versions: OneWaySyncVersions) async -> String? {
        if let why = answerRefusal(for: .chooseAVersion) { return why }
        return await answer("used iCloud’s \(OneWaySyncPath.name(versions.iCloudPath))") { writer in
            try OneWaySyncAnswers.useICloudsVersion(versions, writer: writer)
        }
    }

    /// *Copy Dropbox’s into iCloud* in *Choose a Version…*.
    public func copyDropboxsIntoICloud(_ versions: OneWaySyncVersions) async -> String? {
        if let why = answerRefusal(for: .chooseAVersion) { return why }
        return await answer("copied Dropbox’s \(OneWaySyncPath.name(versions.dropboxPath)) into iCloud") { writer in
            try OneWaySyncAnswers.copyDropboxsIntoICloud(versions, writer: writer)
        }
    }

    /// *Rename iCloud’s…*.
    public func renameICloud(_ versions: OneWaySyncVersions, to name: String) async -> String? {
        if let why = answerRefusal(for: .renameIClouds) { return why }
        guard let record else { return nil }
        let places = places(for: record)
        let path = versions.iCloudPath
        return await answer("renamed \(OneWaySyncPath.name(path)) to \(name) in iCloud") { _ in
            try OneWaySyncAnswers.renameICloudFile(path, to: name, places: places)
        }
    }

    // MARK: Folders

    /// Says on `folder`'s rows that offer `button` why that answer didn't go through, or takes the
    /// line off (`nil`), at once: a failed answer may start no pass to raise them again. Always
    /// said again on the rows, even when unchanged: a row a pass left up (a new folder's) still
    /// carries a line from before the pass dropped it.
    func noteAnswerFailure(_ folder: String, _ button: OneWaySyncNoticeButton, _ why: String?) {
        answerFailures[folder] = why.map { OneWaySyncRows.AnswerFailure(button, $0) }
        let rows = center.oneWaySync.rows.filter { row in
            if case .folder(let f) = row.scope { return f == folder } else { return false }
        }
        if !rows.isEmpty { center.raiseOneWaySync(OneWaySyncRows.noting(answerFailures: answerFailures, on: rows)) }
    }

    func answerFolder(_ button: OneWaySyncNoticeButton, folder: String) async {
        guard let record else { return }
        // Said on the row: a button pressed while a pass or another answer writes did nothing.
        // A busy refusal comes off with the pass (`OneWaySyncRows.keptAnswerFailures`).
        guard !isRunning, !isAnswering else {
            Logger.shared.info("One-way sync: \(button.title) for \(folder) not answered: \(OneWaySyncRows.busyAnswerRefusal)")
            noteAnswerFailure(folder, button, OneWaySyncRows.busyAnswerRefusal)
            return
        }
        switch button {
        case .stopSyncing:
            stopSyncingFolder(folder)
        case .createInDropboxAndSync:
            let places = places(for: record)
            // Dropbox's folder of that name, already there, may be shared: ask first.
            let existing = OneWaySyncDisk.kind(at: places.dropboxParent.appendingPathComponent(folder).path) == .folder
            if existing, !confirmNotShared(folder) { return }
            if let failure = await answer("made \(folder) in Dropbox", then: false, { _ in
                try OneWaySyncAnswers.createInDropbox(folder, places: places)
            }) {
                // `answer` logged the failure.
                noteAnswerFailure(folder, button, failure)
                return
            }
            noteAnswerFailure(folder, button, nil)
            let draft = await draft(iCloudParent: places.iCloudParent, dropboxParent: places.dropboxParent)
            // The record as it is now, not as it was before the awaits.
            guard let current = self.record else { return }
            guard let added = OneWaySyncSetup.adding(folder, to: current, iCloud: draft.iCloud, dropbox: draft.dropbox) else {
                let why = "\(folder) was made in Dropbox, but SyncCloud couldn’t find it on both sides to start syncing it"
                Logger.shared.warning("One-way sync: " + why)
                noteAnswerFailure(folder, button, why)
                return
            }
            do {
                try save(added)
            } catch {
                Logger.shared.error("One-way sync: couldn’t start syncing \(folder): \(LogError.describe(error))")
                noteAnswerFailure(folder, button, "\(folder) was made in Dropbox, but SyncCloud couldn’t start syncing it: \(OneWaySyncRun.describe(error))")
                return
            }
            Logger.shared.info("One-way sync: syncing \(folder) from now, with its own first run")
            center.clearOneWaySync(["ows:info:new-folder:\(folder)"])
            // The watch follows the synced folders: without this the new one's arrivals go unheard
            // until a relaunch (FR61-B11).
            watchDropbox()
            syncNow()
        case .downloadFolderList:
            let base = places(for: record).iCloudParent.appendingPathComponent(folder)
            await Task.detached(priority: .utility) { Self.readListings(below: base) }.value
            Logger.shared.info("One-way sync: asked iCloud for \(folder)’s full listing")
            syncNow()
        case .renameDropboxsToo:
            guard let look = await freshLook() else { return }
            nonisolated(unsafe) var renamed: OneWaySyncRecord?
            let failure = await answer("renamed \(folder) in Dropbox too", then: false) { writer in
                renamed = try OneWaySyncAnswers.renameDropboxFolderToo(folder, look: look, writer: writer)
            }
            noteAnswerFailure(folder, button, failure)
            if failure == nil, let renamed {
                // Dropbox's folder is renamed already: a record left naming the old one would
                // read as a rename made in Dropbox.
                _ = saving("record \(folder)’s new name", { try save(renamed) })
                clearRows(ofFolder: folder)
                watchDropboxAgain()
                syncNow()
            }
        case .moveToSyncCloudRemoved:
            guard let look = await freshLook() else { return }
            nonisolated(unsafe) var result: (OneWaySyncRecord, failed: [String])?
            // Refused, nothing moved, when iCloud's folder is back or can't be checked: the
            // warning names why, and the pass after it brings the row up to date.
            let failure = await answer("moved \(folder)’s synced files to SyncCloud Removed", then: false) { writer in
                result = try OneWaySyncAnswers.moveFolderToRemoved(folder, look: look, writer: writer)
            }
            noteAnswerFailure(folder, button, failure)
            guard let result else {
                syncNow()
                return
            }
            _ = saving("record \(folder)’s files as removed", { try save(result.0) })
            if result.failed.isEmpty {
                clearRows(ofFolder: folder)
            } else {
                // Every one, not the first five: the log is where a reader looks for which.
                for line in LogNames.lines("One-way sync: \(result.failed.count) of \(folder)’s files didn’t move to SyncCloud Removed",
                                           result.failed) {
                    Logger.shared.warning(line)
                }
                noteAnswerFailure(folder, button, "\(result.failed.count) of its files didn’t move to SyncCloud Removed — the log names them")
            }
            syncNow()
        case .matchICloud:
            guard let look = await freshLook() else { return }
            let failure = await answer("put \(folder) back as it is in iCloud") { writer in
                let failed = try OneWaySyncAnswers.matchICloudFolder(folder, look: look, writer: writer)
                if !failed.isEmpty {
                    throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey:
                        "\(failed.count) files weren’t copied back: " + failed.prefix(5).joined(separator: "; ")])
                }
            }
            noteAnswerFailure(folder, button, failure)
        default:
            break
        }
    }

    /// *Stop Syncing* a folder: its record goes; Dropbox's copy stays as it is.
    public func stopSyncingFolder(_ folder: String) {
        guard let record else { return }
        guard saving("stop syncing \(folder)", { try save(OneWaySyncSetup.removing(folder, from: record)) }) else { return }
        clearRows(ofFolder: folder)
        saveState { $0.knownUnsyncedFolders = Array(Set($0.knownUnsyncedFolders).union([folder])).sorted() }
        watchDropboxAgain()
        Logger.shared.info("One-way sync: stopped syncing \(folder)")
    }

    func watchDropboxAgain() { start() }

    /// Reads every folder below `base`, which asks iCloud for the listings it hasn't brought here.
    nonisolated static func readListings(below base: URL) {
        var pending = [base]
        while let folder = pending.popLast() {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] {
                let url = folder.appendingPathComponent(name)
                if OneWaySyncDisk.kind(at: url.path) == .folder { pending.append(url) }
            }
        }
    }

    // MARK: The removal limit

    /// *Apply* in *Review…*: the ticked go ahead (and don't count toward the limit); the unticked
    /// stay in Dropbox.
    ///
    /// Returns why nothing was applied, for the sheet to say, or nil.
    @discardableResult
    public func applyReview(go: [OneWaySyncPendingRemoval], keep: [OneWaySyncPendingRemoval], look: OneWaySyncLook) -> String? {
        if let why = answerRefusal(for: .review) { return why }
        guard let record else { return "One-way sync isn’t set up" }
        if !keep.isEmpty {
            let (newRecord, newExclusions) = OneWaySyncAnswers.keepInDropbox(keep, look: look, record: record, exclusions: exclusions, now: Date())
            do {
                try save(newExclusions)
                try save(newRecord)
            } catch {
                Logger.shared.error("One-way sync: couldn’t keep \(keep.count) in Dropbox: \(LogError.describe(error))")
                return "SyncCloud couldn’t save which files stay in Dropbox: \(OneWaySyncRun.describe(error))"
            }
        }
        if !go.isEmpty, !saveState({ $0.confirmed = Array(Set($0.confirmed).union(go.map(\.record))).sorted() }) {
            return "SyncCloud couldn’t save your answer, so nothing was removed. Try again."
        }
        Logger.shared.info("One-way sync: \(go.count) removals confirmed, \(keep.count) kept in Dropbox")
        syncNow()
        return nil
    }

    // MARK: After a takeover

    /// The takeover's question answered: `remove` go to SyncCloud Removed, the rest stay in
    /// Dropbox as Dropbox-only files, listed for your information from now on.
    public func answerTakeover(remove: [String], look: OneWaySyncLook) async -> String? {
        var failure: String?
        if !remove.isEmpty {
            nonisolated(unsafe) var failed: [String] = []
            failure = await answer("moved \(remove.count) files only in Dropbox to SyncCloud Removed", then: false) { writer in
                failed = OneWaySyncAnswers.removeDropboxOnly(remove, look: look, writer: writer)
            }
            if failure == nil, !failed.isEmpty {
                failure = failed.count == 1 ? "1 file didn’t move: \(failed[0])"
                                            : "\(failed.count) files didn’t move: " + failed.prefix(3).joined(separator: "; ")
                for line in LogNames.lines("One-way sync: \(failed.count) files only in Dropbox didn’t move to SyncCloud Removed",
                                           failed) {
                    Logger.shared.warning(line)
                }
            }
        }
        // Asked again while anything couldn't move: the next pass raises the row anew.
        if failure == nil {
            saveState { $0.takenOverAt = nil }
            center.clearOneWaySync([OneWaySyncRows.takeoverID])
            Logger.shared.info("One-way sync: after taking over, \(remove.count) only in Dropbox removed, the rest kept")
        }
        syncNow()
        return failure
    }

    // MARK: Reverse in iCloud

    /// The History entry, when it may be reversed at all.
    public func reversible(_ entry: OneWaySyncHistoryEntry) -> Bool {
        guard let firstRun else { return false }
        return OneWaySyncHistoryStore.canReverse(entry, firstRun: firstRun, now: Date())
    }

    public func reverse(_ chosen: [OneWaySyncReversal]) async -> [String] {
        guard let record else { return [] }
        guard !isRunning, !isAnswering else { return ["Wait for the sync that is running to finish"] }
        let places = places(for: record)
        holdOwnICloudWrites()
        // On the write queue, and no pass starts meanwhile: it would clear the staging folder a
        // restore copies through. Done before the pass below, which would be refused while set.
        isAnswering = true
        // nil: no writer, so nothing was tried.
        let tried: [String]? = await OneWaySyncRun.onWriteQueue {
            guard let writer = try? OneWaySyncWriter(places: places) else { return nil }
            return OneWaySyncAnswers.reverse(chosen, writer: writer).map { "\($0.0.item): \($0.1)" }
        }
        isAnswering = false
        releaseOwnICloudWrites()
        guard let failed = tried else {
            let why = "SyncCloud’s staging folder isn’t usable"
            Logger.shared.error("One-way sync: reversed none of \(chosen.count) changes in iCloud: \(why)")
            syncNow()
            return [why]
        }
        let summary = "One-way sync: reversed \(chosen.count - failed.count) of \(chosen.count) changes in iCloud"
        if failed.isEmpty { Logger.shared.info(summary) } else { Logger.shared.warning(summary + ", \(failed.count) not") }
        for line in LogNames.lines("One-way sync: not reversed", failed) { Logger.shared.error(line) }
        syncNow()
        return failed
    }

    // MARK: Show

    /// *Show Them* opens the row's list in place (OW10), or closes it. Its files come from a look
    /// this app has; with none (a relaunch since), from the running sync's look once it has one,
    /// else one look. The row says it is finding them meanwhile, and a second click doesn't start a
    /// second look.
    func show(_ row: OneWaySyncNoticeRow) {
        if shownRows.contains(row.id) {
            shownRows.remove(row.id)
            return
        }
        guard record != nil else { return }
        guard filesShown(for: row.id).isEmpty else {
            shownRows.insert(row.id)
            return
        }
        guard finding == nil else { return }
        finding = row.id
        Task {
            defer { finding = nil }
            guard await lookForShowing() != nil else { return }
            shownRows.insert(row.id)
        }
    }

    /// The newest look this app has: a running sync's once it has looked, else the last.
    var lookShown: OneWaySyncLook? { isRunning ? (lookThisRun ?? lastLook) : (lastLook ?? lookThisRun) }

    /// The files a row's *Show Them* lists, from the last look: each one's full path, and the path
    /// under its side's folder as the list shows it. Empty without a look, or when none are left.
    public func filesShown(for rowID: String) -> [OneWaySyncShownFile] {
        listShown(for: rowID).files
    }

    /// How many folders a row's files are in: what *Show All in Browse* opens a tab for each of.
    public func foldersShown(for rowID: String) -> Int {
        listShown(for: rowID).folders
    }

    private func listShown(for rowID: String) -> OneWaySyncShownList {
        if let list = listsShown[rowID] { return list }
        guard let record else { return OneWaySyncShownList(files: [], folders: 0) }
        let places = places(for: record)
        let parents = [places.dropboxParent.path, places.iCloudParent.path]
        let files = Self.paths(showing: rowID, in: lookShown, places: places).map { path in
            let under = parents.first { path.hasPrefix($0 + "/") }.map { String(path.dropFirst($0.count + 1)) }
            return OneWaySyncShownFile(path: path, shown: under ?? path)
        }
        let list = OneWaySyncShownList(files: files,
                                       folders: Set(files.map { ($0.path as NSString).deletingLastPathComponent }).count)
        listsShown[rowID] = list
        return list
    }

    /// Closes the lists of rows `board` no longer has.
    func closeListsWithout(_ board: OneWaySyncNoticeBoard) {
        guard !shownRows.isEmpty else { return }
        let rows = Set(board.needsYou.map(\.id)).union(board.information.map(\.id))
        let open = shownRows.intersection(rows)
        if open != shownRows { shownRows = open }
    }

    /// *Show in Finder* on an open list: the row's files selected in Finder, as Show Them did
    /// before OW10.
    public func showInFinder(_ rowID: String) {
        reveal(filesShown(for: rowID).map(\.path))
    }

    /// *Show in Browse* and *Show All in Browse*: the app's Browse, a tab per folder.
    public func showInBrowse(_ paths: [String]) {
        guard !paths.isEmpty else { return }
        Logger.shared.info("One-way sync: Show in Browse for \(paths.count == 1 ? "1 file" : "\(paths.count) files")")
        onShowInBrowse(paths)
    }

    /// What a row's *Show Them* shows from `look`: full paths, Dropbox's or iCloud's.
    nonisolated static func paths(showing rowID: String, in look: OneWaySyncLook?, places: OneWaySyncPlaces) -> [String] {
        guard let look else { return [] }
        switch rowID {
        case "ows:info:dropbox-only": return look.plan.dropboxOnly.map { places.dropboxParent.appendingPathComponent($0).path }
        case OneWaySyncRows.stopPrefix + "online-only": return look.dropboxNotHere.map { places.dropboxParent.appendingPathComponent($0).path }
        case "ows:info:skipped": return look.skipped.map { places.iCloudParent.appendingPathComponent($0.path).path }
        case "ows:info:unread": return look.unread.map { places.iCloudParent.appendingPathComponent($0).path }
        case OneWaySyncRows.looseFilesID:
            return look.iCloud.looseFilesNotSynced.map { places.iCloudParent.appendingPathComponent($0).path }
        default: return []
        }
    }

    /// A look to show a row's files from: the running sync's, once its look is done, rather than
    /// a second look of every file beside it; else a fresh one.
    func lookForShowing() async -> OneWaySyncLook? {
        while isRunning, lookThisRun == nil, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(200))
        }
        if let look = lookThisRun { return look }
        return await freshLook()
    }

    func reveal(_ paths: [String]) {
        guard !paths.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(paths.prefix(200).map { URL(fileURLWithPath: $0) })
    }

    // MARK: Confirmations

    /// *Resume* shows what the sync would apply first (the page's Pause row): changes made while
    /// paused can be many.
    public func confirmResume() async {
        let look = await freshLook()
        let alert = NSAlert()
        alert.messageText = "Resume one-way sync?"
        alert.informativeText = look.map { Self.resumeSummary($0.summary, waiting: $0.plan.waits.filter(\.reason.needsYou).count,
                                                                     deletionsLater: $0.deletionsNotDue) }
            ?? "SyncCloud couldn’t look at both sides just now; the next sync checks them first."
        alert.addButton(withTitle: "Resume and Sync Now")
        alert.addButton(withTitle: "Resume")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn: resume(); syncNow()
        case .alertSecondButtonReturn: resume()
        default: break
        }
    }

    /// "The next sync copies 12, replaces 3 with iCloud's newer version, renames or moves 2 and
    /// moves 1 to SyncCloud Removed; 1 waits for you."
    nonisolated static func resumeSummary(_ summary: OneWaySyncSummary, waiting: Int, deletionsLater: Int = 0) -> String {
        var parts: [String] = []
        if summary.copies > 0 { parts.append("copies \(summary.copies.formatted())") }
        if summary.replaces > 0 { parts.append("replaces \(summary.replaces.formatted()) with iCloud’s newer version") }
        if summary.moves > 0 { parts.append("renames or moves \(summary.moves.formatted())") }
        if summary.removals > 0 { parts.append("moves \(summary.removals.formatted()) to SyncCloud Removed") }
        var text = parts.isEmpty ? "The next sync has nothing to copy." : "The next sync " + ListFormatter.localizedString(byJoining: parts) + "."
        if deletionsLater > 0 {
            text += deletionsLater == 1 ? " 1 file gone from iCloud is removed later, once it has been gone 30 minutes."
                : " \(deletionsLater.formatted()) files gone from iCloud are removed later, once they have been gone 30 minutes."
        }
        if waiting > 0 { text += waiting == 1 ? " 1 thing waits for you." : " \(waiting.formatted()) things wait for you." }
        return text
    }

    /// Asks before syncing a folder from a row: Dropbox's own folder of that name may be shared.
    func confirmNotShared(_ folder: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Is \(folder) shared with anyone on Dropbox?"
        alert.informativeText = "Dropbox already has a \(folder) folder. SyncCloud can’t see Dropbox’s sharing, and a shared folder "
            + "would send your iCloud changes to everyone in it. Its first run replaces older files there, keeping them in SyncCloud Removed."
        alert.addButton(withTitle: "It Isn’t Shared — Sync It")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    func confirmTurnOff() {
        // Not asked when it can't: Turn Off says why instead.
        if turnOffRefusal != nil {
            turnOff()
            return
        }
        let alert = NSAlert()
        alert.messageText = "Turn off one-way sync?"
        alert.informativeText = "SyncCloud stops syncing and forgets which files it synced. Dropbox’s copies stay as they are, "
            + "and so does Dropbox ▸ SyncCloud Removed. Turning it on again is a new first run."
        alert.addButton(withTitle: "Turn Off")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { turnOff() }
    }

    func confirmSyncFromThisMacInstead(from host: OneWaySyncSheetHost = .main) {
        let alert = NSAlert()
        alert.messageText = "Sync from this Mac instead?"
        if let other = otherMac {
            let last = other.lastSyncAt.map { Date(timeIntervalSince1970: TimeInterval($0)).formatted(date: .abbreviated, time: .shortened) }
            alert.informativeText = "\(other.macName) syncs now" + (last.map { ", last on \($0)" } ?? "")
                + ". This Mac takes over with a new first run, and that Mac stops."
        } else {
            alert.informativeText = "This Mac takes the sync over with a new first run; any other Mac stops."
        }
        alert.addButton(withTitle: "Review First Run…")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { syncFromThisMacInstead(from: host) }
    }

    /// Changing *If a Dropbox file is edited* to *Use iCloud’s* asks once.
    public func confirmUseICloudsOnEdit() -> Bool {
        let alert = NSAlert()
        alert.messageText = "Replace Dropbox edits with iCloud’s version?"
        alert.informativeText = "From now on, a synced file edited directly in Dropbox is replaced by iCloud’s, without asking. "
            + "Dropbox’s edit is kept in Dropbox ▸ SyncCloud Removed."
        alert.addButton(withTitle: "Use iCloud’s")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// *Find Folder…*: the parent that moved, found again. Only a folder whose synced folders carry
    /// the recorded IDs is taken; to choose a different parent, turn off and set up again.
    func findFolder() {
        guard var record else { return }
        let iCloudMoved = OneWaySyncSetup.parentProblem(record.iCloudParent) != nil
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.message = iCloudMoved ? "Find the iCloud folder one-way sync copies from" : "Find the Dropbox folder one-way sync copies to"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let lister = OneWaySyncLister(side: iCloudMoved ? .iCloud : .dropbox, parent: url)
            .list(syncedFolders: [], looseFiles: record.syncedFolders.isEmpty)
        let inodes = Set(lister.listing.items.compactMap { $0.folderID?.inode })
        let recorded = record.syncedFolders.compactMap { (iCloudMoved ? $0.iCloudID : $0.dropboxID)?.inode }
        // With only the loose files synced, their recorded IDs: most must be there. None recorded
        // is no evidence either way, and nothing recorded can be removed there: it is taken.
        let ids = Set(lister.listing.items.compactMap(\.documentID))
        let looseIDs = record.files.filter { OneWaySyncPath.isLoose(iCloudMoved ? $0.iCloudPath : $0.dropboxPath) }
            .compactMap { iCloudMoved ? $0.iCloudID : $0.dropboxID }
        let same = record.syncedFolders.isEmpty
            ? looseIDs.isEmpty || looseIDs.filter(ids.contains).count * 2 > looseIDs.count
            : !recorded.isEmpty && recorded.allSatisfy(inodes.contains)
        guard same else {
            let alert = NSAlert()
            alert.messageText = "That isn’t the same folder"
            alert.informativeText = "Its folders aren’t the ones one-way sync recorded. To sync a different folder, turn one-way sync off and set it up again."
            alert.runModal()
            return
        }
        if iCloudMoved { record.iCloudParent = OneWaySyncSetup.parentRecord(url) } else { record.dropboxParent = OneWaySyncSetup.parentRecord(url) }
        guard saving("take \(url.path) as the \(iCloudMoved ? "iCloud" : "Dropbox") folder", { try save(record) }) else { return }
        Logger.shared.info("One-way sync: found the \(iCloudMoved ? "iCloud" : "Dropbox") folder at \(url.path)")
        stop = nil
        center.clearOneWaySync([OneWaySyncRows.stopPrefix + "parent"])
        // The watch was armed on the old folder's path (FR61-B11).
        watchDropbox()
        syncNow()
    }
}

/// A file on a row's *Show Them* list: its full path, and the path under its side's folder
/// (iCloud's or Dropbox's), which the list shows.
public struct OneWaySyncShownFile: Hashable, Sendable {
    public let path: String
    public let shown: String
}

/// A row's list as worked out once for the look shown now: its files, and their folders' count.
struct OneWaySyncShownList {
    let files: [OneWaySyncShownFile]
    let folders: Int
}
