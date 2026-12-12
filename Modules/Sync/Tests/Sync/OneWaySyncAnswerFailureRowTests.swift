import Foundation
import Testing
@testable import Sync

/// A folder answer that didn't go through says why on that folder's rows that offer the button
/// answered, one line, first, and the line comes off again once an answer for it goes through or
/// no row offers that answer any more.
@Suite struct OneWaySyncAnswerFailureRowTests {

    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    static func folderRow(_ folder: String, detail: String? = "iCloud no longer has this folder.",
                          buttons: [OneWaySyncNoticeButton] = [.moveToSyncCloudRemoved, .stopSyncing]) -> OneWaySyncNotice {
        OneWaySyncNotice(id: "ows:folder-gone:\(folder)", kind: .needsYou, scope: .folder(folder), title: "“\(folder)” is gone from iCloud",
                         detail: detail, buttons: buttons, raisedAt: now)
    }

    @Test func theReasonLeadsTheDetailAndReplacesAnEarlierOne() {
        let row = Self.folderRow("Legal")
        let once = OneWaySyncRows.noting(answerFailures: ["Legal": .init(.moveToSyncCloudRemoved, "iCloud’s folder is back")], on: [row])
        #expect(once[0].detail == "Didn’t go through: iCloud’s folder is back\niCloud no longer has this folder.")
        let again = OneWaySyncRows.noting(answerFailures: ["Legal": .init(.moveToSyncCloudRemoved, "Dropbox isn’t running")], on: once)
        #expect(again[0].detail == "Didn’t go through: Dropbox isn’t running\niCloud no longer has this folder.",
                "an earlier reason stayed beside the new one")
        let cleared = OneWaySyncRows.noting(answerFailures: [:], on: again)
        #expect(cleared[0].detail == row.detail, "the line stayed after the answer went through")
    }

    @Test func aRowWithNoDetailGetsTheLineAlone() {
        let noted = OneWaySyncRows.noting(answerFailures: ["Legal": .init(.moveToSyncCloudRemoved, "refused")], on: [Self.folderRow("Legal", detail: nil)])
        #expect(noted[0].detail == "Didn’t go through: refused")
        #expect(OneWaySyncRows.noting(answerFailures: [:], on: noted)[0].detail == nil)
    }

    @Test func otherFoldersAndRowsWithNoButtonAreLeftAlone() {
        let other = Self.folderRow("Taxes")
        let info = Self.folderRow("Legal", buttons: [])
        let whole = OneWaySyncRows.stop(.dropboxNotRunning, at: Self.now)
        let noted = OneWaySyncRows.noting(answerFailures: ["Legal": .init(.moveToSyncCloudRemoved, "refused")], on: [other, info, whole])
        #expect(noted == [other, info, whole])
    }

    /// A notice raised since for the folder asks something else (a rename, say, after Move to
    /// SyncCloud Removed was refused because the folder came back under another name): the line
    /// about the button it doesn't have stays off it.
    @Test func onlyARowOfferingTheFailedButtonCarriesTheLine() {
        let renamed = OneWaySyncNotice(id: "ows:folder:Legal:renamed", kind: .needsYou, scope: .folder("Legal"),
                                       title: "“Legal” was renamed to “Legal 2” in iCloud", detail: "Rename it in Dropbox too?",
                                       buttons: [.renameDropboxsToo, .stopSyncing], raisedAt: Self.now)
        let failures: [String: OneWaySyncRows.AnswerFailure] = ["Legal": .init(.moveToSyncCloudRemoved, "Legal isn’t gone from iCloud now")]
        #expect(OneWaySyncRows.noting(answerFailures: failures, on: [renamed]) == [renamed])
        #expect(OneWaySyncRows.keptAnswerFailures(failures, rows: [renamed]).isEmpty,
                "kept for a folder no row of which offers that answer")
        #expect(OneWaySyncRows.keptAnswerFailures(failures, rows: [Self.folderRow("Legal")]) == failures)
        #expect(OneWaySyncRows.keptAnswerFailures(failures, rows: [Self.folderRow("Taxes")]).isEmpty)
    }

    /// Refused because a pass was running: said while it runs, over when it ends.
    @Test func aRefusalWhileAPassRanEndsWithThePass() {
        let busy: [String: OneWaySyncRows.AnswerFailure] = ["Legal": .init(.moveToSyncCloudRemoved, OneWaySyncRows.busyAnswerRefusal)]
        let row = Self.folderRow("Legal")
        #expect(OneWaySyncRows.noting(answerFailures: busy, on: [row])[0].detail?.hasPrefix(OneWaySyncRows.answerFailurePrefix) == true)
        #expect(OneWaySyncRows.keptAnswerFailures(busy, rows: [row]).isEmpty)
    }

    /// A new folder's row stays up across passes without being raised again. A busy refusal said
    /// on it is over with the pass all the same, and the row says so; a failure still standing
    /// stays on it.
    @Test func aRowThePassLeftUpLosesALineThatEnded() {
        let newFolder = OneWaySyncNotice(id: "ows:info:new-folder:Legal", kind: .information, scope: .folder("Legal"),
                                         title: "“Legal” is new in iCloud", detail: "Sync it too?",
                                         buttons: [.createInDropboxAndSync], raisedAt: Self.now)
        let busy: [String: OneWaySyncRows.AnswerFailure] = ["Legal": .init(.createInDropboxAndSync, OneWaySyncRows.busyAnswerRefusal)]
        let said = OneWaySyncRows.noting(answerFailures: busy, on: [newFolder])[0]
        let after = OneWaySyncRows.afterPass(busy, raised: [Self.folderRow("Taxes")], leftUp: [said])
        #expect(after.failures.isEmpty)
        #expect(after.rows.first { $0.id == newFolder.id }?.detail == "Sync it too?",
                "the busy refusal stayed on the row the pass left up")

        let standing: [String: OneWaySyncRows.AnswerFailure] = ["Legal": .init(.createInDropboxAndSync, "Dropbox isn’t running")]
        let kept = OneWaySyncRows.afterPass(standing, raised: [], leftUp: [newFolder])
        #expect(kept.failures == standing)
        #expect(kept.rows.first?.detail == "Didn’t go through: Dropbox isn’t running\nSync it too?")
    }
}
