import AppKit
import Combine
import Design
import Events
import Foundation
import Sync
import UserNotifications

/// What one-way sync's pill in Compare's differences bar says: the first rung of the ladder that applies.
public enum OneWaySyncLadder: Equatable, Sendable {
    case stopped(String)
    case needsYou(Int)
    case paused(since: Date)
    case syncing(String)
    /// The folder watcher saw this many items change since the last sync; it only suggests a sync.
    case changes(Int, since: Date)
    /// FSEvents couldn't say what changed since the last sync (its history lost, a synced folder
    /// itself moved), so a number would claim more than it knows.
    case changesMayBeWaiting(since: Date)
    /// Nothing else changed, but this many files gone from iCloud are still in Dropbox: a sync run
    /// from `after` on removes their copies.
    case deletions(Int, after: Date)
    case upToDate(asOf: Date, skipped: Int)
    case syncedByAnotherMac(lastSync: Date?)
    /// Set up, nothing synced yet.
    case notYetSynced

    public var isProblem: Bool {
        switch self {
        case .stopped, .needsYou: return true
        default: return false
        }
    }

    /// The changes or deletions known to wait for a sync; nil for any other state.
    var changeCount: Int? {
        switch self {
        case .changes(let count, _), .deletions(let count, _): return count
        default: return nil
        }
    }

    public func title(now: Date = Date()) -> String {
        switch self {
        case .stopped(let why): return why
        case .needsYou(let count): return count == 1 ? "1 needs you" : "\(count) need you"
        case .paused(let since): return "Paused since \(Self.clock(since, now: now))"
        case .syncing(let what): return what
        case .changes(let count, let since):
            return (count == 1 ? "1 change" : "\(count.formatted()) changes") + " since \(Self.clock(since, now: now))"
        case .changesMayBeWaiting: return "Changes may be waiting"
        case .deletions(let count, let after):
            return Self.deletions(count, after: after, now: now)
        case .upToDate(let asOf, let skipped):
            return "Up to date as of \(Self.clock(asOf, now: now))" + (skipped > 0 ? " · \(skipped) skipped" : "")
        case .syncedByAnotherMac(let last):
            guard let last else { return "Synced by another Mac" }
            return "Synced by another Mac · \(Self.ago(last, now: now))"
        case .notYetSynced: return "One-way sync not run yet"
        }
    }

    /// "3 deletions to sync", or "3 deletions can sync after 14:02" within their 30 minutes.
    static func deletions(_ count: Int, after: Date, now: Date) -> String {
        (count == 1 ? "1 deletion" : "\(count.formatted()) deletions")
            + (now >= after ? " to sync" : " can sync after \(clock(after, now: now))")
    }

    /// 14:02 today, else "30 Oct, 14:02".
    static func clock(_ date: Date, now: Date) -> String {
        let format = Calendar.current.isDate(date, inSameDayAs: now) ? Date.FormatStyle(date: .omitted, time: .shortened)
            : Date.FormatStyle(date: .abbreviated, time: .shortened)
        return date.formatted(format)
    }

    static func ago(_ date: Date, now: Date) -> String {
        let minutes = Int(max(0, now.timeIntervalSince(date)) / 60)
        if minutes < 60 { return "\(max(1, minutes)) min ago" }
        if minutes < 48 * 60 { return "\(minutes / 60) h ago" }
        return "\(minutes / (24 * 60)) days ago"
    }
}

/// How far a running pass is: the look's counts while it compares, then the steps written.
public enum OneWaySyncPassProgress: Equatable, Sendable {
    case comparing(OneWaySyncLookProgress)
    case syncing(done: Int, of: Int)
}

/// A sheet one-way sync opens, from Activity's Events, Settings or the toolbar.
public enum OneWaySyncSheet: Identifiable, Equatable {
    /// Setup, or *Review First Run…* (`replacing` an earlier sync's record).
    case setup(replacing: Bool)
    /// *Choose Folders…*, from Settings.
    case chooseFolders
    /// The sync at a glance: its pair, how it stands, what needs you, Sync Now and Pause — from
    /// the differences bar's pill and Compare's sidebar.
    case overview
    /// *Review…* for the removal limit: in one folder, or across all.
    case review(folder: String?)
    case chooseVersion(OneWaySyncWait.Subject)
    case renameICloud(OneWaySyncWait.Subject)
    case reverse(UUID)
    case chooseItemsToEmpty
    case stoppedFiles
    /// The many file rows of one folder, folded into one.
    case group(String)
    /// After a takeover: the Dropbox-only files, each to move to SyncCloud Removed or keep.
    case reviewDropboxOnly

    public var id: String {
        switch self {
        case .setup(let replacing): return "setup:\(replacing)"
        case .chooseFolders: return "folders"
        case .overview: return "overview"
        case .review(let folder): return "review:\(folder ?? "")"
        case .chooseVersion(let subject): return "version:\(subject)"
        case .renameICloud(let subject): return "rename:\(subject)"
        case .reverse(let id): return "reverse:\(id)"
        case .chooseItemsToEmpty: return "empty"
        case .stoppedFiles: return "stopped"
        case .group(let folder): return "group:\(folder)"
        case .reviewDropboxOnly: return "takeover"
        }
    }
}

/// The window a sheet opens over: the one whose button opened it.
public enum OneWaySyncSheetHost: Equatable, Sendable {
    case main
    case activity
}

/// Which side of the sync a pane shows (the panes' role chips).
public enum OneWaySyncPaneRole: Equatable, Sendable {
    case source
    case copy

    /// Whether the panes, by their folders' roles, show the sync's two sides: one in iCloud's,
    /// the other in Dropbox's, either way round. Only then does Compare compare what the sync
    /// copies, so only then do its lines (VW5) and pill (VW6) belong.
    public static func panesShowBothSides(_ roles: [OneWaySyncPaneRole?]) -> Bool {
        roles.contains(.source) && roles.contains(.copy)
    }
}

/// What setup has chosen so far: the two parents and what is in them.
public struct OneWaySyncSetupDraft: Sendable {
    public var iCloudParent: URL
    public var dropboxParent: URL
    public var dropboxAccount: URL?
    public var iCloud: OneWaySyncSideListing
    public var dropbox: OneWaySyncSideListing
    public var choices: [OneWaySyncFolderChoice]
    /// Why these parents can't be used, or nil.
    public var problem: String?
    /// The files directly in iCloud's parent that would sync if ticked, by name.
    public var looseFiles: [String] = []
}

/// The manual Sync Now: the one place the app drives one-way sync from. Setup and its first run,
/// *Sync Now*, the answers to Now's rows, Settings' controls, and what the toolbar, the Compare
/// strip and the panes say about it. No automatic trigger: a pass runs only when asked.
///
/// The work itself is `Sync`'s (`OneWaySyncRun`, `OneWaySyncAnswers`), off the main thread; this
/// holds the saved state as last read, the lock, the watcher that tells the Dropbox gate what is
/// still arriving, and the rows.
@MainActor
public final class OneWaySyncController: ObservableObject {
    public static let shared = OneWaySyncController()

    @Published public private(set) var record: OneWaySyncRecord? {
        didSet {
            savedEdits &+= 1
            if record != oldValue {
                dropboxKeys = nil
                syncedCopies = [:]
                compareCarry = compareMemo?.byID ?? compareCarry
                compareMemo = nil
                scopeMade = nil
                judgeChangesAgain()
                listsShown = [:]
                noteDeletionsWaiting()
            }
        }
    }
    /// The files gone from iCloud whose Dropbox copies are still there, counted once per record:
    /// the ladder asks at every render.
    private(set) var deletionsWaiting: OneWaySyncDeletionsWaiting?
    /// Redraws the ladder as each of them comes due.
    private var deletionsDue: Task<Void, Never>?
    private(set) var deletionsCheck: Task<Void, Never>?
    /// Counts every change of what a reload reads (the record, its first run and state, the
    /// files you stopped syncing), so a read made off the main thread can tell it was overtaken.
    private var savedEdits = 0
    /// The record's Dropbox names, folded once for `refusal(forChanging:)` and `iCloudFile(forDropbox:)`;
    /// nil until the first lookup after the record changes. The row menu asks both on every click
    /// (AppKit reads a clicked row's menu on mouse-down, and the new selection builds it again),
    /// and folding all ~19,000 names each time took 32 ms a call, six calls a click.
    private var dropboxKeys: OneWaySyncDropboxKeys?
    /// How many times `dropboxKeys` was built, for the tests that pin when it is.
    private(set) var dropboxKeyBuilds = 0
    /// `isSyncedCopy`'s answers by path, until the record changes.
    private var syncedCopies: [String: Bool] = [:]
    /// Compare's rows sorted by what the sync does with them (`differenceGroups`); nil once the
    /// record or the files stopped change.
    var compareMemo: OneWaySyncCompareMemo?
    /// The rows sorted before the record last changed, which a scan older than the last sync keeps
    /// (`differenceGroups`); nil once a scan is newer.
    var compareCarry: [UUID: OneWaySyncDifferenceGroup]?
    /// How many times `differenceGroups` built a sorter, for the tests that pin when it does.
    var compareSorterBuilds = 0
    @Published public private(set) var state: OneWaySyncSavedState? { didSet { savedEdits &+= 1 } }
    /// Choose Folders opened from the loose files' row (*Add to Sync…*): their row starts ticked.
    @Published public var chooseFoldersForLooseFiles = false
    @Published public private(set) var exclusions = OneWaySyncExclusions() {
        didSet {
            savedEdits &+= 1
            if exclusions != oldValue { compareMemo = nil; compareCarry = nil; scopeMade = nil; judgeChangesAgain() }
        }
    }
    @Published public private(set) var firstRun: UUID? { didSet { savedEdits &+= 1 } }
    /// What stops the whole sync now, from the last pass or start check.
    @Published public internal(set) var stop: OneWaySyncStopReason?
    /// The Mac Dropbox's marker names, when it isn't this one.
    @Published public private(set) var otherMac: OneWaySyncMacMarker?
    /// What a pass is doing now; nil while none runs.
    @Published public internal(set) var activity: String?
    /// The last pass's look: what the sheets of Events' rows read until a fresher one.
    @Published public private(set) var lastLook: OneWaySyncLook? { didSet { listsShown = [:] } }
    /// The look of the sync running now, once it has one: what *Show Them* shows from while the
    /// sync applies, before `lastLook` is set at its end.
    var lookThisRun: OneWaySyncLook? { didSet { listsShown = [:] } }
    /// The row whose *Show Them* is waiting for a look, so it says so and isn't asked twice.
    @Published public internal(set) var finding: String?
    /// The rows whose *Show Them* list is open (OW10), by row id: the overview's rows and
    /// Activity's agree.
    @Published public internal(set) var shownRows: Set<String> = []
    /// The open lists' files, by row, for the look shown now: mapped once per look rather than at
    /// every render, which a running pass's bar asks for several times a second (20,000 paths
    /// took about 130 ms to map). Emptied whenever the look, the record or running changes.
    var listsShown: [String: OneWaySyncShownList] = [:]
    /// How far the running pass is, for the overview's bar (OW9): the look's counts while it
    /// compares, the steps written once it syncs; nil while none runs or before it counts.
    @Published public internal(set) var passProgress: OneWaySyncPassProgress?
    /// The contents setup's checks read, kept as each file is read (a stopped check's too), for
    /// the next check and for the run *Start Syncing* begins: taken by that run's look, so the
    /// first run doesn't read every file again.
    let setupReads = OneWaySyncSetupReads()
    var previewContents: OneWaySyncReadContents { setupReads.contents }
    /// Setup's check: what the first sync would do for the folders and settings asked, read
    /// while the sheet is on any step, or with it closed (*Check in Background*).
    @Published public internal(set) var setupCheck: OneWaySyncSetupCheck?
    var setupCheckTask: Task<Void, Never>?
    /// The setup sheet as it was left by *Check in Background*, for reopening where it was;
    /// nil while the sheet is open, or no setup waits.
    @Published public internal(set) var setupAway: OneWaySyncSetupAway?
    /// Counts the checks that ended while setup was away: the window's banner shows each.
    @Published public internal(set) var setupReadyCount = 0
    /// Told when a check ends with setup away: the app posts a notification.
    public var onSetupReady: ((_ words: String, _ notify: Bool) -> Void)?
    /// What Events lists as skipped: the last look's, or until a pass looks, what the record knows
    /// Dropbox refused.
    public var skippedCount: Int { lastLook?.skipped.count ?? record?.refused.count ?? 0 }
    @Published public var sheet: OneWaySyncSheet?
    /// Where `sheet` opens.
    @Published public internal(set) var sheetHost: OneWaySyncSheetHost = .main
    /// Why this copy of SyncCloud may not sync at all (a build outside /Applications, a test host).
    public let refusal: OneWaySyncLaunchRefusal?

    public let store: OneWaySyncStore?
    let center: ActivityCenter
    let cloudApps: CloudAppMonitor
    /// Where the writer stages copies, and what Turn Off and each pass empty. A test passes its own,
    /// so it never empties the staging folder of the app running on this Mac.
    let staging: URL
    private var lock: OneWaySyncProcessLock?
    private var watcher: FolderWatcher?
    private var arrivals = OneWaySyncArrivals()
    /// What changed in the synced folders since the last completed sync, and the watcher on both
    /// sides that feeds it (its own replay history, so a relaunch catches up).
    public let changes: OneWaySyncChangeCount
    @Published public private(set) var changeTally = OneWaySyncChangeCount.Tally()
    private var changesWatcher: FolderWatcher?
    /// The event id the running pass started at: what changed before it is that pass's to sync.
    private var passStartedAt: UInt64 = 0
    private var running: Task<Void, Never>? { didSet { listsShown = [:] } }
    /// Asked between a pass's steps, off the main thread: Pause and Stop reach a pass that writes.
    private let stopFlag = OneWaySyncStopFlag()
    /// An answer is writing: no pass starts until it is done, and no second answer.
    @Published public internal(set) var isAnswering = false
    /// Why a folder's last answer didn't go through, by folder: said on that folder's rows that
    /// offer the button answered, until an answer for it goes through or no such row is left.
    var answerFailures: [String: OneWaySyncRows.AnswerFailure] = [:]
    /// When the setup sheet opened: Start needs Dropbox running and quiet since.
    public private(set) var setupOpenedAt: Date?

    public init(store: OneWaySyncStore? = OneWaySyncStore.defaultDirectory().map(OneWaySyncStore.init),
                center: ActivityCenter = .shared, cloudApps: CloudAppMonitor = .shared,
                refusal: OneWaySyncLaunchRefusal? = OneWaySyncLaunchGate.refusalForThisProcess(),
                staging: URL = OneWaySyncPlaces.defaultStaging()) {
        self.store = store
        self.staging = staging
        self.center = center
        self.cloudApps = cloudApps
        self.refusal = refusal
        changes = OneWaySyncChangeCount(fileURL: store?.changesURL)
        changeTally = changes.tally
        // The ladder reads Now's rows: whoever shows it (the pill, and what the bar reserves for
        // it) hears a change of rows as a change of the controller.
        rowsWatch = center.$oneWaySync.dropFirst().sink { [weak self] board in
            self?.objectWillChange.send()
            // A list closes with its row (answered, cleared, dismissed), so the row raised again
            // later doesn't come back open. Rows are updated in place, never dropped and raised.
            MainActor.assumeIsolated { self?.closeListsWithout(board) }
        }
    }

    private var rowsWatch: AnyCancellable?

    // MARK: State

    public var isSetUp: Bool { record != nil }
    public var isPaused: Bool { state?.pausedSince != nil }
    public var isRunning: Bool { running != nil }

    /// The pill's rung (the page's ladder), or nil before setup.
    public var ladder: OneWaySyncLadder? {
        if let otherMac { return .syncedByAnotherMac(lastSync: otherMac.lastSyncAt.map { Date(timeIntervalSince1970: TimeInterval($0)) }) }
        guard isSetUp || stop != nil else { return nil }
        if let stop { return .stopped(OneWaySyncRows.stop(stop, at: Date()).title) }
        // A stop saved from before a relaunch, or one only a pass's rows raise (over the limit
        // across folders), is still the whole sync stopped.
        if let row = center.oneWaySync.needsYou.first(where: { $0.id.hasPrefix(OneWaySyncRows.stopPrefix) }) { return .stopped(row.title) }
        let waiting = center.oneWaySync.needsYou.count
        if waiting > 0 { return .needsYou(waiting) }
        if let since = state?.pausedSince { return .paused(since: Date(timeIntervalSince1970: TimeInterval(since))) }
        if let activity { return .syncing(activity) }
        if let last = state?.lastSyncAt {
            let asOf = Date(timeIntervalSince1970: TimeInterval(last))
            if changeTally.isUnknown { return .changesMayBeWaiting(since: asOf) }
            // What Sync Now would do, first: the deletions past their 30 minutes count with the
            // rest; the others are said only when they are all there is.
            let now = Date(), due = deletionsWaiting?.due(at: now) ?? 0
            if changeTally.count > 0 { return .changes(changeTally.count + due, since: asOf) }
            if let since = deletionsWaiting?.lastDue(at: now) { return .deletions(due, after: since) }
            if let deletionsWaiting { return .deletions(deletionsWaiting.count, after: deletionsWaiting.allDueAt) }
            return .upToDate(asOf: asOf, skipped: skippedCount)
        }
        return .notYetSynced
    }

    private func noteDeletionsWaiting() {
        deletionsWaiting = record.flatMap { OneWaySyncDeletionsWaiting($0) }
        redrawWhenNextIsDue()
        checkDeletionsWaiting()
    }

    /// Reads the disk, off the main thread, for what of the record's deletions still waits: one put
    /// back since isn't one. Asked when the record changes and when the watcher hears of a change.
    func checkDeletionsWaiting() {
        deletionsCheck?.cancel()
        deletionsCheck = nil
        guard let record, record.files.contains(where: { $0.iCloudGoneSince != nil }) else { return }
        let places = places(for: record)
        deletionsCheck = Task { [weak self] in
            let waiting = await Task.detached(priority: .utility) { OneWaySyncDeletionsWaiting(record, places: places) }.value
            guard !Task.isCancelled, let self, waiting != self.deletionsWaiting else { return }
            self.objectWillChange.send()
            self.deletionsWaiting = waiting
            self.redrawWhenNextIsDue()
        }
    }

    private func redrawWhenNextIsDue() {
        deletionsDue?.cancel()
        deletionsDue = nil
        guard let next = deletionsWaiting?.nextDue(after: Date()) else { return }
        deletionsDue = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow) + 1))
            guard !Task.isCancelled else { return }
            self?.objectWillChange.send()
            self?.redrawWhenNextIsDue()
        }
    }

    /// Whether the files directly in the parents sync.
    public var syncsLooseFiles: Bool { record?.looseFiles != nil }

    /// "4 folders · 3 need you", for the Compare strip and Settings; "4 folders + files directly in
    /// Documents" while those sync too.
    public var summary: String {
        guard let record else { return "Not set up" }
        var what = record.syncedFolders.count == 1 ? "1 folder" : "\(record.syncedFolders.count) folders"
        if record.looseFiles != nil {
            let loose = "files directly in \(OneWaySyncRows.parentName(record))"
            what = record.syncedFolders.isEmpty ? loose.prefix(1).uppercased() + loose.dropFirst() : what + " + " + loose
        }
        var parts = [what]
        if otherMac == nil, refusal == nil { parts.append("this Mac syncs") }
        let waiting = center.oneWaySync.needsYou.count
        if waiting > 0 { parts.append(waiting == 1 ? "1 needs you" : "\(waiting) need you") }
        return parts.joined(separator: " · ")
    }

    /// Why *Sync Now* can't run now, or nil.
    public var syncNowRefusal: String? {
        if refusal != nil { return "Only SyncCloud in Applications syncs" }
        if record == nil { return "Set up one-way sync first" }
        if isPaused { return Self.pausedRefusal }
        if isRunning { return "A sync is running" }
        if isAnswering { return "Wait for the change you asked for to finish" }
        if otherMac != nil { return "Another Mac syncs this — Sync From This Mac Instead to take it over" }
        return nil
    }

    /// Whether a row's answer that is recorded by the pass after it may be given now. Not while
    /// paused: the answer would write, the pass after it is refused, and the row would stay up
    /// saying nothing.
    public var answersAllowed: Bool { !isPaused }

    /// The row buttons whose answer only a pass after it records and takes off the row: their own
    /// write, or a sheet that writes, then Sync Now. Answers that take their row off themselves
    /// (Stop Syncing a folder, Rename Dropbox’s Too, Move to SyncCloud Removed, Create in Dropbox &
    /// Sync) and those that only look or open something are left out.
    nonisolated static let answersAPassRecords: Set<OneWaySyncNoticeButton> = [
        .matchICloud, .chooseAVersion, .renameIClouds, .stopSyncingThisFile, .downloadFolderList, .review,
    ]

    /// Why `button`'s answer can't be given now, or nil: the help on the disabled button.
    public func answerRefusal(for button: OneWaySyncNoticeButton) -> String? {
        // FR61-B7: one answer at a time. An answer saves the record it read before writing, so a
        // second one given meanwhile (Stop Syncing This File during a long move) would be undone
        // by the first one's save.
        if isAnswering, Self.answersAPassRecords.contains(button) || Self.answersThatWrite.contains(button) {
            return Self.answeringRefusal
        }
        guard Self.answersAPassRecords.contains(button), !answersAllowed else { return nil }
        return Self.pausedRefusal
    }

    /// The row answers that write and record their own change, beside ``answersAPassRecords``.
    nonisolated static let answersThatWrite: Set<OneWaySyncNoticeButton> = [
        .stopSyncing, .moveToSyncCloudRemoved, .renameDropboxsToo, .createInDropboxAndSync,
    ]

    nonisolated static let answeringRefusal = "Wait for the change you asked for to finish"

    nonisolated static let pausedRefusal = "Paused — resume to sync"

    /// Says a failure that has no row line to carry it (a file's row, Turn Off): an alert in the
    /// app, a capture in a test.
    public var onProblem: @MainActor (_ message: String, _ detail: String) -> Void = { message, detail in
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        alert.alertStyle = .warning
        alert.runModal()
    }

    /// Takes a record and its state as if read from the store: a test's way in.
    func adopt(_ record: OneWaySyncRecord?, state: OneWaySyncSavedState?, firstRun: UUID? = UUID()) {
        self.record = record
        self.state = state
        self.firstRun = record == nil ? nil : firstRun
    }

    /// The two folders setup opens on: Compare's panes, when one shows iCloud and the other
    /// Dropbox. Set by whoever opens setup; nil falls back to iCloud Drive ▸ Documents and
    /// Dropbox ▸ Documents.
    public var setupPrefill: (iCloud: URL, dropbox: URL)?
    /// Opens Activity on Events, and Settings on Sync: set by the app.
    public var onOpenActivity: () -> Void = {}
    /// Opens Activity's Events on one-way sync's entries: the overview's way to the sync's History (the page's "its page").
    public var onOpenHistory: () -> Void = {}
    /// Hears the paths SyncCloud's own sync wrote, so the panes read them again: the folder
    /// watcher marks this process's writes as its own, and a pane never re-reads them by itself.
    public var onWrote: @MainActor ([String]) -> Void = { _ in }
    public var onOpenSettings: () -> Void = {}
    /// Shows files in Browse, a tab per folder with the files selected: *Show in Browse* and
    /// *Show All in Browse* on a row's list. Set by the app.
    public var onShowInBrowse: ([String]) -> Void = { _ in }

    /// Which of `paths` (the panes' folders) is in iCloud Drive and which in Dropbox, or nil
    /// unless one of each.
    public nonisolated static func prefill(fromPanes paths: [String]) -> (iCloud: URL, dropbox: URL)? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let iCloudRoots = [home + "/Library/Mobile Documents/com~apple~CloudDocs",
                           OneWaySyncDisk.canonicalPath(OneWaySyncSetup.defaultICloudParent())]
        var iCloud: URL?, dropbox: URL?
        for path in paths where !path.isEmpty {
            let expanded = (path as NSString).expandingTildeInPath
            let url = URL(fileURLWithPath: expanded, isDirectory: true)
            let canonical = OneWaySyncDisk.canonicalPath(url)
            if let account = OneWaySyncSetup.accountFolder(containing: url), account.lastPathComponent.hasPrefix("Dropbox") {
                dropbox = url
            } else if iCloudRoots.contains(where: { canonical == $0 || canonical.hasPrefix($0 + "/") || expanded.hasPrefix($0 + "/") }) {
                iCloud = url
            }
        }
        guard let iCloud, let dropbox else { return nil }
        return (iCloud, dropbox)
    }

    /// Opens setup on the folders `panes` show, when they are an iCloud and a Dropbox folder.
    public func openSetup(panes: [String], from host: OneWaySyncSheetHost = .main) {
        setupPrefill = Self.prefill(fromPanes: panes)
        open(.setup(replacing: stop != nil || otherMac != nil), from: host)
    }

    /// Opens a sheet over the window `host` names.
    public func open(_ sheet: OneWaySyncSheet, from host: OneWaySyncSheetHost) {
        sheetHost = host
        self.sheet = sheet
    }

    // MARK: Launch

    /// Reads what is saved and starts listening for Dropbox's changes. At launch.
    public func start() { start(launchRead: .shared) }

    /// ``start()``, taking what `launchRead` read for this store instead of reading it again.
    func start(launchRead: OneWaySyncLaunchRead) {
        reload(using: store.flatMap(launchRead.take(for:)))
        watchDropbox()
        statusWatch = statusWatch ?? cloudApps.$problems.sink { [weak self] _ in
            Task { @MainActor in self?.clearStopsThatCleared() }
        }
    }

    private var statusWatch: AnyCancellable?

    /// The Dropbox folders the watch was last armed for: the record's synced folders when it was
    /// armed. Set in a test process too, where no watch starts, so a test can see it re-armed.
    private(set) var dropboxFoldersWatched: [String] = []

    /// A whole-sync stop whose cause has gone (Dropbox opened again, its uploads caught up,
    /// iCloud back) clears at once, and the pill with it.
    func clearStopsThatCleared() {
        let stops = center.oneWaySync.rows.map(\.id).filter { $0.hasPrefix(OneWaySyncRows.stopPrefix) }
        guard !stops.isEmpty else { return }
        let cleared = OneWaySyncRows.stopsCleared(stops, status: cloudApps.statusModel,
                                                  dropboxParent: record.map { places(for: $0).dropboxParent.path }, now: Date())
        guard !cleared.isEmpty else { return }
        center.clearOneWaySync(cleared)
        if let stop, cleared.contains(OneWaySyncRows.stop(stop, at: Date()).id) { self.stop = nil }
        Logger.shared.info("One-way sync: \(cleared.count == 1 ? "a stop" : "\(cleared.count) stops") cleared on its own: "
                           + cleared.map { String($0.dropFirst(OneWaySyncRows.stopPrefix.count)) }.joined(separator: ", "))
    }

    /// Starts reading what one-way sync saved, off the main thread, for ``start()`` to take about
    /// a second later: at the app's start. Not in a copy that may not sync, which never starts.
    public nonisolated static func beginLaunchRead() {
        guard OneWaySyncLaunchGate.refusalForThisProcess() == nil, let directory = OneWaySyncStore.defaultDirectory() else { return }
        OneWaySyncLaunchRead.shared.begin(OneWaySyncStore(directory: directory))
    }

    /// Reads the record, the state and the exclusions again, here: for an answer that needs them
    /// at once. A pass reads them off the main thread, with ``reloadOffMain()``.
    public func reload() { reload(using: nil) }

    /// `launchRead`: the launch's read of the store, used in place of reading it here. It was read
    /// with nothing held, so only while nothing is.
    private func reload(using launchRead: OneWaySyncSavedRead?) {
        guard let store else { return }
        use((record == nil ? launchRead : nil) ?? readSaved(store, reloadAccount))
    }

    /// ``reload()``, read off the main thread: at the end of a pass.
    func reloadOffMain() async {
        guard let store else { return }
        use(await readOffMain(store, account: reloadAccount))
    }

    /// The Dropbox account a reload checks the record against.
    private var reloadAccount: String {
        record?.binding.dropboxAccountFolder ?? OneWaySyncSetup.dropboxAccountFolder()?.path ?? ""
    }

    /// How the store is read; a test's way in, to see where.
    var readSaved: @Sendable (OneWaySyncStore, String) -> OneWaySyncSavedRead = { OneWaySyncSavedRead.read($0, account: $1) }

    /// Reads what is saved off the main thread. A pass read the record twice on the main thread,
    /// at its start and its end: 7 MB of JSON for 16 folders, ~90 ms each on a quiet Mac. Read
    /// again here if what it reads changed meanwhile (Pause or a setting, mid-pass, saves the
    /// state): that read began before the save and would undo it.
    private func readOffMain(_ store: OneWaySyncStore, account: String) async -> OneWaySyncSavedRead {
        let edits = savedEdits
        let read = readSaved
        let saved = await Task.detached(priority: .userInitiated) { read(store, account) }.value
        return savedEdits == edits ? saved : readSaved(store, account)
    }

    /// Takes what was read: the record, its first run and state, the files you stopped syncing,
    /// and which Mac Dropbox's marker names.
    private func use(_ read: OneWaySyncSavedRead) {
        switch read.saved {
        case .ready(let record, let firstRun, let state):
            self.record = record
            self.firstRun = firstRun
            self.state = state
            if case .needsNewFirstRun = stop { stop = nil }
        case .needsNewFirstRun(let reason):
            record = nil
            state = nil
            firstRun = nil
            // A record that was there and no longer fits says so, with its row; never having set
            // up says nothing.
            if reason != .noRecord { stopped(.needsNewFirstRun(reason)) }
        case .cannotConfirm:
            stopped(.iCloudSignedOut)
        }
        exclusions = read.exclusions ?? OneWaySyncExclusions()
        if record == nil, refusal == nil, let account = OneWaySyncSetup.dropboxAccountFolder() {
            // Never set up here: another Mac may sync the usual pair, and this one says so.
            let marker = OneWaySyncMarkerFile(folder: OneWaySyncSetup.defaultDropboxParent(account: account))
            Task { [weak self] in
                let check = await Task.detached(priority: .utility) { marker.check(hardwareID: OneWaySyncBinding.platformUUID() ?? "") }.value
                if case .otherMac(let other) = check, self?.record == nil { self?.otherMac = other }
            }
        }
        if let record {
            // Read with the record when it was ready; otherwise the record kept (iCloud signed out).
            switch read.marker ?? marker(for: record).check(hardwareID: OneWaySyncBinding.platformUUID() ?? "") {
            case .otherMac(let other): otherMac = other
            default: otherMac = nil
            }
        }
    }

    /// The Dropbox gate needs to know what is still arriving in the synced folders: a watcher on
    /// them, its own replay history, from now. Not a trigger: nothing syncs because of it. The
    /// change count's watcher follows the same folders.
    func watchDropbox() {
        watchChanges()
        watcher?.stop()
        watcher = nil
        guard let record else { dropboxFoldersWatched = []; return }
        let parent = OneWaySyncDisk.canonicalPath(URL(fileURLWithPath: record.dropboxParent.path))
        let folders = record.syncedFolders.map { parent + "/" + $0.dropboxPath }
        // While the loose files sync, the parent itself, which holds the synced folders too.
        let loose = record.looseFiles != nil ? parent : nil
        let roots = loose.map { [$0] } ?? folders
        dropboxFoldersWatched = roots
        guard refusal == nil else { return }
        let watcher = FolderWatcher(history: .userDefaults(.standard, key: "oneWaySyncWatchHistory"), latency: 0.5) { [weak self] batch in
            Task { @MainActor in self?.arrivals.note(batch, syncedFolders: folders, looseFilesIn: loose, at: Date()) }
        }
        watcher.watch(Set(roots.map(FolderWatchRoot.init)), replay: .none)
        self.watcher = watcher
    }

    /// A watcher on the synced folders on both sides, replaying what changed while SyncCloud was
    /// closed, whose batches the change count judges against the record. A suggestion only:
    /// nothing syncs because of it. Added folders replay from the stored history; a folder no
    /// longer synced stops; the others' streams are left alone.
    func watchChanges() {
        guard refusal == nil, let scope = changeScope else {
            changesWatcher?.stop()
            changesWatcher = nil
            return
        }
        if changesWatcher == nil {
            let changes = self.changes
            changesWatcher = FolderWatcher(history: .userDefaults(.standard, key: "oneWaySyncChangesWatchHistory"), latency: 0.5) { [weak self] batch in
                // Judged here, off the main thread: each item is read from disk.
                let isCounted = changes.note(batch)
                Task { @MainActor in
                    if isCounted { self?.refreshChangeTally() }
                    self?.checkDeletionsWaiting()
                }
            }
        }
        changesWatcher?.watch(Set(scope.roots.map(FolderWatchRoot.init)), replay: .stored)
    }

    /// The record and the files you stopped syncing, as the change count compares against them.
    /// Made once per record and list (a launch made it twice, a sync once or twice), its names
    /// folded off the main thread at once, before the watcher's first batch needs them.
    var changeScope: OneWaySyncChangeScope? {
        guard let record else { return nil }
        let places = places(for: record)
        if let scopeMade, scopeMade.iCloudParent == places.iCloudParent.path, scopeMade.dropboxParent == places.dropboxParent.path {
            return scopeMade
        }
        let scope = OneWaySyncChangeScope(record: record, exclusions: exclusions, iCloudParent: places.iCloudParent.path,
                                          dropboxParent: places.dropboxParent.path)
        scopeMade = scope
        scopeBuilds += 1
        Task.detached(priority: .userInitiated) { scope.fold() }
        return scope
    }

    /// ``changeScope`` as last made; nil once the record or the list changes.
    private var scopeMade: OneWaySyncChangeScope?
    /// How many times ``changeScope`` was made, for the tests that pin when it is.
    private(set) var scopeBuilds = 0

    /// The record or the files you stopped syncing changed: the count judges against them from now.
    private func judgeChangesAgain() {
        changes.use(changeScope)
        refreshChangeTally()
    }

    func refreshChangeTally() {
        let tally = changes.tally
        if tally != changeTally { changeTally = tally }
    }

    // MARK: Places

    func places(for record: OneWaySyncRecord) -> OneWaySyncPlaces {
        OneWaySyncPlaces(
            iCloudParent: URL(fileURLWithPath: OneWaySyncDisk.canonicalPath(URL(fileURLWithPath: record.iCloudParent.path)), isDirectory: true),
            dropboxParent: URL(fileURLWithPath: OneWaySyncDisk.canonicalPath(URL(fileURLWithPath: record.dropboxParent.path)), isDirectory: true),
            dropboxAccountFolder: URL(fileURLWithPath: record.binding.dropboxAccountFolder, isDirectory: true),
            staging: staging)
    }

    func marker(for record: OneWaySyncRecord) -> OneWaySyncMarkerFile { Self.marker(for: record) }

    nonisolated static func marker(for record: OneWaySyncRecord) -> OneWaySyncMarkerFile {
        OneWaySyncMarkerFile(folder: URL(fileURLWithPath: OneWaySyncDisk.canonicalPath(URL(fileURLWithPath: record.dropboxParent.path))))
    }

    static var macName: String { Host.current().localizedName ?? "This Mac" }

    // MARK: Sync Now

    /// Runs one pass: checks, waits for Dropbox to catch up, looks, applies, and says what waits.
    public func syncNow() {
        if let syncNowRefusal {
            Logger.shared.info("One-way sync: Sync Now not run: \(syncNowRefusal)")
            return
        }
        stopFlag.set(false)
        // Before any check: a change made from here on may be after the look, and is read again
        // against the record this pass saves.
        passStartedAt = FolderWatcher.currentEventId()
        // What this process writes into Dropbox meanwhile is the pass's own, not a change of yours.
        changes.holdOwnWrites(on: .dropbox, until: .distantFuture)
        running = Task { [weak self] in
            await self?.pass()
            self?.running = nil
            self?.activity = nil
            self?.passProgress = nil
            self?.releaseOwnWrites(on: .dropbox)
        }
    }

    /// Stops a pass: one waiting stops at once, one writing after the step it is on. What is
    /// left waits for the next Sync Now.
    public func cancel() {
        if isRunning { Logger.shared.info("One-way sync: the sync running was stopped") }
        stopFlag.set(true)
        running?.cancel()
    }

    /// Where a pass's time went, for its log line: the checks, Dropbox catching up, the look, the
    /// writes and the wait for uploads.
    private var timings: [(String, Duration)] = []
    private var lap = ContinuousClock.now

    private func mark(_ phase: String) {
        let now = ContinuousClock.now
        timings.append((phase, now - lap))
        lap = now
    }

    private func pass() async {
        guard let store else { return }
        timings = []
        lap = .now
        Logger.shared.info("One-way sync: sync starting")
        activity = "Checking"
        guard let (startRecord, firstRun, state) = await startCheck() else { return }
        var checked = startRecord
        // A lost list of files you stopped syncing would sync them over the copies you kept.
        guard case .ready(let exclusions) = store.loadExclusions() else {
            return stopped(.failed("the list of files you stopped syncing couldn’t be read (\(store.exclusionsURL.path)); "
                                   + "it is kept as it is, and syncing waits until it can be read or is removed"))
        }
        self.exclusions = exclusions
        if let problem = OneWaySyncSetup.parentProblem(checked.iCloudParent) ?? OneWaySyncSetup.parentProblem(checked.dropboxParent) {
            return stopped(.parentMoved(problem))
        }
        // A parent macOS won't let SyncCloud read lists as empty: every synced folder would read
        // as moved or deleted.
        let parents = places(for: checked)
        let unreadable = await Task.detached(priority: .userInitiated) {
            [("iCloud", parents.iCloudParent), ("Dropbox", parents.dropboxParent)].first {
                (try? FileManager.default.contentsOfDirectory(atPath: $0.1.path)) == nil
            }
        }.value
        if let (side, parent) = unreadable { return stopped(.noAccess(folder: "\(side) ▸ \(parent.lastPathComponent)")) }
        mark("checks")
        guard await dropboxCaughtUp(dropboxParent: places(for: checked).dropboxParent.path) else { return }
        mark("Dropbox gate")
        // What the last pass didn't hear from Dropbox, read first: a copy refused since is
        // skipped from now on, and Dropbox still full stops this pass before it writes more.
        if !checked.pendingUploads.isEmpty {
            let parent = places(for: checked).dropboxParent
            let check = await OneWaySyncRun.recheckPending(checked, dropboxParent: parent, now: Date())
            if check.record != checked {
                do {
                    try store.saveRecord(check.record, firstRun: firstRun)
                    checked = check.record
                    self.record = checked
                } catch {
                    return stopped(.failed("its saved state couldn’t be written: \(error.localizedDescription)"))
                }
            }
            Logger.shared.info("One-way sync: read \(startRecord.pendingUploads.count) unreported uploads again: \(check.settled) settled"
                               + (check.refused.isEmpty ? "" : ", Dropbox won’t take \(check.refused.joined(separator: "; "))")
                               + (check.stillFull ? ", Dropbox still reports it’s full" : ""))
            if check.stillFull {
                let removed = await removedSummary().bytes
                return stopped(.dropboxFull(removedBytes: removed > 0 ? removed : nil))
            }
        }
        activity = "Comparing"
        passProgress = nil
        lookThisRun = nil
        let record = checked
        let places = places(for: record)
        let stopFlag = self.stopFlag
        let known = setupReads.take()
        // Reports reach the main actor late: none may overwrite what follows the look.
        let looked = OneWaySyncStopFlag()
        let report = Self.throttled { [weak self] report in
            guard let self, !stopFlag.isSet, !looked.isSet, self.activity != nil else { return }
            self.activity = OneWaySyncWords.lookingShort(report)
            self.passProgress = .comparing(report)
        }
        func lookNow() async -> OneWaySyncLook {
            let now = Date()
            return await Task.detached(priority: .userInitiated) {
                OneWaySyncRun.look(record: record, state: state, exclusions: exclusions, places: places, download: true, now: now,
                                   outside: store.loadOutside(), known: known, progress: report, isCancelled: { stopFlag.isSet })
            }.value
        }
        var look = await lookNow()
        if Task.isCancelled || stopFlag.isSet { looked.set(true); return }
        // A swap of names the app quit in the middle of: its parked file goes back first.
        if !look.dropbox.parked.isEmpty {
            let parked = look.dropbox.parked
            let unfinished = store.history.unfinished(firstRun: firstRun).flatMap { $0.steps.map(\.step) }
            let back = await OneWaySyncRun.onWriteQueue {
                (try? OneWaySyncWriter(places: places)).map { OneWaySyncRun.putBackParked(parked, steps: unfinished, writer: $0) }
            }
            Logger.shared.info("One-way sync: put back \(back?.putBack.count ?? 0) files a stopped swap of names had parked"
                               + ((back?.left.isEmpty ?? false) ? "" : "; still parked: \((back?.left ?? parked).joined(separator: ", "))"))
            if back?.putBack.isEmpty == false { look = await lookNow() }
        }
        mark("look")
        looked.set(true)
        lookThisRun = look
        if Task.isCancelled || stopFlag.isSet { return }
        let notHere = look.dropboxNotHere
        if !notHere.isEmpty {
            lastLook = look
            return stopped(.dropboxFilesNotHere(count: notHere.count))
        }
        let summary = look.summary
        if let lowDisk = await Task.detached(priority: .userInitiated, operation: { Self.lowDiskSpace(for: summary) }).value {
            return stopped(lowDisk)
        }
        await apply(look, state: state, firstRun: firstRun, store: store)
    }

    /// The start check, with the lock taken: nil (and the row raised) when it may not start.
    func startCheck() async -> (OneWaySyncRecord, UUID, OneWaySyncSavedState)? {
        guard let store else { return nil }
        if let refusal { Logger.shared.info("One-way sync: not from this copy (\(refusal))"); return nil }
        let lockResult: Result<OneWaySyncProcessLock, OneWaySyncProcessLock.Refusal>
        if let lock { lockResult = .success(lock) } else { lockResult = OneWaySyncProcessLock.acquire(at: store.lockURL) }
        if case .success(let taken) = lockResult { lock = taken }
        let read = await readOffMain(store, account: record?.binding.dropboxAccountFolder ?? "")
        // Its marker is read with a record that is ready, and only then.
        switch OneWaySyncStartCheck.evaluate(refusal: nil, lock: lockResult, record: read.saved, marker: read.marker ?? .missing) {
        case .ready(let record, let firstRun, let state):
            otherMac = nil
            self.record = record
            self.firstRun = firstRun
            self.state = state
            return (record, firstRun, state)
        case .refused: return nil
        case .anotherProcessSyncs(let pid):
            stopped(.failed("another SyncCloud on this Mac syncs (process \(pid.map(String.init) ?? "?"))"))
        case .lockUnavailable(let code):
            stopped(.failed("SyncCloud’s lock couldn’t be taken (\(String(cString: strerror(code))))"))
        case .needsNewFirstRun(let reason): stopped(.needsNewFirstRun(reason))
        case .otherMacSyncs(let other):
            otherMac = other
            // That Mac's rows are its own: this one closes them, and what its answers said.
            center.clearOneWaySync(center.oneWaySync.rows.map(\.id).filter { $0.hasPrefix(OneWaySyncRows.prefix) })
            answerFailures = [:]
        case .twoMacsClaim: stopped(.twoMacsClaim)
        case .cannotConfirm: stopped(.iCloudSignedOut)
        case .markerUnavailable: stopped(.markerUnavailable)
        }
        return nil
    }

    /// Waits for the Dropbox gate: running five minutes since it started or the Mac woke, and
    /// nothing still arriving. False, with its row raised, when it stops the sync or is cancelled.
    private func dropboxCaughtUp(dropboxParent: String) async -> Bool {
        var said: String?
        defer { if said != nil, Task.isCancelled { Logger.shared.info("One-way sync: stopped while waiting for Dropbox") } }
        func waiting(_ words: String) {
            activity = words
            // Once per kind of wait, not every five seconds.
            let kind = String(words.prefix { $0 != "·" })
            if said != kind { Logger.shared.info("One-way sync: \(words.lowercased())"); said = kind }
        }
        while !Task.isCancelled {
            let now = Date()
            switch OneWaySyncDropboxGate.check(status: cloudApps.statusModel, arrivals: arrivals, lastWake: cloudApps.lastWake, now: now,
                                               dropboxParent: dropboxParent) {
            case .caughtUp:
                return true
            case .stop(.dropboxNotRunning):
                stopped(.dropboxNotRunning)
                return false
            case .stop(.dropboxNotUploading):
                stopped(.dropboxNotUploading)
                return false
            case .stop(.dropboxNeverQuiet):
                stopped(.dropboxNeverQuiet)
                return false
            case .waiting(.dropboxNotSeenRunning):
                waiting("Waiting for the Dropbox app")
                cloudApps.checkNow(["dropbox"])
            case .waiting(.dropboxJustStarted(let until)):
                waiting("Letting Dropbox catch up · until \(until.formatted(date: .omitted, time: .shortened))")
            case .waiting(.changesArriving):
                waiting("Letting Dropbox catch up · changes still arriving")
            }
            try? await Task.sleep(for: .seconds(5))
        }
        return false
    }

    /// The paths Dropbox is still changing on its own, relative to the Dropbox parent.
    private func holdingBack(parent: String) -> Set<String> {
        guard case .caughtUp(let paths) = OneWaySyncDropboxGate.check(status: cloudApps.statusModel, arrivals: arrivals,
                                                                      lastWake: cloudApps.lastWake, now: Date()) else { return [] }
        return Set(paths.compactMap { path in path.hasPrefix(parent + "/") ? String(path.dropFirst(parent.count + 1)) : nil })
    }

    /// Low disk space, counting every download and copy the pass needs, and a margin.
    nonisolated static func lowDiskSpace(for summary: OneWaySyncSummary) -> OneWaySyncStopReason? {
        let needed = summary.downloadBytes + summary.copyBytes + summary.replaceBytes
        guard needed > 0,
              let free = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
                .volumeAvailableCapacityForImportantUsage else { return nil }
        let margin: Int64 = 2 * 1024 * 1024 * 1024
        return needed + margin > free ? .lowDiskSpace(needed: needed, free: free) : nil
    }

    private func apply(_ look: OneWaySyncLook, state: OneWaySyncSavedState, firstRun: UUID, store: OneWaySyncStore) async {
        let record = look.pass.record
        let places = places(for: record)
        let writer: OneWaySyncWriter
        do { writer = try OneWaySyncWriter(places: places) } catch { return stopped(.failed(OneWaySyncRun.describe(error))) }
        nonisolated(unsafe) let unsafeWriter = writer
        // On the write queue, behind anything an answer still has staged there.
        await OneWaySyncRun.onWriteQueue { unsafeWriter.removeTemporaryFiles() }
        let marker = marker(for: record)
        let held = holdingBack(parent: places.dropboxParent.path)
        let total = look.plan.steps.count
        activity = total == 0 ? "Comparing" : "Syncing \(total)"
        passProgress = total == 0 ? nil : .syncing(done: 0, of: total)
        let hardwareID = OneWaySyncBinding.platformUUID() ?? ""
        let macName = Self.macName
        let stopFlag = self.stopFlag
        let progressBeat = OneWaySyncProgressBeat()
        let uploads = look.plan.steps.contains { OneWaySyncRun.iCloudPath(of: $0.action) != nil }
        let result: OneWaySyncRunResult
        do {
            let applying = Task.detached(priority: .userInitiated) {
                try await OneWaySyncRun.apply(look, state: state, firstRun: firstRun, store: store, writer: unsafeWriter,
                                              marker: marker, hardwareID: hardwareID, macName: macName, holdingBack: held,
                                              isCancelled: { stopFlag.isSet },
                                              progress: { done, of in
                                                  // Twice a second at most: each one re-renders the window.
                                                  // The last always: what follows is Dropbox uploading.
                                                  guard done >= of || progressBeat.due() else { return }
                                                  Task { @MainActor [weak self] in
                                                      guard let self, self.isRunning else { return }
                                                      guard done < of else {
                                                          self.activity = uploads ? "Waiting for Dropbox to upload" : "Finishing"
                                                          self.passProgress = nil
                                                          return
                                                      }
                                                      self.activity = "Syncing \(of - done)"
                                                      self.passProgress = .syncing(done: done, of: of)
                                                  }
                                              })
            }
            // Pause or Stop reaches the wait for uploads too: what isn't reported by then is
            // compared again at the next pass.
            result = try await withTaskCancellationHandler { try await applying.value } onCancel: { applying.cancel() }
        } catch {
            return stopped(.failed("its saved state couldn’t be written: \(error.localizedDescription)"))
        }
        mark("apply")
        await finish(result)
        let removed = await removedSummary().bytes
        if result.dropboxFull { stopped(.dropboxFull(removedBytes: removed > 0 ? removed : nil)) }
        noteRemovedSpace(holding: removed)
    }

    /// SyncCloud Removed past a tenth of this Mac's free space says so once; back under, the row
    /// goes.
    func noteRemovedSpace(holding removed: Int64) {
        let free = (try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage ?? 0
        if let row = OneWaySyncRows.removedSpace(holding: removed, free: free, at: Date()) {
            center.raiseOneWaySync([row])
        } else {
            center.clearOneWaySync([OneWaySyncRows.removedSpaceID])
        }
    }

    /// After a pass: the record and state as saved, Now's rows as this pass found things, and a
    /// line in the log.
    func finish(_ result: OneWaySyncRunResult) async {
        await reloadOffMain()
        stop = nil
        if record != nil {
            changes.passCompleted(startedAt: passStartedAt, stopped: stopFlag.isSet, leftForLater: result.leftForLater())
            refreshChangeTally()
        }
        var look = result.look
        look.iCloud.skipped += result.refused
        lastLook = look
        if let record {
            let dropboxParent = places(for: record).dropboxParent
            let written = (result.look.plan.steps.indices.filter { result.outcomes[$0].happened }
                .flatMap { OneWaySyncRun.dropboxPaths(of: result.look.plan.steps[$0].action) } + result.emptiedFolders)
                .map { dropboxParent.appendingPathComponent($0) }
            // Each path, and the folder it is in: a folder the sync made is new in its parent too.
            if !written.isEmpty { onWrote(Array(Set(written.flatMap { [$0.path, $0.deletingLastPathComponent().path] })).sorted()) }
        }
        let known = Set(state?.knownUnsyncedFolders ?? [])
        let knownLoose = Set((state?.knownLooseFiles ?? []).map(OneWaySyncSide.iCloud.nameKey))
        let takenOver = state?.takenOverAt != nil
        // Off the main thread: thousands waiting are matched to the record twice here.
        let found = look
        var (rows, deletionsToReview) = await Task.detached(priority: .userInitiated) {
            (OneWaySyncRows.rows(for: found, knownUnsynced: known, knownLooseFiles: knownLoose, takenOver: takenOver, at: Date()),
             OneWaySyncAnswers.pendingRemovals(in: found, folder: nil).filter { $0.kind == .deleted }.count)
        }.value
        // The loose files' row, still up, keeps its count current.
        if look.pass.record.looseFiles == nil, !look.iCloud.looseFilesNotSynced.isEmpty,
           !rows.contains(where: { $0.id == OneWaySyncRows.looseFilesID }),
           center.oneWaySync.rows.contains(where: { $0.id == OneWaySyncRows.looseFilesID }) {
            rows.append(OneWaySyncRows.looseFilesRow(names: look.iCloud.looseFilesNotSynced,
                                                     parent: OneWaySyncRows.parentName(look.pass.record), at: Date()))
        }
        // A takeover with nothing only in Dropbox has nothing to ask, once every folder was read.
        if takenOver, look.plan.dropboxOnly.isEmpty, look.plan.notFullyListed.isEmpty { saveState { $0.takenOverAt = nil } }
        let raised = Set(rows.map(\.id))
        // A new folder announced once stays announced; it is not new at the next pass.
        let announced = rows.compactMap { row -> String? in
            guard row.id.hasPrefix("ows:info:new-folder:") else { return nil }
            return String(row.id.dropFirst("ows:info:new-folder:".count))
        }
        let stillNew = Set(result.look.plan.unsyncedICloudFolders)
        let loose = result.look.pass.record.looseFiles == nil ? look.iCloud.looseFilesNotSynced : []
        let stale = center.oneWaySync.rows.map(\.id).filter { id in
            guard id.hasPrefix(OneWaySyncRows.prefix), !raised.contains(id) else { return false }
            // An announced folder's row stays, until dismissed, while the folder is there.
            if id.hasPrefix("ows:info:new-folder:") { return !stillNew.contains(String(id.dropFirst("ows:info:new-folder:".count))) }
            // So does the loose files' row, while any of them is there and they don't sync.
            if id == OneWaySyncRows.looseFilesID { return loose.isEmpty }
            return true
        }
        center.clearOneWaySync(stale)
        // A folder answer that didn't go through stays said while a row of that folder, raised now
        // or left up (a new folder's), still offers that answer; one refused because this pass
        // was running is over with it, on the left-up rows too.
        let leftUp = center.oneWaySync.rows.filter { $0.id.hasPrefix(OneWaySyncRows.prefix) && !raised.contains($0.id) }
        let noted = OneWaySyncRows.afterPass(answerFailures, raised: rows, leftUp: leftUp)
        answerFailures = noted.failures
        center.raiseOneWaySync(noted.rows)
        if !announced.isEmpty {
            saveState { $0.knownUnsyncedFolders = Array(Set($0.knownUnsyncedFolders).union(announced)).sorted() }
        }
        // The loose files told of are known: the row comes back only for one not among them. A
        // known name no longer there is forgotten, so the list holds only what is there now.
        if result.look.pass.record.looseFiles == nil, let known = state?.knownLooseFiles ?? (loose.isEmpty ? nil : []) {
            let key = OneWaySyncSide.iCloud.nameKey
            let here = Set(loose.map(key))
            let kept = known.filter { here.contains(key($0)) } + (raised.contains(OneWaySyncRows.looseFilesID) ? loose : [])
            let next = Array(Set(kept)).sorted()
            if next != known.sorted() { saveState { $0.knownLooseFiles = next.isEmpty ? nil : next } }
        }
        let synced = result.synced
        let waiting = result.look.plan.waits.filter(\.reason.needsYou).count
        let took = timings.map { "\($0.0) \(Int($0.1.components.seconds * 1000 + $0.1.components.attoseconds / 1_000_000_000_000_000)) ms" }
            .joined(separator: ", ")
        // Gone from iCloud but not removed yet, and not among what waits for him: said, or a sync
        // that removed nothing reads as one that had nothing to remove.
        let notDue = (deletionsWaiting?.count ?? 0) - deletionsToReview
        Logger.shared.info("One-way sync: \(synced) of \(result.look.plan.steps.count) changes synced, \(waiting) wait for you"
                           + (notDue > 0 ? ", \(notDue) gone from iCloud not removed yet" : "")
                           + (took.isEmpty ? "" : " (\(took))")
                           + (result.notDone.isEmpty ? "" : ", \(result.notDone.count) didn’t go through")
                           + (result.unconfirmed.isEmpty ? "" : ", \(result.unconfirmed.count) not yet reported uploaded")
                           + (look.skipped.isEmpty ? "" : ", \(look.skipped.count) skipped"))
        for line in result.logDetails {
            if OneWaySyncRunResult.isWarningDetail(line) { Logger.shared.warning("One-way sync: " + line) } else { Logger.shared.info("One-way sync: " + line) }
        }
    }

    /// Stops the sync with its row under *Needs you*; the other stop rows go.
    private func stopped(_ reason: OneWaySyncStopReason) {
        stop = reason
        let row = OneWaySyncRows.stop(reason, at: Date())
        let others = center.oneWaySync.rows.map(\.id).filter { $0.hasPrefix(OneWaySyncRows.stopPrefix) && $0 != row.id }
        center.clearOneWaySync(others)
        center.raiseOneWaySync([row])
        Logger.shared.warning("One-way sync: \(row.title)" + (row.detail.map { " — \($0)" } ?? ""))
    }

    // MARK: A fresh look, for the sheets

    /// Lists and plans again without applying anything: what a sheet shows and answers.
    public func freshLook(download: Bool = false) async -> OneWaySyncLook? {
        guard let record, let state else { return lastLook }
        let places = places(for: record)
        let exclusions = self.exclusions
        let now = Date()
        let store = self.store
        let look = await Task.detached(priority: .userInitiated) {
            OneWaySyncRun.look(record: record, state: state, exclusions: exclusions, places: places, download: download, now: now,
                               outside: store?.loadOutside() ?? OneWaySyncOutsideFiles())
        }.value
        // Asked by a sheet since closed: a sync it started may have finished with a newer one.
        if !Task.isCancelled { lastLook = look }
        return look
    }

    /// Runs `work` with a writer off the main thread, then a pass, so what it did is recorded.
    /// Every way out writes a line: a refusal at INFO, a failure at ERROR, success at INFO.
    public func answer(_ what: String, then syncs: Bool = true,
                       _ work: @escaping @Sendable (OneWaySyncWriter) throws -> Void) async -> String? {
        let refusal: String? = record == nil ? "One-way sync isn’t set up"
            : (isRunning || isAnswering) ? OneWaySyncRows.busyAnswerRefusal : nil
        if let refusal {
            Logger.shared.info("One-way sync: \(what) not done: \(refusal)")
            return refusal
        }
        guard let record else { return nil }
        isAnswering = true
        let places = places(for: record)
        // On the pass's own write queue, one thing at a time.
        let failure: String? = await OneWaySyncRun.onWriteQueue {
            do {
                let writer = try OneWaySyncWriter(places: places)
                try work(writer)
                return nil
            } catch {
                return OneWaySyncRun.describe(error)
            }
        }
        // Done writing, before the pass below: one asked for while answering is refused.
        isAnswering = false
        if let failure {
            Logger.shared.error("One-way sync: \(what) didn’t go through: \(failure)")
            return failure
        }
        Logger.shared.info("One-way sync: \(what)")
        // An answer can write on either side; the panes on both parents read again.
        onWrote([places.iCloudParent.appendingPathComponent("."), places.dropboxParent.appendingPathComponent(".")].map(\.path))
        if syncs, syncNowRefusal == nil { syncNow() }
        return nil
    }

    /// What a pass writes in Dropbox and Reverse in iCloud is SyncCloud's, not a change of yours:
    /// the count holds this process's changes on that side while it writes, and for a while after,
    /// for the watcher's delivery to catch up, then judges them against the record as it stands —
    /// so what a pass recorded doesn't count, and what none did (it stopped early, or never ran)
    /// does. An answer's writes count as they happen: the next sync carries them to the record.
    func holdOwnICloudWrites() { changes.holdOwnWrites(on: .iCloud, until: .distantFuture) }
    func releaseOwnICloudWrites() { releaseOwnWrites(on: .iCloud) }

    func releaseOwnWrites(on side: OneWaySyncSide) {
        changes.holdOwnWrites(on: side, until: Date().addingTimeInterval(Self.ownWriteGrace))
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(Self.ownWriteGrace + 1))
            guard let self, self.changes.settleHolds() else { return }
            self.refreshChangeTally()
        }
    }
    /// How long the hold outlasts the writes: the watcher's own delays (latency, quiet, at most
    /// `maxDelay`) and fseventsd's, with room.
    static let ownWriteGrace: TimeInterval = 10

    /// Saves a record an answer changed, keeping its first run.
    func save(_ record: OneWaySyncRecord) throws {
        // A pass saves the record it ends with: one saved under it would be lost, or undo it.
        guard !isRunning else { throw CocoaError(.userCancelled) }
        guard let store, let firstRun else { return }
        try store.saveRecord(record, firstRun: firstRun)
        self.record = record
    }

    func save(_ exclusions: OneWaySyncExclusions) throws {
        guard !isRunning else { throw CocoaError(.userCancelled) }
        // A list that couldn't be read is never written over from an empty one: the files it
        // names would sync over the copies kept in Dropbox.
        if store?.loadExclusions() == .unreadable {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: "the list of files you stopped syncing couldn’t be read"])
        }
        try store?.saveExclusions(exclusions)
        self.exclusions = exclusions
    }

    /// Runs a save an answer needs; false, with a line in the log, when it couldn't be made.
    func saving(_ what: String, _ body: () throws -> Void) -> Bool {
        do {
            try body()
            return true
        } catch {
            Logger.shared.error("One-way sync: couldn’t \(what): \(LogError.describe(error))")
            return false
        }
    }

    /// False when it couldn't be saved, which is logged.
    @discardableResult
    func saveState(_ change: (inout OneWaySyncSavedState) -> Void) -> Bool {
        guard let store, let held = self.state else { return false }
        // From what is saved, not the copy taken when a pass started: the pass saves its removal
        // window meanwhile, and Pause mid-pass must not write the old window back.
        var state = store.loadState().value ?? held
        change(&state)
        do {
            try store.saveState(state)
            self.state = state
            return true
        } catch {
            Logger.shared.error("One-way sync: couldn’t save its settings: \(LogError.describe(error))")
            return false
        }
    }

    // MARK: Settings

    public func pause() {
        saveState { $0.pausedSince = OneWaySyncHistoryStore.seconds(Date()) }
        Logger.shared.info("One-way sync: paused")
        cancel()
    }

    public func resume() {
        saveState { $0.pausedSince = nil }
        Logger.shared.info("One-way sync: resumed")
    }

    public func setWhenDeletedRenamedOrMoved(_ value: OneWaySyncSettings.WhenDeletedRenamedOrMoved) {
        saveState { $0.settings.whenDeletedRenamedOrMoved = value }
        Logger.shared.info("One-way sync: a Dropbox file deleted, renamed or moved now \(value == .matchICloud ? "is put back as in iCloud" : "asks you")")
    }

    public func setWhenEdited(_ value: OneWaySyncSettings.WhenEdited) {
        saveState { $0.settings.whenEdited = value }
        Logger.shared.info("One-way sync: a Dropbox file edited now \(value == .useICloud ? "takes iCloud’s version" : "asks you")")
    }

    /// *Turn Off One-Way Sync*: the record, the state, the marker and what is in SyncCloud's
    /// staging folder go, and Now's rows. Dropbox's copies and SyncCloud Removed stay, and so does
    /// a file a swap of names parked in Dropbox and couldn't put back (`.SyncCloud-swap-…`).
    ///
    /// Returns why it didn't turn off, said too through `onProblem`, or nil.
    @discardableResult
    public func turnOff() -> String? {
        if let why = turnOffRefusal {
            Logger.shared.info("One-way sync: not turned off: \(why)")
            onProblem(Self.notTurnedOff, why)
            return why
        }
        guard let store else { return nil }
        cancel()
        if let record {
            // Only this Mac's own marker: on a Mac another one took the sync over from, it is
            // the other Mac's, and removing it would stop that one.
            let marker = marker(for: record)
            if case .thisMac = marker.check(hardwareID: OneWaySyncBinding.platformUUID() ?? "") {
                do { try marker.remove() } catch { Logger.shared.warning("One-way sync: couldn’t remove its marker in Dropbox: \(LogError.describe(error))") }
            }
            if let writer = try? OneWaySyncWriter(places: places(for: record)) { writer.removeTemporaryFiles() }
        }
        do {
            try store.removeRecord()
            try store.saveExclusions(OneWaySyncExclusions())
        } catch {
            // Left in place, the record would turn the sync back on at the next launch.
            Logger.shared.error("One-way sync: couldn’t turn off: \(LogError.describe(error))")
            let why = "SyncCloud couldn’t remove its record of what it synced: \(error.localizedDescription)"
            onProblem(Self.notTurnedOff, why)
            return why
        }
        center.clearOneWaySync(center.oneWaySync.rows.map(\.id).filter { $0.hasPrefix(OneWaySyncRows.prefix) })
        answerFailures = [:]
        record = nil
        state = nil
        firstRun = nil
        stop = nil
        otherMac = nil
        lastLook = nil
        lookThisRun = nil
        shownRows = []
        exclusions = OneWaySyncExclusions()
        watcher?.stop()
        watcher = nil
        watchChanges()
        changes.reset(after: FolderWatcher.currentEventId())
        refreshChangeTally()
        Logger.shared.info("One-way sync: turned off")
        return nil
    }

    static let notTurnedOff = "One-way sync wasn’t turned off"

    /// Why *Turn Off* can't run now, or nil.
    public var turnOffRefusal: String? {
        if refusal != nil { return "Only SyncCloud in Applications can turn one-way sync off" }
        if store == nil { return "SyncCloud couldn’t find where one-way sync keeps its settings" }
        if isRunning { return OneWaySyncRows.busyAnswerRefusal }
        if isAnswering { return "Wait for the change you asked for to finish" }
        return nil
    }

    /// *Sync From This Mac Instead…*: this Mac takes the marker, and a new first run follows.
    public func syncFromThisMacInstead(from host: OneWaySyncSheetHost = .main) {
        Logger.shared.info("One-way sync: taking the sync over on this Mac; its first run comes next")
        takingOver = true
        sheetHost = host
        otherMac = nil
        if case .twoMacsClaim = stop { stop = nil }
        sheet = .setup(replacing: true)
    }

    // MARK: Setup

    /// Set by *Sync From This Mac Instead…* for the first run it leads to: that run's state says
    /// so (`takenOverAt`), and its Dropbox-only files are offered as one group.
    var takingOver = false

    /// The state a first run starts with: the settings chosen, the folders left unticked, and
    /// whether it follows a takeover.
    nonisolated static func firstRunState(settings: OneWaySyncSettings, unticked: [String], untickedLooseFiles: [String] = [],
                                          takingOver: Bool, now: Date) -> OneWaySyncSavedState {
        var state = OneWaySyncSavedState(settings: settings, knownUnsyncedFolders: unticked)
        if !untickedLooseFiles.isEmpty { state.knownLooseFiles = untickedLooseFiles }
        if takingOver { state.takenOverAt = OneWaySyncHistoryStore.seconds(now) }
        return state
    }

    /// The setup sheet opened on `dropboxParent`: from now, Dropbox has to stay quiet there for
    /// Start First Run, so what arrives there is watched.
    public func setupOpened(dropboxParent: URL) {
        setupOpenedAt = Date()
        arrivals = OneWaySyncArrivals()
        guard refusal == nil else { return }
        watcher?.stop()
        let parent = OneWaySyncDisk.canonicalPath(dropboxParent)
        let watcher = FolderWatcher(history: .userDefaults(.standard, key: "oneWaySyncWatchHistory"), latency: 0.5) { [weak self] batch in
            Task { @MainActor in self?.arrivals.note(batch, syncedFolders: [parent], at: Date()) }
        }
        watcher.watch([FolderWatchRoot(path: parent)], replay: .none)
        self.watcher = watcher
    }

    /// Reads both parents for setup: the folders directly in each, which can be ticked.
    public func draft(iCloudParent: URL, dropboxParent: URL) async -> OneWaySyncSetupDraft {
        // Counted as the row counts them: not files you stopped syncing.
        let key = OneWaySyncSide.iCloud.nameKey
        let stopped = Set(exclusions.files.map { key($0.iCloudPath) })
        return await Task.detached(priority: .userInitiated) {
            let iCloud = OneWaySyncLister(side: .iCloud, parent: iCloudParent).list(syncedFolders: [])
            let dropbox = OneWaySyncLister(side: .dropbox, parent: dropboxParent).list(syncedFolders: [])
            let account = OneWaySyncSetup.accountFolder(containing: dropboxParent)
            var problem: String?
            if OneWaySyncDisk.kind(at: OneWaySyncDisk.canonicalPath(iCloudParent)) != .folder { problem = "iCloud’s folder isn’t there" }
            else if OneWaySyncDisk.kind(at: OneWaySyncDisk.canonicalPath(dropboxParent)) != .folder { problem = "Dropbox’s folder isn’t there" }
            else if account == nil { problem = "That folder isn’t in Dropbox" }
            else if OneWaySyncDisk.canonicalPath(iCloudParent).hasPrefix(OneWaySyncDisk.canonicalPath(dropboxParent) + "/")
                        || OneWaySyncDisk.canonicalPath(dropboxParent).hasPrefix(OneWaySyncDisk.canonicalPath(iCloudParent) + "/") {
                problem = "One folder is inside the other"
            }
            return OneWaySyncSetupDraft(iCloudParent: iCloudParent, dropboxParent: dropboxParent, dropboxAccount: account,
                                        iCloud: iCloud, dropbox: dropbox,
                                        choices: OneWaySyncSetup.choices(iCloud: iCloud, dropbox: dropbox), problem: problem,
                                        looseFiles: iCloud.looseFilesNotSynced.filter { !stopped.contains(key($0)) })
        }.value
    }

    /// The setup sheet closed: the watcher goes back to the synced folders.
    public func setupClosed() {
        setupOpenedAt = nil
        // A takeover's setup closed without starting: the next first run isn't one.
        takingOver = false
        watchDropbox()
    }

    /// The record a first run of `folders`, and of the loose files when `looseFiles`, starts from.
    func firstRunRecord(_ draft: OneWaySyncSetupDraft, folders: [String], looseFiles: Bool = false) -> OneWaySyncRecord? {
        guard let account = draft.dropboxAccount else { return nil }
        return OneWaySyncSetup.record(
            binding: .current(dropboxAccountFolder: account.path), iCloudParent: OneWaySyncSetup.parentRecord(draft.iCloudParent),
            dropboxParent: OneWaySyncSetup.parentRecord(draft.dropboxParent), folders: folders, looseFiles: looseFiles,
            iCloud: draft.iCloud, dropbox: draft.dropbox)
    }

    /// What a setup log line says it covers: "3 folders", "3 folders and the loose files".
    nonisolated static func covering(_ folders: Int, looseFiles: Bool) -> String {
        let words = folders == 1 ? "1 folder" : "\(folders) folders"
        return looseFiles ? words + " and the loose files" : words
    }

    /// The first run's preview: what Start would do. Offloaded files aren't downloaded for it.
    public func preview(_ draft: OneWaySyncSetupDraft, folders: [String], looseFiles: Bool = false, settings: OneWaySyncSettings,
                        progress: @escaping @MainActor (OneWaySyncLookProgress) -> Void = { _ in }) async -> OneWaySyncLook? {
        guard let record = firstRunRecord(draft, folders: folders, looseFiles: looseFiles) else { return nil }
        let places = OneWaySyncPlaces(iCloudParent: draft.iCloudParent, dropboxParent: draft.dropboxParent,
                                      dropboxAccountFolder: draft.dropboxAccount!, staging: staging)
        let exclusions = self.exclusions
        let state = OneWaySyncSavedState(settings: settings)
        // Cancelling the caller stops the reading: a preview left behind (Back, the sheet closed,
        // other folders ticked) would otherwise read every file to the end for nothing.
        let cancelled = OneWaySyncStopFlag()
        let started = Date()
        let report = Self.throttled { report in if !cancelled.isSet { progress(report) } }
        let reads = setupReads
        reads.keep(for: [draft.iCloudParent.path, draft.dropboxParent.path])
        let known = reads.contents
        let look = await withTaskCancellationHandler {
            await Task.detached(priority: .userInitiated) {
                OneWaySyncRun.look(record: record, state: state, exclusions: exclusions, places: places, download: false,
                                   now: Date(), known: known, progress: report, read: { reads.note($0, $1) },
                                   isCancelled: { cancelled.isSet })
            }.value
        } onCancel: {
            cancelled.set(true)
        }
        if Task.isCancelled || cancelled.isSet {
            Logger.shared.info("One-way sync: setup's preview of \(Self.covering(folders.count, looseFiles: looseFiles)) stopped, no longer shown")
            return nil
        }
        Logger.shared.info("One-way sync: setup's preview of \(Self.covering(folders.count, looseFiles: looseFiles)) read in "
                           + "\(Int(Date().timeIntervalSince(started) * 1000)) ms, \(reads.count) files' contents kept for the first run")
        return look
    }

    /// Why Start First Run must wait, or nil: Dropbox running and quiet since the sheet opened.
    public var firstRunGate: String? {
        if let refusal = syncNowRefusalForSetup { return refusal }
        switch OneWaySyncDropboxGate.check(status: cloudApps.statusModel, arrivals: arrivals, lastWake: cloudApps.lastWake, now: Date()) {
        case .caughtUp: break
        case .stop(.dropboxNotRunning), .waiting(.dropboxNotSeenRunning): return "Open Dropbox first: SyncCloud syncs only while it runs"
        case .stop(.dropboxNeverQuiet), .waiting(.changesArriving): return "Dropbox is still bringing changes in"
        case .stop(.dropboxNotUploading): return "Dropbox hasn’t uploaded a changed file for 30 minutes"
        case .waiting(.dropboxJustStarted(let until)): return "Dropbox just started: ready at \(until.formatted(date: .omitted, time: .shortened))"
        }
        if let opened = setupOpenedAt, let last = arrivals.lastArrival, last > opened { return "Dropbox changed something since this opened" }
        return nil
    }

    /// Dropbox changed something in the folder setup watches since it began watching: Start
    /// waits for a check of what is there now.
    public var dropboxChangedSinceSetupOpened: Bool {
        guard let opened = setupOpenedAt, let last = arrivals.lastArrival else { return false }
        return last > opened
    }

    var syncNowRefusalForSetup: String? {
        if refusal != nil { return "Only SyncCloud in Applications syncs" }
        if isRunning { return "A sync is running" }
        return nil
    }

    /// *Start First Run*: the record saved under a new first run, the marker claimed, the settings
    /// and notifications as chosen, then a pass, which re-checks both sides first.
    public func startFirstRun(_ draft: OneWaySyncSetupDraft, folders: [String], looseFiles: Bool = false, settings: OneWaySyncSettings,
                              notify: Bool) async -> String? {
        guard firstRunGate == nil, let store, var record = firstRunRecord(draft, folders: folders, looseFiles: looseFiles) else {
            return firstRunGate ?? "Choose at least one folder"
        }
        if record.syncedFolders.isEmpty && record.looseFiles == nil { return "Choose at least one folder" }
        // Folders left unticked aren't new later, nor are loose files left unticked.
        let unticked = draft.choices.filter { !folders.contains($0.name) && $0.place != .onlyInDropbox }.map(\.name)
        let old = self.record
        record.nextKey = max(record.nextKey, old?.nextKey ?? 1)
        let state = Self.firstRunState(settings: settings, unticked: unticked, untickedLooseFiles: looseFiles ? [] : draft.looseFiles,
                                       takingOver: takingOver, now: Date())
        takingOver = false
        do {
            try store.startFirstRun(record, state: state)
            let hardwareID = OneWaySyncBinding.platformUUID() ?? ""
            try marker(for: record).claim(OneWaySyncMacMarker(
                hardwareID: hardwareID, macName: Self.macName, claimedAt: OneWaySyncHistoryStore.seconds(Date())))
        } catch {
            // FR61-B20: the store may be half-written (the old record gone, or the new one saved
            // and the marker not claimed). Read back what is on disk, so the window doesn't go on
            // showing the sync as it was.
            reload()
            return "SyncCloud couldn’t save the sync: \(error.localizedDescription)"
        }
        center.clearOneWaySync(center.oneWaySync.rows.map(\.id).filter { $0.hasPrefix(OneWaySyncRows.prefix) })
        answerFailures = [:]
        UserDefaults.standard.set(notify, forKey: OneWaySyncNoticeBoard.notifyKey)
        if notify { UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in } }
        stop = nil
        otherMac = nil
        // A new first run: whatever an earlier sync counted is that sync's.
        changes.reset(after: FolderWatcher.currentEventId())
        refreshChangeTally()
        reload()
        watchDropbox()
        Logger.shared.info("One-way sync: set up, \(Self.covering(record.syncedFolders.count, looseFiles: record.looseFiles != nil)); first run starting")
        syncNow()
        return nil
    }

    // MARK: Folders

    /// *Choose Folders…*: folders ticked now that weren't start their own first run; ones unticked
    /// stop syncing, leaving Dropbox's copies as they are. The loose files likewise, by
    /// `looseFiles`; nil leaves them as they are.
    public func chooseFolders(_ names: [String], looseFiles: Bool? = nil, draft: OneWaySyncSetupDraft) -> String? {
        guard var record else { return "One-way sync isn’t set up" }
        let key = OneWaySyncSide.dropbox.nameKey
        let wanted = Set(names.map(key))
        for folder in record.syncedFolders where !wanted.contains(key(folder.iCloudPath)) {
            record = OneWaySyncSetup.removing(folder.iCloudPath, from: record)
            clearRows(ofFolder: folder.iCloudPath)
        }
        let looseBefore = record.looseFiles != nil
        if looseFiles == false, looseBefore {
            record = OneWaySyncSetup.removingLooseFiles(from: record)
            clearRows(ofFolder: OneWaySyncLister.looseFilesName)
        } else if looseFiles == true, !looseBefore {
            record = OneWaySyncSetup.addingLooseFiles(to: record)
            center.clearOneWaySync([OneWaySyncRows.looseFilesID])
        }
        for name in names where !record.syncedFolders.contains(where: { key($0.iCloudPath) == key(name) }) {
            if let added = OneWaySyncSetup.adding(name, to: record, iCloud: draft.iCloud, dropbox: draft.dropbox) { record = added }
        }
        do { try save(record) } catch {
            Logger.shared.error("One-way sync: couldn’t change the synced folders: \(LogError.describe(error))")
            return error.localizedDescription
        }
        Logger.shared.info("One-way sync: synced folders now \(record.syncedFolders.map(\.iCloudPath).joined(separator: ", "))"
                           + (record.looseFiles != nil ? ", and the loose files" : ""))
        let unticked = draft.choices.filter { !wanted.contains(key($0.name)) && $0.place != .onlyInDropbox }.map(\.name)
        let looseLeft = record.looseFiles == nil ? draft.looseFiles : []
        saveState {
            $0.knownUnsyncedFolders = Array(Set($0.knownUnsyncedFolders).union(unticked)).sorted()
            // Loose files left unticked aren't new later.
            if !looseLeft.isEmpty { $0.knownLooseFiles = Array(Set($0.knownLooseFiles ?? []).union(looseLeft)).sorted() }
        }
        watchDropbox()
        return nil
    }

    func clearRows(ofFolder name: String) {
        let key = OneWaySyncSide.dropbox.nameKey
        let ids = center.oneWaySync.rows.filter { row in
            switch row.scope {
            // Or a folder below it, shared with you and gone.
            case .folder(let folder): return key(OneWaySyncPath.top(folder)) == key(name)
            case .file(let folder, _): return key(folder) == key(name)
            case .wholeSync: return false
            }
        }.map(\.id)
        center.clearOneWaySync(ids)
        answerFailures = answerFailures.filter { key($0.key) != key(name) }
    }

    // MARK: SyncCloud Removed

    /// Everything in Dropbox ▸ SyncCloud Removed, oldest first.
    public func removedItems() async -> [OneWaySyncRemovedItem] {
        guard let record else { return [] }
        let account = places(for: record).dropboxAccountFolder
        return await Task.detached(priority: .userInitiated) { OneWaySyncRemovedStore(accountFolder: account).items() }.value
    }

    /// What SyncCloud Removed holds, for Settings: items, bytes, and the oldest.
    public func removedSummary() async -> (count: Int, bytes: Int64, oldest: Date?) {
        let items = await removedItems()
        return (items.count, items.reduce(0) { $0 + $1.size },
                items.map(\.origin.removedAt).min().map { Date(timeIntervalSince1970: TimeInterval($0)) })
    }

    /// *Choose Items to Empty…*: the chosen go to Dropbox's own deleted files.
    /// Returns how many were left because they had changed since the list was read.
    @discardableResult
    public func empty(_ chosen: [OneWaySyncRemovedItem]) async -> Int {
        guard let record else { return 0 }
        // Its button waits while a sync or an answer writes; this is the backstop.
        guard !isRunning, !isAnswering else {
            Logger.shared.info("One-way sync: nothing emptied from SyncCloud Removed: a sync or an answer was writing")
            return 0
        }
        let account = places(for: record).dropboxAccountFolder
        // On the write queue, and no pass starts meanwhile: one moves into SyncCloud Removed.
        isAnswering = true
        let result = await OneWaySyncRun.onWriteQueue { OneWaySyncRemovedStore(accountFolder: account).empty(chosen) }
        isAnswering = false
        Logger.shared.info("One-way sync: emptied \(result.emptied.count) items (\(OneWaySyncWords.bytes(result.bytes))) from SyncCloud Removed"
                           + (result.failed.isEmpty ? "" : "; \(result.failed.count) had changed and were left"))
        removedRevision += 1
        noteRemovedSpace(holding: await removedSummary().bytes)
        return result.failed.count
    }

    /// Moves on whenever SyncCloud Removed changes outside a pass (emptied, restored from), so
    /// what shows its size reads it again.
    @Published public private(set) var removedRevision = 0

    /// *Restore to iCloud* for an item in SyncCloud Removed: copied into iCloud where it came from,
    /// keeping both if the name is taken; it stays in SyncCloud Removed. The sync then carries it
    /// to Dropbox as usual. Nil when done, or why not.
    public func restoreToICloud(_ item: OneWaySyncRemovedItem) async -> String? {
        guard let record else { return "One-way sync isn’t set up" }
        guard !isRunning, !isAnswering else { return "Wait for the sync that is running to finish" }
        let places = places(for: record)
        // No pass starts meanwhile: it would clear the staging folder this copies through.
        isAnswering = true
        let failure: String? = await OneWaySyncRun.onWriteQueue {
            do {
                let writer = try OneWaySyncWriter(places: places)
                _ = try writer.removed.restoreToICloud(item, iCloudParent: places.iCloudParent, staging: places.staging,
                                                       deadline: writer.coordinationDeadline)
                return nil
            } catch {
                return OneWaySyncRun.describe(error)
            }
        }
        isAnswering = false
        if let failure {
            Logger.shared.error("One-way sync: \(item.path) couldn’t be restored to iCloud: \(failure)")
            return failure
        }
        Logger.shared.info("One-way sync: restored \(item.path) to iCloud")
        onWrote([places.iCloudParent.appendingPathComponent(".").path])
        removedRevision += 1
        return nil
    }

    /// Shows Dropbox ▸ SyncCloud Removed in Finder.
    public func showRemoved() {
        guard let record else { return }
        let root = OneWaySyncRemovedStore(accountFolder: places(for: record).dropboxAccountFolder).root
        NSWorkspace.shared.activateFileViewerSelecting([root])
    }

    /// Shows a file you stopped syncing, in both places.
    public func reveal(_ exclusion: OneWaySyncExclusion) {
        guard let record else { return }
        let places = places(for: record)
        NSWorkspace.shared.activateFileViewerSelecting([places.iCloudParent.appendingPathComponent(exclusion.iCloudPath),
                                                        places.dropboxParent.appendingPathComponent(exclusion.dropboxPath)])
    }

    // MARK: The panes

    /// Which side of the sync a folder shown in a pane is on: the iCloud parent or anything in it
    /// is the source, Dropbox's the copy. Nil outside both, or before setup.
    public func role(ofFolder path: String) -> OneWaySyncPaneRole? {
        guard let record, otherMac == nil else { return nil }
        let canonical = OneWaySyncDisk.canonicalPath(URL(fileURLWithPath: (path as NSString).expandingTildeInPath))
        let places = places(for: record)
        // The parent itself, or a synced folder or anything in it; a folder beside them isn't synced.
        func within(_ base: URL, _ synced: [String]) -> Bool {
            if canonical == base.path { return true }
            guard canonical.hasPrefix(base.path + "/") else { return false }
            let top = OneWaySyncSide.dropbox.nameKey(OneWaySyncPath.top(String(canonical.dropFirst(base.path.count + 1))))
            return synced.contains { OneWaySyncSide.dropbox.nameKey($0) == top }
        }
        if within(places.iCloudParent, record.syncedFolders.map(\.iCloudPath)) { return .source }
        if within(places.dropboxParent, record.syncedFolders.map(\.dropboxPath)) { return .copy }
        return nil
    }

    /// The iCloud file a synced Dropbox file at `path` comes from, or nil when it isn't one.
    public func iCloudFile(forDropbox path: String) -> String? {
        guard let record else { return nil }
        let places = places(for: record)
        let canonical = OneWaySyncDisk.canonicalPath(URL(fileURLWithPath: path))
        guard canonical.hasPrefix(places.dropboxParent.path + "/") else { return nil }
        let relative = String(canonical.dropFirst(places.dropboxParent.path.count + 1))
        let key = OneWaySyncSide.dropbox.nameKey(relative)
        let keys = foldedDropboxKeys(record)
        // A synced file first; then a synced folder, or one recorded below it.
        guard let iCloudPath = keys.files[key] ?? keys.folders[key] else { return nil }
        return places.iCloudParent.appendingPathComponent(iCloudPath).path
    }

    /// The record's folded Dropbox names, built at the first lookup after the record changed.
    func foldedDropboxKeys(_ record: OneWaySyncRecord) -> OneWaySyncDropboxKeys {
        if let dropboxKeys { return dropboxKeys }
        let keys = OneWaySyncDropboxKeys(record)
        dropboxKeys = keys
        dropboxKeyBuilds += 1
        return keys
    }

    /// Whether a Dropbox item is one of the sync's copies of iCloud: a synced file or folder, or a
    /// folder holding synced files, below the Dropbox parent. Not the parent or a folder above it,
    /// which hold the copies without being one, nor a Dropbox-only item beside them. Remembered by
    /// path until the record changes, since the selection bar asks of every item it shows.
    public func isSyncedCopy(_ path: String) -> Bool {
        guard let record else { return false }
        if let known = syncedCopies[path] { return known }
        let base = places(for: record).dropboxParent.path + "/"
        let canonical = OneWaySyncDisk.canonicalPath(URL(fileURLWithPath: path))
        var answer = false
        if canonical.hasPrefix(base) {
            let key = OneWaySyncSide.dropbox.nameKey(String(canonical.dropFirst(base.count)))
            let keys = foldedDropboxKeys(record)
            answer = keys.folders[key] != nil || keys.files[key] != nil || keys.holders.contains(key)
        }
        if syncedCopies.count >= 10_000 { syncedCopies = [:] }
        syncedCopies[path] = answer
        return answer
    }

    /// Why a rename, move or delete in the Dropbox pane may not touch `paths`: a synced file, or a
    /// folder holding synced files, is changed in iCloud. Dropbox-only files go ahead.
    ///
    /// What is gone from iCloud has nothing there to change, so it says when the sync removes it
    /// here instead, unless the selection also holds something still in iCloud.
    public func refusal(forChanging paths: [String], now: Date = Date()) -> String? {
        // Still a copy while another Mac syncs it.
        guard let record else { return nil }
        let places = places(for: record)
        let base = places.dropboxParent.path + "/"
        var gone: (name: String, since: Int64)?
        var goneICloudPaths: [String] = []
        for path in paths {
            let canonical = OneWaySyncDisk.canonicalPath(URL(fileURLWithPath: path))
            let name = (path as NSString).lastPathComponent
            // The Dropbox parent itself holds every synced folder, and the loose files, and so does
            // every folder above it, the Dropbox folder included (FR61-B6).
            let parent = places.dropboxParent.path
            let holdsParent = canonical == parent || canonical == "/" || parent.hasPrefix(canonical + "/")
            if holdsParent, !record.syncedFolders.isEmpty || record.looseFiles != nil {
                return "“\(name)” holds \(record.syncedFolders.isEmpty ? "files" : "folders") synced from iCloud — turn one-way sync off before moving or deleting it."
            }
            guard canonical.hasPrefix(base) else { continue }
            let relative = String(canonical.dropFirst(base.count))
            let key = OneWaySyncSide.dropbox.nameKey(relative)
            let keys = foldedDropboxKeys(record)
            let isInICloud = (keys.files[key] ?? keys.folders[key]).map {
                OneWaySyncDisk.kind(at: places.iCloudParent.appendingPathComponent($0).path) != nil
            }
            // Gone when a sync last looked; put back since, or a folder only emptied, is in iCloud.
            if let since = keys.goneSince(key), isInICloud != true {
                // A folder gone with its files has left the record: by its name here, in its own
                // letter case, as a row about it has it.
                goneICloudPaths.append(keys.files[key] ?? keys.folders[key] ?? relative)
                gone = (gone?.name ?? name, max(gone?.since ?? since, since))
            } else if keys.folders[key] != nil || keys.files[key] != nil || keys.holders.contains(key) {
                // Gone from its place in iCloud since the last sync, or waiting as a folder: there
                // is nothing there to change, and Show in iCloud has nothing to open.
                if let iCloudPath = keys.files[key] ?? keys.folders[key], isInICloud == false {
                    return Self.goneWords(name: name, count: 1, how: goneHow(for: iCloudPath, due: nil, now: now), now: now)
                }
                return "“\(name)” is synced from iCloud — change it in iCloud and the sync carries it over. Show in iCloud opens it there."
            }
        }
        guard let gone else { return nil }
        return Self.goneWords(name: gone.name, count: goneICloudPaths.count,
                              how: goneHow(for: goneICloudPaths, due: OneWaySyncDeletionsWaiting.due(goneSince: gone.since), now: now), now: now)
    }

    /// What takes the Dropbox copies of something gone from iCloud away, or asks about them.
    enum GoneHow: Equatable {
        case syncNow
        case syncNowAfter(Date)
        /// Not seen gone by a sync yet: the next one finds out, and a deletion waits 30 minutes.
        case syncNowLooks
        /// Something couldn’t be read fully, so the sync removes nothing anywhere.
        case unread
        case review, answer, resume, otherMac
    }

    private func goneHow(for iCloudPath: String, due: Date?, now: Date) -> GoneHow { goneHow(for: [iCloudPath], due: due, now: now) }

    /// `due` is nil for what no sync has seen gone yet. In the order the sync itself stops for
    /// them: another Mac, what waits for him, paused, then the 30 minutes.
    private func goneHow(for iCloudPaths: [String], due: Date?, now: Date) -> GoneHow {
        if otherMac != nil { return .otherMac }
        let key = OneWaySyncSide.iCloud.nameKey
        let paths = Set(iCloudPaths.map(key))
        let scopes = Set(paths.map(OneWaySyncPath.scope(ofFile:)))
        /// Whether `path` is one of them, or inside one that is a folder.
        func isAmong(_ path: String) -> Bool {
            var path = path
            while !path.isEmpty {
                if paths.contains(path) { return true }
                path = OneWaySyncPath.parent(path)
            }
            return false
        }
        // Review lists only what is past its 30 minutes.
        let isDue = due.map { now >= $0 } ?? false
        var isInReview = false, isUnread = false
        for notice in center.oneWaySync.needsYou.flatMap(\.members) {
            // Anything not read fully holds back every removal, wherever it is.
            if OneWaySyncRows.isListingRow(notice.id) { isUnread = true; continue }
            let isLimit = notice.buttons.contains(.review)
            switch notice.scope {
            case .file(_, let path):
                if isAmong(key(path)) { return .answer }
            case .folder(let folder):
                // A synced folder; or, by its path, one shared with you that is gone: in the
                // selection, or holding some of it.
                let scope = key(folder)
                guard scopes.contains(scope) || isAmong(scope) || paths.contains(where: { $0.hasPrefix(scope + "/") }) else { continue }
                if !isLimit { return .answer }
                isInReview = isDue
            // Only the removal limit's stop is about these; the other stops come first anyway.
            case .wholeSync:
                if isLimit { isInReview = isDue }
            }
        }
        if isUnread { return .unread }
        if isInReview { return .review }
        if isPaused { return .resume }
        guard let due else { return .syncNowLooks }
        return now < due ? .syncNowAfter(due) : .syncNow
    }

    /// Why a Dropbox copy gone from iCloud isn't deleted by hand, and what removes it.
    nonisolated static func goneWords(name: String, count: Int, how: GoneHow, now: Date = Date()) -> String {
        let what = count == 1 ? "“\(name)” is" : "“\(name)” and \((count - 1).formatted()) more are"
        let them = count == 1 ? "it" : "them"
        let next: String
        switch how {
        case .syncNow: next = "Sync Now removes \(them) here."
        case .syncNowAfter(let due): next = "Sync Now after \(OneWaySyncLadder.clock(due, now: now)) removes \(them) here."
        case .syncNowLooks: return "“\(name)” isn’t where it was in iCloud. Sync Now brings Dropbox in line; a deletion takes 30 minutes more."
        case .unread: next = "Sync Now removes \(them) here once it can read every folder: One-Way Sync names the one it can’t."
        case .review: next = "Open One-Way Sync and choose Review… to remove \(them) here."
        case .answer: next = "Open One-Way Sync: it asks what to do with \(them)."
        case .resume: next = "Resume one-way sync to remove \(them) here."
        case .otherMac: next = "The Mac that syncs removes \(them) here."
        }
        return "\(what) already gone from iCloud. \(next)"
    }
}

/// A record's Dropbox paths in `OneWaySyncSide.dropbox.nameKey` form, for the lookups a pane makes
/// on every click. Built once per record, so a lookup folds one name, not every name recorded.
struct OneWaySyncDropboxKeys {
    /// Each synced file's key, to the iCloud path it comes from. The first file of a key wins, as
    /// the lookup that scanned for it did.
    let files: [String: String]
    /// Each synced folder's key, and each folder recorded below one, to its iCloud path; first wins.
    let folders: [String: String]
    /// Every folder key with a synced file somewhere below it.
    let holders: Set<String>
    /// Each key whose every synced file is gone from iCloud, a file's or a folder's, to when the
    /// last of them was first seen gone.
    private let gone: [String: Int64]

    /// When the synced file, or every synced file in the folder, was last seen going from iCloud;
    /// nil while any is still there.
    func goneSince(_ key: String) -> Int64? { gone[key] }

    init(_ record: OneWaySyncRecord) {
        var files: [String: String] = [:]
        var holders: Set<String> = []
        var gone: [String: Int64] = [:]
        var there: Set<String> = []
        for file in record.files {
            let key = OneWaySyncSide.dropbox.nameKey(file.dropboxPath)
            if files[key] == nil { files[key] = file.iCloudPath }
            func note(_ key: String) {
                if let since = file.iCloudGoneSince { gone[key] = max(gone[key] ?? since, since) } else { there.insert(key) }
            }
            note(key)
            // Each folder above it, cut at a `/` byte: one ASCII byte, never inside another character.
            let bytes = key.utf8
            for index in bytes.indices where bytes[index] == UInt8(ascii: "/") {
                let folder = String(decoding: bytes[..<index], as: UTF8.self)
                holders.insert(folder)
                note(folder)
            }
        }
        var folders: [String: String] = [:]
        for folder in record.syncedFolders + record.subfolders {
            let key = OneWaySyncSide.dropbox.nameKey(folder.dropboxPath)
            if folders[key] == nil { folders[key] = folder.iCloudPath }
        }
        self.files = files
        self.folders = folders
        self.holders = holders
        self.gone = gone.filter { !there.contains($0.key) }
    }
}

/// A pass's stop, set on the main actor and read between its steps on the write queue.
final class OneWaySyncStopFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func set(_ newValue: Bool) { lock.lock(); value = newValue; lock.unlock() }
}

extension OneWaySyncController {
    /// A look's progress, handed to `show` on the main actor at most twice a second, and always
    /// the last of a batch, so a count never stops short of what was read.
    nonisolated static func throttled(_ show: @escaping @MainActor (OneWaySyncLookProgress) -> Void)
        -> @Sendable (OneWaySyncLookProgress) -> Void {
        let beat = OneWaySyncProgressBeat()
        return { report in
            let last = report.phase == .comparing && report.files > 0 && report.filesDone == report.files
            guard last || report.filesDone == 0 || beat.due() else { return }
            Task { @MainActor in show(report) }
        }
    }
}

/// Lets a progress report through at most twice a second.
final class OneWaySyncProgressBeat: @unchecked Sendable {
    private let lock = NSLock()
    private var last = Date.distantPast
    func due(now: Date = Date()) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard now.timeIntervalSince(last) >= 0.5 else { return false }
        last = now
        return true
    }
}

extension OneWaySyncController {
    /// The running pass as a row of Activity's *Running*, with its Stop; nil while none runs.
    var listedRun: ProgressCapsuleListedRun? {
        guard isRunning else { return nil }
        return Self.listedRun(progress: passProgress, activity: activity) { [weak self] in self?.cancel() }
    }

    static func listedRun(progress: OneWaySyncPassProgress?, activity: String?, onCancel: @escaping () -> Void) -> ProgressCapsuleListedRun {
        let words = progress.flatMap(OneWaySyncOverviewSheet.progressWords)
        var completed = 0, total = 0
        switch progress {
        case .comparing(let look)? where words != nil: (completed, total) = (look.filesDone, look.files)
        case .syncing(let done, let of)?: (completed, total) = (done, of)
        default: break
        }
        return ProgressCapsuleListedRun(
            id: "oneWaySync",
            run: ProgressCapsuleRun(title: "One-way sync: " + inSentence(words?.title ?? activity ?? "Checking"),
                                    completed: Int64(completed), total: Int64(total), detail: words?.detail,
                                    cancelTitle: "Stop", cancelHelp: "Stop the sync; what it has done stays"),
            symbol: "arrow.triangle.2.circlepath", startedAt: nil, onCancel: onCancel)
    }

    private static func inSentence(_ words: String) -> String { words.prefix(1).lowercased() + words.dropFirst() }
}
