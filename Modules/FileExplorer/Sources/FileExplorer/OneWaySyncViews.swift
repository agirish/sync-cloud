import AppKit
import Design
import SwiftUI
import Sync

/// The colours the design page gives the two sides: iCloud, the source, teal; Dropbox, the copy,
/// slate, each in its light and dark form from the page, so ink and glyphs read in both
/// appearances (`OneWaySyncPaletteTests` measures them). A held row is amber.
enum OneWaySyncPalette {
    static let sourceNS = dynamic(light: (0.05, 0.48, 0.45), dark: (0.31, 0.77, 0.73))
    static let copyNS = dynamic(light: (0.32, 0.38, 0.48), dark: (0.62, 0.69, 0.81))
    static let source = Color(nsColor: sourceNS)
    static let copy = Color(nsColor: copyNS)
    /// Text in the source's colour: the same teal, which clears the body-text floor in both.
    static let sourceInk = source
    static let hold = SemanticColor.warning
    static let ok = SemanticColor.success

    static func dynamic(light: (CGFloat, CGFloat, CGFloat), dark: (CGFloat, CGFloat, CGFloat)) -> NSColor {
        NSColor(name: nil) { appearance in
            let c = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)
        }
    }
}

// MARK: - The status pill (ED, TE250)

/// One-way sync's pill in Compare's differences bar, beside the count: "One-Way Sync: Off ·
/// Set Up…" before setup, then the first rung of the ladder that applies. A click opens setup, or
/// the sync's overview.
public struct OneWaySyncStatusPill: View {
    @ObservedObject var controller: OneWaySyncController
    @ObservedObject var center: ActivityCenter
    let onSetUp: () -> Void
    /// The app's accent, for the pill's suggestion to sync after changes.
    @AppStorage(LiquidGlass.hueKey) private var hueRaw: String = LiquidGlassHue.blue.rawValue

    /// The widest the pill draws at the app's own text size; longer words truncate, whole in the
    /// tooltip. What it says decides what the bar reserves (`width`), never this cap alone.
    public static let maxWidth: CGFloat = 300
    static let font = ScaledFont.system(size: 11, weight: .medium)
    /// The dot, its gap and the capsule's padding around the words.
    static let chrome: CGFloat = 7 + 6 + 2 * 9

    public init(controller: OneWaySyncController = .shared, center: ActivityCenter = .shared, onSetUp: @escaping () -> Void) {
        self.controller = controller
        self.center = center
        self.onSetUp = onSetUp
    }

    var title: String { Self.title(controller) }

    /// What the pill says: a setup waiting in the background first, then the ladder.
    @MainActor static func title(_ controller: OneWaySyncController) -> String {
        if controller.ladder == nil, controller.setupAway != nil, let check = controller.setupCheck {
            return check.isReading ? OneWaySyncWords.setupChecking(check.progress) : "Setup ready · Review…"
        }
        return title(controller.ladder)
    }

    /// A setup left to check in the background: the pill reopens it.
    var setupWaits: Bool { controller.ladder == nil && controller.setupAway != nil }

    /// What the differences bar reserves for the pill at `scale`: its words as they are now, the
    /// dot and the capsule, up to `maxWidth`; nothing when it draws nothing (a copy that may not
    /// sync, never set up). Priced from the words so a short "3 need you" doesn't take a stop
    /// reason's room from Verify and Review.
    @MainActor public static func width(controller: OneWaySyncController = .shared, scale: CGFloat) -> CGFloat {
        guard controller.refusal == nil || controller.isSetUp else { return 0 }
        let words = LabelMetrics.width(of: title(controller), font: font, scale: scale)
        return min(words + chrome * scale, maxWidth * scale).rounded(.up)
    }

    /// Whether Compare's bar carries the pill. What needs him (a stop, files waiting on him, a
    /// setup left to review) shows whatever the panes compare. Otherwise only where the sync is
    /// what they compare (VW6): once it is set up, a pane on each of its sides; before that, or
    /// while another Mac syncs, an iCloud Drive pane beside a Dropbox one, where setting it up is
    /// the next thing. Beside "3,440 Differences" with OneDrive, "Sync Now" read as their cure.
    /// Never for a copy that may not sync and was never set up.
    @MainActor public static func isShown(controller: OneWaySyncController = .shared,
                                          paneTypes: [CloudProvider.ProviderType?],
                                          paneRoles: [OneWaySyncPaneRole?]) -> Bool {
        guard controller.refusal == nil || controller.isSetUp else { return false }
        if controller.stop != nil || controller.setupAway != nil || controller.ladder?.isProblem == true { return true }
        // Another Mac's sync gives no pane a role here, so it goes by the panes' sources.
        if controller.isSetUp, controller.otherMac == nil { return OneWaySyncPaneRole.panesShowBothSides(paneRoles) }
        return paneTypes.contains(.iCloud) && paneTypes.contains(.dropBox)
    }

    static func title(_ ladder: OneWaySyncLadder?) -> String {
        guard let ladder else { return "One-Way Sync: Off · Set Up…" }
        // Short: the bar is narrow, and the overview has the rest.
        func day(_ date: Date) -> String {
            Calendar.current.isDateInToday(date) ? date.formatted(date: .omitted, time: .shortened)
                                                 : date.formatted(.dateTime.day().month(.abbreviated))
        }
        switch ladder {
        case .upToDate(let asOf, let skipped):
            let when = Calendar.current.isDateInToday(asOf) ? "at " + day(asOf) : day(asOf)
            return "Synced \(when)" + (skipped > 0 ? " · \(skipped) skipped" : "") + " · Sync Now"
        // The watcher suggests a sync; only the button runs one.
        case .changes(let count, let since):
            return (count == 1 ? "1 change" : "\(count.formatted()) changes") + " since \(day(since)) · Sync Now"
        case .changesMayBeWaiting: return "Changes may be waiting · Sync Now"
        case .deletions(_, let after): return ladder.title() + (Date() >= after ? " · Sync Now" : "")
        case .notYetSynced: return "Not synced yet · Sync Now"
        case .needsYou: return ladder.title() + " · Review…"
        default: return ladder.title()
        }
    }

    var color: Color {
        if setupWaits { return (LiquidGlassHue(rawValue: hueRaw) ?? .blue).accentColor }
        switch controller.ladder {
        case .none: return OneWaySyncPalette.copy
        case .stopped?, .needsYou?: return OneWaySyncPalette.hold
        case .upToDate?: return OneWaySyncPalette.ok
        case .changes?, .changesMayBeWaiting?, .deletions?: return (LiquidGlassHue(rawValue: hueRaw) ?? .blue).accentColor
        default: return OneWaySyncPalette.copy
        }
    }

    public var body: some View {
        if controller.refusal == nil || controller.isSetUp {
            Button {
                if setupWaits { controller.resumeSetup() } else if controller.ladder == nil { onSetUp() } else { controller.open(.overview, from: .main) }
            } label: {
                HStack(spacing: 6) {
                    if case .syncing? = controller.ladder {
                        ProgressView().controlSize(.mini)
                    } else if setupWaits, controller.setupCheck?.isReading == true {
                        ProgressView().controlSize(.mini)
                    } else {
                        Circle().fill(color).frame(width: 7, height: 7)
                    }
                    // "Synced at 14:02" becomes "Synced 31 Oct" after midnight, "2 h ago" moves on.
                    TimelineView(.everyMinute) { _ in Text(title).lineLimit(1).truncationMode(.tail) }
                }
                .scaledFont(Self.font)
                .foregroundStyle(.primary)
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(Capsule().fill(color.opacity(0.14)))
            }
            .buttonStyle(.plain)
            // The whole of what it says, which the bar may cut short.
            .help(setupWaits ? "\(title): open setup where you left it"
                  : controller.ladder == nil ? "\(title): keep a Dropbox folder a copy of an iCloud folder"
                                           : "\(title) — one-way sync, iCloud to Dropbox: what it’s doing, Sync Now and Pause")
            .accessibilityLabel("One-way sync: \(title)")
        }
    }
}

// MARK: - The Syncs section of Compare's sidebar (ED, TE251)

/// Compare's sidebar entry for the sync: the pair and its state, a click away from its overview,
/// or *Add a Sync…* before there is one.
public struct OneWaySyncSidebarSection: View {
    @ObservedObject var controller: OneWaySyncController
    @ObservedObject var center: ActivityCenter
    let onSetUp: () -> Void
    @AppStorage(LiquidGlass.hueKey) private var hueRaw: String = LiquidGlassHue.blue.rawValue

    public init(controller: OneWaySyncController = .shared, center: ActivityCenter = .shared, onSetUp: @escaping () -> Void) {
        self.controller = controller
        self.center = center
        self.onSetUp = onSetUp
    }

    public var body: some View {
        if controller.refusal == nil || controller.isSetUp {
            VStack(alignment: .leading, spacing: 2) {
                Text("Syncs")
                    .scaledFont(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 2)
                    .accessibilityAddTraits(.isHeader)
                if let record = controller.record {
                    Button { controller.open(.overview, from: .main) } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.right.circle").foregroundStyle(OneWaySyncPalette.source)
                            VStack(alignment: .leading, spacing: 0) {
                                Text("iCloud → Dropbox").lineLimit(1)
                                Text(OneWaySyncSetupSheet.displayName(URL(fileURLWithPath: record.iCloudParent.path), side: .iCloud))
                                    .scaledFont(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.head)
                            }
                            Spacer(minLength: 4)
                            // The count of what needs you; a dot for any other state.
                            if case .needsYou(let count)? = controller.ladder {
                                Text(count.formatted())
                                    .scaledFont(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(OneWaySyncPalette.hold)
                                    .monospacedDigit()
                            } else if let count = controller.ladder?.changeCount {
                                // What changed since the last sync, in the accent: a suggestion, not a problem.
                                Text(count.formatted())
                                    .scaledFont(.system(size: 11, weight: .semibold))
                                    .foregroundStyle((LiquidGlassHue(rawValue: hueRaw) ?? .blue).accentColor)
                                    .monospacedDigit()
                            } else if case .changesMayBeWaiting? = controller.ladder {
                                Circle().fill((LiquidGlassHue(rawValue: hueRaw) ?? .blue).accentFillColor).frame(width: 6, height: 6)
                            } else if let ladder = controller.ladder {
                                Circle().fill(ladder.isProblem ? OneWaySyncPalette.hold : OneWaySyncPalette.ok).frame(width: 6, height: 6)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .help(controller.ladder?.title() ?? "One-way sync")
                    .accessibilityLabel("iCloud to Dropbox: \(controller.ladder?.title() ?? "one-way sync")")
                } else {
                    Button("Add a Sync…", action: onSetUp)
                        .buttonStyle(.link)
                        .padding(.horizontal, 10)
                        .help("Keep a Dropbox folder a copy of an iCloud folder")
                }
            }
            .scaledFont(.system(size: 12))
        }
    }
}

// MARK: - Above Activity ▸ Events

/// One-way sync's rows above Activity ▸ Events: *Needs you*, then *For your information*. A row under
/// *Needs you* stays until answered or its cause clears; an information row has Dismiss.
public struct OneWaySyncNowRows: View {
    @ObservedObject var center: ActivityCenter
    @ObservedObject var controller: OneWaySyncController
    let host: OneWaySyncSheetHost

    public init(center: ActivityCenter = .shared, controller: OneWaySyncController = .shared, host: OneWaySyncSheetHost) {
        self.center = center
        self.controller = controller
        self.host = host
    }

    public var body: some View {
        let needsYou = center.oneWaySync.needsYou
        let information = center.oneWaySync.information
        if !needsYou.isEmpty || !information.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                if !needsYou.isEmpty {
                    ActivitySectionHeading("Needs you · \(needsYou.count)")
                    ForEach(Array(needsYou.enumerated()), id: \.element.id) { index, row in
                        if index > 0 { Divider().padding(.leading, 12) }
                        rowView(title: row.title, detail: row.detail, raisedAt: row.raisedAt, held: true, id: row.id) {
                            ForEach(row.buttons, id: \.self) { button in
                                buttonView(button, row: row, title: button.title(on: row))
                            }
                        } below: {
                            fileList(row.id)
                        }
                    }
                }
                if !information.isEmpty {
                    ActivitySectionHeading("For your information")
                    ForEach(Array(information.enumerated()), id: \.element.id) { index, notice in
                        if index > 0 { Divider().padding(.leading, 12) }
                        let row = OneWaySyncNoticeRow(notice)
                        rowView(title: notice.title, detail: notice.detail, raisedAt: notice.raisedAt, held: false, id: notice.id) {
                            ForEach(notice.buttons, id: \.self) { button in
                                buttonView(button, row: row, title: button.title)
                            }
                            Button("Dismiss") { center.dismissOneWaySync(notice.id) }
                        } below: {
                            fileList(notice.id)
                        }
                    }
                }
            }
        }
    }

    /// A row's button; *Show Them* says when it is finding the files, reads *Hide* once its list is
    /// open, and brings *Show All in Browse* and *Show in Finder* beside it (OW10).
    @ViewBuilder
    func buttonView(_ button: OneWaySyncNoticeButton, row: OneWaySyncNoticeRow, title: String) -> some View {
        if button == .showThem, controller.finding == row.id {
            // Waiting for a look to say which files: the click was taken.
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Finding them…").foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        } else if button == .showThem, controller.shownRows.contains(row.id) {
            let files = controller.filesShown(for: row.id)
            Button("Hide") { controller.perform(button, row: row, from: host) }
                .help("Close the list of files")
            if !files.isEmpty {
                Button("Show All in Browse") { controller.showInBrowse(files.map(\.path)) }
                    .help(Self.showAllHelp(folders: controller.foldersShown(for: row.id)))
                Button("Show in Finder") { controller.showInFinder(row.id) }
                    .help("Select them in Finder")
            }
        } else {
            Button(title) { controller.perform(button, row: row, from: host) }
                .disabled(disabled(button))
                .help(button == .showThem && help(button).isEmpty ? "List them here" : help(button))
        }
    }

    /// The most files an open list shows; the rest are counted under it.
    static let listLimit = 50
    /// The most folders *Show All in Browse* opens a tab for.
    public static let browseFolderLimit = 10

    static func showAllHelp(folders: Int) -> String {
        if folders <= 1 { return "Open their folder in Browse, with them selected" }
        return folders <= browseFolderLimit
            ? "Open a Browse tab for each of their \(folders) folders, with them selected"
            : "Open a Browse tab for each of the first \(browseFolderLimit) of their \(folders) folders, with them selected"
    }

    /// A row's open list: up to ``listLimit`` paths under their side's folder, each with *Show in
    /// Browse*, then how many more there are.
    @ViewBuilder
    func fileList(_ rowID: String) -> some View {
        if controller.shownRows.contains(rowID) {
            let files = controller.filesShown(for: rowID)
            VStack(alignment: .leading, spacing: 0) {
                if files.isEmpty {
                    Text("None are left: they were changed since SyncCloud last looked.")
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 4)
                }
                ForEach(files.prefix(Self.listLimit), id: \.self) { file in
                    Divider()
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(file.shown)
                            .scaledFont(.system(size: 11, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(file.path)
                        Spacer(minLength: 6)
                        Button("Show in Browse") { controller.showInBrowse([file.path]) }
                            .buttonStyle(.link)
                            .help("Open its folder in Browse, with it selected")
                    }
                    .padding(.vertical, 3)
                }
                if files.count > Self.listLimit {
                    Divider()
                    Text("and \((files.count - Self.listLimit).formatted()) more")
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 3)
                }
            }
            .scaledFont(.system(size: 11))
            .padding(.top, 4)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Files")
        }
    }

    func disabled(_ button: OneWaySyncNoticeButton) -> Bool {
        switch button {
        case .retry, .syncNow: return controller.syncNowRefusal != nil
        default:
            if controller.answerRefusal(for: button) != nil { return true }
            return controller.isRunning && button != .openDropbox && button != .openICloudSettings && button != .showThem
        }
    }

    /// Why a disabled button is, where it says more than the button: paused, an answer waits.
    func help(_ button: OneWaySyncNoticeButton) -> String {
        switch button {
        case .retry, .syncNow: return controller.syncNowRefusal ?? ""
        default: return controller.answerRefusal(for: button) ?? ""
        }
    }

    private func rowView<Buttons: View, Below: View>(title: String, detail: String?, raisedAt: Int64, held: Bool, id: String,
                                                     @ViewBuilder buttons: () -> Buttons,
                                                     @ViewBuilder below: () -> Below) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Circle()
                .fill(held ? OneWaySyncPalette.hold : OneWaySyncPalette.copy)
                .frame(width: 7, height: 7)
                .padding(.top, 4)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .scaledFont(.system(size: 12, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(detail)
                        .scaledFont(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { buttons() }
                    VStack(alignment: .leading, spacing: 4) { buttons() }
                }
                .controlSize(.small)
                .padding(.top, 4)
                below()
            }
            Spacer(minLength: 4)
            // A row stays until answered, days if need be: past today it says the day too.
            Text(OneWaySyncWords.when(Date(timeIntervalSince1970: TimeInterval(raisedAt)), now: Date()))
                .scaledFont(.system(size: 11))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(held ? OneWaySyncPalette.hold.opacity(center.highlightedNotice == id ? 0.2 : 0.07) : Color.clear)
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Activity ▸ Events

/// One one-way sync in Activity's Events: what it changed and held, opened in place, with
/// *Reverse in iCloud…* while it can be.
public struct OneWaySyncHistoryEntryRow: View {
    let entry: OneWaySyncHistoryEntry
    @ObservedObject var controller: OneWaySyncController
    @State private var isExpanded = false

    public init(entry: OneWaySyncHistoryEntry, controller: OneWaySyncController = .shared) {
        self.entry = entry
        self.controller = controller
    }

    /// When it ran, for its place in the timeline.
    public static func date(_ entry: OneWaySyncHistoryEntry) -> Date {
        Date(timeIntervalSince1970: TimeInterval(entry.startedAt))
    }

    /// "Synced 4 · Removed 2 · 32 wait for you": the changes a sync made, what it took out of
    /// Dropbox on its own, never the files it found already the same. The row's time stands beside it.
    public static func headline(_ entry: OneWaySyncHistoryEntry) -> String {
        let changed = changedSteps(entry)
        let confirmed = changed.filter { $0.status == .confirmed }
        let removed = confirmed.filter { if case .moveToRemoved = $0.step.action { return true } else { return false } }.count
        let done = confirmed.count - removed
        let failed = changed.filter {
            switch $0.status {
            case .failed, .skipped: return true
            default: return false
            }
        }.count
        let uploading = entry.finishedAt == nil ? 0 : changed.filter { $0.status == .applied }.count
        let held = entry.held.count
        var parts: [String] = []
        if done > 0 || (held == 0 && removed == 0 && failed == 0 && uploading == 0) { parts.append("Synced \(done.formatted())") }
        if removed > 0 { parts.append("Removed \(removed.formatted())") }
        // What didn't make it is said, or a sync most of whose files failed reads as a small one.
        if failed > 0 { parts.append("\(failed.formatted()) didn’t go through") }
        if uploading > 0 { parts.append("\(uploading.formatted()) still uploading when it ended") }
        if held > 0 { parts.append("\(held.formatted()) wait\(held == 1 ? "s" : "") for you") }
        if entry.finishedAt == nil { parts.append("cut short") }
        return parts.joined(separator: " · ")
    }

    /// Whether Events' filter field finds it: in its headline, or in a path it changed or held.
    public static func matches(_ entry: OneWaySyncHistoryEntry, search: String) -> Bool {
        let needle = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return true }
        if "One-way sync \(headline(entry))".localizedCaseInsensitiveContains(needle) { return true }
        return changedSteps(entry).contains { OneWaySyncWords.paths($0.step).localizedCaseInsensitiveContains(needle) }
            || entry.held.contains { OneWaySyncWords.subject($0.subject).localizedCaseInsensitiveContains(needle) }
    }

    private static func changedSteps(_ entry: OneWaySyncHistoryEntry) -> [OneWaySyncHistoryStep] {
        entry.steps.filter { OneWaySyncWords.isChange($0.step.action) }
    }

    public var body: some View {
        let changed = Self.changedSteps(entry)
        let lines = changed.count + entry.held.count
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .foregroundStyle(entry.held.isEmpty ? AnyShapeStyle(.secondary) : AnyShapeStyle(OneWaySyncPalette.hold))
                .frame(width: 18)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text("One-way sync: \(Self.headline(entry))")
                        .scaledFont(.system(size: 12, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 6)
                    Text(Self.date(entry).formatted(date: .omitted, time: .shortened))
                        .scaledFont(.system(size: 10.5))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
                Text("iCloud → Dropbox")
                    .scaledFont(.system(size: 11))
                    .foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    if lines > 0 {
                        Button {
                            isExpanded.toggle()
                        } label: {
                            Label(lines == 1 ? "1 change" : "\(lines.formatted()) changes",
                                  systemImage: isExpanded ? "chevron.down" : "chevron.right")
                        }
                        .buttonStyle(.link)
                        .accessibilityValue(isExpanded ? "Open" : "Closed")
                        .help(isExpanded ? "Hide what this sync changed" : "Show what this sync changed")
                    }
                    if controller.reversible(entry) {
                        Button("Reverse in iCloud…") { controller.open(.reverse(entry.id), from: .activity) }
                            .disabled(controller.isRunning)
                    }
                }
                .controlSize(.small)
                .scaledFont(.system(size: 11))
                if isExpanded {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(changed.enumerated()), id: \.offset) { _, step in
                            line(OneWaySyncWords.kind(step.step), OneWaySyncWords.paths(step.step), OneWaySyncWords.outcome(step),
                                 held: step.status != .confirmed)
                        }
                        let same = entry.steps.filter { if case .adopt = $0.step.action { return true } else { return false } }.count
                        if same > 0 {
                            line("Same", same == 1 ? "1 file already the same" : "\(same.formatted()) files already the same", "Recorded", held: false)
                        }
                        ForEach(Array(entry.held.enumerated()), id: \.offset) { _, wait in
                            line("Waits", OneWaySyncWords.subject(wait.subject), OneWaySyncWords.why(wait.reason), held: true)
                        }
                    }
                    .padding(.top, 2)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
    }

    private func line(_ kind: String, _ paths: String, _ outcome: String, held: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(kind)
                .foregroundStyle(held ? OneWaySyncPalette.hold : .secondary)
                .frame(width: 72, alignment: .leading)
            Text(paths)
                .scaledFont(.system(size: 11, design: .monospaced))
                .lineLimit(2)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            Text(outcome)
                .foregroundStyle(held ? OneWaySyncPalette.hold : OneWaySyncPalette.sourceInk)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 220, alignment: .trailing)
        }
        .scaledFont(.system(size: 11))
        .accessibilityElement(children: .combine)
    }
}

/// How History and the sheets put a step into words.
public enum OneWaySyncWords {
    /// A step: a copy of a file moved in from a folder that isn't synced reads as the move.
    static func kind(_ step: OneWaySyncStep) -> String {
        if step.movedInFrom != nil, case .copy = step.action { return "Moved in" }
        return kind(step.action)
    }

    static func paths(_ step: OneWaySyncStep) -> String {
        if let origin = step.movedInFrom, case .copy(_, let to, _) = step.action { return "\(origin) → \(to)" }
        return paths(step.action)
    }

    /// Whether a step changed anything in Dropbox: adopting a file already the same and
    /// forgetting one gone from both sides only change the record.
    static func isChange(_ action: OneWaySyncAction) -> Bool {
        switch action {
        case .adopt, .forget: return false
        default: return true
        }
    }

    /// What a step did, as History's right-hand column says it ("Renamed in Dropbox", "Folder
    /// moved · nothing uploaded"), or how far it got when it didn't finish.
    static func outcome(_ step: OneWaySyncHistoryStep) -> String {
        guard step.status == .confirmed else { return status(step.status) }
        switch step.step.action {
        case .moveFolderInDropbox: return "Folder moved in Dropbox · nothing uploaded"
        case .moveInDropbox(let from, let to):
            return OneWaySyncPath.parent(from) == OneWaySyncPath.parent(to) ? "Renamed in Dropbox" : "Moved in Dropbox"
        case .moveToRemoved: return "Moved to SyncCloud Removed"
        case .replace:
            let emptied = step.emptied?.count ?? 0
            return "Replaced, the old one kept" + (emptied > 0 ? " · the oldest kept version went to Dropbox’s deleted files" : "")
        case .moveBackFromRemoved: return "Moved back from SyncCloud Removed"
        case .copy:
            guard let origin = step.step.movedInFrom else { return "Copied" }
            return OneWaySyncPath.isLoose(origin) ? "Copied, from outside every synced folder" : "Copied, from a folder that isn’t synced"
        case .setTags: return "Tags set"
        case .adopt: return "Recorded"
        case .forget: return "Forgotten"
        }
    }

    /// Why a sync held something, in the words of its rows above Events.
    static func why(_ reason: OneWaySyncWaitReason) -> String {
        switch reason {
        case .overRemovalLimit, .overRemovalLimitAcrossFolders: return "Over the removal limit"
        case .syncedFolderRenamedInICloud: return "Rename Dropbox’s too?"
        case .syncedFolderMovedOrDeletedInICloud: return "Moved or deleted in iCloud"
        default:
            let words = OneWaySyncRun.words(reason)
            return words.prefix(1).uppercased() + words.dropFirst()
        }
    }

    static func kind(_ action: OneWaySyncAction) -> String {
        switch action {
        case .moveFolderInDropbox(let from, let to):
            return OneWaySyncPath.parent(from) == OneWaySyncPath.parent(to) ? "Renamed" : "Moved"
        case .moveInDropbox(let from, let to):
            return OneWaySyncPath.parent(from) == OneWaySyncPath.parent(to) ? "Renamed" : "Moved"
        case .moveToRemoved(_, let cause):
            if case .movedOutInICloud = cause { return "Moved out" }
            if case .refusedCopy = cause { return "Removed" }
            return "Deleted"
        case .replace: return "Edited"
        case .moveBackFromRemoved: return "Back"
        case .copy: return "Added"
        case .adopt: return "Same"
        case .setTags: return "Tags"
        case .forget: return "Gone"
        }
    }

    static func paths(_ action: OneWaySyncAction) -> String {
        switch action {
        case .moveFolderInDropbox(let from, let to): return "\(from)/ → \(to)/"
        case .moveInDropbox(let from, let to): return "\(from) → \(to)"
        case .moveToRemoved(let path, _), .setTags(let path, _), .forget(let path): return path
        case .replace(let path, _, _, _): return path
        case .moveBackFromRemoved(_, let to), .copy(_, let to, _): return to
        case .adopt(let path, _): return path
        }
    }

    static func status(_ status: OneWaySyncHistoryStep.Status) -> String {
        switch status {
        case .pending: return "Not started"
        case .started: return "Started"
        case .applied: return "Still uploading when the sync ended"
        case .confirmed: return "Done"
        case .skipped(let why): return "Skipped: \(why)"
        case .failed(let why): return "Failed: \(why)"
        }
    }

    static func subject(_ subject: OneWaySyncWait.Subject) -> String {
        switch subject {
        case .folder(let name): return name + "/"
        case .file(let i, let d): return i ?? d ?? ""
        }
    }

    /// A look under way, as setup's step 3 says it: "Compared 4,200 of 15,300 files · 1.2 GB of 9 GB".
    static func looking(_ progress: OneWaySyncLookProgress) -> String {
        guard progress.phase == .comparing else { return "Listing both folders…" }
        guard progress.files > 0 else { return "Comparing both folders…" }
        return "Compared \(progress.filesDone.formatted()) of \(progress.files.formatted()) files · "
            + "\(bytes(progress.bytesDone)) of \(bytes(progress.bytes))"
    }

    /// What setup's finished check found, as the ready banner says it: "12,402 to copy · 41 to
    /// replace · 3 wait for you".
    public static func setupReady(_ look: OneWaySyncLook) -> String {
        let summary = look.summary
        let waits = look.plan.waits.filter { $0.reason.needsYou }.count
        let parts = [summary.copies > 0 ? "\(summary.copies.formatted()) to copy" : nil,
                     summary.replaces > 0 ? "\(summary.replaces.formatted()) to replace" : nil,
                     waits > 0 ? "\(waits.formatted()) wait\(waits == 1 ? "s" : "") for you" : nil].compactMap { $0 }
        return parts.isEmpty ? "Nothing to copy: both sides already match" : parts.joined(separator: " · ")
    }

    /// Setup's check while its sheet is closed, as the pill says it: "Checking for setup · 4,200 of 15,300".
    static func setupChecking(_ progress: OneWaySyncLookProgress?) -> String {
        guard let progress, progress.phase == .comparing, progress.files > 0 else { return "Checking for setup" }
        return "Checking for setup · \(progress.filesDone.formatted()) of \(progress.files.formatted())"
    }

    /// The same, as short as the toolbar's rung needs: "Comparing 4,200 of 15,300".
    static func lookingShort(_ progress: OneWaySyncLookProgress) -> String {
        guard progress.phase == .comparing else { return "Listing" }
        guard progress.files > 0 else { return "Comparing" }
        return "Comparing \(progress.filesDone.formatted()) of \(progress.files.formatted())"
    }

    static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }

    /// A time as rows and sheets say it: "10:14" today ("today, 10:14" where it reads on its own),
    /// "yesterday, 10:14", "28 Oct, 10:14", and with the year once it isn't this one.
    static func when(_ date: Date, now: Date, saysToday: Bool = false, calendar: Calendar = .current) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(date, inSameDayAs: now) { return saysToday ? "today, " + time : time }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "yesterday, " + time
        }
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        let day = sameYear ? date.formatted(.dateTime.day().month(.abbreviated)) : date.formatted(.dateTime.day().month(.abbreviated).year())
        return day + ", " + time
    }
}

// MARK: - Compare's bar for the sync's two sides (VW13, VW14b)

/// The mark before a verdict: the pill's colours for the same state, a spinner while a sync runs,
/// and a check where nothing waits.
struct OneWaySyncCompareMark: View {
    let mark: OneWaySyncCompareVerdict.Mark
    @AppStorage(LiquidGlass.hueKey) private var hueRaw: String = LiquidGlassHue.blue.rawValue

    static func color(_ mark: OneWaySyncCompareVerdict.Mark, hue: LiquidGlassHue) -> Color {
        switch mark {
        case .ok: return OneWaySyncPalette.ok
        case .hold: return OneWaySyncPalette.hold
        case .accent: return hue.accentFillColor
        case .spinner, .quiet: return OneWaySyncPalette.copy
        }
    }

    var body: some View {
        switch mark {
        case .spinner: ProgressView().controlSize(.mini)
        case .ok:
            Image(systemName: "checkmark.circle")
                .scaledFont(.system(size: 13, weight: .semibold))
                .foregroundStyle(OneWaySyncPalette.ok)
                .accessibilityHidden(true)
        default:
            Circle().fill(Self.color(mark, hue: LiquidGlassHue(rawValue: hueRaw) ?? .blue)).frame(width: 7, height: 7)
        }
    }
}

/// Compare's bar while the panes show the sync's two sides (VW14b), in place of the count pill and
/// the sync's pill: the verdict, then the rest of Compare's count by what the sync does with it,
/// each a click from its rows, the scan's age, and the one action that fits. With no differences
/// it is the all-clear, at the same height. The panes say nothing of the sync (VW13): this is the
/// one place it shows in Compare.
public struct OneWaySyncCompareBar: View {
    @ObservedObject var controller: OneWaySyncController
    @ObservedObject var center: ActivityCenter
    let counts: [OneWaySyncDifferenceGroup: Int]
    let total: Int
    let notDue: Int
    /// When the folders behind the rows were read (`FileSyncManager.lastScanReadAt`).
    let comparedAt: Date?
    /// "2m ago", and whether the scan is old or the folders changed since: the count pill's age,
    /// which this bar takes over. Nil hides it.
    let age: String?
    let ageIsStale: Bool
    let ageHelp: String?
    /// What VoiceOver says for the age: "scanned 2 minutes ago, may be out of date".
    let ageSpoken: String?
    let onShow: (OneWaySyncDifferenceGroup) -> Void
    let onScanAgain: () -> Void
    @AppStorage(LiquidGlass.hueKey) private var hueRaw: String = LiquidGlassHue.blue.rawValue
    @Environment(\.colorScheme) private var colorScheme

    public init(controller: OneWaySyncController = .shared, center: ActivityCenter = .shared,
                counts: [OneWaySyncDifferenceGroup: Int], total: Int, notDue: Int = 0, comparedAt: Date?,
                age: String? = nil, ageIsStale: Bool = false, ageHelp: String? = nil, ageSpoken: String? = nil,
                onShow: @escaping (OneWaySyncDifferenceGroup) -> Void = { _ in },
                onScanAgain: @escaping () -> Void) {
        self.controller = controller
        self.center = center
        self.counts = counts
        self.total = total
        self.notDue = notDue
        self.comparedAt = comparedAt
        self.age = age
        self.ageIsStale = ageIsStale
        self.ageHelp = ageHelp
        self.ageSpoken = ageSpoken
        self.onShow = onShow
        self.onScanAgain = onScanAgain
    }

    private var hue: LiquidGlassHue { LiquidGlassHue(rawValue: hueRaw) ?? .blue }

    public var body: some View {
        // "9:45 PM" becomes "yesterday, 9:45 PM" after midnight.
        TimelineView(.everyMinute) { context in
            if let verdict = controller.compareVerdict(counts: counts, total: total, notDue: notDue, comparedAt: comparedAt,
                                                       now: context.date) {
                row(verdict)
            }
        }
    }

    private func row(_ verdict: OneWaySyncCompareVerdict) -> some View {
        HStack(spacing: 10) {
            Button { controller.open(.overview, from: .main) } label: {
                HStack(spacing: 6) {
                    OneWaySyncCompareMark(mark: verdict.mark)
                    Text(verdict.head)
                        .scaledFont(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                        .layoutPriority(1)
                    if let detail = verdict.detail {
                        Text("· " + detail)
                            .scaledFont(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1)
                .truncationMode(.tail)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Show the sync: how it stands, Sync Now and Pause")
            .accessibilityLabel("One-way sync: " + verdict.head + (verdict.detail.map { ", " + $0 } ?? ""))
            .accessibilityHint("Shows the sync")
            ForEach(verdict.chips(counts), id: \.self) { group in
                countButton(group)
            }
            Spacer(minLength: 8)
            if let age {
                Text(age)
                    .scaledFont(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(ageIsStale ? SemanticCapsuleStyle.of(.attention, colorScheme).content : Color.secondary)
                    .padding(.horizontal, ageIsStale ? 6 : 0)
                    .padding(.vertical, ageIsStale ? 2 : 0)
                    .background(Capsule().fill(ageIsStale ? SemanticCapsuleStyle.of(.attention, colorScheme).fill : .clear))
                    .lineLimit(1)
                    .fixedSize()
                    .help(ageHelp ?? "")
                    .accessibilityLabel(ageSpoken ?? age)
            }
            if let action = verdict.action {
                actionButton(action, prominent: action == .syncNow)
            }
            if total == 0, verdict.action != .scanAgain {
                actionButton(.scanAgain, prominent: false)
            }
        }
        .frame(height: ActionBarMetrics.height)
    }

    /// "7 only in Dropbox": a click opens the list at those rows.
    private func countButton(_ group: OneWaySyncDifferenceGroup) -> some View {
        let count = counts[group, default: 0]
        let tint = group == .changedInDropbox ? OneWaySyncPalette.hold : OneWaySyncPalette.copy
        return Button { onShow(group) } label: {
            HStack(spacing: 4) {
                Text(count.formatted()).fontWeight(.semibold).monospacedDigit()
                Text(group.countLabel)
            }
            .scaledFont(.system(size: 11))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(tint.opacity(0.14)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help(group.help + " Click to show them.")
        .accessibilityLabel("\(count.formatted()) \(group.countLabel)")
        .accessibilityHint("Shows them in the list")
    }

    /// Each branch builds its own `Button`, so the prominent tint hangs off the button it fills
    /// (`AccentFillScanTests`, rule 7).
    @ViewBuilder
    private func actionButton(_ action: OneWaySyncCompareVerdict.Action, prominent: Bool) -> some View {
        let refused = action == .syncNow && controller.syncNowRefusal != nil
        if prominent {
            Button { perform(action) } label: { actionLabel(action) }
                .buttonStyle(.borderedProminent).accentedProminent(hue)
                .controlSize(.small)
                .disabled(refused)
                .help(help(action))
        } else {
            Button { perform(action) } label: { actionLabel(action) }
                .controlSize(.small)
                .disabled(refused)
                .help(help(action))
                .chromeHover()
        }
    }

    private func perform(_ action: OneWaySyncCompareVerdict.Action) {
        switch action {
        case .syncNow: controller.syncNow()
        case .review, .showSync: controller.open(.overview, from: .main)
        case .resume: Task { await controller.confirmResume() }
        case .scanAgain: onScanAgain()
        }
    }

    @ViewBuilder
    private func actionLabel(_ action: OneWaySyncCompareVerdict.Action) -> some View {
        if action == .scanAgain {
            Label(action.title, systemImage: "arrow.clockwise")
        } else {
            Text(action.title)
        }
    }

    private func help(_ action: OneWaySyncCompareVerdict.Action) -> String {
        switch action {
        case .syncNow: return controller.syncNowRefusal ?? "Sync the changes in iCloud to Dropbox now: every synced folder, not only the ones on screen"
        case .review: return "Show what needs you"
        case .showSync: return "Show the sync: why it stopped, and what to do"
        case .resume: return "Resume syncing"
        case .scanAgain: return "Scan both panes’ folders again and compare them"
        }
    }
}

/// The sync's pill in the open list's header, while the panes show its two sides: the bar's
/// verdict in the pill's words ("3 changes to sync · Sync Now"), so the open and closed list say
/// the same. A click opens the sync, as the status pill's does.
public struct OneWaySyncComparePill: View {
    @ObservedObject var controller: OneWaySyncController
    @ObservedObject var center: ActivityCenter
    @ObservedObject var syncManager: FileSyncManager
    @AppStorage(LiquidGlass.hueKey) private var hueRaw: String = LiquidGlassHue.blue.rawValue

    public init(controller: OneWaySyncController = .shared, center: ActivityCenter = .shared, syncManager: FileSyncManager) {
        self.controller = controller
        self.center = center
        self.syncManager = syncManager
    }

    /// The verdict for the rows on screen, or nil when they don't compare the sync's two sides.
    @MainActor static func verdict(controller: OneWaySyncController, syncManager: FileSyncManager,
                                   now: Date = Date()) -> OneWaySyncCompareVerdict? {
        let comparedAt = syncManager.lastScanReadAt ?? syncManager.lastScanDate
        guard let groups = controller.differenceGroups(syncManager.differences, scannedAt: comparedAt) else { return nil }
        return controller.compareVerdict(counts: groups.counts, total: groups.total, notDue: groups.notDue, comparedAt: comparedAt, now: now)
    }

    /// What the header reserves for the pill: its words, the mark and the capsule.
    @MainActor public static func width(controller: OneWaySyncController = .shared, syncManager: FileSyncManager,
                                        scale: CGFloat) -> CGFloat {
        guard let verdict = verdict(controller: controller, syncManager: syncManager) else { return 0 }
        let words = LabelMetrics.width(of: verdict.pillTitle, font: OneWaySyncStatusPill.font, scale: scale)
        return min(words + OneWaySyncStatusPill.chrome * scale, OneWaySyncStatusPill.maxWidth * scale).rounded(.up)
    }

    public var body: some View {
        TimelineView(.everyMinute) { context in
            if let verdict = Self.verdict(controller: controller, syncManager: syncManager, now: context.date) {
                let color = OneWaySyncCompareMark.color(verdict.mark, hue: LiquidGlassHue(rawValue: hueRaw) ?? .blue)
                Button { controller.open(.overview, from: .main) } label: {
                    HStack(spacing: 6) {
                        if verdict.mark == .spinner {
                            ProgressView().controlSize(.mini)
                        } else {
                            Circle().fill(color).frame(width: 7, height: 7)
                        }
                        Text(verdict.pillTitle).lineLimit(1).truncationMode(.tail)
                    }
                    .scaledFont(OneWaySyncStatusPill.font)
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(color.opacity(0.14)))
                }
                .buttonStyle(.plain)
                .help("\(verdict.pillTitle) — one-way sync, iCloud to Dropbox: what it’s doing, Sync Now and Pause")
                .accessibilityLabel("One-way sync: \(verdict.pillTitle)")
            }
        }
    }
}
