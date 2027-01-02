import Foundation
import Testing
@testable import Sync
@testable import FileExplorer

/// What is said of files gone from iCloud: why their Dropbox copies can't be deleted by hand, the
/// sync's state while they wait, what *Review…* lists, and the sync's row under Running.
@MainActor
@Suite struct OneWaySyncDeletionWordsTests {
    typealias Scratch = OneWaySyncControllerTests.Scratch
    static let seen: Int64 = 1_790_000_000
    static let due = Date(timeIntervalSince1970: TimeInterval(seen + 1_800))

    /// The scratch record with Will.pdf gone from iCloud since `seen`, and Deed.pdf as `deedGone` says.
    private func controller(_ scratch: Scratch, state: OneWaySyncSavedState = OneWaySyncSavedState(),
                            deedGone: Bool = true) -> (OneWaySyncController, ActivityCenter) {
        let (controller, center) = scratch.controller(state: state)
        var record = scratch.record
        record.files.append(OneWaySyncFileRecord(key: 3, iCloudPath: "Legal/Old/Deed.pdf", dropboxPath: "Legal/Old/Deed.pdf",
                                                 iCloudID: 11, dropboxID: 21, size: 3, modified: 0))
        record.nextKey = 4
        record.files[0].iCloudGoneSince = Self.seen
        if deedGone { record.files[1].iCloudGoneSince = Self.seen - 60 }
        controller.adopt(record, state: state)
        return (controller, center)
    }

    private func refusal(_ controller: OneWaySyncController, _ scratch: Scratch, _ paths: [String], at now: Date = due) -> String? {
        controller.refusal(forChanging: paths.map { scratch.dropbox.appendingPathComponent($0).path }, now: now)
    }

    @Test func aCopyGoneFromICloudSaysWhatRemovesIt() throws {
        let scratch = try Scratch()
        let (controller, _) = controller(scratch)
        let early = Self.due.addingTimeInterval(-1)
        #expect(refusal(controller, scratch, ["Legal/Will.pdf"]) == "“Will.pdf” is already gone from iCloud. Sync Now removes it here.")
        #expect(refusal(controller, scratch, ["Legal/Will.pdf"], at: early)
                == "“Will.pdf” is already gone from iCloud. Sync Now after \(OneWaySyncLadder.clock(Self.due, now: early)) removes it here.")
        #expect(refusal(controller, scratch, ["Legal/Old"])?.hasPrefix("“Old” is already gone") == true, "a folder whose every file is gone")
        #expect(refusal(controller, scratch, ["Legal/Will.pdf", "Legal/Old/Deed.pdf"])
                == "“Will.pdf” and 1 more are already gone from iCloud. Sync Now removes them here.")
    }

    /// Anything in the selection still in iCloud is changed there, and that is what is said.
    @Test func aSelectionStillPartlyInICloudIsChangedThere() throws {
        let scratch = try Scratch()
        let deed = scratch.iCloud.appendingPathComponent("Legal/Old/Deed.pdf")
        try FileManager.default.createDirectory(at: deed.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("abc".utf8).write(to: deed)
        let (controller, _) = controller(scratch, deedGone: false)
        #expect(refusal(controller, scratch, ["Legal/Will.pdf", "Legal/Old/Deed.pdf"])?.contains("change it in iCloud") == true)
        #expect(refusal(controller, scratch, ["Legal"])?.contains("change it in iCloud") == true)
    }

    /// Gone since the last sync, which hasn't seen it: nothing is there to change in iCloud.
    @Test func aCopyNoSyncHasSeenGoneIsNotSentToICloud() throws {
        let scratch = try Scratch()
        let (controller, _) = controller(scratch, deedGone: false)
        let words = try #require(refusal(controller, scratch, ["Legal/Old/Deed.pdf"]))
        #expect(words.contains("isn’t where it was in iCloud") && !words.contains("Show in iCloud"))
    }

    /// A folder shared with you that is gone has a row by its own path: it answers for what was in
    /// it, and for a selection holding it, and for nothing beside it.
    @Test func aGoneShareIsReviewedAndNothingBesideItIs() throws {
        let scratch = try Scratch()
        let (controller, center) = controller(scratch)
        center.raiseOneWaySync([OneWaySyncNotice(id: "ows:folder:Legal/Old:share-gone", kind: .needsYou, scope: .folder("Legal/Old"),
                                                 title: "Old is gone from iCloud", buttons: [.review], raisedAt: Date())])
        let review = "choose Review… to remove it here."
        #expect(refusal(controller, scratch, ["Legal/Old/Deed.pdf"])?.hasSuffix(review) == true)
        #expect(refusal(controller, scratch, ["Legal/Old"])?.hasSuffix(review) == true)
        #expect(refusal(controller, scratch, ["Legal/Will.pdf"]) == "“Will.pdf” is already gone from iCloud. Sync Now removes it here.")
    }

    /// While paused, or while a row asks about it, Sync Now wouldn't remove it.
    @Test func whatStopsTheSyncFromRemovingItIsSaid() throws {
        let scratch = try Scratch()
        var paused = OneWaySyncSavedState()
        paused.pausedSince = 1
        let (stopped, _) = controller(scratch, state: paused)
        #expect(refusal(stopped, scratch, ["Legal/Will.pdf"])?.hasSuffix("Resume one-way sync to remove it here.") == true)

        func row(_ id: String, _ scope: OneWaySyncNotice.Scope, _ buttons: [OneWaySyncNoticeButton]) -> OneWaySyncNotice {
            OneWaySyncNotice(id: "ows:" + id, kind: .needsYou, scope: scope, title: id, buttons: buttons, raisedAt: Date())
        }
        let unread = "once it can read every folder: One-Way Sync names the one it can’t."
        let review = "choose Review… to remove it here.", asks = "it asks what to do with it."
        for (notice, ending) in [
            (row("stop:limit", .wholeSync, [.review]), review),
            (row("folder:Legal:limit", .folder("Legal"), [.review]), review),
            (row("folder:Legal:listing", .folder("Legal"), [.downloadFolderList]), unread),
            (row("folder:Other:listing", .folder("Other"), [.retry]), unread),
            (row("folder:Other:limit", .folder("Other"), [.review]), "Sync Now removes it here."),
            (row("file:Legal/Will.pdf", .file(folder: "Legal", path: "Legal/Will.pdf"), [.chooseAVersion]), asks),
            (row("file:Legal/Else.pdf", .file(folder: "Legal", path: "Legal/Else.pdf"), [.chooseAVersion]), "Sync Now removes it here."),
        ] {
            let (controller, center) = controller(scratch)
            center.raiseOneWaySync([notice])
            if ending == review {
                #expect(refusal(controller, scratch, ["Legal/Will.pdf"], at: Self.due.addingTimeInterval(-1))?.contains("Sync Now after") == true,
                        "Review doesn't list it before its 30 minutes")
            }
            let words = refusal(controller, scratch, ["Legal/Will.pdf"])
            #expect(words?.hasSuffix(ending) == true, "\(notice.id): \(words ?? "nil")")
        }
    }

    // MARK: The state

    @Test func theSyncSaysDeletionsWaitAndFromWhen() {
        let ladder = OneWaySyncLadder.deletions(1_200, after: Self.due)
        let early = Self.due.addingTimeInterval(-60)
        #expect(ladder.title(now: early) == "\(1_200.formatted()) deletions can sync after \(OneWaySyncLadder.clock(Self.due, now: early))")
        #expect(ladder.title(now: Self.due) == "\(1_200.formatted()) deletions to sync")
        #expect(OneWaySyncLadder.deletions(1, after: Self.due).title(now: Self.due) == "1 deletion to sync")
        #expect(!OneWaySyncOverviewSheet.changesWait(ladder, now: early) && OneWaySyncOverviewSheet.changesWait(ladder, now: Self.due))
        #expect(OneWaySyncOverviewSheet.howSyncsRun(ladder, paused: false, now: early).contains("30 minutes"))
        #expect(ladder.changeCount == 1_200)
    }

    @Test func deletionsTheRecordHoldsAreTheState() throws {
        let scratch = try Scratch()
        var state = OneWaySyncSavedState()
        state.lastSyncAt = Self.seen
        let (controller, _) = controller(scratch, state: state)
        #expect(controller.ladder == .deletions(2, after: Self.due))
        controller.adopt(scratch.record, state: state)
        #expect(controller.ladder == .upToDate(asOf: Date(timeIntervalSince1970: TimeInterval(Self.seen)), skipped: 0))
    }

    /// What is due now leads; what was deleted since doesn't put it off, and is said once alone.
    @Test func whatIsDueLeadsTheState() throws {
        let scratch = try Scratch()
        var state = OneWaySyncSavedState()
        state.lastSyncAt = Self.seen
        let (controller, _) = controller(scratch, state: state)
        var record = try #require(controller.record)
        let recent = Int64(Date().timeIntervalSince1970) - 60
        record.files[1].iCloudGoneSince = recent
        controller.adopt(record, state: state)
        #expect(controller.ladder == .deletions(1, after: Self.due))
        record.files[0].iCloudGoneSince = nil
        controller.adopt(record, state: state)
        #expect(controller.ladder == .deletions(1, after: Date(timeIntervalSince1970: TimeInterval(recent + 1_800))))
    }

    /// Put back in iCloud since a sync saw it gone, or a folder only emptied: there to change.
    @Test func whatIsBackInICloudIsChangedThere() throws {
        let scratch = try Scratch()
        let (controller, _) = controller(scratch)
        try FileManager.default.createDirectory(at: scratch.iCloud.appendingPathComponent("Legal"), withIntermediateDirectories: true)
        try Data("abc".utf8).write(to: scratch.iCloud.appendingPathComponent("Legal/Will.pdf"))
        #expect(refusal(controller, scratch, ["Legal/Will.pdf"])?.contains("change it in iCloud") == true)
        #expect(refusal(controller, scratch, ["Legal"])?.contains("change it in iCloud") == true)
        #expect(refusal(controller, scratch, ["Legal/Old/Deed.pdf"])?.contains("already gone") == true)
    }

    /// Put back in iCloud, it no longer waits, though only the next sync changes the record.
    @Test func aFilePutBackIsNoLongerADeletionToSync() async throws {
        let scratch = try Scratch()
        for path in ["Legal/Will.pdf", "Legal/Old/Deed.pdf"] {
            let copy = scratch.dropbox.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("abc".utf8).write(to: copy)
        }
        var state = OneWaySyncSavedState()
        state.lastSyncAt = Self.seen
        let (controller, _) = controller(scratch, state: state)
        await controller.deletionsCheck?.value
        #expect(controller.ladder?.changeCount == 2)
        try Data("abc".utf8).write(to: scratch.iCloud.appendingPathComponent("Legal/Will.pdf"))
        controller.checkDeletionsWaiting()
        await controller.deletionsCheck?.value
        #expect(controller.ladder?.changeCount == 1)
    }

    // MARK: Under Running

    @Test func aRunningSyncIsListedWithItsCountAndStop() {
        var stopped = false
        let row = OneWaySyncController.listedRun(progress: .syncing(done: 12, of: 40), activity: "Syncing 28") { stopped = true }
        #expect(row.run.title == "One-way sync: syncing 12 of 40 changes")
        #expect(row.run.completed == 12 && row.run.total == 40)
        row.onCancel?()
        #expect(stopped)
        #expect(OneWaySyncController.listedRun(progress: nil, activity: "Waiting for Dropbox to upload") {}.run.title
                == "One-way sync: waiting for Dropbox to upload")
    }

    // MARK: Review

    private func item(_ key: UInt64, _ path: String, _ kind: OneWaySyncPendingRemoval.Kind = .deleted) -> OneWaySyncPendingRemoval {
        OneWaySyncPendingRemoval(record: key, iCloudPath: path, kind: kind)
    }

    /// A list as the sheet has it once a look is in.
    private func list(_ items: [OneWaySyncPendingRemoval]) -> OneWaySyncReviewList {
        var list = OneWaySyncReviewList(look: nil, record: OneWaySyncControllerTests.Scratch.emptyRecord, folder: nil, now: Date())
        list.refresh(with: items)
        return list
    }

    @Test func reviewGroupsByFolderAndCountsOnlyWhatIsTicked() {
        var list = list([item(1, "Jobs/Acme/People/2024/a.pdf"), item(2, "Jobs/Acme/People/b.pdf"), item(3, "Jobs/c.pdf"), item(4, "loose.pdf")])
        #expect(list.groups.map(\.folder) == ["", "Jobs", "Jobs/Acme/People"])
        let people = list.groups[2]
        #expect(people.name == "People" && people.above == "Jobs › Acme")
        #expect(people.items.map(people.shown) == ["2024/a.pdf", "b.pdf"])
        #expect(list.title(folder: nil) == "Remove 4 files from Dropbox?")
        #expect(list.button == "Remove 4" && list.keptLine == nil)
        list.tick([people.items[0]], false)
        #expect(!list.allTicked(people) && list.anyTicked(people))
        #expect(list.button == "Remove 3" && list.keptLine == "1 file unticked: stays in Dropbox.")
        #expect(list.kept.map(\.record) == [1])
        list.tick(people.items, false)
        #expect(!list.anyTicked(people))
        list.tick(people.items, true)
        #expect(list.ticked.count == 4)
    }

    @Test func reviewSaysWhatItWouldDo() {
        let replaced = list([item(1, "Legal/a", .replaced)])
        #expect(replaced.title(folder: "Legal") == "Legal: replace 1 file in Dropbox?" && replaced.button == "Replace 1")
        #expect(replaced.why == "Edited in iCloud. Dropbox’s copies go to SyncCloud Removed.")
        let both = list([item(1, "Legal/a", .replaced), item(2, "Legal/b")])
        #expect(both.title(folder: nil) == "Remove or replace 2 files in Dropbox?" && both.button == "Apply 2")
        #expect(list([item(1, "Legal/a")]).why.hasPrefix("Gone from iCloud. "))
        #expect(list([item(1, "Legal/a", .movedOut(to: "Other/a"))]).why.hasPrefix("Gone from the synced folders in iCloud. "))
        #expect(list([]).title(folder: "Legal") == "Legal: Review")
    }

    /// The check behind the list adds what it finds and says so, before anything can be answered:
    /// what the answer starts would remove it too. What he unticked stays unticked.
    @Test func theCheckAddsWhatItFindsAndKeepsTheTicks() {
        var list = list([item(1, "Legal/a"), item(2, "Legal/b")])
        #expect(list.foundLine == nil)
        list.tick([item(1, "Legal/a")], false)
        list.refresh(with: [item(1, "Legal/a"), item(3, "Legal/new")])
        #expect(list.items.map(\.record) == [1, 3])
        #expect(list.kept.map(\.record) == [1])
        #expect(list.foundLine == "1 more found while checking.")
    }

    /// No longer over the limit when the check ran, they would go at the next sync without asking:
    /// they stay listed, so an untick still keeps its file.
    @Test func whatWouldGoUnaskedStaysListed() {
        var list = list([item(1, "Legal/a"), item(2, "Legal/b"), item(3, "Legal/back")])
        list.tick([item(1, "Legal/a")], false)
        list.refresh(with: [], going: [1, 2, 99])
        #expect(list.items.map(\.record) == [1, 2])
        #expect(list.kept.map(\.record) == [1] && list.button == "Remove 1")
    }

    /// A folder that couldn't be read holds back what is gone from iCloud, which leaves the list;
    /// a file edited there can still be answered, against the new look.
    @Test func anUnreadFolderLeavesEditedFilesToAnswer() throws {
        let scratch = try Scratch()
        let (controller, _) = controller(scratch)
        let model = OneWaySyncReviewSheet.Model(controller: controller, folder: nil)
        #expect(model.list.isProvisional && model.look == nil)
        let side = OneWaySyncSideListing(listing: OneWaySyncListing(items: [], incompleteFolders: ["Legal"]))
        let pass = OneWaySyncPass(record: try #require(controller.record), iCloud: side.listing, dropbox: side.listing, now: Self.due)
        let look = OneWaySyncLook(pass: pass, plan: OneWaySyncPlanner.plan(pass), iCloud: side, dropbox: side, contentsLeftUnread: [])
        #expect(OneWaySyncAnswers.pendingRemovals(in: look, folder: nil).isEmpty, "nothing gone is offered")
        model.take(look, pending: [item(2, "Legal/a", .replaced)])
        #expect(model.isUnreadable && !model.list.isProvisional && model.look != nil)
        #expect(model.list.button == "Replace 1")
    }

    /// After a relaunch there is no look: the list opens at once on what the record knows, marked
    /// as not yet checked, and the look then replaces it whole.
    @Test func withNoLookTheListOpensOnTheRecord() throws {
        let scratch = try Scratch()
        let (controller, _) = controller(scratch)
        var list = OneWaySyncReviewList(look: nil, record: controller.record, folder: nil, now: Self.due)
        #expect(list.isProvisional)
        #expect(list.items.map(\.iCloudPath) == ["Legal/Old/Deed.pdf", "Legal/Will.pdf"])
        list.refresh(with: [item(9, "Legal/Other.pdf", .replaced)])
        #expect(!list.isProvisional && list.items.map(\.record) == [9])
    }
}
