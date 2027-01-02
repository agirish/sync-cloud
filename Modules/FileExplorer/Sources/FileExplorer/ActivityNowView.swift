import SwiftUI
import Design
import Sync

extension OperationBanner.FollowUp {
    /// The button's words — the same in a pane's message and in Recent.
    public var title: String {
        switch self {
        case .openInEdit: return "Open in Edit"
        case .revealInBrowse: return "Reveal in Browse"
        case .download: return "Download"
        case .reviewOneWaySyncSetup: return "Review…"
        }
    }

    /// Its tooltip, naming the file — or how many — it goes to.
    public var help: String {
        func name(_ path: String) -> String { "“\((path as NSString).lastPathComponent)”" }
        switch self {
        case .openInEdit(let path): return "Open \(name(path)) in Edit"
        case .revealInBrowse(let paths):
            return paths.count == 1 ? "Show \(name(paths[0])) in Browse" : "Show the \(paths.count) files in Browse"
        case .download: return "Download the file from the cloud, then try again"
        case .reviewOneWaySyncSetup: return "Open One-Way Sync’s setup on what the first sync will do"
        }
    }

    /// The files it would open — a door to files moved or deleted since goes nowhere.
    var paths: [String] {
        switch self {
        case .openInEdit(let path), .download(let path): return [path]
        case .revealInBrowse(let paths): return paths
        case .reviewOneWaySyncSetup: return []
        }
    }
}

/// What is running, what needs you, and — in the capsule's popover — what was said. The popover
/// draws all of it; the Activity window draws the first part as the band above Events' timeline,
/// which lists what was said itself. Both read ``ActivityCenter``.
public struct ActivityNowView: View {
    let runs: [ProgressCapsuleListedRun]
    @ObservedObject var center: ActivityCenter
    /// The cloud app status, whose rows the band lists.
    @ObservedObject var cloudApps: CloudAppMonitor
    /// One-way sync, whose running pass is listed under the runs.
    @ObservedObject var oneWay: OneWaySyncController
    /// Why writes wait while a long run goes; a row's Undo waits too.
    let runWriteLock: String?
    /// The popover's foot, "Open as Window"; the window itself has none.
    let onOpenWindow: (() -> Void)?
    /// What "2 min ago" is counted from: the host's timeline tick.
    let now: Date

    public init(runs: [ProgressCapsuleListedRun], center: ActivityCenter, runWriteLock: String?,
                now: Date = Date(), cloudApps: CloudAppMonitor = .shared, oneWay: OneWaySyncController = .shared,
                onOpenWindow: (() -> Void)? = nil) {
        self.runs = runs + [oneWay.listedRun].compactMap { $0 }
        self.oneWay = oneWay
        self.center = center
        self.cloudApps = cloudApps
        self.runWriteLock = runWriteLock
        self.onOpenWindow = onOpenWindow
        self.now = now
    }

    public var body: some View {
        if let onOpenWindow {
            popover(onOpenWindow)
        } else {
            window
        }
    }

    /// The capsule's popover: one column, the capsule's width, as tall as its rows to a point.
    private func popover(_ onOpenWindow: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            running(fillsWidth: false)
            Divider()
            // One-way sync's rows: what needs you, and what is for your information.
            if !center.oneWaySync.rows.isEmpty {
                // The popover hangs from the main window's toolbar: its sheets open there. Capped as
                // Recent is, so a long list never pushes Open as Window off the screen.
                ScrollView { OneWaySyncNowRows(center: center, host: .main) }
                    .frame(maxHeight: 320)
                    .fixedSize(horizontal: false, vertical: true)
                Divider()
            }
            if !cloudApps.notices.isEmpty {
                CloudAppNoticeRows(monitor: cloudApps)
                Divider()
            }
            recentHeader
            if center.recent.isEmpty {
                nothingYet
            } else {
                ScrollView { recentRows }
                    .frame(maxHeight: 360)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                Spacer()
                Button("Open as Window", action: onOpenWindow)
                    .buttonStyle(.link)
            }
            .scaledFont(.system(size: 11))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
        }
        .frame(width: ProgressCapsuleRunList.width, alignment: .leading)
    }

    /// The band above Events' timeline: the popover's first sections at the window's width. The
    /// window caps its height and scrolls it, so the timeline always keeps room.
    private var window: some View {
        VStack(alignment: .leading, spacing: 0) {
            running(fillsWidth: true)
            // One-way sync's saved rows: what needs you first, under what runs.
            if !center.oneWaySync.rows.isEmpty {
                Divider()
                OneWaySyncNowRows(center: center, host: .activity)
            }
            // A cloud app not syncing: information, under what runs.
            if !cloudApps.notices.isEmpty {
                Divider()
                CloudAppNoticeRows(monitor: cloudApps)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private func running(fillsWidth: Bool) -> some View {
        if runs.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ActivitySectionHeading("Running")
                Text("Nothing running")
                    .scaledFont(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
                    .padding(.top, 2)
            }
        } else {
            // The window is wide and opened to read, so only the popover's list takes the runs' keys.
            ProgressCapsuleRunList(runs: runs, fillsWidth: fillsWidth, takesKeys: !fillsWidth)
        }
    }

    private var recentHeader: some View {
        HStack(alignment: .lastTextBaseline) {
            ActivitySectionHeading("Recent")
            Spacer()
            if !center.recent.isEmpty {
                Button("Clear…") { if ActivityCenter.confirmClearMessages() { center.clear() } }
                    .buttonStyle(.link)
                    .controlSize(.small)
                    .padding(.trailing, 12)
                    .padding(.bottom, 4)
                    .help("Clear every message, earlier sessions’ too — runs keep their records in Events, and the log its lines")
            }
        }
    }

    private var nothingYet: some View {
        Text("Nothing yet")
            .scaledFont(.system(size: 12))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
            .padding(.top, 2)
    }

    private var recentRows: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(center.recent.enumerated()), id: \.element.id) { index, message in
                if index > 0 { Divider().padding(.leading, 12) }
                ActivityMessageRow(message: message, center: center, runWriteLock: runWriteLock, time: .age(now: now))
                    .background(message.id == center.highlighted
                                ? RoundedRectangle(cornerRadius: Radius.chip).fill(LiquidGlassHue.stored().accentColor.opacity(0.14))
                                : nil)
                    // A capsule message arriving while Activity is open flashes its row once. A
                    // fade, so Reduce Motion keeps it.
                    .keyframeAnimator(initialValue: 0.0, trigger: center.flashes) { row, glow in
                        row.background(RoundedRectangle(cornerRadius: Radius.chip)
                            .fill(LiquidGlassHue.stored().accentColor.opacity(message.id == center.flashedRow ? glow : 0)))
                    } keyframes: { _ in
                        LinearKeyframe(0.22, duration: 0.15)
                        LinearKeyframe(0, duration: 1.45)
                    }
                    .id(message.id)
            }
        }
    }
}

/// One message, in full: its sentence and detail line, when, and its buttons. Recent's row in the
/// capsule's popover, and a message's row in Activity's Events, where it also leads a run's row:
/// `extra` puts the run's records toggle and its Undo… before the message's own buttons. Its own
/// Undo is live only while its step is the newest.
public struct ActivityMessageRow<Extra: View>: View {
    let message: ActivityMessage
    @ObservedObject var center: ActivityCenter
    let runWriteLock: String?
    let time: Time
    /// The message's own Undo, by its step. Off where a run's Undo… stands in for it.
    let showsUndo: Bool
    let extra: Extra

    /// How a row says when: "2 min. ago" in the popover, which ticks, or the time of day in Events,
    /// whose day headers carry the date and which never redraws on a clock.
    public enum Time {
        case age(now: Date)
        case clock
    }

    public init(message: ActivityMessage, center: ActivityCenter, runWriteLock: String?, time: Time,
                showsUndo: Bool = true, @ViewBuilder extra: () -> Extra) {
        self.message = message
        self.center = center
        self.runWriteLock = runWriteLock
        self.time = time
        self.showsUndo = showsUndo
        self.extra = extra()
    }

    /// "2 min. ago", counted from the host's tick, so a row's age moves with the clock.
    static func age(of date: Date, now: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return now.timeIntervalSince(date) < 5 ? "now" : formatter.localizedString(for: date, relativeTo: now)
    }

    private var when: String {
        switch time {
        case .age(let now): return Self.age(of: message.date, now: now)
        case .clock: return message.date.formatted(date: .omitted, time: .shortened)
        }
    }

    /// In Events a row holds controls of its own beside the message's, so VoiceOver reaches each.
    private var inEvents: Bool {
        if case .clock = time { return true }
        return false
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            // A stop is grey whatever it saved: the reader ended it.
            Image(systemName: message.isStopped ? "stop.circle.fill" : Self.symbol(message.severity))
                .foregroundStyle(message.isStopped ? AnyShapeStyle(.secondary) : AnyShapeStyle(Self.tint(message.severity)))
                .frame(width: 18)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(message.message)
                        .scaledFont(.system(size: 12, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    if message.repeats > 1 {
                        Text("×\(message.repeats)")
                            .scaledFont(.system(size: 11, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 6)
                    Text(when)
                        .scaledFont(.system(size: 10.5))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
                if let detail = message.detail {
                    Text(detail)
                        .scaledFont(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                actions
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .accessibilityElement(children: inEvents ? .contain : .combine)
    }

    @ViewBuilder private var actions: some View {
        let followUps = message.followUps
        let hasUndo = showsUndo && message.undoStep != nil
        let linksToEvents = !inEvents && message.runId != nil
        if hasUndo || !followUps.isEmpty || linksToEvents || message.source == .window || Extra.self != EmptyView.self {
            HStack(spacing: 6) {
                extra
                if hasUndo {
                    let refusal = runWriteLock ?? center.undoRefusal(for: message)
                    Button {
                        center.undo(message)
                    } label: {
                        Label("Undo", systemImage: "arrow.uturn.backward")
                    }
                    .disabled(refusal != nil)
                    .help(refusal ?? "Undo this operation")
                }
                ForEach(Array(followUps.enumerated()), id: \.offset) { _, followUp in
                    let here = PaneToolResult.stillThere(followUp.paths)
                    Button(followUp.title) { open(followUp, here: here) }
                        .disabled(here.isEmpty && !Self.isDownload(followUp))
                        .help(here.isEmpty && !Self.isDownload(followUp)
                              ? PaneToolResult.goneMessage(followUp.paths) : followUp.help)
                }
                if linksToEvents {
                    Button("Show in Events") {
                        center.popoverIsOpen = false
                        center.openWindow(highlighting: message.id)
                    }
                    .buttonStyle(.link)
                    .help("This run’s row in Activity’s Events, with its files")
                }
                if message.source == .window {
                    Button("Show in Log") { center.doors.showInLog(message.span) }
                        .buttonStyle(.link)
                        .help("The log, narrowed to the minutes around this message")
                }
            }
            .controlSize(.small)
            .scaledFont(.system(size: 11))
        }
    }

    private func open(_ followUp: OperationBanner.FollowUp, here: [String]) {
        switch followUp {
        case .openInEdit: if let path = here.first { center.doors.openInEdit(path) }
        case .revealInBrowse: center.doors.reveal(here)
        case .download(let path): center.doors.download(path)
        case .reviewOneWaySyncSetup: OneWaySyncController.shared.resumeSetup()
        }
    }

    /// A door that goes to no file: never greyed as gone.
    private static func isDownload(_ followUp: OperationBanner.FollowUp) -> Bool {
        switch followUp {
        case .download, .reviewOneWaySyncSetup: return true
        default: return false
        }
    }

    static func symbol(_ severity: OperationBanner.Severity) -> String {
        switch severity {
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    static func tint(_ severity: OperationBanner.Severity) -> Color {
        switch severity {
        case .success: return SemanticColor.success
        case .warning: return SemanticColor.warning
        case .error: return SemanticColor.error
        }
    }
}

extension ActivityMessageRow where Extra == EmptyView {
    public init(message: ActivityMessage, center: ActivityCenter, runWriteLock: String?, time: Time,
                showsUndo: Bool = true) {
        self.init(message: message, center: center, runWriteLock: runWriteLock, time: time,
                  showsUndo: showsUndo) { EmptyView() }
    }
}
