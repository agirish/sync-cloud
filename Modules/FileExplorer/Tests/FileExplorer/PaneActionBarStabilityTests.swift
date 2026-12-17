import AppKit
import SwiftUI
import Testing
import Design
@testable import FileExplorer

/// The action bar's summary changes on every click, so its width is reserved (a hidden twin) to keep
/// the buttons after it from moving under the cursor. Asserted on rendered pixels, since only a real
/// render shows the twin and the visible text agree.
@MainActor
@Suite(.serialized) struct PaneActionBarStabilityTests {

    private static let width: CGFloat = 900
    private static let height: CGFloat = 60

    private func bar(summary: String, showsCompare: Bool = true,
                     synced: PaneActionBar.SyncedFromICloud? = nil,
                     moveTitle: String = "Move to OneDrive") -> some View {
        PaneActionBar(
            summaryText: summary,
            showsCompare: showsCompare,
            copyTitle: "Copy to OneDrive",
            moveTitle: moveTitle,
            copySymbol: TransferGlyph.copy,
            moveSymbol: TransferGlyph.move(toRight: true),
            syncedFromICloud: synced,
            onCompare: {}, onCopy: {}, onMove: {}, onDelete: {}, onClear: {}
        )
        // `.content`, not the bar itself: the glass capsule renders empty offscreen and takes its
        // content with it, so a snapshot of the whole bar shows only the stroke.
        .content
        .frame(width: Self.width)
        .padding(8)
    }

    /// Renders offscreen through a real `NSHostingView`, the way the app resolves dynamic colours
    /// and SF Symbols.
    private func render(_ view: some View) -> NSBitmapImageRep {
        let size = CGSize(width: Self.width + 16, height: Self.height)
        let subject = view
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, .light)
        // A blank rep would make every comparison match (`testTheComparisonCanActuallyFail`).
        return PixelDiff.render(subject, size: size)!
    }

    /// True when two renders are identical over a horizontal slice, given as fractions of the width.
    private func regionMatches(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep,
                               from: Double, to: Double) -> Bool {
        guard a.pixelsWide == b.pixelsWide, a.pixelsHigh == b.pixelsHigh else { return false }
        let x0 = Int(Double(a.pixelsWide) * from), x1 = Int(Double(a.pixelsWide) * to)
        for y in stride(from: 0, to: a.pixelsHigh, by: 2) {
            for x in stride(from: x0, to: x1, by: 2) {
                if a.colorAt(x: x, y: y) != b.colorAt(x: x, y: y) { return false }
            }
        }
        return true
    }

    /// The widest summary swing the bar can realistically show must leave every button where it
    /// was. The compared slice starts past the reserved summary zone, so the differing text can't
    /// mask a difference or manufacture one.
    @Test(.machinePinned(.pixelSampling)) func testButtonsHoldStillAcrossTheFullSummarySwing() {
        let summaries = [
            "1 selected",                 // no size at all — the shortest the bar ever shows
            "1 selected · 10.7 MB",       // a typical size
            "1 selected · 972.2 MB",      // the swing that would move Compare ~18pt
            "128 selected · 1.2 GB",      // three-digit count
            "3 selected · 999 bytes"      // the widest unit word
        ]
        let baseline = render(bar(summary: summaries[0]))
        for summary in summaries.dropFirst() {
            #expect(regionMatches(baseline, render(bar(summary: summary)), from: 0.35, to: 1.0),
                    "buttons moved for summary: \(summary)")
        }
    }

    /// Guards the guard: if the compared slice were blank or the renders degenerate, the test above
    /// would pass no matter what. Two genuinely different bars must not match over the same slice.
    @Test(.machinePinned(.pixelSampling)) func testTheComparisonCanActuallyFail() {
        let withCompare = render(bar(summary: "1 selected · 10.7 MB", showsCompare: true))
        let without = render(bar(summary: "1 selected · 10.7 MB", showsCompare: false))
        #expect(regionMatches(withCompare, without, from: 0.35, to: 1.0) == false,
                "the slice must be sensitive to a real layout change, or the stability test is vacuous")
    }

    /// The reserved zone must be wide enough that ordinary summaries aren't truncated: a reference
    /// string too narrow would stabilise the layout by clipping every label.
    @Test func testReferenceStringIsWiderThanRealisticSummaries() {
        let reference = PaneActionBar.summaryWidthReference
        let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        let width = { (s: String) in (s as NSString).size(withAttributes: [.font: font]).width }

        for summary in ["1 selected", "1 selected · 972.2 MB", "128 selected · 1.2 GB", "3 selected · 999 bytes"] {
            #expect(width(summary) <= width(reference), "\(summary) would truncate")
        }
        // A synced selection's summary has a reference of its own, up to the most the host checks.
        let synced = PaneActionBar.syncedSummaryWidthReference
        for summary in ["1 selected · synced from iCloud", "200 selected · synced from iCloud"] {
            #expect(width(summary) <= width(synced), "\(summary) would truncate")
        }
    }

    /// True when every sampled pixel of a horizontal slice is the same colour: nothing drawn there.
    private func regionIsBlank(_ rep: NSBitmapImageRep, from: Double, to: Double) -> Bool {
        let x0 = Int(Double(rep.pixelsWide) * from), x1 = Int(Double(rep.pixelsWide) * to)
        let blank = rep.colorAt(x: x0, y: 0)
        for y in stride(from: 0, to: rep.pixelsHigh, by: 2) {
            for x in stride(from: x0, to: x1, by: 2) where rep.colorAt(x: x, y: y) != blank { return false }
        }
        return true
    }

    /// VW16: a copy one-way sync keeps of iCloud loses Move and Delete, which would be refused,
    /// and gains Show in iCloud for one item. Rendered, since the buttons are the claim. Delete
    /// stands just before ✕ at the trailing edge, so that stretch is empty once it goes, and is
    /// not in the full bar (the guard on the guard). Move is seen by its title: two bars that
    /// differ only there render alike once Move is gone, and apart while it shows. Show in iCloud
    /// draws something of its own.
    @Test(.machinePinned(.pixelSampling)) func aSyncedSelectionTradesMoveAndDeleteForShowInICloud() {
        let full = render(bar(summary: "1 selected", showsCompare: false))
        let synced = render(bar(summary: "1 selected", showsCompare: false,
                                synced: PaneActionBar.SyncedFromICloud(onShowInICloud: nil)))
        let showing = render(bar(summary: "1 selected", showsCompare: false,
                                 synced: PaneActionBar.SyncedFromICloud(onShowInICloud: {})))
        #expect(!regionIsBlank(full, from: 0.6, to: 0.95), "the full bar draws no Delete there; the check is vacuous")
        #expect(regionIsBlank(synced, from: 0.6, to: 0.95), "Delete still draws")
        #expect(regionIsBlank(showing, from: 0.6, to: 0.95), "Move or Delete came back with Show in iCloud")
        #expect(!regionMatches(synced, showing, from: 0.2, to: 0.6), "Show in iCloud draws nothing")

        let renamed = "Move Somewhere Else Entirely"
        #expect(!regionMatches(full, render(bar(summary: "1 selected", showsCompare: false, moveTitle: renamed)),
                               from: 0, to: 1), "Move's title draws nothing in the full bar; the check is vacuous")
        for show in [nil, {}] as [(() -> Void)?] {
            let a = render(bar(summary: "1 selected", showsCompare: false,
                               synced: PaneActionBar.SyncedFromICloud(onShowInICloud: show)))
            let b = render(bar(summary: "1 selected", showsCompare: false,
                               synced: PaneActionBar.SyncedFromICloud(onShowInICloud: show), moveTitle: renamed))
            #expect(regionMatches(a, b, from: 0, to: 1), "Move still draws in a synced selection")
        }
    }
}
