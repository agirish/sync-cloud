import Foundation
import os
import Testing
@testable import Sync
@testable import FileExplorer

/// One-way sync's controller without a pass: what the toolbar's rung says, which panes are which
/// side, and what the Dropbox pane refuses to rename, move or delete. Scratch parents; nothing
/// here syncs (the controller is told this process may not).
@MainActor
@Suite struct OneWaySyncControllerTests {

    final class Scratch {
        let root: URL
        let iCloud: URL
        let dropbox: URL
        init() throws {
            let raw = FileManager.default.temporaryDirectory.appendingPathComponent("OneWayController-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: raw, withIntermediateDirectories: true)
            root = URL(fileURLWithPath: OneWaySyncDisk.canonicalPath(raw), isDirectory: true)
            iCloud = root.appendingPathComponent("iCloud")
            dropbox = root.appendingPathComponent("Library/CloudStorage/Dropbox/Documents")
            for folder in [iCloud.appendingPathComponent("Legal"), dropbox.appendingPathComponent("Legal")] {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            }
        }
        deinit { try? FileManager.default.removeItem(at: root) }

        static let emptyRecord = OneWaySyncRecord(
            binding: OneWaySyncBinding(hardwareID: "HW", iCloudAccount: "A", dropboxAccountFolder: "/D", dataVolumeUUID: "V"),
            iCloudParent: OneWaySyncParentRecord(path: "/I"), dropboxParent: OneWaySyncParentRecord(path: "/D"))

        var record: OneWaySyncRecord {
            var record = OneWaySyncRecord(
                binding: OneWaySyncBinding(hardwareID: "HW", iCloudAccount: "A", dropboxAccountFolder: dropbox.deletingLastPathComponent().path,
                                           dataVolumeUUID: "V"),
                iCloudParent: OneWaySyncParentRecord(path: iCloud.path), dropboxParent: OneWaySyncParentRecord(path: dropbox.path))
            record.syncedFolders = [OneWaySyncFolderRecord(key: 1, iCloudPath: "Legal", dropboxPath: "Legal", firstRunCompleted: true)]
            record.files = [OneWaySyncFileRecord(key: 2, iCloudPath: "Legal/Will.pdf", dropboxPath: "Legal/Will.pdf",
                                                 iCloudID: 10, dropboxID: 20, size: 3, modified: 0)]
            record.nextKey = 3
            return record
        }

        /// A controller holding `record`, told this process may not sync unless `refusal` says otherwise.
        @MainActor
        func controller(state: OneWaySyncSavedState = OneWaySyncSavedState(),
                        refusal: OneWaySyncLaunchRefusal? = .testRunner) -> (OneWaySyncController, ActivityCenter) {
            let center = ActivityCenter()
            let controller = OneWaySyncController(store: nil, center: center, cloudApps: CloudAppMonitor(), refusal: refusal)
            controller.adopt(record, state: state)
            return (controller, center)
        }
    }

    @Test func theDropboxPaneRefusesSyncedFilesAndTheirFoldersButNotItsOwn() throws {
        let scratch = try Scratch()
        let (controller, _) = scratch.controller()
        let synced = scratch.dropbox.appendingPathComponent("Legal/Will.pdf").path
        try Data("abc".utf8).write(to: scratch.iCloud.appendingPathComponent("Legal/Will.pdf"))
        #expect(controller.refusal(forChanging: [synced])?.contains("synced from iCloud") == true)
        // A synced folder, spelled in another case, as Dropbox's names ignore case.
        #expect(controller.refusal(forChanging: [scratch.dropbox.appendingPathComponent("legal").path]) != nil)
        #expect(controller.refusal(forChanging: [scratch.dropbox.appendingPathComponent("Legal/mine.txt").path]) == nil)
        #expect(controller.refusal(forChanging: [scratch.dropbox.appendingPathComponent("Unsynced").path]) == nil)
        // iCloud's side is the source: changing it there is the point.
        #expect(controller.refusal(forChanging: [scratch.iCloud.appendingPathComponent("Legal/Will.pdf").path]) == nil)
        #expect(controller.iCloudFile(forDropbox: synced) == scratch.iCloud.appendingPathComponent("Legal/Will.pdf").path)
    }

    /// A folder with a synced file somewhere below it is refused though the record has no row for
    /// it, in any case and either Unicode form, as Dropbox spells names. A name that merely starts
    /// like the folder holds nothing.
    @Test func aFolderHoldingASyncedFileIsRefusedInAnySpelling() throws {
        let scratch = try Scratch()
        let (controller, _) = scratch.controller()
        var record = scratch.record
        record.files.append(OneWaySyncFileRecord(key: 3, iCloudPath: "Legal/Café/Deed.pdf", dropboxPath: "Legal/Café/Deed.pdf",
                                                 iCloudID: 11, dropboxID: 21, size: 3, modified: 0))
        record.nextKey = 4
        controller.adopt(record, state: OneWaySyncSavedState())
        #expect(controller.refusal(forChanging: [scratch.dropbox.appendingPathComponent("LEGAL/CAFE\u{301}").path]) != nil)
        #expect(controller.refusal(forChanging: [scratch.dropbox.appendingPathComponent("Legal/Caf").path]) == nil)
        #expect(controller.iCloudFile(forDropbox: scratch.dropbox.appendingPathComponent("legal/cafe\u{301}/deed.PDF").path)
                == scratch.iCloud.appendingPathComponent("Legal/Café/Deed.pdf").path)
    }

    /// The row menu asks on every click, so the record's names are folded once per record: not at
    /// all for a path outside Dropbox, once for every Dropbox lookup after that, and again once the
    /// record changes, which the next lookup must see.
    @Test func theRecordsNamesAreFoldedOncePerRecord() throws {
        let scratch = try Scratch()
        let (controller, _) = scratch.controller()
        let added = scratch.dropbox.appendingPathComponent("Legal/Added.pdf").path
        #expect(controller.refusal(forChanging: [scratch.root.appendingPathComponent("Downloads/Bill.pdf").path,
                                                 scratch.iCloud.appendingPathComponent("Legal/Will.pdf").path]) == nil)
        #expect(controller.iCloudFile(forDropbox: scratch.iCloud.appendingPathComponent("Legal/Will.pdf").path) == nil)
        #expect(controller.dropboxKeyBuilds == 0, "a path outside Dropbox folded the record's names")

        #expect(controller.refusal(forChanging: [added]) == nil)
        #expect(controller.refusal(forChanging: [scratch.dropbox.appendingPathComponent("Legal/Will.pdf").path]) != nil)
        #expect(controller.iCloudFile(forDropbox: scratch.dropbox.appendingPathComponent("Legal/Will.pdf").path) != nil)
        #expect(controller.dropboxKeyBuilds == 1)

        var record = scratch.record
        record.files.append(OneWaySyncFileRecord(key: 3, iCloudPath: "Legal/Added.pdf", dropboxPath: "Legal/Added.pdf",
                                                 iCloudID: 11, dropboxID: 21, size: 3, modified: 0))
        record.nextKey = 4
        controller.adopt(record, state: OneWaySyncSavedState())
        #expect(controller.refusal(forChanging: [added]) != nil, "a file the record gained stayed changeable in Dropbox")
        #expect(controller.iCloudFile(forDropbox: added) == scratch.iCloud.appendingPathComponent("Legal/Added.pdf").path)
        #expect(controller.dropboxKeyBuilds == 2)
    }

    /// The change count's scope is made once per record and list of files you stopped syncing:
    /// asking again, as the watch does after the record's own change made one, reuses it, and a
    /// new record or list makes one more. A launch made two and a sync one or two.
    @Test func theChangeScopeIsMadeOncePerRecordAndList() throws {
        let scratch = try Scratch()
        let (controller, _) = scratch.controller()
        #expect(controller.scopeBuilds == 1, "taking the record on made no scope for the count")
        _ = controller.changeScope
        _ = controller.changeScope
        controller.adopt(scratch.record, state: OneWaySyncSavedState())
        #expect(controller.scopeBuilds == 1, "the same record made the scope again")

        var record = scratch.record
        record.files.append(OneWaySyncFileRecord(key: 3, iCloudPath: "Legal/Added.pdf", dropboxPath: "Legal/Added.pdf",
                                                 iCloudID: 11, dropboxID: 21, size: 3, modified: 0))
        record.nextKey = 4
        controller.adopt(record, state: OneWaySyncSavedState())
        #expect(controller.scopeBuilds == 2)
        try controller.save(OneWaySyncExclusions(files: [OneWaySyncExclusion(iCloudPath: "Legal/Will.pdf", dropboxPath: "Legal/Will.pdf",
                                                                             stoppedAt: 0)]))
        #expect(controller.scopeBuilds == 3)
        _ = controller.changeScope
        #expect(controller.scopeBuilds == 3)
        controller.adopt(nil, state: nil)
        #expect(controller.changeScope == nil)
    }

    /// `start()` takes the launch's read of the store, begun off the main thread while the app
    /// starts, instead of reading the 7 MB record again on it: the scratch store holds nothing on
    /// disk, so the record the controller holds came from the read. Begun once, taken once, and
    /// only by a controller of the store it read.
    @Test func startTakesTheLaunchReadInsteadOfReadingTheStoreAgain() throws {
        let scratch = try Scratch()
        let store = OneWaySyncStore(directory: scratch.root.appendingPathComponent("Store"))
        let record = scratch.record
        let reads = OSAllocatedUnfairLock(initialState: 0)
        let launchRead = OneWaySyncLaunchRead()
        for _ in 0..<2 {
            launchRead.begin(store) { _ in
                reads.withLock { $0 += 1 }
                return OneWaySyncSavedRead(saved: .ready(record, firstRun: UUID(), state: OneWaySyncSavedState()), exclusions: nil,
                                           marker: .missing)
            }
        }
        #expect(launchRead.take(for: OneWaySyncStore(directory: scratch.root.appendingPathComponent("Other"))) == nil)
        let controller = OneWaySyncController(store: store, center: ActivityCenter(), cloudApps: CloudAppMonitor(), refusal: .testRunner)
        controller.start(launchRead: launchRead)
        #expect(controller.record == record, "start read the store instead of taking the launch's read")
        #expect(controller.isSetUp)
        #expect(reads.withLock { $0 } == 1, "a second begin read again")
        #expect(launchRead.take(for: store) == nil, "the launch's read could be taken twice")
        controller.reload()
        #expect(controller.record == nil, "reload didn't read the store")
    }

    /// A pass reads what is saved off the main thread, at its start check and when it finishes:
    /// the record of 16 folders is 7 MB of JSON. An answer's reload still reads here, which shows
    /// the probe can see the main thread.
    @Test func aPassReadsWhatIsSavedOffTheMainThread() async throws {
        let scratch = try Scratch()
        let store = OneWaySyncStore(directory: scratch.root.appendingPathComponent("Store"))
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        let record = scratch.record, firstRun = UUID()
        let onMain = OSAllocatedUnfairLock(initialState: [Bool]())
        // Allowed to sync, for the start check: nothing here starts a pass.
        let controller = OneWaySyncController(store: store, center: ActivityCenter(), cloudApps: CloudAppMonitor(), refusal: nil,
                                              staging: scratch.root.appendingPathComponent("Staging"))
        let thisMac = OneWaySyncMacMarker(hardwareID: "HW", macName: "This Mac", claimedAt: 1_790_000_000)
        controller.readSaved = { _, _ in
            onMain.withLock { $0.append(pthread_main_np() != 0) }
            return OneWaySyncSavedRead(saved: .ready(record, firstRun: firstRun, state: OneWaySyncSavedState()), exclusions: nil,
                                       marker: .thisMac(thisMac))
        }
        let started = await controller.startCheck()
        #expect(started?.0 == record && started?.1 == firstRun, "the start check didn't take what it read")
        // A pass with nothing to do ends.
        let draft = await controller.draft(iCloudParent: scratch.iCloud, dropboxParent: scratch.dropbox)
        var look = try #require(await controller.preview(draft, folders: ["Legal"], settings: OneWaySyncSettings()))
        look.plan.steps = []
        await controller.finish(OneWaySyncRunResult(look: look, record: record, outcomes: [], notDone: [], refused: [], unconfirmed: []))
        controller.reload()
        #expect(onMain.withLock { $0 } == [false, false, true], "start check, a pass's end, an answer's reload")
    }

    /// A read off the main thread that a save overtook (Pause, mid-pass, saves the state) is read
    /// again on the main thread, not taken: taken, it would undo the save.
    @Test func aReadASaveOvertookIsReadAgain() async throws {
        let scratch = try Scratch()
        let store = OneWaySyncStore(directory: scratch.root.appendingPathComponent("Store"))
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        try store.saveState(OneWaySyncSavedState())
        let record = scratch.record, firstRun = UUID()
        let controller = OneWaySyncController(store: store, center: ActivityCenter(), cloudApps: CloudAppMonitor(), refusal: .testRunner)
        controller.adopt(record, state: OneWaySyncSavedState(), firstRun: firstRun)
        let (inside, entered) = AsyncStream.makeStream(of: Void.self)
        let release = DispatchSemaphore(value: 0)
        let onMain = OSAllocatedUnfairLock(initialState: [Bool]())
        controller.readSaved = { store, _ in
            let first = onMain.withLock { $0.append(pthread_main_np() != 0); return $0.count == 1 }
            let read = OneWaySyncSavedRead(saved: .ready(record, firstRun: firstRun, state: store.loadState().value ?? OneWaySyncSavedState()),
                                           exclusions: nil, marker: .missing)
            // The first read is made, then held while the test saves over it.
            if first { entered.finish(); _ = release.wait(timeout: .now() + 30) }
            return read
        }
        let reading = Task { await controller.reloadOffMain() }
        for await _ in inside {}
        controller.saveState { $0.pausedSince = 42 }
        release.signal()
        await reading.value
        #expect(controller.state?.pausedSince == 42, "the overtaken read was taken: Pause undone")
        #expect(onMain.withLock { $0 } == [false, true])
    }

    /// Setup opens on Compare's folders when one pane is in iCloud Drive and the other in Dropbox,
    /// whichever side each is on, and not otherwise.
    @Test func setupOpensOnThePanesWhenTheyAreAnICloudAndADropboxFolder() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let iCloud = home + "/Library/Mobile Documents/com~apple~CloudDocs/Documents/SyncCloud Test"
        let dropbox = home + "/Library/CloudStorage/Dropbox/Documents/SyncCloud Test"
        let both = OneWaySyncController.prefill(fromPanes: [dropbox, iCloud])
        #expect(both?.iCloud.path == iCloud)
        #expect(both?.dropbox.path == dropbox)
        #expect(OneWaySyncController.prefill(fromPanes: [iCloud, home + "/Library/CloudStorage/OneDrive-Personal/Documents"]) == nil)
        #expect(OneWaySyncController.prefill(fromPanes: [dropbox, dropbox]) == nil)
    }

    /// The pair you pick is what you asked to sync: setup ticks every folder it offers, for you to
    /// untick, and keeps your unticks when the folders are read again.
    @Test func setupTicksEveryFolderItOffersAndKeepsYourUnticks() {
        let offered: Set<String> = ["Family", "Finance", "Legal"]
        #expect(OneWaySyncSetupSheet.ticks(offered: offered, synced: nil, startsFromSynced: false, current: [],
                                           freshPair: true) == offered)
        // Another pair chosen: all of its folders, whatever was ticked for the last one.
        #expect(OneWaySyncSetupSheet.ticks(offered: offered, synced: ["Legal"], startsFromSynced: false, current: ["Gone"],
                                           freshPair: true) == offered)
        // The panes showed one folder to sync: that one alone.
        #expect(OneWaySyncSetupSheet.ticks(offered: offered, synced: nil, startsFromSynced: false, current: [],
                                           freshPair: true, lookingAt: "Family") == ["Family"])
        #expect(OneWaySyncSetupSheet.ticks(offered: offered, synced: nil, startsFromSynced: false, current: [],
                                           freshPair: true, lookingAt: "Gone") == offered)
        // Read again for the same pair (a folder made in Dropbox, say): your unticks hold.
        #expect(OneWaySyncSetupSheet.ticks(offered: offered, synced: nil, startsFromSynced: false, current: ["Family", "Gone"]) == ["Family"])
        #expect(OneWaySyncSetupSheet.ticks(offered: offered, synced: nil, startsFromSynced: false, current: []).isEmpty)
        // Choose Folders starts from what syncs now, never everything offered.
        #expect(OneWaySyncSetupSheet.ticks(offered: offered, synced: ["Legal", "Old"], startsFromSynced: true, current: [],
                                           freshPair: true) == ["Legal"])
    }

    /// In Choose Folders, a folder ticked now that doesn't sync yet needs "not shared on Dropbox"
    /// before Save; unticking one, or keeping what syncs, doesn't.
    @Test func chooseFoldersAsksAboutSharingForFoldersTickedNow() {
        let added = OneWaySyncSetupSheet.added(ticked: ["legal", "Work"], synced: ["Legal", "Old"])
        #expect(added == ["Work"])
        #expect(OneWaySyncSetupSheet.saveRefusal(added: added, notShared: false) != nil)
        #expect(OneWaySyncSetupSheet.saveRefusal(added: added, notShared: true) == nil)
        #expect(OneWaySyncSetupSheet.saveRefusal(added: [], notShared: false) == nil)
    }

    /// Setup's preview keeps the contents it read, for the first run to take back; one stopped
    /// (Back, other folders ticked, the sheet closed) shows nothing.
    @Test func setupsPreviewKeepsWhatItReadAndAStoppedOneShowsNothing() async throws {
        let scratch = try Scratch()
        for base in [scratch.iCloud, scratch.dropbox] {
            try Data("the same on both".utf8).write(to: base.appendingPathComponent("Legal/Will.pdf"))
        }
        let (controller, _) = scratch.controller()
        let draft = await controller.draft(iCloudParent: scratch.iCloud, dropboxParent: scratch.dropbox)
        #expect(draft.problem == nil)
        let look = await controller.preview(draft, folders: ["Legal"], settings: OneWaySyncSettings())
        #expect(look?.summary.same == 1)
        #expect(controller.previewContents.count == 2)

        let stopped = Task { await controller.preview(draft, folders: ["Legal"], settings: OneWaySyncSettings()) }
        stopped.cancel()
        #expect(await stopped.value == nil)
    }

    /// Waits for `condition`, at least 30 s and 1,500 polls, and returns the polls it took.
    /// A floor of polls as well as seconds: under a busy gate the work waited for and these polls
    /// are both starved, and a seconds-only budget ran out first (docs/flaky-tests.md,
    /// "A seconds-only deadline in a test is a bet that the machine will not be busy").
    @discardableResult
    func polling(until condition: () -> Bool) async throws -> Int {
        let deadline = Date().addingTimeInterval(30)
        var polls = 0
        while !condition(), polls < 1500 || Date() < deadline {
            polls += 1
            try await Task.sleep(for: .milliseconds(20))
        }
        return polls
    }

    /// Waits, bounded, for setup's check to end.
    func checked(_ controller: OneWaySyncController) async throws -> OneWaySyncSetupCheck {
        try await polling { controller.setupCheck?.checkedAt != nil }
        return try #require(controller.setupCheck.flatMap { $0.checkedAt == nil ? nil : $0 })
    }

    func ask(_ draft: OneWaySyncSetupDraft, _ folders: Set<String>, _ settings: OneWaySyncSettings = OneWaySyncSettings()) -> OneWaySyncSetupAsk {
        OneWaySyncSetupAsk(iCloudParent: draft.iCloudParent.path, dropboxParent: draft.dropboxParent.path, folders: folders, settings: settings)
    }

    /// Setup checks ahead of step 3: the same ask again is the same check, and other settings
    /// work the plan out again from what was read, reading no file a second time.
    @Test func setupsCheckIsAskedOnceAndNewSettingsReadNoFileAgain() async throws {
        let scratch = try Scratch()
        for name in ["Will", "Deed", "Trust"] {
            for base in [scratch.iCloud, scratch.dropbox] {
                try Data("\(name) the same on both".utf8).write(to: base.appendingPathComponent("Legal/\(name).pdf"))
            }
        }
        let (controller, _) = scratch.controller()
        let draft = await controller.draft(iCloudParent: scratch.iCloud, dropboxParent: scratch.dropbox)
        let first = ask(draft, ["Legal"])
        controller.checkSetup(draft, ask: first)
        let done = try await checked(controller)
        #expect(done.look?.summary.same == 3)
        #expect(controller.setupReads.noted == 6)

        controller.checkSetup(draft, ask: first)
        #expect(controller.setupCheck?.checkedAt == done.checkedAt)

        var settings = OneWaySyncSettings()
        settings.whenEdited = .useICloud
        controller.checkSetup(draft, ask: ask(draft, ["Legal"], settings))
        #expect(controller.setupCheck?.checkedAt == nil)
        let again = try await checked(controller)
        #expect(again.ask.settings.whenEdited == .useICloud)
        #expect(again.look?.summary.same == 3)
        #expect(controller.setupReads.noted == 6)

        // Dropped (Cancel): nothing shown; what was read stays for the next check.
        controller.dropSetupCheck()
        #expect(controller.setupCheck == nil)
        #expect(controller.previewContents.count == 6)
    }

    /// *Check in Background*: the pill counts the check, then says it's ready, once; the app is
    /// told, with the notification choice; setup reopens where it was left. A check that ends with
    /// the sheet open says nothing. Only a first setup can go on without its sheet.
    @Test func aCheckInTheBackgroundSaysWhenItIsReadyAndReopensWhereItWas() async throws {
        let scratch = try Scratch()
        for base in [scratch.iCloud, scratch.dropbox] {
            try Data("the same on both".utf8).write(to: base.appendingPathComponent("Legal/Will.pdf"))
        }
        try Data("only in iCloud".utf8).write(to: scratch.iCloud.appendingPathComponent("Legal/New.pdf"))
        let (setUp, _) = scratch.controller()
        #expect(!setUp.setupCanCheckInBackground)
        let controller = OneWaySyncController(store: nil, center: ActivityCenter(), cloudApps: CloudAppMonitor(), refusal: .testRunner)
        #expect(controller.ladder == nil)
        var told: [(String, Bool)] = []
        controller.onSetupReady = { told.append(($0, $1)) }
        let draft = await controller.draft(iCloudParent: scratch.iCloud, dropboxParent: scratch.dropbox)
        controller.checkInBackground(OneWaySyncSetupAway(draft: draft, ticked: ["Legal"], whenDeleted: .matchICloud,
                                                         whenEdited: .askMe, notify: true, notShared: true))
        controller.checkSetup(draft, ask: ask(draft, ["Legal"]))
        #expect(OneWaySyncStatusPill.title(controller).hasPrefix("Checking for setup"))
        _ = try await checked(controller)
        #expect(controller.setupReadyCount == 1)
        #expect(told.count == 1)
        #expect(told.first?.0 == "1 to copy")
        #expect(told.first?.1 == true)
        #expect(OneWaySyncStatusPill.title(controller) == "Setup ready · Review…")

        controller.resumeSetup()
        #expect(controller.sheet == .setup(replacing: false))
        let back = controller.setupResumed()
        #expect(back?.ticked == ["Legal"])
        #expect(controller.setupAway == nil)
        #expect(OneWaySyncStatusPill.title(controller) == OneWaySyncStatusPill.title(nil))

        controller.checkSetup(draft, ask: ask(draft, ["Legal"]), again: true)
        let again = try await checked(controller)
        #expect(again.isAgain)
        #expect(controller.setupReadyCount == 1)
    }

    /// The overview says syncs are manual, and Sync Now leads while changes wait.
    @Test func theOverviewSaysSyncsRunOnlyOnSyncNow() {
        let now = Date()
        #expect(OneWaySyncOverviewSheet.changesWait(.changes(3, since: now)))
        #expect(OneWaySyncOverviewSheet.changesWait(.notYetSynced))
        #expect(!OneWaySyncOverviewSheet.changesWait(.upToDate(asOf: now, skipped: 0)))
        #expect(!OneWaySyncOverviewSheet.changesWait(nil))
        #expect(OneWaySyncOverviewSheet.howSyncsRun(.upToDate(asOf: now, skipped: 0), paused: false).hasPrefix("Syncs run when you press Sync Now"))
        #expect(OneWaySyncOverviewSheet.howSyncsRun(.changes(3, since: now), paused: false).contains("nothing syncs on its own"))
        #expect(OneWaySyncOverviewSheet.howSyncsRun(.changes(3, since: now), paused: true).hasPrefix("Paused"))
    }

    /// OW9: the overview names up to three folders and counts more; a running pass reads as a
    /// count over a bar, files compared then changes synced, and as nothing until it can count.
    @Test func theOverviewCountsFoldersAndARunningPass() throws {
        #expect(OneWaySyncOverviewSheet.foldersLine([]) == "No folders")
        #expect(OneWaySyncOverviewSheet.foldersLine(["Legal", "Work"]) == "Legal, Work")
        #expect(OneWaySyncOverviewSheet.foldersLine(["A", "B", "C", "D"]) == "4 folders")

        #expect(OneWaySyncOverviewSheet.progressWords(.comparing(OneWaySyncLookProgress(phase: .listing))) == nil)
        #expect(OneWaySyncOverviewSheet.progressWords(.comparing(OneWaySyncLookProgress(phase: .comparing))) == nil)
        #expect(OneWaySyncOverviewSheet.progressWords(.syncing(done: 0, of: 0)) == nil)
        let midway = try #require(OneWaySyncOverviewSheet.progressWords(.comparing(OneWaySyncLookProgress(
            phase: .comparing, filesDone: 4_200, files: 15_300, bytesDone: 1_200_000_000, bytes: 9_000_000_000))))
        // "contents": the look counts only the files it reads, a handful on most syncs.
        #expect(midway.title == "Comparing contents: \(4_200.formatted()) of \(15_300.formatted()) files")
        #expect(abs(midway.fraction - 4_200.0 / 15_300.0) < 0.0001)
        #expect(midway.detail == "\(OneWaySyncWords.bytes(1_200_000_000)) of \(OneWaySyncWords.bytes(9_000_000_000)) read")
        #expect(OneWaySyncOverviewSheet.progressWords(.comparing(OneWaySyncLookProgress(phase: .comparing, files: 1)))?.title
                == "Comparing contents: 0 of 1 file")
        let writing = try #require(OneWaySyncOverviewSheet.progressWords(.syncing(done: 12, of: 40)))
        #expect(writing.title == "Syncing 12 of 40 changes")
        #expect(writing.fraction == 0.3)
        #expect(writing.detail == nil)
        #expect(OneWaySyncOverviewSheet.progressWords(.syncing(done: 0, of: 1))?.title == "Syncing 0 of 1 change")
    }

    /// OW10: Show Them opens the row's list in place, its files under their side's folder; a
    /// second click closes it; Show in Browse hands the full paths to the app, not to Finder.
    @Test func showThemListsTheFilesInTheRow() async throws {
        let scratch = try Scratch()
        try Data("mine".utf8).write(to: scratch.dropbox.appendingPathComponent("Legal/mine.txt"))
        let (controller, _) = scratch.controller()
        var shownInBrowse: [String] = []
        controller.onShowInBrowse = { shownInBrowse = $0 }
        let id = "ows:info:dropbox-only"
        let row = OneWaySyncNoticeRow(OneWaySyncNotice(id: id, kind: .information, scope: .wholeSync,
                                                       title: "1 file is only in Dropbox", buttons: [.showThem], raisedAt: Date()))
        #expect(controller.filesShown(for: id).isEmpty)
        // A look in hand, as a sync leaves one: the list opens at once, with no look of its own
        // (finding one is `showThemTakesTheRunningSyncsLookAndSaysItIsFinding`'s).
        let draft = await controller.draft(iCloudParent: scratch.iCloud, dropboxParent: scratch.dropbox)
        controller.lookThisRun = try #require(await controller.preview(draft, folders: ["Legal"], settings: OneWaySyncSettings()))
        controller.perform(.showThem, row: row)
        #expect(controller.finding == nil)
        #expect(controller.shownRows.contains(id))
        let full = scratch.dropbox.appendingPathComponent("Legal/mine.txt").path
        #expect(controller.filesShown(for: id) == [OneWaySyncShownFile(path: full, shown: "Legal/mine.txt")])

        controller.showInBrowse(controller.filesShown(for: id).map(\.path))
        #expect(shownInBrowse == [full])

        // Closed by the same button, and opened again at once from the look in hand.
        controller.perform(.showThem, row: row)
        #expect(!controller.shownRows.contains(id))
        controller.perform(.showThem, row: row)
        #expect(controller.shownRows.contains(id))

        // A newer look is what the open list shows: the list isn't kept from the look before.
        try Data("more".utf8).write(to: scratch.dropbox.appendingPathComponent("Legal/more.txt"))
        controller.lookThisRun = try #require(await controller.preview(draft, folders: ["Legal"], settings: OneWaySyncSettings()))
        #expect(controller.filesShown(for: id).map(\.shown).sorted() == ["Legal/mine.txt", "Legal/more.txt"])
        #expect(controller.foldersShown(for: id) == 1)
    }

    /// OW10: a list closes with its row (answered, cleared, dismissed), so the row raised again
    /// later comes back closed; another row's open list stays open.
    @Test func aListClosesWithItsRow() async throws {
        let scratch = try Scratch()
        try Data("mine".utf8).write(to: scratch.dropbox.appendingPathComponent("Legal/mine.txt"))
        let (controller, center) = scratch.controller()
        let draft = await controller.draft(iCloudParent: scratch.iCloud, dropboxParent: scratch.dropbox)
        controller.lookThisRun = try #require(await controller.preview(draft, folders: ["Legal"], settings: OneWaySyncSettings()))
        func notice(_ id: String) -> OneWaySyncNotice {
            OneWaySyncNotice(id: id, kind: .information, scope: .wholeSync, title: id, buttons: [.showThem], raisedAt: Date())
        }
        let only = "ows:info:dropbox-only", other = "ows:info:unread"
        center.raiseOneWaySync([notice(only), notice(other)])
        controller.perform(.showThem, row: OneWaySyncNoticeRow(notice(only)))
        controller.shownRows.insert(other)   // as if its look had come back
        #expect(controller.shownRows == [only, other])

        center.raiseOneWaySync([notice(only)])   // updated in place: stays open
        #expect(controller.shownRows == [only, other])
        center.dismissOneWaySync(only)
        #expect(controller.shownRows == [other])
        center.raiseOneWaySync([notice(only)])
        #expect(controller.shownRows == [other])
        center.clearOneWaySync([other])
        #expect(controller.shownRows.isEmpty)
    }

    /// Step 3 counts what the preview has compared, and the toolbar says it shorter.
    @Test func aLookUnderWayIsSaidInFilesAndBytes() {
        #expect(OneWaySyncWords.looking(OneWaySyncLookProgress(phase: .listing)) == "Listing both folders…")
        #expect(OneWaySyncWords.looking(OneWaySyncLookProgress(phase: .comparing)) == "Comparing both folders…")
        let midway = OneWaySyncLookProgress(phase: .comparing, filesDone: 4_200, files: 15_300,
                                            bytesDone: 1_200_000_000, bytes: 9_000_000_000)
        #expect(OneWaySyncWords.looking(midway)
                == "Compared \(4_200.formatted()) of \(15_300.formatted()) files · \(OneWaySyncWords.bytes(1_200_000_000)) of \(OneWaySyncWords.bytes(9_000_000_000))")
        #expect(OneWaySyncWords.lookingShort(midway) == "Comparing \(4_200.formatted()) of \(15_300.formatted())")
        #expect(OneWaySyncWords.lookingShort(OneWaySyncLookProgress(phase: .listing)) == "Listing")
    }

    /// Setup's preview reports as it reads, ending on the whole count.
    @Test func setupsPreviewReportsItsProgressToTheEnd() async throws {
        let scratch = try Scratch()
        for name in ["Will", "Deed", "Trust"] {
            for base in [scratch.iCloud, scratch.dropbox] {
                try Data("\(name) the same on both".utf8).write(to: base.appendingPathComponent("Legal/\(name).pdf"))
            }
        }
        let (controller, _) = scratch.controller()
        let draft = await controller.draft(iCloudParent: scratch.iCloud, dropboxParent: scratch.dropbox)
        var reports: [OneWaySyncLookProgress] = []
        let look = await controller.preview(draft, folders: ["Legal"], settings: OneWaySyncSettings()) { reports.append($0) }
        #expect(look?.summary.same == 3)
        // Reports hop to the main actor after the look returns: wait for the last.
        try await polling { (reports.last?.filesDone ?? 0) >= 6 }
        #expect(reports.first?.phase == .listing)
        #expect(reports.last?.filesDone == 6 && reports.last?.files == 6)
    }

    /// *Show Them* with no look in hand takes the running sync's look rather than reading every
    /// file a second time beside it, and says it is finding them meanwhile.
    @Test func showThemTakesTheRunningSyncsLookAndSaysItIsFinding() async throws {
        let scratch = try Scratch()
        let (controller, _) = scratch.controller()
        let draft = await controller.draft(iCloudParent: scratch.iCloud, dropboxParent: scratch.dropbox)
        let running = try #require(await controller.preview(draft, folders: ["Legal"], settings: OneWaySyncSettings()))
        controller.lookThisRun = running
        #expect(controller.lastLook == nil)
        let look = await controller.lookForShowing()
        #expect(look?.pass.record == running.pass.record)
        // Taken as it was: no fresh look, which would have set the last look.
        #expect(controller.lastLook == nil)

        // None in hand: the row says it is finding them until a fresh look comes back.
        controller.lookThisRun = nil
        let row = OneWaySyncNoticeRow(OneWaySyncNotice(id: "ows:info:dropbox-only", kind: .information, scope: .wholeSync,
                                                       title: "1 file is only in Dropbox", buttons: [.showThem], raisedAt: Date()))
        controller.perform(.showThem, row: row)
        #expect(controller.finding == "ows:info:dropbox-only")
        let polls = try await polling { controller.finding == nil }
        #expect(controller.finding == nil, "still finding after \(polls) polls")
        #expect(controller.lastLook != nil)
        // Found, its list is open.
        #expect(controller.shownRows.contains("ows:info:dropbox-only"))
    }

    /// A takeover's first run says so in its state, so its Dropbox-only files are offered as a
    /// group; any other first run doesn't.
    @Test func aTakeoversFirstRunIsMarked() throws {
        let scratch = try Scratch()
        let (controller, _) = scratch.controller()
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        #expect(OneWaySyncController.firstRunState(settings: OneWaySyncSettings(), unticked: [], takingOver: false, now: now).takenOverAt == nil)
        #expect(OneWaySyncController.firstRunState(settings: OneWaySyncSettings(), unticked: ["Work"], takingOver: true, now: now).takenOverAt
                == 1_790_000_000)
        controller.syncFromThisMacInstead()
        #expect(controller.takingOver)
        // Its setup closed without starting: a later first run is no takeover.
        controller.setupClosed()
        #expect(!controller.takingOver)
    }

    /// Pause, or a setting, changed while a pass runs saves over what is stored, not over the
    /// copy the controller took when the pass started: the pass's removal window stays.
    @Test func pauseKeepsTheWindowAPassSaved() throws {
        let scratch = try Scratch()
        let store = OneWaySyncStore(directory: scratch.root.appendingPathComponent("Store"))
        _ = try store.startFirstRun(scratch.record, state: OneWaySyncSavedState())
        let controller = OneWaySyncController(store: store, center: ActivityCenter(), cloudApps: CloudAppMonitor(), refusal: .testRunner)
        controller.adopt(scratch.record, state: OneWaySyncSavedState())
        var passSaved = OneWaySyncSavedState()
        passSaved.window = OneWaySyncRemovalWindow(changes: [.init(file: 2, folder: 1, kind: .deletedOrMovedOut, seenAt: 1_790_000_000)])
        try store.saveState(passSaved)
        controller.pause()
        let saved = try #require(store.loadState().value)
        #expect(saved.window == passSaved.window)
        #expect(saved.pausedSince != nil)
    }

    @Test func eachPaneKnowsItsSide() throws {
        let scratch = try Scratch()
        let (controller, _) = scratch.controller()
        #expect(controller.role(ofFolder: scratch.iCloud.appendingPathComponent("Legal").path) == .source)
        // A folder beside the synced ones isn't synced, so it has no side.
        try FileManager.default.createDirectory(at: scratch.iCloud.appendingPathComponent("Work"), withIntermediateDirectories: true)
        #expect(controller.role(ofFolder: scratch.iCloud.appendingPathComponent("Work").path) == nil)
        #expect(controller.role(ofFolder: scratch.dropbox.path) == .copy)
        #expect(controller.role(ofFolder: scratch.root.path) == nil)
    }

    @Test func theToolbarSaysTheFirstRungThatApplies() throws {
        let scratch = try Scratch()
        let (controller, center) = scratch.controller(state: OneWaySyncSavedState(pausedSince: 1_790_000_000, lastSyncAt: 1_789_990_000))
        #expect(controller.ladder == .paused(since: Date(timeIntervalSince1970: 1_790_000_000)))
        center.raiseOneWaySync([OneWaySyncNotice(id: "ows:file:Legal/Will.pdf", kind: .needsYou, scope: .file(folder: "Legal", path: "Legal/Will.pdf"),
                                                 title: "Will.pdf was edited in Dropbox", raisedAt: Date())])
        #expect(controller.ladder == .needsYou(1))
        controller.stop = .dropboxNotRunning
        #expect(controller.ladder == .stopped("Sync stopped: the Dropbox app isn’t running"))
        controller.stop = nil
        controller.adopt(scratch.record, state: OneWaySyncSavedState(lastSyncAt: 1_789_990_000))
        center.clearOneWaySync(["ows:file:Legal/Will.pdf"])
        #expect(controller.ladder == .upToDate(asOf: Date(timeIntervalSince1970: 1_789_990_000), skipped: 0))
        // A copy that may not sync says why, and offers nothing to run.
        #expect(controller.syncNowRefusal == "Only SyncCloud in Applications syncs")
    }

    /// A file Dropbox refused is counted as skipped from the record, before any pass looks.
    @Test func theRungCountsWhatDropboxRefusedAsSkipped() throws {
        let scratch = try Scratch()
        var record = scratch.record
        record.refused = [OneWaySyncRefusedFile(
            iCloudPath: "Legal/CON.pdf", iCloudID: 11, size: 3, modified: 0, changed: nil, dropboxPath: "Legal/CON.pdf",
            record: nil, why: "excluded from sync", refusedAt: 0)]
        let (controller, center) = scratch.controller(state: OneWaySyncSavedState(lastSyncAt: 1_789_990_000))
        controller.adopt(record, state: OneWaySyncSavedState(lastSyncAt: 1_789_990_000))
        #expect(controller.ladder == .upToDate(asOf: Date(timeIntervalSince1970: 1_789_990_000), skipped: 1))
        #expect(OneWaySyncStatusPill(controller: controller, center: center, onSetUp: {}).title.hasSuffix(" · 1 skipped · Sync Now"))
    }

    /// Sync Now's refusals past the first rung: a copy that may sync still doesn't while paused,
    /// so an answer (which syncs after) never starts a pass you paused.
    @Test func syncNowIsRefusedWhilePaused() throws {
        let scratch = try Scratch()
        let controller = OneWaySyncController(store: nil, center: ActivityCenter(), cloudApps: CloudAppMonitor(), refusal: nil)
        controller.adopt(scratch.record, state: OneWaySyncSavedState(pausedSince: 1_790_000_000))
        #expect(controller.syncNowRefusal == "Paused — resume to sync")
        controller.adopt(scratch.record, state: OneWaySyncSavedState())
        #expect(controller.syncNowRefusal == nil)
        controller.adopt(nil, state: nil)
        #expect(controller.syncNowRefusal == "Set up one-way sync first")
    }

    /// Reverse in iCloud and Choose Items to Empty write as an answer does: on the write queue, with
    /// no Sync Now while they do, since a pass clears the staging folder a restore copies through.
    @Test func reverseAndEmptyHoldSyncNowWhileTheyWrite() async throws {
        let scratch = try Scratch()
        let controller = OneWaySyncController(store: nil, center: ActivityCenter(), cloudApps: CloudAppMonitor(), refusal: nil,
                                              staging: scratch.root.appendingPathComponent("Staging"))
        var record = scratch.record
        // iCloud's parent around the staging folder: the writer refuses it before making anything,
        // so nothing outside the scratch folders is touched.
        record.iCloudParent = OneWaySyncParentRecord(path: scratch.root.path)
        controller.adopt(record, state: OneWaySyncSavedState())
        let answers: [(String, @MainActor @Sendable () async -> Void)] = [
            ("reverse", { _ = await controller.reverse([]) }),
            ("empty", { _ = await controller.empty([]) }),
        ]
        for (name, answer) in answers {
            let gate = DispatchSemaphore(value: 0)
            OneWaySyncRun.writeQueue.async { gate.wait() }
            let running = Task { @MainActor in await answer() }
            #expect(await LayoutPumpWait.poll(upTo: 5) { controller.isAnswering }.held, "\(name)")
            #expect(controller.syncNowRefusal == "Wait for the change you asked for to finish", "\(name)")
            gate.signal()
            await running.value
            #expect(!controller.isAnswering, "\(name)")
            // Reverse syncs after: that pass (with no store, it returns at once) ends first.
            #expect(await LayoutPumpWait.poll(upTo: 5) { !controller.isRunning }.held, "\(name): the pass after never ended")
        }
    }

    /// Turn Off removes this Mac's own marker in Dropbox, and never another Mac's: on a Mac the
    /// sync was taken over from, removing it would stop the Mac that syncs now.
    @Test func turnOffLeavesAnotherMacsMarker() throws {
        let scratch = try Scratch()
        let store = OneWaySyncStore(directory: scratch.root.appendingPathComponent("Store"))
        let marker = OneWaySyncMarkerFile(folder: scratch.dropbox)
        for (hardwareID, kept) in [("HW-OTHER", true), (OneWaySyncBinding.platformUUID() ?? "", false)] {
            _ = try store.startFirstRun(scratch.record, state: OneWaySyncSavedState())
            try marker.claim(OneWaySyncMacMarker(hardwareID: hardwareID, macName: "A Mac", claimedAt: 1_790_000_000))
            // Its own staging folder: Turn Off empties it, and the real one may hold a pass in flight.
            let controller = OneWaySyncController(store: store, center: ActivityCenter(), cloudApps: CloudAppMonitor(), refusal: nil,
                                                  staging: scratch.root.appendingPathComponent("Staging"))
            controller.adopt(scratch.record, state: OneWaySyncSavedState())
            controller.turnOff()
            #expect(controller.isSetUp == false)
            #expect((marker.check(hardwareID: hardwareID) != .missing) == kept, "\(hardwareID)")
        }
    }

    /// A list of files you stopped syncing that couldn't be read is never written over by an
    /// answer starting from an empty one.
    @Test func anUnreadableStoppedFilesListIsNotWrittenOver() throws {
        let scratch = try Scratch()
        let store = OneWaySyncStore(directory: scratch.root.appendingPathComponent("Store"))
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        try Data("not a list".utf8).write(to: store.exclusionsURL)
        let controller = OneWaySyncController(store: store, center: ActivityCenter(), cloudApps: CloudAppMonitor(), refusal: .testRunner)
        controller.adopt(scratch.record, state: OneWaySyncSavedState())
        #expect(throws: CocoaError.self) { try controller.save(OneWaySyncExclusions()) }
        #expect(try String(contentsOf: store.exclusionsURL, encoding: .utf8) == "not a list")
    }

    /// A folder answer that didn't go through says why on the folder's row in Activity at once,
    /// and the line comes off when an answer for it goes through.
    @Test func aFailedFolderAnswerSaysWhyOnItsRow() throws {
        let scratch = try Scratch()
        let (controller, center) = scratch.controller()
        let row = OneWaySyncNotice(id: "ows:folder-gone:Legal", kind: .needsYou, scope: .folder("Legal"),
                                   title: "“Legal” is gone from iCloud", detail: "iCloud no longer has this folder.",
                                   buttons: [.moveToSyncCloudRemoved, .stopSyncing], raisedAt: Date())
        center.raiseOneWaySync([row])

        controller.noteAnswerFailure("Legal", .moveToSyncCloudRemoved, "iCloud’s folder is back")
        #expect(center.oneWaySync.rows.first { $0.id == row.id }?.detail
                == "Didn’t go through: iCloud’s folder is back\niCloud no longer has this folder.")

        controller.noteAnswerFailure("Legal", .moveToSyncCloudRemoved, nil)
        #expect(center.oneWaySync.rows.first { $0.id == row.id }?.detail == "iCloud no longer has this folder.")
    }

    /// A row a pass left up, a new folder's, keeps a line the pass dropped from the record: the
    /// answer that then goes through still takes it off.
    @Test func anAnswerThatGoesThroughClearsALineThePassDropped() throws {
        let scratch = try Scratch()
        let (controller, center) = scratch.controller()
        let row = OneWaySyncNotice(id: "ows:info:new-folder:Legal", kind: .information, scope: .folder("Legal"),
                                   title: "“Legal” is new in iCloud", detail: "Sync it too?",
                                   buttons: [.createInDropboxAndSync], raisedAt: Date())
        center.raiseOneWaySync([row])
        controller.noteAnswerFailure("Legal", .createInDropboxAndSync, "Dropbox isn’t running")
        controller.answerFailures = [:]   // as a pass that didn't raise the row again leaves it

        controller.noteAnswerFailure("Legal", .createInDropboxAndSync, nil)
        #expect(center.oneWaySync.rows.first { $0.id == row.id }?.detail == "Sync it too?")
    }

    /// A pass says the lines again on the rows it left up as well as on those it raised: noted only
    /// on the raised ones, a new folder's row kept a busy refusal after the pass it waited on.
    /// `OneWaySyncAnswerFailureRowTests` pins what `afterPass` gives; this pins that a pass uses it.
    @Test func aPassSaysTheLinesOnTheRowsItLeftUp() throws {
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/FileExplorer/OneWaySyncController.swift"), encoding: .utf8)
        let start = try #require(source.range(of: "func finish(_ result: OneWaySyncRunResult)"))
        let end = try #require(source.range(of: "\n    }\n", range: start.upperBound..<source.endIndex))
        let body = String(source[start.upperBound..<end.lowerBound])
        let leftUp = try #require(body.range(of: "!raised.contains($0.id)"), "finish no longer collects the rows it left up")
        let noted = try #require(body.range(of: "OneWaySyncRows.afterPass(answerFailures, raised: rows, leftUp: leftUp)"),
                                 "finish no longer notes the left-up rows")
        let raisedAgain = try #require(body.range(of: "center.raiseOneWaySync(noted.rows)"))
        #expect(leftUp.lowerBound < noted.lowerBound && noted.lowerBound < raisedAgain.lowerBound)
    }

    /// Turning the sync off forgets what its answers said, so setting it up again doesn't bring
    /// an old line back.
    @Test func turningOffForgetsAnswerFailures() throws {
        let scratch = try Scratch()
        let store = OneWaySyncStore(directory: scratch.root.appendingPathComponent("Store"))
        _ = try store.startFirstRun(scratch.record, state: OneWaySyncSavedState())
        // Its own staging folder, as `turnOffLeavesAnotherMacsMarker`'s: Turn Off empties it.
        let controller = OneWaySyncController(store: store, center: ActivityCenter(), cloudApps: CloudAppMonitor(), refusal: nil,
                                              staging: scratch.root.appendingPathComponent("Staging"))
        controller.adopt(scratch.record, state: OneWaySyncSavedState())
        controller.answerFailures = ["Legal": .init(.moveToSyncCloudRemoved, "refused")]
        controller.turnOff()
        #expect(controller.record == nil, "premise: Turn Off didn't run")
        #expect(controller.answerFailures.isEmpty)
    }

    /// History says a copy of a file moved in was a move in, and from where.

    @Test func historyNamesAMoveInAndWhereFrom() {
        let movedIn = OneWaySyncStep(action: .copy(from: "Finance/Invoice.pdf", to: "Finance/Invoice.pdf", needsDownload: false),
                                     movedInFrom: "Work/Invoice.pdf")
        #expect(OneWaySyncWords.kind(movedIn) == "Moved in")
        #expect(OneWaySyncWords.paths(movedIn) == "Work/Invoice.pdf → Finance/Invoice.pdf")
        let added = OneWaySyncStep(action: .copy(from: "Finance/New.pdf", to: "Finance/New.pdf", needsDownload: false))
        #expect(OneWaySyncWords.kind(added) == "Added")
        #expect(OneWaySyncWords.paths(added) == "Finance/New.pdf")
    }
}
