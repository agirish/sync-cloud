import Foundation
import Testing
import Sync
@testable import FileExplorer

/// What one-way sync's pill, History and sheets say, as words: the pill's rung and what the bar
/// reserves for it, History's headline and outcomes, times past today, and counts of one.
@MainActor
@Suite struct OneWaySyncScreensTests {
    typealias Scratch = OneWaySyncControllerTests.Scratch

    static func waiting(_ center: ActivityCenter) {
        center.raiseOneWaySync([OneWaySyncNotice(id: "ows:file:Legal/Will.pdf", kind: .needsYou, scope: .file(folder: "Legal", path: "Legal/Will.pdf"),
                                                 title: "Will.pdf was edited in Dropbox", raisedAt: Date())])
    }

    // MARK: The panes' role line

    /// VW3: iCloud's line says the sync's rung in the pill's words and moves with it, where it
    /// used to name a Sync Now that wasn't on screen. Dropbox's says what its copy means, whatever
    /// the rung.
    @Test func theICloudLineSaysHowTheSyncStands() throws {
        let scratch = try Scratch()
        let (controller, center) = scratch.controller(state: OneWaySyncSavedState(lastSyncAt: 1_789_990_000))
        let now = Date()
        let synced = OneWaySyncRoleLine.words(role: .source, ladder: controller.ladder, now: now)
        #expect(synced.hasPrefix("Up to date as of "), "\(synced)")
        controller.activity = "Syncing 12"
        #expect(OneWaySyncRoleLine.words(role: .source, ladder: controller.ladder, now: now) == "Syncing 12")
        #expect(controller.ladder.map(OneWaySyncRoleLine.mark) == .spinner)
        Self.waiting(center)
        #expect(OneWaySyncRoleLine.words(role: .source, ladder: controller.ladder, now: now) == "1 needs you")
        #expect(controller.ladder.map(OneWaySyncRoleLine.mark) == .hold)
        let copy = "Change synced files in iCloud · files only in Dropbox are yours"
        #expect(OneWaySyncRoleLine.words(role: .copy, ladder: controller.ladder, now: now) == copy)
        #expect(OneWaySyncRoleLine.words(role: .copy, ladder: .upToDate(asOf: now, skipped: 0), now: now) == copy)
    }

    /// The mark before iCloud's words takes the colour the pill gives the same rung: green when
    /// synced, the accent for a suggestion, amber for what needs you.
    @Test func theLineMarksEachRungAsThePillColoursIt() {
        let at = Date(timeIntervalSince1970: 1_789_990_000)
        #expect(OneWaySyncRoleLine.mark(.upToDate(asOf: at, skipped: 2)) == .ok)
        #expect(OneWaySyncRoleLine.mark(.changes(3, since: at)) == .accent)
        #expect(OneWaySyncRoleLine.mark(.changesMayBeWaiting(since: at)) == .accent)
        #expect(OneWaySyncRoleLine.mark(.needsYou(2)) == .hold)
        #expect(OneWaySyncRoleLine.mark(.stopped("Sync stopped")) == .hold)
        #expect(OneWaySyncRoleLine.mark(.paused(since: at)) == .quiet)
        #expect(OneWaySyncRoleLine.mark(.notYetSynced) == .quiet)
        #expect(OneWaySyncRoleLine.mark(.syncedByAnotherMac(lastSync: nil)) == .quiet)
    }

    // MARK: The pill

    /// The page's ladder, first that applies: a running sync's activity never hides what needs you.
    @Test func whatNeedsYouOutranksWhatTheSyncIsDoing() throws {
        let scratch = try Scratch()
        let (controller, center) = scratch.controller(state: OneWaySyncSavedState(lastSyncAt: 1_789_990_000))
        controller.activity = "Syncing 12"
        let pill = OneWaySyncStatusPill(controller: controller, center: center, onSetUp: {})
        #expect(pill.title == "Syncing 12")
        Self.waiting(center)
        #expect(pill.title == "1 needs you · Review…")
    }

    /// A stop saved before a relaunch, with nothing in memory saying so, is still a stop.
    @Test func aSavedStopRowIsTheStoppedRung() throws {
        let scratch = try Scratch()
        let (controller, center) = scratch.controller()
        center.raiseOneWaySync([OneWaySyncRows.stop(.dropboxNotRunning, at: Date())])
        Self.waiting(center)
        #expect(controller.stop == nil)
        #expect(controller.ladder == .stopped("Sync stopped: the Dropbox app isn’t running"))
    }

    /// What the differences bar reserves is what the pill says now, not the widest it could say, so
    /// a short pill costs Verify and Review as little room as it can.
    @Test func theBarReservesWhatThePillSays() throws {
        let scratch = try Scratch()
        let (controller, center) = scratch.controller(state: OneWaySyncSavedState(lastSyncAt: 1_789_990_000), refusal: nil)
        let synced = OneWaySyncStatusPill.width(controller: controller, scale: 1)
        Self.waiting(center)
        let waiting = OneWaySyncStatusPill.width(controller: controller, scale: 1)
        #expect(waiting > 0 && synced > 0)
        #expect(waiting < 200)
        #expect(waiting != synced)
        #expect(OneWaySyncStatusPill.width(controller: controller, scale: 1.3) > waiting)
        // The longest words are capped, and cut short with the whole in the tooltip.
        controller.stop = .dropboxNotUploading
        #expect(OneWaySyncStatusPill.width(controller: controller, scale: 1) == OneWaySyncStatusPill.maxWidth)
        // A copy that may not sync and was never set up draws nothing, and is priced at nothing.
        let (unset, _) = scratch.controller(refusal: .outsideApplications(bundlePath: "/tmp/SyncCloud.app"))
        unset.adopt(nil, state: nil)
        #expect(OneWaySyncStatusPill.width(controller: unset, scale: 1) == 0)
    }

    /// Before setup the pill shows only for an iCloud pane compared with a Dropbox one, whatever
    /// folders they show: setting it up is the next thing there.
    @Test func beforeSetupThePillShowsOnlyForICloudAndDropbox() throws {
        let scratch = try Scratch()
        let (controller, _) = scratch.controller(refusal: nil)
        controller.adopt(nil, state: nil)
        #expect(OneWaySyncStatusPill.isShown(controller: controller, paneTypes: [.dropBox, .iCloud], paneRoles: [nil, nil]))
        #expect(!OneWaySyncStatusPill.isShown(controller: controller, paneTypes: [.oneDrive, .localFolder], paneRoles: [nil, nil]))
        #expect(!OneWaySyncStatusPill.isShown(controller: controller, paneTypes: [.iCloud, .iCloud], paneRoles: [nil, nil]))
        let (refused, _) = scratch.controller(refusal: .outsideApplications(bundlePath: "/tmp/SyncCloud.app"))
        refused.adopt(nil, state: nil)
        #expect(!OneWaySyncStatusPill.isShown(controller: refused, paneTypes: [.dropBox, .iCloud], paneRoles: [nil, nil]))
    }

    /// VW6: once set up, the pill shows only while a pane stands on each side of the sync, either
    /// way round. Beside another source "Sync Now" read as the cure for differences it never
    /// touches; an iCloud pane beside Dropbox folders the sync leaves alone is no better.
    @Test func onceSetUpThePillShowsOnlyForTheSyncsTwoSides() throws {
        let scratch = try Scratch()
        let (controller, _) = scratch.controller(state: OneWaySyncSavedState(lastSyncAt: 1_789_990_000))
        let shown = { (types: [CloudProvider.ProviderType?], roles: [OneWaySyncPaneRole?]) in
            OneWaySyncStatusPill.isShown(controller: controller, paneTypes: types, paneRoles: roles)
        }
        #expect(shown([.iCloud, .dropBox], [.source, .copy]))
        #expect(shown([.dropBox, .iCloud], [.copy, .source]))
        #expect(!shown([.iCloud, .oneDrive], [.source, nil]), "beside another source")
        #expect(!shown([.iCloud, .dropBox], [.source, nil]), "beside Dropbox folders it doesn't sync")
        #expect(!shown([.iCloud, .iCloud], [.source, .source]), "the iCloud side twice")
        #expect(!shown([.oneDrive, .localFolder], [nil, nil]))
    }

    /// What needs him shows whatever the panes compare: a stop, or files waiting on him.
    @Test func whatNeedsYouShowsInEveryCompare() throws {
        let scratch = try Scratch()
        let (controller, center) = scratch.controller(state: OneWaySyncSavedState(lastSyncAt: 1_789_990_000))
        let elsewhere = { OneWaySyncStatusPill.isShown(controller: controller, paneTypes: [.iCloud, .oneDrive], paneRoles: [.source, nil]) }
        #expect(!elsewhere())
        Self.waiting(center)
        #expect(controller.ladder == .needsYou(1))
        #expect(elsewhere(), "files waiting on him")
        center.clearOneWaySync(["ows:file:Legal/Will.pdf"])
        #expect(!elsewhere())
        controller.stop = .dropboxNotRunning
        #expect(elsewhere(), "a stop")
    }

    /// A stop whose cause has cleared goes at once, and the pill with it.
    @Test func aStopClearsWhenDropboxRunsAgain() throws {
        let scratch = try Scratch()
        let (controller, center) = scratch.controller()
        controller.stop = .dropboxNotRunning
        center.raiseOneWaySync([OneWaySyncRows.stop(.dropboxNotRunning, at: Date())])
        controller.cloudApps.updateModelForTests { $0.app(.dropbox, isRunning: true, at: Date()) }
        controller.clearStopsThatCleared()
        #expect(controller.stop == nil)
        #expect(center.oneWaySync.rows.isEmpty)
    }

    // MARK: History

    /// A first run's headline counts what it changed, never the files already the same, and
    /// groups its digits.
    @Test func historyCountsChangesNotFilesAlreadyTheSame() {
        var steps = (0..<1_200).map { OneWaySyncHistoryStep(step: OneWaySyncStep(action: .adopt(iCloudPath: "F/\($0)", dropboxPath: "F/\($0)")), status: .confirmed) }
        steps += (0..<1_500).map { OneWaySyncHistoryStep(step: OneWaySyncStep(action: .copy(from: "F/n\($0)", to: "F/n\($0)", needsDownload: false)), status: .confirmed) }
        let entry = OneWaySyncHistoryEntry(firstRun: UUID(), startedAt: 1_790_000_000, steps: steps, held: [], finishedAt: 1_790_000_100)
        #expect(OneWaySyncHistoryEntryRow.headline(entry) == "Synced \(1_500.formatted())")
    }

    /// History's right-hand column says what a step did.
    @Test func historySaysWhatEachStepDid() {
        func outcome(_ action: OneWaySyncAction, _ status: OneWaySyncHistoryStep.Status = .confirmed, emptied: [String]? = nil) -> String {
            var step = OneWaySyncHistoryStep(step: OneWaySyncStep(action: action), status: status)
            step.emptied = emptied
            return OneWaySyncWords.outcome(step)
        }
        #expect(outcome(.moveInDropbox(from: "F/W-2.pdf", to: "F/2026 W-2.pdf")) == "Renamed in Dropbox")
        #expect(outcome(.moveInDropbox(from: "F/a.pdf", to: "L/a.pdf")) == "Moved in Dropbox")
        #expect(outcome(.moveFolderInDropbox(from: "F/Receipts", to: "F/2026/Receipts")) == "Folder moved in Dropbox · nothing uploaded")
        #expect(OneWaySyncWords.kind(.moveFolderInDropbox(from: "F/Receipts", to: "F/Receipts 2026")) == "Renamed")
        #expect(OneWaySyncWords.paths(.moveFolderInDropbox(from: "F/Receipts", to: "F/Receipts 2026")) == "F/Receipts/ → F/Receipts 2026/")
        #expect(outcome(.replace(dropboxPath: "F/a", with: "F/a", needsDownload: false, previousIsDropboxEdit: false), emptied: ["x"])
                .hasSuffix("the oldest kept version went to Dropbox’s deleted files"))
        #expect(outcome(.copy(from: "F/a", to: "F/a", needsDownload: false), .applied) == "Not yet uploaded")
        #expect(OneWaySyncWords.why(.overRemovalLimit) == "Over the removal limit")
        #expect(OneWaySyncWords.why(.editedInDropbox) == "Edited in Dropbox")
    }

    // MARK: Words

    @Test func timesPastTodaySayTheDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 31, hour: 12)))
        let today = now.addingTimeInterval(-3600)
        let yesterday = now.addingTimeInterval(-86_400)
        let lastWeek = now.addingTimeInterval(-6 * 86_400)
        let lastYear = now.addingTimeInterval(-400 * 86_400)
        #expect(OneWaySyncWords.when(today, now: now, calendar: calendar) == today.formatted(date: .omitted, time: .shortened))
        #expect(OneWaySyncWords.when(today, now: now, saysToday: true, calendar: calendar).hasPrefix("today, "))
        #expect(OneWaySyncWords.when(yesterday, now: now, calendar: calendar).hasPrefix("yesterday, "))
        #expect(OneWaySyncWords.when(lastWeek, now: now, calendar: calendar).hasPrefix(lastWeek.formatted(.dateTime.day().month(.abbreviated))))
        #expect(OneWaySyncWords.when(lastYear, now: now, calendar: calendar).contains("2025"))
    }

    @Test func countsOfOneReadAsOne() {
        let one = [OneWaySyncPendingRemoval(record: 1, iCloudPath: "Legal/a", kind: .deleted)]
        #expect(OneWaySyncReviewSheet.title(folder: "Legal", pending: one, loaded: true) == "Legal: 1 removal")
        #expect(OneWaySyncReviewSheet.title(folder: "Legal", pending: [], loaded: false) == "Legal: Review")
        #expect(OneWaySyncEmptySheet.title(count: 1, bytes: 10, loaded: true).hasPrefix("SyncCloud Removed · 1 item · "))
        #expect(OneWaySyncEmptySheet.title(count: 0, bytes: 0, loaded: false) == "SyncCloud Removed")
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        let removedLine = OneWaySyncSettingsView.removedLine(count: 1, bytes: 10, oldest: now.addingTimeInterval(-86_400 - 60), now: now)
        #expect(removedLine.contains(" · 1 item · "))
        #expect(removedLine.contains("oldest 1 day ·"))
    }

    /// Resume says what the next sync would apply, the way the first run's step does.
    @Test func resumeSaysWhatTheNextSyncWouldDo() {
        var summary = OneWaySyncSummary()
        #expect(OneWaySyncController.resumeSummary(summary, waiting: 0) == "The next sync has nothing to copy.")
        summary.copies = 12
        summary.removals = 1
        let text = OneWaySyncController.resumeSummary(summary, waiting: 1)
        #expect(text.hasPrefix("The next sync copies 12"))
        #expect(text.contains("moves 1 to SyncCloud Removed"))
        #expect(text.hasSuffix("1 thing waits for you."))
    }

    /// A folder row's Stop Syncing names the folder it stops.
    @Test func stopSyncingNamesItsFolder() {
        let row = OneWaySyncNoticeRow(OneWaySyncNotice(id: "ows:folder:Health:renamed", kind: .needsYou, scope: .folder("Health"),
                                                       title: "Health was renamed to Medical in iCloud",
                                                       buttons: [.renameDropboxsToo, .stopSyncing], raisedAt: Date()))
        #expect(row.buttons.map { $0.title(on: row) } == ["Rename Dropbox’s Too", "Stop Syncing Health"])
    }
}
