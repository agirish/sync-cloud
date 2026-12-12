import Foundation
import Testing
@testable import Sync

/// A folder answer that didn't go through says why on that folder's rows, one line, first, and
/// the line comes off again once an answer for it goes through.
@Suite struct OneWaySyncAnswerFailureRowTests {

    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    static func folderRow(_ folder: String, detail: String? = "iCloud no longer has this folder.",
                          buttons: [OneWaySyncNoticeButton] = [.moveToSyncCloudRemoved, .stopSyncing]) -> OneWaySyncNotice {
        OneWaySyncNotice(id: "ows:folder-gone:\(folder)", kind: .needsYou, scope: .folder(folder), title: "“\(folder)” is gone from iCloud",
                         detail: detail, buttons: buttons, raisedAt: now)
    }

    @Test func theReasonLeadsTheDetailAndReplacesAnEarlierOne() {
        let row = Self.folderRow("Legal")
        let once = OneWaySyncRows.noting(answerFailures: ["Legal": "iCloud’s folder is back"], on: [row])
        #expect(once[0].detail == "Didn’t go through: iCloud’s folder is back\niCloud no longer has this folder.")
        let again = OneWaySyncRows.noting(answerFailures: ["Legal": "Dropbox isn’t running"], on: once)
        #expect(again[0].detail == "Didn’t go through: Dropbox isn’t running\niCloud no longer has this folder.",
                "an earlier reason stayed beside the new one")
        let cleared = OneWaySyncRows.noting(answerFailures: [:], on: again)
        #expect(cleared[0].detail == row.detail, "the line stayed after the answer went through")
    }

    @Test func aRowWithNoDetailGetsTheLineAlone() {
        let noted = OneWaySyncRows.noting(answerFailures: ["Legal": "refused"], on: [Self.folderRow("Legal", detail: nil)])
        #expect(noted[0].detail == "Didn’t go through: refused")
        #expect(OneWaySyncRows.noting(answerFailures: [:], on: noted)[0].detail == nil)
    }

    @Test func otherFoldersAndRowsWithNoButtonAreLeftAlone() {
        let other = Self.folderRow("Taxes")
        let info = Self.folderRow("Legal", buttons: [])
        let whole = OneWaySyncRows.stop(.dropboxNotRunning, at: Self.now)
        let noted = OneWaySyncRows.noting(answerFailures: ["Legal": "refused"], on: [other, info, whole])
        #expect(noted == [other, info, whole])
    }
}
