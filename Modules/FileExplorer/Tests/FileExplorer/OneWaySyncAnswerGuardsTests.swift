import Foundation
import Testing
@testable import Sync
@testable import FileExplorer

/// One-way sync's answers that used to do nothing, or half of something, without a word: an answer
/// given while paused, one pressed while busy, and the saves behind Stop Syncing This File,
/// Review's Apply, Create in Dropbox & Sync and Turn Off. Each now says why, where it was asked.
@MainActor
@Suite struct OneWaySyncAnswerGuardsTests {
    typealias Scratch = OneWaySyncControllerTests.Scratch

    static let paused = OneWaySyncSavedState(pausedSince: 1_790_000_000)

    /// Captures what `onProblem` would have shown in an alert.
    final class Problems {
        var said: [(message: String, detail: String)] = []
    }

    func capturing(_ controller: OneWaySyncController) -> Problems {
        let problems = Problems()
        controller.onProblem = { problems.said.append(($0, $1)) }
        return problems
    }

    /// A store whose list of stopped files can't be read: every answer saving it is refused.
    func storeWithUnreadableExclusions(_ scratch: Scratch) throws -> OneWaySyncStore {
        let store = OneWaySyncStore(directory: scratch.root.appendingPathComponent("Store"))
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        try Data("not a list".utf8).write(to: store.exclusionsURL)
        return store
    }

    // MARK: U17 — answers while paused

    /// While paused, the row answers only a pass records are refused with the pause's words, and
    /// the row's buttons are disabled saying so; answers that clear their own row are not.
    @Test func pausedRefusesAnswersOnlyAPassRecords() throws {
        let scratch = try Scratch()
        let (controller, center) = scratch.controller(state: Self.paused)
        let rows = OneWaySyncNowRows(center: center, controller: controller, host: .main)
        #expect(!controller.answersAllowed)
        for button: OneWaySyncNoticeButton in [.matchICloud, .chooseAVersion, .renameIClouds, .stopSyncingThisFile,
                                               .downloadFolderList, .review] {
            #expect(controller.answerRefusal(for: button) == "Paused — resume to sync", "\(button)")
            #expect(rows.disabled(button), "\(button)")
            #expect(rows.help(button) == "Paused — resume to sync", "\(button)")
        }
        for button: OneWaySyncNoticeButton in [.stopSyncing, .moveToSyncCloudRemoved, .renameDropboxsToo, .createInDropboxAndSync,
                                               .showBoth, .openDropbox] {
            #expect(controller.answerRefusal(for: button) == nil, "\(button)")
            #expect(!rows.disabled(button), "\(button)")
        }

        controller.adopt(scratch.record, state: OneWaySyncSavedState())
        #expect(controller.answersAllowed)
        #expect(controller.answerRefusal(for: .matchICloud) == nil)
        #expect(!rows.disabled(.matchICloud))
        #expect(rows.help(.matchICloud) == "")
    }

    /// A version sheet opened before Pause doesn't write after it: the answer comes back refused,
    /// and the sheet says so.
    @Test func aSheetsAnswerIsRefusedWhilePaused() async throws {
        let scratch = try Scratch()
        let controller = OneWaySyncController(store: nil, center: ActivityCenter(), cloudApps: CloudAppMonitor(), refusal: .testRunner,
                                              staging: scratch.root.appendingPathComponent("Staging"))
        controller.adopt(scratch.record, state: Self.paused)
        let versions = OneWaySyncVersions(iCloud: nil, dropbox: nil, record: 2, iCloudPath: "Legal/Will.pdf", dropboxPath: "Legal/Will.pdf")
        #expect(await controller.useICloudsVersion(versions) == "Paused — resume to sync")
        #expect(await controller.copyDropboxsIntoICloud(versions) == "Paused — resume to sync")
        #expect(await controller.renameICloud(versions, to: "Will 2.pdf") == "Paused — resume to sync")
        #expect(!FileManager.default.fileExists(atPath: scratch.root.appendingPathComponent("Staging").path),
                "a writer was made: the answer ran")
    }

    // MARK: U19 — failures said where they were asked

    /// Stop Syncing This File that couldn't save says so: a file's row has no line to carry it.
    @Test func stopSyncingAFileThatCantSaveSaysWhy() throws {
        let scratch = try Scratch()
        let store = try storeWithUnreadableExclusions(scratch)
        let controller = OneWaySyncController(store: store, center: ActivityCenter(), cloudApps: CloudAppMonitor(), refusal: .testRunner)
        controller.adopt(scratch.record, state: OneWaySyncSavedState())
        let problems = capturing(controller)
        let versions = OneWaySyncVersions(iCloud: nil, dropbox: nil, record: 2, iCloudPath: "Legal/Will.pdf", dropboxPath: "Legal/Will.pdf")

        let failure = controller.stopSyncingFile(versions)
        #expect(failure == "the list of files you stopped syncing couldn’t be read")
        #expect(problems.said.count == 1)
        #expect(problems.said.first?.message == "“Will.pdf” is still synced")
        #expect(problems.said.first?.detail == "SyncCloud couldn’t stop syncing it: the list of files you stopped syncing couldn’t be read")
        #expect(controller.record?.files.map(\.key) == [2], "the file was dropped from the record anyway")
    }

    /// FR61-B18: the list of stopped files saved, then the record didn't. The file is no longer
    /// synced, so the alert must not say it still is; it names the half that failed.
    @Test func stopSyncingAFileWhoseRecordCantSaveSaysItStopped() throws {
        let scratch = try Scratch()
        let store = OneWaySyncStore(directory: scratch.root.appendingPathComponent("Store"))
        // A folder, not empty, where the record file goes: the record can't be written there.
        try FileManager.default.createDirectory(at: store.recordURL, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: store.recordURL.appendingPathComponent("blocker"))
        let controller = OneWaySyncController(store: store, center: ActivityCenter(), cloudApps: CloudAppMonitor(), refusal: .testRunner)
        controller.adopt(scratch.record, state: OneWaySyncSavedState())
        let problems = capturing(controller)
        let versions = OneWaySyncVersions(iCloud: nil, dropbox: nil, record: 2, iCloudPath: "Legal/Will.pdf", dropboxPath: "Legal/Will.pdf")

        #expect(controller.stopSyncingFile(versions) != nil, "the record save was expected to fail")
        #expect(store.loadExclusions().value?.files.map(\.iCloudPath) == ["Legal/Will.pdf"], "the premise: the list saved")
        #expect(problems.said.first?.message == "“Will.pdf” is no longer synced, but its record wasn’t updated")
        #expect(problems.said.first?.detail.hasPrefix("SyncCloud stopped syncing it, then couldn’t save the sync record: ") == true)
    }

    /// FR61-B7: while one answer writes, the row answers that write are disabled saying why, and
    /// Stop Syncing This File is refused: the running answer would save its record over it and
    /// bring the file back.
    @Test func noSecondAnswerWhileOneWrites() throws {
        let scratch = try Scratch()
        let store = OneWaySyncStore(directory: scratch.root.appendingPathComponent("Store"))
        _ = try store.startFirstRun(scratch.record, state: OneWaySyncSavedState())
        let center = ActivityCenter()
        let controller = OneWaySyncController(store: store, center: center, cloudApps: CloudAppMonitor(), refusal: .testRunner)
        controller.adopt(scratch.record, state: OneWaySyncSavedState())
        let rows = OneWaySyncNowRows(center: center, controller: controller, host: .main)
        let problems = capturing(controller)
        controller.isAnswering = true
        for button: OneWaySyncNoticeButton in [.stopSyncingThisFile, .matchICloud, .moveToSyncCloudRemoved, .stopSyncing,
                                               .renameDropboxsToo, .createInDropboxAndSync] {
            #expect(controller.answerRefusal(for: button) == OneWaySyncController.answeringRefusal, "\(button)")
            #expect(rows.disabled(button), "\(button)")
        }
        for button: OneWaySyncNoticeButton in [.showBoth, .openDropbox] {
            #expect(!rows.disabled(button), "\(button) only looks")
        }
        let versions = OneWaySyncVersions(iCloud: nil, dropbox: nil, record: 2, iCloudPath: "Legal/Will.pdf", dropboxPath: "Legal/Will.pdf")
        #expect(controller.stopSyncingFile(versions) == OneWaySyncController.answeringRefusal)
        #expect(problems.said.map(\.message) == ["“Will.pdf” is still synced"])
        #expect(store.loadExclusions().value?.files.isEmpty == true, "the list was written while an answer ran")
        #expect(controller.record?.files.map(\.key) == [2])

        controller.isAnswering = false
        #expect(controller.answerRefusal(for: .stopSyncingThisFile) == nil)
    }

    /// FR61-B11: Create in Dropbox & Sync adds a synced folder, and the Dropbox watch is armed
    /// again for it, as Stop Syncing and Rename re-arm it.
    @Test func createInDropboxWatchesTheNewFolder() async throws {
        let scratch = try Scratch()
        try FileManager.default.createDirectory(at: scratch.iCloud.appendingPathComponent("New"), withIntermediateDirectories: true)
        let store = OneWaySyncStore(directory: scratch.root.appendingPathComponent("Store"))
        _ = try store.startFirstRun(scratch.record, state: OneWaySyncSavedState())
        let center = ActivityCenter()
        let controller = OneWaySyncController(store: store, center: center, cloudApps: CloudAppMonitor(), refusal: .testRunner,
                                              staging: scratch.root.appendingPathComponent("Staging"))
        controller.adopt(scratch.record, state: OneWaySyncSavedState())
        controller.watchDropbox()
        #expect(controller.dropboxFoldersWatched.map { ($0 as NSString).lastPathComponent } == ["Legal"], "the premise")

        await controller.answerFolder(.createInDropboxAndSync, folder: "New")
        #expect(controller.record?.syncedFolders.map(\.iCloudPath) == ["Legal", "New"], "the premise: added")
        #expect(controller.dropboxFoldersWatched.map { ($0 as NSString).lastPathComponent } == ["Legal", "New"])
    }

    /// FR61-B6: every folder above the Dropbox parent holds the synced folders too — the Dropbox
    /// folder itself included — so the Dropbox pane refuses to move or delete it, as it does the
    /// parent. A sibling of the parent is not refused.
    @Test func theFoldersAboveTheDropboxParentAreRefusedToo() throws {
        let scratch = try Scratch()
        let (controller, _) = scratch.controller()
        let account = scratch.dropbox.deletingLastPathComponent()
        #expect(controller.refusal(forChanging: [scratch.dropbox.path])?.contains("holds folders synced") == true, "the premise")
        #expect(controller.refusal(forChanging: [account.path])?.contains("holds folders synced") == true)
        #expect(controller.refusal(forChanging: [account.deletingLastPathComponent().path]) != nil)
        #expect(controller.refusal(forChanging: [account.appendingPathComponent("Photos").path]) == nil)
        #expect(controller.refusal(forChanging: [account.appendingPathComponent("Docs").path]) == nil,
                "a sibling whose name starts like the parent's is not above it")
    }

    /// Review's Apply that couldn't save comes back to the sheet with why, instead of closing it as
    /// if done; while paused it is refused with the pause's words.
    @Test func reviewsApplySaysWhyItDidntApply() async throws {
        let scratch = try Scratch()
        let store = try storeWithUnreadableExclusions(scratch)
        let controller = OneWaySyncController(store: store, center: ActivityCenter(), cloudApps: CloudAppMonitor(), refusal: .testRunner)
        controller.adopt(scratch.record, state: OneWaySyncSavedState())
        let look = try #require(await controller.freshLook())
        let keep = [OneWaySyncPendingRemoval(record: 2, iCloudPath: "Legal/Will.pdf", kind: .deleted)]

        #expect(controller.applyReview(go: [], keep: keep, look: look)
                == "SyncCloud couldn’t save which files stay in Dropbox: the list of files you stopped syncing couldn’t be read")

        controller.adopt(scratch.record, state: Self.paused)
        #expect(controller.applyReview(go: [], keep: keep, look: look) == "Paused — resume to sync")
    }

    /// A folder button pressed while an answer writes says so on its row, and changes nothing.
    @Test func aFolderAnswerWhileBusySaysSoOnItsRow() async throws {
        let scratch = try Scratch()
        let (controller, center) = scratch.controller()
        let row = OneWaySyncNotice(id: "ows:folder-gone:Legal", kind: .needsYou, scope: .folder("Legal"),
                                   title: "“Legal” is gone from iCloud", detail: "iCloud no longer has this folder.",
                                   buttons: [.moveToSyncCloudRemoved, .stopSyncing], raisedAt: Date())
        center.raiseOneWaySync([row])
        controller.isAnswering = true

        await controller.answerFolder(.stopSyncing, folder: "Legal")
        #expect(center.oneWaySync.rows.first { $0.id == row.id }?.detail
                == "Didn’t go through: Wait for the sync that is running to finish\niCloud no longer has this folder.")
        #expect(controller.record?.syncedFolders.map(\.iCloudPath) == ["Legal"])
    }

    /// Create in Dropbox & Sync whose folder was made but couldn't be added says so on its row, for
    /// each way the adding can fail after the folder is made.
    @Test func createInDropboxSaysWhyItDidntStartSyncing() async throws {
        let row = OneWaySyncNotice(id: "ows:info:new-folder:New", kind: .information, scope: .folder("New"),
                                   title: "“New” is new in iCloud", detail: "Sync it too?",
                                   buttons: [.createInDropboxAndSync], raisedAt: Date())
        // The record already holds it, so it can't be added.
        do {
            let scratch = try Scratch()
            try FileManager.default.createDirectory(at: scratch.iCloud.appendingPathComponent("New"), withIntermediateDirectories: true)
            let center = ActivityCenter()
            let controller = OneWaySyncController(store: nil, center: center, cloudApps: CloudAppMonitor(), refusal: .testRunner,
                                                  staging: scratch.root.appendingPathComponent("Staging"))
            var record = scratch.record
            record.syncedFolders.append(OneWaySyncFolderRecord(key: 9, iCloudPath: "New", dropboxPath: "New", firstRunCompleted: false))
            controller.adopt(record, state: OneWaySyncSavedState())
            center.raiseOneWaySync([row])

            await controller.answerFolder(.createInDropboxAndSync, folder: "New")
            #expect(FileManager.default.fileExists(atPath: scratch.dropbox.appendingPathComponent("New").path), "premise: not made")
            #expect(center.oneWaySync.rows.first { $0.id == row.id }?.detail
                    == "Didn’t go through: New was made in Dropbox, but SyncCloud couldn’t find it on both sides to start syncing it\nSync it too?")
        }
        // The record couldn't be saved.
        do {
            let scratch = try Scratch()
            try FileManager.default.createDirectory(at: scratch.iCloud.appendingPathComponent("New"), withIntermediateDirectories: true)
            let store = OneWaySyncStore(directory: scratch.root.appendingPathComponent("Store"))
            _ = try store.startFirstRun(scratch.record, state: OneWaySyncSavedState())
            try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: store.directory.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: store.directory.path) }
            let center = ActivityCenter()
            let controller = OneWaySyncController(store: store, center: center, cloudApps: CloudAppMonitor(), refusal: .testRunner,
                                                  staging: scratch.root.appendingPathComponent("Staging"))
            controller.adopt(scratch.record, state: OneWaySyncSavedState())
            center.raiseOneWaySync([row])

            await controller.answerFolder(.createInDropboxAndSync, folder: "New")
            let detail = try #require(center.oneWaySync.rows.first { $0.id == row.id }?.detail)
            #expect(detail.hasPrefix("Didn’t go through: New was made in Dropbox, but SyncCloud couldn’t start syncing it: "), "\(detail)")
            #expect(detail.hasSuffix("\nSync it too?"), "\(detail)")
            #expect(controller.record?.syncedFolders.map(\.iCloudPath) == ["Legal"])
        }
    }

    /// Turn Off that may not run says why instead of doing nothing.
    @Test func turnOffThatMayNotRunSaysWhy() throws {
        let scratch = try Scratch()
        let store = OneWaySyncStore(directory: scratch.root.appendingPathComponent("Store"))
        _ = try store.startFirstRun(scratch.record, state: OneWaySyncSavedState())
        // A copy outside Applications.
        let refused = OneWaySyncController(store: store, center: ActivityCenter(), cloudApps: CloudAppMonitor(), refusal: .testRunner,
                                           staging: scratch.root.appendingPathComponent("Staging"))
        refused.adopt(scratch.record, state: OneWaySyncSavedState())
        let problems = capturing(refused)
        #expect(refused.turnOff() == "Only SyncCloud in Applications can turn one-way sync off")
        #expect(problems.said.map(\.message) == ["One-way sync wasn’t turned off"])
        #expect(problems.said.map(\.detail) == ["Only SyncCloud in Applications can turn one-way sync off"])
        #expect(refused.isSetUp)

        // An answer writing.
        let busy = OneWaySyncController(store: store, center: ActivityCenter(), cloudApps: CloudAppMonitor(), refusal: nil,
                                        staging: scratch.root.appendingPathComponent("Staging"))
        busy.adopt(scratch.record, state: OneWaySyncSavedState())
        let busyProblems = capturing(busy)
        busy.isAnswering = true
        #expect(busy.turnOff() == "Wait for the change you asked for to finish")
        #expect(busyProblems.said.map(\.detail) == ["Wait for the change you asked for to finish"])
        #expect(busy.isSetUp)
        #expect(FileManager.default.fileExists(atPath: store.recordURL.path), "the record was removed anyway")
    }

    /// Turn Off whose record couldn't be removed says so, and stays on: the record left in place
    /// would turn the sync back on at the next launch.
    @Test func turnOffThatCantRemoveItsRecordSaysWhy() throws {
        let scratch = try Scratch()
        let store = OneWaySyncStore(directory: scratch.root.appendingPathComponent("Store"))
        _ = try store.startFirstRun(scratch.record, state: OneWaySyncSavedState())
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: store.directory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: store.directory.path) }
        let controller = OneWaySyncController(store: store, center: ActivityCenter(), cloudApps: CloudAppMonitor(), refusal: nil,
                                              staging: scratch.root.appendingPathComponent("Staging"))
        controller.adopt(scratch.record, state: OneWaySyncSavedState())
        let problems = capturing(controller)

        let failure = try #require(controller.turnOff())
        #expect(failure.hasPrefix("SyncCloud couldn’t remove its record of what it synced: "), "\(failure)")
        #expect(problems.said.map(\.message) == ["One-way sync wasn’t turned off"])
        #expect(problems.said.first?.detail == failure)
        #expect(controller.isSetUp)
    }
}
