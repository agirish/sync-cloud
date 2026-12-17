import AppKit
import SwiftUI
import Design
import Sync

/// Compare's all-clear for any pair but the sync's two sides (VW10b), at the collapsed differences
/// bar's height. It names the two sides as the sync's all-clear does ("iCloud and Dropbox match"),
/// with that bar's mark and type, so the two read as one feature. It also says how old the scan is,
/// in the count pill's words: terracotta once stale, so an all-clear from hours ago doesn't read
/// as one from just now. The tooltip keeps the narrower claim: the two panes' folders match, not
/// the whole of either source.
public struct CompareAllClearBar: View {
    @ObservedObject var syncManager: FileSyncManager
    let leftName: String?
    let rightName: String?
    let onScanAgain: () -> Void

    @AppStorage(LiquidGlass.hueKey) private var hueRaw: String = LiquidGlassHue.blue.rawValue
    @Environment(\.colorScheme) private var colorScheme
    @State private var clockEpoch = 0

    /// `leftName` and `rightName` are the panes' sources as their chips name them, or nil for a
    /// source that has none.
    public init(syncManager: FileSyncManager, leftName: String?, rightName: String?,
                onScanAgain: @escaping () -> Void) {
        self.syncManager = syncManager
        self.leftName = leftName
        self.rightName = rightName
        self.onScanAgain = onScanAgain
    }

    /// "iCloud and OneDrive (Personal) match". "Both folders match" when both panes are on one
    /// source, where naming it twice says nothing, or when a source has no name.
    static func head(left: String?, right: String?) -> String {
        guard let left, let right, left != right else { return "Both folders match" }
        return "\(left) and \(right) match"
    }

    public var body: some View {
        if let completed = syncManager.lastScanDate {
            // Runs again only where the age's words or colour change, as the count pill does.
            TimelineView(ScanFreshnessSchedule(anchor: syncManager.lastScanReadAt ?? completed,
                                               epoch: clockEpoch)) { context in
                row(at: context.date)
            }
            // Ticks can be a day apart; after a sleep or a clock or zone change, start over.
            .onReceive(ScanFreshnessSchedule.clockChanges) {
                NSTimeZone.resetSystemTimeZone()
                clockEpoch &+= 1
            }
        } else {
            row(at: Date())
        }
    }

    private func row(at now: Date) -> some View {
        let dressing = DifferencesView.countPillDressing(
            syncManager: syncManager, glassHue: LiquidGlassHue(rawValue: hueRaw) ?? .blue,
            colorScheme: colorScheme, at: now)
        let head = Self.head(left: leftName, right: rightName)
        let age = dressing.detail.map { $0 == "scanning…" ? $0 : "scanned " + $0 }
        return HStack(spacing: 10) {
            HStack(spacing: 6) {
                OneWaySyncCompareMark(mark: .ok)
                Text(head)
                    .scaledFont(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    // A long pair of names gives way in the middle, so "match" stays.
                    .truncationMode(.middle)
                    .help("No differences between the two panes’ folders")
                if let age {
                    ageText(age, isStale: dressing.isStale)
                        .help(dressing.help ?? "")
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(head + (dressing.spokenDetail.map { ", " + $0 } ?? ""))
            Spacer(minLength: 8)
            Button { onScanAgain() } label: {
                Label("Scan Again", systemImage: "arrow.clockwise")
            }
            .chromeHover()
            .controlSize(.small)
            .help("Scan both panes’ folders again and compare them")
        }
        .frame(height: ActionBarMetrics.height)
    }

    /// Fresh, a grey run after the head, as the sync's "· synced 9:45 PM". Stale, the count pill's
    /// terracotta capsule, as the sync's bar draws its age.
    @ViewBuilder
    private func ageText(_ age: String, isStale: Bool) -> some View {
        if isStale {
            let attention = SemanticCapsuleStyle.of(.attention, colorScheme)
            Text(age)
                .scaledFont(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(attention.content)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule().fill(attention.fill))
                .lineLimit(1)
                .fixedSize()
        } else {
            Text("· " + age)
                .scaledFont(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
        }
    }
}
