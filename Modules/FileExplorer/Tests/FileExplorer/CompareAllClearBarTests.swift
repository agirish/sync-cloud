import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Sync
@testable import FileExplorer
import Design

/// Compare's all-clear for any pair but the sync's (VW10b): it names the two sides, as the sync's
/// does ("iCloud and Dropbox match"), and says how old the scan is in the count pill's words.
@MainActor
@Suite struct CompareAllClearBarTests {

    // MARK: The scan's age, in the count pill's words

    /// What the dressing says, without its colours.
    struct Words: Equatable {
        let detail: String?
        let spoken: String?
        let help: String?
        let isStale: Bool
    }

    private static let now = Date()

    private func manager(completed: Date?, readAt: Date? = nil, changedOnDisk: Bool = false,
                         scanShown: Bool = false) -> FileSyncManager {
        let manager = FileSyncManager()
        manager.lastScanDate = completed
        manager.lastScanReadAt = readAt
        manager.rightChangedOnDisk = changedOnDisk
        manager.isScanning = scanShown
        manager.isScanShown = scanShown
        return manager
    }

    /// The count pill's dressing, read through the view as it was before the all-clear shared it.
    private func pill(_ manager: FileSyncManager) -> Words {
        let d = DifferencesView(syncManager: manager, reviewStore: ReviewSessionStore())
            .countPillDressing(at: Self.now)
        return Words(detail: d.detail, spoken: d.spokenDetail, help: d.help, isStale: d.isStale)
    }

    private func stamp(_ date: Date) -> String { ScanFreshness.stamp(scanDate: date, now: Self.now) }

    /// Each state the age can be in, pinned in words.
    @Test func thePillsAgeSaysEachStateInWords() {
        #expect(pill(manager(completed: nil)) == Words(detail: nil, spoken: nil, help: nil, isStale: false),
                "before the first scan there is no age")

        let fresh = Self.now.addingTimeInterval(-125)
        #expect(pill(manager(completed: fresh))
                == Words(detail: "2m ago", spoken: "scanned 2 minutes ago",
                         help: "Last scanned \(stamp(fresh))", isStale: false))

        // A scan from cached walks is as old as the walks it compared, not as the scan.
        let walked = Self.now.addingTimeInterval(-7_300)
        #expect(pill(manager(completed: Self.now.addingTimeInterval(-10), readAt: walked))
                == Words(detail: "2h ago", spoken: "scanned 2 hours ago, may be out of date",
                         help: "This comparison may be out of date — last scanned \(stamp(walked))",
                         isStale: true))

        let changed = Self.now.addingTimeInterval(-65)
        #expect(pill(manager(completed: changed, changedOnDisk: true))
                == Words(detail: "1m ago", spoken: "scanned 1 minute ago, changed on disk since",
                         help: "Files have changed since this comparison — last scanned \(stamp(changed))",
                         isStale: true))

        #expect(pill(manager(completed: fresh, scanShown: true))
                == Words(detail: "scanning…", spoken: "scanning for changes",
                         help: "Scanning for changes…", isStale: false))
    }

    /// A bar says the age away from the count, so it says what the age is of: "scanned 2m ago".
    /// A scan under way is "scanning…" alone.
    @Test func aBarSaysTheAgeAsTheScans() {
        func barAge(_ manager: FileSyncManager) -> String? {
            DifferencesView(syncManager: manager, reviewStore: ReviewSessionStore()).countPillDressing(at: Self.now).barAge
        }
        let fresh = Self.now.addingTimeInterval(-125)
        #expect(barAge(manager(completed: fresh)) == "scanned 2m ago")
        #expect(barAge(manager(completed: fresh, scanShown: true)) == "scanning…")
        #expect(barAge(manager(completed: nil)) == nil)
    }

    // MARK: The head

    /// Two sources are named; one source twice, or one without a name, is "Both folders match".
    @Test func theHeadNamesTheTwoSidesOrSaysBoth() {
        #expect(CompareAllClearBar.head(left: "iCloud", right: "OneDrive (Personal)")
                == "iCloud and OneDrive (Personal) match")
        #expect(CompareAllClearBar.head(left: "Google Drive (Work)", right: "iCloud")
                == "Google Drive (Work) and iCloud match", "the left pane is named first")
        #expect(CompareAllClearBar.head(left: "iCloud", right: "iCloud") == "Both folders match")
        #expect(CompareAllClearBar.head(left: nil, right: "Dropbox") == "Both folders match")
        #expect(CompareAllClearBar.head(left: "iCloud", right: nil) == "Both folders match")
    }

    // MARK: Rendered

    private static let width: CGFloat = 700

    private func render(_ manager: FileSyncManager, left: String? = "iCloud",
                        right: String? = "OneDrive (Personal)") -> NSBitmapImageRep {
        let size = CGSize(width: Self.width, height: 44)
        let subject = CompareAllClearBar(syncManager: manager, leftName: left, rightName: right,
                                         onScanAgain: {})
            .padding(.horizontal, 16)
            .frame(width: size.width, height: size.height, alignment: .leading)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, .light)
        return PixelDiff.render(subject, size: size)!
    }

    /// True when two renders are identical over a horizontal slice, as fractions of the width.
    private func regionMatches(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep,
                               from: Double, to: Double) -> Bool {
        guard a.pixelsWide == b.pixelsWide, a.pixelsHigh == b.pixelsHigh else { return false }
        let x0 = Int(Double(a.pixelsWide) * from), x1 = Int(Double(a.pixelsWide) * to)
        for y in stride(from: 0, to: a.pixelsHigh, by: 2) {
            for x in stride(from: x0, to: x1, by: 2) where a.colorAt(x: x, y: y) != b.colorAt(x: x, y: y) {
                return false
            }
        }
        return true
    }

    /// The head draws the same whatever the scan's age, the age draws beside it and changes once
    /// the scan is stale, and Scan Again holds its place at the end. The head runs to about a
    /// third of the width; the age sits in the next fifth.
    @Test(.machinePinned(.pixelSampling)) func theAgeDrawsBesideTheHeadAndTurnsStale() {
        let fresh = render(manager(completed: Date().addingTimeInterval(-125)))
        let stale = render(manager(completed: Date().addingTimeInterval(-7_300)))
        // The same words, "scanned 2m ago": only staleness can tell these two apart.
        let changed = render(manager(completed: Date().addingTimeInterval(-125), changedOnDisk: true))
        #expect(!regionMatches(fresh, changed, from: 0.30, to: 0.60), "a scan overtaken on disk draws as a fresh one")
        let both = render(manager(completed: Date().addingTimeInterval(-125)), right: "iCloud")
        #expect(!regionMatches(fresh, both, from: 0.03, to: 0.30),
                "the head drew the same for two names as for one source; the slice is blind")
        #expect(regionMatches(fresh, stale, from: 0.0, to: 0.30), "the head moved with the age")
        #expect(!regionMatches(fresh, stale, from: 0.34, to: 0.56), "the age doesn't draw, or didn't change")
        #expect(regionMatches(fresh, stale, from: 0.80, to: 1.0), "Scan Again moved with the age")
    }
}
