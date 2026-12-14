import Testing
import Foundation
import UserNotifications
@testable import SyncCloud
import Sync

/// One-way sync's notifications: their own opt-in, off until setup turns it on; shown even with
/// the app in front, unlike General's; one identifier per row, so a reminder replaces the row's
/// earlier one; and the row named, so a click opens Now on it.
@MainActor
@Suite struct OneWaySyncNotifierTests {
    static let delivery = OneWaySyncNoticeDelivery(
        kind: .first, rowID: "limit:Legal", title: "Legal: 31 removals wait for you", body: "Everything else keeps syncing.")

    @Test func offUntilSetupTurnsItOn() {
        let test = TestDefaults()
        var posted: [UNNotificationRequest] = []
        OneWaySyncNotifier.post(Self.delivery, defaults: test.defaults, post: { posted.append($0) })
        #expect(posted.isEmpty)
        // General's switch is not this one.
        test.defaults.set(true, forKey: "notifyOnBackgroundCompletion")
        OneWaySyncNotifier.post(Self.delivery, defaults: test.defaults, post: { posted.append($0) })
        #expect(posted.isEmpty)

        test.defaults.set(true, forKey: OneWaySyncNoticeBoard.notifyKey)
        OneWaySyncNotifier.post(Self.delivery, defaults: test.defaults, post: { posted.append($0) })
        #expect(posted.count == 1)
    }

    @Test func theRequestNamesItsRowAndAReminderReplacesTheFirst() {
        let first = OneWaySyncNotifier.request(for: Self.delivery)
        #expect(first.content.title == "Legal: 31 removals wait for you")
        #expect(first.content.body == "Everything else keeps syncing.")
        #expect(first.content.userInfo[OneWaySyncNotifier.noticeKey] as? String == "limit:Legal")
        #expect(first.trigger == nil)
        var reminder = Self.delivery
        reminder.kind = .reminder
        #expect(OneWaySyncNotifier.request(for: reminder).identifier == first.identifier)
        var other = Self.delivery
        other.rowID = "limit:Finance"
        #expect(OneWaySyncNotifier.request(for: other).identifier != first.identifier)
    }

    /// With SyncCloud in front, one-way sync's notifications show and General's do not.
    @Test func onlyOneWaySyncShowsWithTheAppInFront() {
        let request = OneWaySyncNotifier.request(for: Self.delivery)
        #expect(OperationNotificationClicks.presentation(for: request.content.userInfo) == [.banner, .list, .sound])
        #expect(OperationNotificationClicks.presentation(for: [OperationNotifier.activityMessageKey: UUID().uuidString]) == [])
    }

    /// The delegate the app installs is the one that answers `willPresent`: without it, macOS
    /// shows nothing for the app in front.
    @Test func theInstalledDelegateAnswersWillPresent() {
        let delegate: UNUserNotificationCenterDelegate = OperationNotificationClicks.shared
        #expect(delegate.responds(to: #selector(UNUserNotificationCenterDelegate.userNotificationCenter(_:willPresent:withCompletionHandler:))))
    }

    /// Setup's check, left in the background, is ready: told only with SyncCloud behind other
    /// apps and setup's notifications on; never shown over the app in front.
    @Test func setupReadyIsToldOnlyFromTheBackground() {
        var posted: [UNNotificationRequest] = []
        OneWaySyncNotifier.postSetupReady("1 to copy", notify: true, appIsActive: true, post: { posted.append($0) })
        OneWaySyncNotifier.postSetupReady("1 to copy", notify: false, appIsActive: false, post: { posted.append($0) })
        #expect(posted.isEmpty)
        OneWaySyncNotifier.postSetupReady("1 to copy", notify: true, appIsActive: false, post: { posted.append($0) })
        #expect(posted.count == 1)
        let request = posted[0]
        #expect(request.content.title == "One-Way Sync is ready to review")
        #expect(request.content.body == "1 to copy. Nothing syncs until you start it.")
        #expect(request.content.userInfo[OneWaySyncNotifier.setupReadyKey] as? Bool == true)
        #expect(OperationNotificationClicks.presentation(for: request.content.userInfo) == [])
    }
}
