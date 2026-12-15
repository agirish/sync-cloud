import Foundation
import Sync
import Events

/// The contents setup's checks have read, for both sides of one pair of folders: filled from the
/// check's own thread as each file is read, so a check stopped part way keeps what it read.
final class OneWaySyncSetupReads: @unchecked Sendable {
    private let lock = NSLock()
    private var kept = OneWaySyncReadContents()
    private var pair: [String] = []

    var contents: OneWaySyncReadContents { lock.withLock { kept } }
    var count: Int { lock.withLock { kept.count } }

    /// How many files' contents were read into it, ever: a test's proof that a check read nothing twice.
    private(set) var noted: Int {
        get { lock.withLock { notes } }
        set { lock.withLock { notes = newValue } }
    }
    private var notes = 0

    func note(_ item: OneWaySyncItem, _ side: OneWaySyncSide) {
        lock.withLock {
            kept.note(item, side: side)
            notes += 1
        }
    }

    /// Keeps what was read only for the same two folders: another pair starts empty.
    func keep(for pair: [String]) {
        lock.withLock {
            if self.pair != pair { kept = OneWaySyncReadContents() }
            self.pair = pair
        }
    }

    /// Everything read, handed to the first run's look, and forgotten here.
    func take() -> OneWaySyncReadContents {
        lock.withLock {
            defer { kept = OneWaySyncReadContents(); pair = [] }
            return kept
        }
    }
}

/// What setup asked a check for: the two folders, the folders ticked, whether the files directly
/// in them are, and the settings, which change the plan but not what is read.
public struct OneWaySyncSetupAsk: Equatable, Sendable {
    public var iCloudParent: String
    public var dropboxParent: String
    public var folders: Set<String>
    public var looseFiles: Bool
    public var settings: OneWaySyncSettings

    public init(iCloudParent: String, dropboxParent: String, folders: Set<String>, looseFiles: Bool = false, settings: OneWaySyncSettings) {
        self.iCloudParent = iCloudParent
        self.dropboxParent = dropboxParent
        self.folders = folders
        self.looseFiles = looseFiles
        self.settings = settings
    }
}

/// Setup's check: what the first sync would do for one ask, and how far reading it has got.
public struct OneWaySyncSetupCheck: Sendable {
    public var ask: OneWaySyncSetupAsk
    public var progress: OneWaySyncLookProgress?
    /// The result; nil while reading, or when the folders couldn't be checked.
    public var look: OneWaySyncLook?
    /// When the result came, or nil while reading.
    public var checkedAt: Date?
    /// The check asked again of a result already shown (*Review*, *Check Again*).
    public var isAgain: Bool

    public var isReading: Bool { checkedAt == nil }
}

/// The setup sheet as *Check in Background* left it, for opening again where it was.
public struct OneWaySyncSetupAway: Sendable {
    public var draft: OneWaySyncSetupDraft
    public var ticked: Set<String>
    /// The files directly in the parents ticked.
    public var looseTicked: Bool
    public var whenDeleted: OneWaySyncSettings.WhenDeletedRenamedOrMoved
    public var whenEdited: OneWaySyncSettings.WhenEdited
    public var notify: Bool
    public var notShared: Bool

    public init(draft: OneWaySyncSetupDraft, ticked: Set<String>, looseTicked: Bool = false,
                whenDeleted: OneWaySyncSettings.WhenDeletedRenamedOrMoved,
                whenEdited: OneWaySyncSettings.WhenEdited, notify: Bool, notShared: Bool) {
        self.draft = draft
        self.ticked = ticked
        self.looseTicked = looseTicked
        self.whenDeleted = whenDeleted
        self.whenEdited = whenEdited
        self.notify = notify
        self.notShared = notShared
    }
}

extension OneWaySyncController {

    /// Checks what the first sync would do for `ask`, after `delay` (ticks still being changed),
    /// unless the same ask is being read or was read. `again` reads it once more: files already
    /// read are taken from what was kept, so only the listing is read again.
    public func checkSetup(_ draft: OneWaySyncSetupDraft, ask: OneWaySyncSetupAsk, after delay: Duration = .zero,
                           again: Bool = false) {
        if !again, let current = setupCheck, current.ask == ask, setupCheckTask != nil || current.look != nil { return }
        setupCheckTask?.cancel()
        setupCheck = OneWaySyncSetupCheck(ask: ask, isAgain: again)
        setupCheckTask = Task { [weak self] in
            if delay > .zero {
                try? await Task.sleep(for: delay)
                if Task.isCancelled { return }
            }
            guard let self else { return }
            let look = await preview(draft, folders: Array(ask.folders), looseFiles: ask.looseFiles, settings: ask.settings) { [weak self] report in
                // Reports reach the main actor late: none for another ask, or after the result.
                guard let self, setupCheck?.ask == ask, setupCheck?.isReading == true else { return }
                setupCheck?.progress = report
            }
            guard !Task.isCancelled, setupCheck?.ask == ask else { return }
            setupCheckTask = nil
            setupCheck?.look = look
            setupCheck?.checkedAt = Date()
            if let away = setupAway, let look { announceSetupReady(look, notify: away.notify) }
        }
    }

    /// Stops the check, and forgets its result.
    public func dropSetupCheck() {
        setupCheckTask?.cancel()
        setupCheckTask = nil
        setupCheck = nil
    }

    /// Whether setup can go on without its sheet: a first setup only. With a sync set up, setup's
    /// Dropbox watch stands in for the sync's own, which a long check would leave off.
    public var setupCanCheckInBackground: Bool { record == nil && !takingOver && refusal == nil }

    /// *Check in Background*: the sheet closes, the check and setup's Dropbox watch go on.
    public func checkInBackground(_ away: OneWaySyncSetupAway) {
        setupAway = away
        Logger.shared.info("One-way sync: setup's check goes on in the background")
    }

    /// Opens setup where *Check in Background* left it.
    public func resumeSetup(from host: OneWaySyncSheetHost = .main) {
        guard setupAway != nil else { return }
        open(.setup(replacing: false), from: host)
    }

    /// The sheet took back what it left: setup is on screen again.
    func setupResumed() -> OneWaySyncSetupAway? {
        defer { setupAway = nil }
        return setupAway
    }

    func announceSetupReady(_ look: OneWaySyncLook, notify: Bool) {
        setupReadyCount += 1
        let words = OneWaySyncWords.setupReady(look)
        Logger.shared.info("One-way sync: setup's check is ready to review: \(words)")
        onSetupReady?(words, notify)
    }
}
