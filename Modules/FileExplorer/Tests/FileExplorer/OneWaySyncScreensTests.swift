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

    // MARK: Compare's bar over the sync's two sides

    /// VW14b: the bar's verdict follows the sync as the controller sees it: up to date, then a
    /// running sync, then what needs you, in that row's own words.
    @Test func theBarSaysHowTheSyncStands() throws {
        let scratch = try Scratch()
        let (controller, center) = scratch.controller(state: OneWaySyncSavedState(lastSyncAt: 1_789_990_000))
        let now = Date()
        let counts: [OneWaySyncDifferenceGroup: Int] = [.onlyInDropbox: 2]
        let synced = try #require(controller.compareVerdict(counts: counts, total: 2, comparedAt: now, now: now))
        #expect(synced.head == "Dropbox is up to date", "\(synced.head)")
        #expect(synced.detail?.hasPrefix("synced ") == true)
        controller.activity = "Syncing 12"
        #expect(controller.compareVerdict(counts: counts, total: 2, comparedAt: now, now: now)?.mark == .spinner)
        Self.waiting(center)
        let waiting = try #require(controller.compareVerdict(counts: counts, total: 2, comparedAt: now, now: now))
        #expect(waiting.head == "Will.pdf was edited in Dropbox")
        #expect(waiting.action == .review && waiting.mark == .hold)
    }

    /// No pane line for the sync is left anywhere (VW13): the bar is the one place it shows.
    @Test func thePanesCarryNoSyncLine() throws {
        let source = try SourceText.fileExplorer("OneWaySyncViews.swift")
        #expect(!source.contains("struct OneWaySyncRoleLine"))
        #expect(!source.contains("Changes made here"))
        #expect(!source.contains("Kept as a copy"))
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

    /// What a sync took out of Dropbox, and what didn't make it, each have their own count.
    @Test func historyNamesRemovalsAndWhatDidntGoThrough() {
        func headline(_ steps: [(OneWaySyncAction, OneWaySyncHistoryStep.Status)], finished: Bool = true) -> String {
            OneWaySyncHistoryEntryRow.headline(OneWaySyncHistoryEntry(
                firstRun: UUID(), startedAt: 1_790_000_000, steps: steps.map { OneWaySyncHistoryStep(step: OneWaySyncStep(action: $0.0), status: $0.1) },
                held: [], finishedAt: finished ? 1_790_000_100 : nil))
        }
        let copy = OneWaySyncAction.copy(from: "F/a", to: "F/a", needsDownload: false)
        let remove = OneWaySyncAction.moveToRemoved(dropboxPath: "F/b", cause: .deletedInICloud)
        #expect(headline(Array(repeating: (remove, .confirmed), count: 2_057)) == "Removed \(2_057.formatted())")
        #expect(headline([(copy, .confirmed), (remove, .confirmed)]) == "Synced 1 · Removed 1")
        #expect(headline([(copy, .failed("no")), (copy, .skipped("changed"))]) == "2 didn’t go through")
        #expect(headline([(copy, .confirmed), (copy, .applied)]) == "Synced 1 · 1 still uploading when it ended")
        #expect(headline([]) == "Synced 0")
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
        #expect(outcome(.copy(from: "F/a", to: "F/a", needsDownload: false), .applied) == "Still uploading when the sync ended")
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
        #expect(OneWaySyncController.resumeSummary(summary, waiting: 0, deletionsLater: 1)
                == "The next sync has nothing to copy. 1 file gone from iCloud is removed later, once it has been gone 30 minutes.")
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
