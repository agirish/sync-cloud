import CoreGraphics
import Foundation
import Settings
import Sync
import Events

/// The chat in Ask Claude’s panel: what the thread shows, and the one question running.
///
/// One chat for the window, since the app has one main window. It follows the person across
/// workspaces and tabs, starts fresh after an hour away, and New chat starts fresh any time. The
/// transcript itself lives in `AskClaudeEngine`; this holds only what is drawn. Keeps one chat
/// alive for a view that must not redraw when it changes: it publishes nothing.
///
/// Whether the panel is open is its own object, apart from the chat and from window state: the
/// window observes neither, so opening and closing redraw only the panel's layer and the toolbar
/// button, and a streamed word redraws only the thread, not the layer that builds the panel.
@MainActor
final class AskClaudeChatHolder: ObservableObject {
    let chat = AskClaudeChat(storeURL: AskClaudeChat.defaultStore, historyURL: AskClaudeChat.defaultHistoryStore,
                             pastChats: AskClaudePastChats(folder: AskClaudePastChatFiles.defaultFolder))
    let visibility = AskClaudeVisibility(restoredOpen: UserDefaults.standard.string(forKey: AskClaudePanelSettings.openKey) == "open")
    /// Owns the panel's one hosting view and puts it in the window's column (`AskClaudeDock`).
    let dock = AskClaudeDock()
}

@MainActor
final class AskClaudeVisibility: ObservableObject {
    @Published var isOpen: Bool
    /// The column came back open at launch, or opened itself the first time a key was saved: it does
    /// not take the keyboard from the file list. Cleared by the first time the person opens it.
    var restored: Bool
    /// The column is drawn over the workspace (a window too narrow to share the row) and a click in
    /// the workspace tucked it away. It is still open: ◨ or ⌘J brings it back, and widening the
    /// window docks it again.
    @Published var tucked = false

    init(restoredOpen: Bool = false) {
        isOpen = restoredOpen
        restored = restoredOpen
    }
    /// Bumped to bring an open panel's text box the keyboard (a row's Ask Claude About This).
    @Published var focusRequests = 0
    /// Whether a question is being spoken: ⌘J does not close the panel meanwhile. Not
    /// published: the window redraws for nothing that watches it.
    var isTalking = false
}

@MainActor
final class AskClaudeChat: ObservableObject {

    /// Page 1 of the files filing help read in this chat (TE343); New Chat clears it.
    let pages = AskClaudePageCache()

    struct Item: Identifiable, Equatable, Codable {
        enum Kind: Equatable, Codable {
            case user(String)
            case assistant(String)
            case step(String, isError: Bool)
            case moved(String)
            case receipt(Receipt)
            case problem(AskClaudeProblem)
            case note(String)
            /// A passage the on-device read found, which the person may send to Claude.
            case offer(AskClaudePassage, sent: Bool)
            /// A cloud-only file Claude wanted, offered for download.
            case download(AskClaudeDownload, state: DownloadState)
            /// Filing help's answer: folders with Go to Folder.
            case filing(AskClaudeFilingCard)
            /// A card of changes to review: rows ticked, sent elsewhere, untouched.
            case plan(AskClaudePlan)
            /// Buttons answering Claude's question; used once one is clicked.
            case choices([AskClaudeChoice], used: Bool)
            /// A rule offered from a correction: Save or Not Now.
            case rule(AskClaudeRuleCard)
            /// Settings with their real controls; a click changes one.
            case settings(AskClaudeSettingCard)
            /// One of the PDF tools, run on their click.
            case pdf(AskClaudePDFCard)
            /// Names a content search found, held for their click.
            case found(AskClaudeFoundNames)
            /// Every file one question read, on one card.
            case reads(AskClaudeReadGroup)
            /// Organize's Refine as a card: the plan waiting for Send, the request, the answers
            /// (TE335). A chat from before this build shows a note where one would be; a build
            /// that holds one and meets it cold shows it as out of date.
            case refine(AskClaudeRefineCard)
            /// Try Another's running line for the hour, kept at the bottom as it updates.
            case tryAnother(AskClaudeTryAnotherLine)
            /// A change Claude made to its notes (TE307): the ✎ line, with Undo until it's used.
            case noted(AskClaudeNoted, undone: Bool)
        }
        var id = UUID()
        var kind: Kind
        /// A question that was spoken, for the mic in its bubble. Optional: a field a
        /// saved chat lacks must not fail its decode.
        var spoken: Bool?
        /// A question as it was asked, for Copy, Edit and Retry. Nil in an older saved chat, whose
        /// questions offer none of the three.
        var asked: Asked?
        /// The question's place in Claude's transcript (`AskClaudeEngine.turns`), once it joined.
        var turn: Int?
        /// What it told Claude about the cards (`since_last_answer`), unminted, once it joined:
        /// Edit and Retry tell it again when this question goes.
        var told: [String]?
    }

    /// A question as asked: its own words, what it was about, and whether it came from
    /// the box, so Edit can put it back there. A passage sent or a question asked again after a
    /// download didn't, and only Retry re-asks those.
    struct Asked: Equatable, Codable {
        var question: String
        var attachments: [Attachment]
        var editable: Bool
        /// False for words the app built and they clicked (a button under Claude's question, a
        /// card's Next, File with Claude): editable, but not words they wrote, so no note of
        /// Claude's may quote them (TE307). Nil, as typed, in chats saved before.
        var typed: Bool? = nil
        /// The past chat it carried as text (Continue, TE306): Edit and Retry carry it again, built
        /// afresh against what is hidden then.
        var carriedFrom: UUID? = nil
    }

    /// Where a download card is.
    enum DownloadState: Equatable, Codable {
        case offered
        case downloading
        case done
        /// Not Now.
        case declined
        /// Refused at the click (hidden since, gone, no room) or not delivered; says why.
        case failed(String)
        case timedOut
    }

    /// How a download's wait ended.
    enum Fetched: Equatable { case landed, failed, timedOut }

    /// What one question sent and cost, under its answer.
    struct Receipt: Equatable, Codable {
        let screenText: String
        let screenUnchanged: Bool
        let rowsSent: Int
        let rowsTotal: Int
        var promptTokens = 0
        var outputTokens = 0
        var costUSD = 0.0
        var rounds = 0
        /// The model that answered (the last round's; a fallback's when one stepped in).
        var model = ""
        /// The model asked for. Optional, like `showsModel`, so an older saved chat still loads.
        var requested: String?
        /// Whether the line under the answer names the model: when a fallback answered any round,
        /// when the model asked for differs from the last kept answer's, and on a chat's first
        /// answer when it isn't the default. A chat on one model doesn't say so under every answer.
        var showsModel: Bool?
        /// The first model other than the one asked for that answered a round, when a fallback
        /// stepped in: marked even when a later round went back to the model asked for.
        var fallbackModel: String?
        /// Whether the question joined the chat. A declined or stopped one's receipt doesn't count
        /// as the model the chat was last answered on.
        var kept: Bool?
        /// Their notes went with the question (TE307).
        var notes: AskClaudeNotesSent?
        /// The question looked unrelated to their files, so the screen stayed here (TE347c).
        var screenWithheld: Bool?
        /// Claude asked for the screen the question went without.
        var screenAsked: Bool?
    }

    /// An hour away starts a new chat; the cache would be cold by then anyway.
    static let idleReset: TimeInterval = 3600

    @Published private(set) var items: [Item] = []
    @Published private(set) var isRunning = false
    @Published private(set) var isThinking = false
    /// Names in answers that can be clicked to reveal the file: name → path, only for
    /// names this chat has seen, five characters or longer, and unique.
    @Published private(set) var linkTargets: [String: String] = [:]

    private var engine: AskClaudeEngine
    private var task: Task<Void, Never>?
    /// When the thread last changed, a card's own update included: a saved chat comes back within
    /// the hour after it.
    private var lastActivity: Date?
    /// When they last asked Claude something here: an hour past it the next question starts a new
    /// chat, the cache being cold. A Refine or Try Another card's update doesn't count; it would
    /// keep a cold transcript going at uncached prices. Nil until the first question.
    private var talkedAt: Date?
    /// What the answers Edit and Retry took back cost: spent all the same, so Past Chats' row
    /// counts it with the receipts still in the chat.
    private var takenBackUSD = 0.0
    /// This chat's id in Past Chats (TE306).
    private var chatID = UUID()
    /// The folder of the chat's first question, for its row in Past Chats.
    private var folder: String?
    /// Where a chat goes when a new one starts; nil keeps none, as in tests.
    let pastChats: AskClaudePastChats?
    /// The chat put away when this one began after an hour away, still on screen above "Earlier ·
    /// Claude doesn't see this" (decision JK). Shown, never sent.
    @Published private(set) var earlier: AskClaudePastChats.Entry?
    /// Its id, kept while it is deleted, so an Undo brings it back on screen.
    private var earlierID: UUID?
    /// Continue on a chat over an hour old: the next question carries it on, reading it back in once
    /// (decision JJ).
    @Published private(set) var continuing = false
    /// Continue on a chat that can't be read back in: the past chat whose questions and answers go
    /// with the next question, as text. Kept as the chat, not its text, so the text is built when the
    /// question goes, against what is hidden then, and a chat deleted since sends nothing.
    @Published private(set) var carryFrom: UUID?

    /// The text the next question carries, built now; nil when none, or its chat is gone.
    var carryingText: String? {
        guard let carryFrom, let stored = pastChats?.chat(carryFrom) else { return nil }
        return AskClaudePastChats.carriedText(stored, hiddenFolders: AskClaudePrivacy.hiddenFolders(in: defaults))
    }

    /// Whether the next question carries a past chat as text: one is set and still listed.
    var isCarrying: Bool {
        guard let carryFrom, let pastChats else { return false }
        return pastChats.entries.contains { $0.id == carryFrom }
    }
    /// Cards from an earlier session (a chat over an hour old when it came back, or carried on with
    /// Continue): drawn with their buttons off, since what they offered may be stale and their Undo
    /// ended with that session.
    @Published private(set) var expiredCards: Set<UUID> = []

    /// Whether a card's buttons are off: from an earlier session, or the hour has passed.
    func cardIsExpired(_ id: UUID) -> Bool { idleExpired || expiredCards.contains(id) }

    /// Cancel on "Your next question carries the earlier chat": it goes nowhere.
    func cancelCarry() {
        carryFrom = nil
        save()
    }
    /// The question running, or last run: what a download card offered during it was wanted for.
    private var askedQuestion: String?
    /// The run going is an on-device command, which asks Claude nothing.
    private var onDeviceRunning = false
    private var streamingItem: UUID?
    /// The question running, as the thread shows it: where a model switch's note goes.
    private var askedItem: UUID?
    /// The card this question's file reads gather on: the first read's, until it is sent.
    private var turnReads: UUID?
    /// What the question running tells Claude about the cards, for its item once it joins.
    private var askedTold: [String] = []
    private var receipt: Receipt?
    private var warnedNearLimit = false
    /// What was typed and not sent when the panel closed; Esc or ✕ doesn't throw it away.
    var draft = "" {
        didSet { if oldValue.isEmpty, !draft.isEmpty { draftStarted?() } }
    }
    /// A question's first key: the window warms the on-device model for it (TE338).
    var draftStarted: (() -> Void)?
    /// Apple Intelligence's answers go without a card for the rest of this chat (the held-answer
    /// card's tick). A new chat starts asking again.
    @Published private(set) var sharesAnswers = false

    func setSharesAnswers(_ on: Bool) {
        sharesAnswers = on
        if !isRunning { save() }
    }

    /// Lookups beyond the folder on screen go without a card for the rest of this chat (the
    /// lookup card's tick). A new chat starts asking again.
    @Published private(set) var sharesNames = false

    func setSharesNames(_ on: Bool) {
        sharesNames = on
        if !isRunning { save() }
    }

    /// A row attached from its menu, shown as a chip above the text box until sent.
    struct Attachment: Equatable, Identifiable, Codable {
        let path: String
        let name: String
        let isDirectory: Bool
        var id: String { path }
    }

    /// What the next question is about, in the order attached. Kept through New Chat: it belongs
    /// to the question not yet asked, not to the chat.
    @Published private(set) var attachments: [Attachment] = []
    /// Small pictures of the pages each PDF card acts on, by card and page: drawn for the card,
    /// never saved.
    @Published var pdfThumbnails: [UUID: [Int: CGImage]] = [:]
    /// Each PDF card's Edit ▸ Undo step, by card: the target it was registered against and the
    /// undo manager that holds it. Kept alive here — an undo manager doesn't retain its targets —
    /// for as long as the chat; a relaunch or New Chat drops them, and the card's Undo with them.
    var pdfUndoSteps: [UUID: (target: AnyObject, manager: UndoManager)] = [:]
    /// How far a PDF card's run has got — "File 7 of 20 · Mar.pdf" — read from the window's own
    /// run when a question is sent while it goes.
    var pdfProgress: ((UUID) -> String?)?
    /// The form `pdf` with fill opened, while this chat lasts: only its filled copies are told to
    /// Claude.
    var fillOpened: String?
    /// Called with each PDF card as it joins the chat, and with each open one restored, so the
    /// window reads its files for it.
    var pdfCardOffered: ((UUID) -> Void)? {
        didSet {
            // After the draw that installed it: reading a card publishes, and a view's body must not.
            Task { @MainActor [weak self] in
                guard let self else { return }
                for item in self.items { if case .pdf(let card) = item.kind, card.state == .checking { self.pdfCardOffered?(item.id) } }
            }
        }
    }

    /// Adds rows to the chips; one already there isn't added twice.
    func attach(_ items: [Attachment]) {
        let have = Set(attachments.map(\.path))
        attachments += items.filter { !have.contains($0.path) }
    }

    func detach(_ path: String) {
        attachments.removeAll { $0.path == path }
    }

    /// The chips, emptied: what the question being sent is about.
    func takeAttachments() -> [Attachment] {
        defer { attachments = [] }
        return attachments
    }

    /// A question typed while Claude answers, sent when the answer ends. It holds its own
    /// text and chips: the chat may start over before it runs (an hour away, a folder hidden, an
    /// update), and a new chat has neither.
    struct Queued: Equatable {
        var text: String
        var attachments: [Attachment]
        var spoken: Bool
    }

    /// The one question waiting for the answer to end. Kept through Stop and New Chat, unsent: what
    /// happens to it then is theirs to say.
    @Published private(set) var queued: Queued?
    /// Sends a queued question as the box's Send would, with its own chips; the window installs it.
    var sendQueued: ((Queued) -> Void)?
    /// True while the window holds the waiting question: the column is paused under the Vault,
    /// Settings, a sheet or another overlay. The window installs it, and sends the question when
    /// that ends (`sendQueuedIfDue`).
    var holdsQueued: (() -> Bool)?
    /// How the question running ended, for whether the queued one follows it: not after a Stop or
    /// a problem.
    private var stoppedThisRun = false
    private var problemThisRun = false

    /// Return while Claude answers: the question waits, with the chips. A second one joins the
    /// first, on its own line: only one question waits.
    func queue(_ text: String, spoken: Bool) {
        let taken = takeAttachments()
        guard var waiting = queued else {
            queued = Queued(text: text, attachments: taken, spoken: spoken)
            return
        }
        waiting.text += "\n" + text
        waiting.attachments += taken.filter { new in !waiting.attachments.contains { $0.path == new.path } }
        waiting.spoken = waiting.spoken && spoken
        queued = waiting
    }

    /// Edit on the waiting question: its text, for the box, and its chips back above it.
    func editQueued() -> String? {
        guard let waiting = queued else { return nil }
        queued = nil
        attach(waiting.attachments)
        return waiting.text
    }

    /// Cancel on the waiting question: it and its chips go.
    func cancelQueued() { queued = nil }

    /// Sends the waiting question when nothing holds it: not after a Stop or a problem, which
    /// leave it for them to send. For an answer ending and the window letting the column go.
    func sendQueuedIfDue() {
        guard !stoppedThisRun, !problemThisRun else { return }
        sendQueuedNow()
    }

    /// Sends the waiting question, unless a question is running: then it waits for that one. It
    /// waits too while the window holds it (`holdsQueued`), and the window sends it after.
    func sendQueuedNow() {
        guard let waiting = queued, !isRunning, let sendQueued, holdsQueued?() != true else { return }
        queued = nil
        sendQueued(waiting)
    }
    /// Counts key changes, so a read that overlapped one isn't cached.
    private var keyChanges = 0
    /// A folder was hidden since this chat began. What Claude already saw of it is in the chat it
    /// would resend, so the next question starts a new one.
    private var hiddenSinceStart = false
    /// What has been hidden for all of this chat, so Claude has seen none of it. Hiding something
    /// more restarts it at the next question; hiding and then un-hiding it before then does not.
    /// Narrowed at each question and during each answer: a folder shown to Claude for one, and
    /// hidden again after, restarts it too.
    private var hiddenAtStart: Set<String>
    /// Counts questions and new chats, so a run that New Chat replaced is ignored as it unwinds.
    private var run = 0
    private let defaults: UserDefaults
    private let makeEngine: @MainActor () -> AskClaudeEngine
    private let readKey: @Sendable () -> String?
    /// The key, read once per chat, off the main thread: it is a Keychain decrypt through
    /// securityd, which can hold the main thread for seconds.
    private var cachedKey: String?
    private let now: () -> Date
    /// Where the chat is kept between launches; nil keeps it in memory only.
    private let storeURL: URL?

    static let defaultStore: URL? = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
        .appendingPathComponent("SyncCloud/AskClaude/chat.json")
    static let defaultHistoryStore: URL? = defaultStore?.deletingLastPathComponent().appendingPathComponent("prompts.json")

    /// The questions typed into the box, for Up and Down; kept between launches beside the chat.
    /// New Chat clears them; the chat's own fresh starts don't (`newChat`).
    private var promptHistory = AskClaudePromptHistory()
    private let historyURL: URL?

    /// What is written between launches: the thread, when it was last used, and the transcript.
    struct Stored: Codable {
        var items: [Item]
        var lastActivity: Date
        var engine: AskClaudeEngine.Snapshot
        /// Lines for Claude not yet sent; absent in a chat saved before they existed.
        var sinceLastAnswer: [String]?
        /// What was hidden from Claude when the chat began, so a folder hidden just before a quit
        /// still starts a new chat after the relaunch; absent in older chats.
        var hiddenAtStart: [String]?
        /// The card's tick for the rest of the chat; absent in older chats.
        var sharesAnswers: Bool?
        /// The lookup card's tick for the rest of the chat; absent in older chats.
        var sharesNames: Bool?
        /// Each share's question and the files it carries, so Retry after a relaunch still
        /// refuses one hidden since; absent in older chats.
        var carried: [String: [String]]?
        /// When they last asked Claude something; absent in older chats, which take `lastActivity`.
        var talkedAt: Date?
        /// The folder of its first question, for its row in Past Chats; absent in older chats.
        var folder: String?
        /// Its id in Past Chats; absent in older chats, which get one when put away.
        var id: UUID?
        /// The chat still on screen above it, put away when this one began after an hour away.
        var earlier: UUID?
        /// Cards from an earlier session, drawn with their buttons off.
        var expired: [UUID]?
        /// Continue was pressed: the next question reads the chat back in.
        var continuing: Bool?
        /// Continue in a New Chat was pressed: the past chat the next question carries as text.
        var carryFrom: UUID?
        /// What answers taken back by Edit and Retry cost; absent while nothing was.
        var takenBackUSD: Double?

        init(items: [Item], lastActivity: Date, engine: AskClaudeEngine.Snapshot, sinceLastAnswer: [String]?,
             hiddenAtStart: [String]?, sharesAnswers: Bool?, sharesNames: Bool? = nil, carried: [String: [String]]? = nil,
             talkedAt: Date? = nil, folder: String? = nil, id: UUID? = nil, earlier: UUID? = nil, expired: [UUID]? = nil,
             continuing: Bool? = nil, carryFrom: UUID? = nil, takenBackUSD: Double? = nil) {
            self.takenBackUSD = takenBackUSD
            self.continuing = continuing
            self.carryFrom = carryFrom
            self.expired = expired
            self.folder = folder
            self.id = id
            self.earlier = earlier
            self.items = items
            self.lastActivity = lastActivity
            self.talkedAt = talkedAt
            self.engine = engine
            self.sinceLastAnswer = sinceLastAnswer
            self.hiddenAtStart = hiddenAtStart
            self.sharesAnswers = sharesAnswers
            self.sharesNames = sharesNames
            self.carried = carried
        }

        /// Items one at a time, so one that won't decode costs a note rather than the whole chat: a
        /// card kind this build doesn't know, from a newer build or a later change to its fields,
        /// would otherwise fail the decode of everything.
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            items = try container.decode(TolerantItems.self, forKey: .items).items
            lastActivity = try container.decode(Date.self, forKey: .lastActivity)
            engine = try container.decode(AskClaudeEngine.Snapshot.self, forKey: .engine)
            sinceLastAnswer = try container.decodeIfPresent([String].self, forKey: .sinceLastAnswer)
            hiddenAtStart = try container.decodeIfPresent([String].self, forKey: .hiddenAtStart)
            sharesAnswers = try container.decodeIfPresent(Bool.self, forKey: .sharesAnswers)
            sharesNames = try container.decodeIfPresent(Bool.self, forKey: .sharesNames)
            carried = try container.decodeIfPresent([String: [String]].self, forKey: .carried)
            talkedAt = try container.decodeIfPresent(Date.self, forKey: .talkedAt)
            folder = try container.decodeIfPresent(String.self, forKey: .folder)
            id = try container.decodeIfPresent(UUID.self, forKey: .id)
            earlier = try container.decodeIfPresent(UUID.self, forKey: .earlier)
            expired = try container.decodeIfPresent([UUID].self, forKey: .expired)
            continuing = try container.decodeIfPresent(Bool.self, forKey: .continuing)
            carryFrom = try container.decodeIfPresent(UUID.self, forKey: .carryFrom)
            takenBackUSD = try container.decodeIfPresent(Double.self, forKey: .takenBackUSD)
        }
    }

    /// The saved items, each decoded on its own. A run of unreadable ones becomes one note in
    /// their place, so the chat reads as it did with a gap he can see.
    struct TolerantItems: Decodable {
        static let unreadableNote = "A card here couldn’t be read by this version of SyncCloud, so it isn’t shown."

        let items: [Item]

        init(from decoder: Decoder) throws {
            var container = try decoder.unkeyedContainer()
            var items: [Item] = []
            var skipped = 0
            while !container.isAtEnd {
                if let item = try? container.decode(Item.self) {
                    items.append(item)
                } else {
                    // A failed decode doesn't advance the container; this does.
                    _ = try container.decode(Skipped.self)
                    skipped += 1
                    if case .note(Self.unreadableNote)? = items.last?.kind { continue }
                    items.append(Item(kind: .note(Self.unreadableNote)))
                }
            }
            if skipped > 0 {
                Logger.shared.warning("Ask Claude: \(skipped) saved card\(skipped == 1 ? "" : "s") couldn’t be read and \(skipped == 1 ? "is" : "are") shown as a note")
            }
            self.items = items
        }

        /// Any one JSON value, read and thrown away.
        private struct Skipped: Decodable {
            init(from decoder: Decoder) throws {}
        }
    }

    /// What they did on Claude's cards since its last answer (applied, undid, Not Now), sent with
    /// their next question: Claude sees nothing the card does, and would answer from the moment it
    /// offered the card.
    private(set) var sinceLastAnswer: [String] = []

    /// The settings cards' undo and redo: the chat's, so they outlive the panel.
    let settingsUndo = AskClaudeSettingsUndo()

    /// Messages held back because they held an API key, and their keys, by card.
    /// In memory only: never saved with the chat, gone with New Chat and a relaunch.
    private var caughtMessages: [UUID: (message: String, key: String)] = [:]
    /// A message for the text box to take back: Edit Message on a caught-key card.
    @Published var draftToRestore: String?

    /// The question last asked, as shown and with what it was about, for an at-limit card's Ask
    /// Again; and that, per card. In memory only.
    var lastAsked: (shown: String?, attached: [Attachment]) = (nil, [])
    private var askAgainContexts: [UUID: (shown: String?, attached: [Attachment])] = [:]

    /// What an at-limit card's question was about, when the chat still has it.
    func askAgainContext(_ id: UUID) -> (shown: String?, attached: [Attachment]) { askAgainContexts[id] ?? (nil, []) }

    /// The card buttons being pressed now, so a second click while one runs does nothing.
    var pressing: Set<String> = []

    /// Told when the key changes, for the Refine that waited for one (TE335, LU-A).
    var onKeyChanged: (() -> Void)?
    /// Organize's Refine, pressed with no key: the files it was about, until the key is saved and its
    /// plan card appears. In memory only.
    var pendingRefine: (source: String, paths: [String])?

    /// The Refine card whose pass Undo Refine would take back: the manager keeps one pass's undo,
    /// the latest, so only the card that sent it offers Undo. In memory only, like that undo.
    var refineUndoCard: UUID?

    /// Holds back a message with an API key in it, putting a card in its place.
    /// - Returns: Whether it held the message back.
    func catchKey(_ message: String) -> Bool {
        guard let key = AskClaudeKeyCatch.key(in: message) else { return false }
        let item = Item(kind: .settings(.caughtKey(in: message)))
        items.append(item)
        lastActivity = now()
        talkedAt = lastActivity
        caughtMessages[item.id] = (message, key)
        Logger.shared.info("Ask Claude: held back a message that holds an API key")
        if !isRunning { save() }
        return true
    }

    /// The key a caught-key card holds back, while the chat still has it.
    func caughtKey(_ id: UUID) -> String? { caughtMessages[id]?.key }

    /// Lets go of a caught key once it is saved.
    func forgetCaughtKey(_ id: UUID) { caughtMessages[id] = nil }

    /// Edit Message: the message goes back to the text box, and its card goes.
    func editCaught(_ id: UUID) {
        guard let message = caughtMessages.removeValue(forKey: id)?.message else { return }
        items.removeAll { $0.id == id }
        draftToRestore = message
        if !isRunning { save() }
    }

    /// A line about a card for Claude, sent with the next question.
    func tellClaude(_ line: String) {
        sinceLastAnswer.append(line)
        if !isRunning { save() }
    }

    /// A line that replaces an unsent one about the same setting: five clicks through a setting
    /// reach Claude as one line, first value to last. Only "`prefix`to …" and "`prefix`back
    /// …" are its own lines; "They set Theme " must not take "They set Theme for Dropbox (Work) …".
    func tellClaude(_ line: String, replacing prefix: String) {
        sinceLastAnswer.removeAll { $0.hasPrefix(prefix + "to ") || $0.hasPrefix(prefix + "back ") }
        tellClaude(line)
    }

    /// What Claude is told after Apply: the card, its summary, and each row that didn't run, why;
    /// a count for a card whose rows Claude never had (`AskClaudePlan.applyReport`).
    static func applyReport(_ plan: AskClaudePlan) -> String { plan.applyReport }

    /// A PDF card's run still going, as Claude hears it with each question until it ends.
    static func stillRunning(_ title: String, progress: String?) -> String {
        "Your card “\(title)” is still running" + (progress.map { " (\($0))" } ?? "")
            + "; what it makes is reported when it ends."
    }

    /// A file a line for Claude names, marked to get its handle when the line is sent:
    /// "“Lease.pdf” ⟦/abs/Lease.pdf⟧" goes as "“Lease.pdf” (r52)". Kept as the path until then, so
    /// a line written while Claude answers never takes a handle the answer's own tools could give
    /// out again, and a restart mints it afresh in the new chat.
    static func fileMark(_ path: String) -> String { "⟦\(path)⟧" }

    /// The lines with each file mark made a handle. A line marking a file now on Never show Claude
    /// is left out whole, with a line saying so: its other words (the file's name, its new home,
    /// why) are about that file too.
    static func minted(_ lines: [String], handles: inout AskClaudeHandles, isHidden: (String) -> Bool) -> [String] {
        func marks(_ line: String) -> [String] {
            var paths: [String] = []
            var rest = Substring(line)
            while let open = rest.firstIndex(of: "⟦"), let close = rest[open...].firstIndex(of: "⟧") {
                paths.append(String(rest[rest.index(after: open)..<close]))
                rest = rest[rest.index(after: close)...]
            }
            return paths
        }
        let kept = lines.filter { !marks($0).contains(where: isHidden) }
        var out = kept.map { line in
            var out = ""
            var rest = Substring(line)
            while let open = rest.firstIndex(of: "⟦"), let close = rest[open...].firstIndex(of: "⟧") {
                out += rest[..<open]
                out += "(\(handles.handle(for: String(rest[rest.index(after: open)..<close]))))"
                rest = rest[rest.index(after: close)...]
            }
            return out + rest
        }
        let dropped = lines.count - kept.count
        if dropped > 0 {
            out.append(dropped == 1 ? "A note about a file in a folder hidden from you was left out."
                                    : "\(dropped) notes about files in folders hidden from you were left out.")
        }
        return out
    }

    /// The question as sent, with what happened on the cards in front of it, as data.
    static func withSinceLastAnswer(_ lines: [String], _ question: String) -> String {
        guard !lines.isEmpty else { return question }
        return "<since_last_answer>\n" + lines.map { "- " + AskClaudeScreenCard.escape($0) }.joined(separator: "\n")
            + "\n</since_last_answer>\n\n" + question
    }

    init(defaults: UserDefaults = .standard,
         makeEngine: @escaping @MainActor () -> AskClaudeEngine = { AskClaudeEngine() },
         readKey: @escaping @Sendable () -> String? = { AnthropicKeychain.read() },
         now: @escaping () -> Date = Date.init,
         // Nil by default: only the app's own chat passes the real file, so a test host (which is
         // SyncCloud, with his home folder) can never write over his chat.
         storeURL: URL? = nil,
         historyURL: URL? = nil,
         // Where a changed key is announced; tests pass their own, since a post to the shared
         // one reaches every chat in the process.
         keyChanges: NotificationCenter = .default,
         // Nil by default, for the same reason as `storeURL`.
         pastChats: AskClaudePastChats? = nil) {
        self.pastChats = pastChats
        self.hiddenAtStart = Set(AskClaudePrivacy.hiddenFolders(in: defaults))
        self.defaults = defaults
        self.makeEngine = makeEngine
        self.readKey = readKey
        self.now = now
        self.storeURL = storeURL
        self.historyURL = historyURL
        self.engine = makeEngine()
        restore()
        restoreHistory()
        // A chat deleted, cleared or re-hidden under the one shown above the line follows it there.
        pastChats?.onRefresh = { [weak self] in
            guard let self, let id = self.earlierID else { return }
            let now = self.pastChats?.entries.first { $0.id == id }
            if now != self.earlier { self.earlier = now }
        }
        // A key replaced or removed in Settings reaches this chat at once, not at its next start.
        keyCenter = keyChanges
        // Hiding a folder (from the panel or Settings) marks the chat to start fresh.
        hiddenObserver = keyChanges.addObserver(forName: AskClaudePrivacy.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.noteHiddenListChanged() }
        }
        // A Revert in Activity reaches an open chat with its next question.
        revertObserver = keyChanges.addObserver(forName: SettingsRevert.didRevert, object: nil, queue: .main) { [weak self] note in
            let line = note.userInfo?["line"] as? String
            MainActor.assumeIsolated {
                guard let self, let line, !self.items.isEmpty else { return }
                self.tellClaude(line)
            }
        }
        keyObserver = keyChanges.addObserver(forName: AnthropicKeychain.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.cachedKey = nil
                self?.keyChanges += 1
                self?.onKeyChanged?()
            }
        }
    }

    nonisolated(unsafe) private var keyObserver: NSObjectProtocol?
    nonisolated(unsafe) private var hiddenObserver: NSObjectProtocol?
    nonisolated(unsafe) private var revertObserver: NSObjectProtocol?

    private func noteHiddenListChanged() {
        let now = Set(AskClaudePrivacy.hiddenFolders(in: defaults))
        // Shown while Claude answers: its tools may look in it now.
        if isRunning { hiddenAtStart.formIntersection(now) }
        hiddenSinceStart = !now.subtracting(hiddenAtStart).isEmpty && !items.isEmpty
    }
    nonisolated(unsafe) private var keyCenter: NotificationCenter?

    deinit {
        if let keyObserver { keyCenter?.removeObserver(keyObserver) }
        if let hiddenObserver { keyCenter?.removeObserver(hiddenObserver) }
        if let revertObserver { keyCenter?.removeObserver(revertObserver) }
    }

    /// Picks up the last chat if it was used within the hour; an older one is deleted.
    private func restore() {
        guard let storeURL, FileManager.default.fileExists(atPath: storeURL.path) else { return }
        guard let data = try? Data(contentsOf: storeURL) else {
            storeIsUnreadable = true
            setAsideUnreadableStore(storeURL, why: "it couldn’t be opened")
            return
        }
        let stored: Stored
        do {
            stored = try JSONDecoder().decode(Stored.self, from: data)
        } catch {
            // Said, not silent: the chat he expected back is gone, and this is why. Kept, not
            // overwritten by the next save: a newer build's file, say, still holds the chat.
            storeIsUnreadable = true
            setAsideUnreadableStore(storeURL, why: error.localizedDescription)
            return
        }
        // An hour-old chat stays on screen, and the next question starts a new one (decision JK).
        // One past the keep length goes to Past Chats, which deletes it.
        if let days = pastChats?.keep.days, now().timeIntervalSince(stored.talkedAt ?? stored.lastActivity) > Double(days) * 86_400 {
            var stored = stored
            (stored.earlier, stored.continuing, stored.carryFrom) = (nil, nil, nil)
            pastChats?.archive(stored, id: stored.id ?? UUID())
            Self.removeIfPresent(storeURL, what: "the old saved chat")
            return
        }
        load(stored)
        earlierID = stored.earlier
        if let earlierID { earlier = pastChats?.entry(earlierID) }
        // Read the list now, so the carry's note can tell whether its chat is still there.
        if let carryFrom { _ = pastChats?.entry(carryFrom) }
    }

    /// Takes a saved chat in as the chat in the panel: at launch, and for Continue.
    private func load(_ stored: Stored) {
        chatID = stored.id ?? UUID()
        folder = stored.folder
        expiredCards = Set(stored.expired ?? [])
        if now().timeIntervalSince(stored.talkedAt ?? stored.lastActivity) > Self.idleReset {
            expiredCards.formUnion(stored.items.map(\.id))
        }
        engine.restore(stored.engine)
        sinceLastAnswer = stored.sinceLastAnswer ?? []
        sharesAnswers = stored.sharesAnswers ?? false
        sharesNames = stored.sharesNames ?? false
        carried = stored.carried ?? [:]
        items = Self.withoutRepeatedSteps(stored.items).map(Self.notWaiting)
        continuing = stored.continuing ?? false
        carryFrom = stored.carryFrom
        // A chat saved only for its carry has nothing asked yet.
        lastActivity = items.isEmpty ? nil : stored.lastActivity
        // A chat saved before `talkedAt` took `lastActivity`; one with no question yet (only Refine
        // cards) has no talk to time, as it hadn't before the quit.
        talkedAt = stored.talkedAt ?? (items.contains { if case .user = $0.kind { true } else { false } } ? stored.lastActivity : nil)
        takenBackUSD = stored.takenBackUSD ?? 0
        // Judged against what was hidden when the chat began, not at this launch: a folder hidden
        // and then a quit must still keep what Claude saw of it out of the next question. A chat
        // saved without it can't be judged, so it starts over once if anything is hidden.
        let hiddenNow = Set(AskClaudePrivacy.hiddenFolders(in: defaults))
        if let atStart = stored.hiddenAtStart {
            hiddenAtStart = Set(atStart)
            hiddenSinceStart = !hiddenNow.subtracting(hiddenAtStart).isEmpty && !items.isEmpty
        } else {
            hiddenAtStart = []
            hiddenSinceStart = !hiddenNow.isEmpty && !items.isEmpty
        }
        refreshLinkTargets()
    }

    /// A chat saved before a move took its step's place still holds both lines.
    static func withoutRepeatedSteps(_ items: [Item]) -> [Item] {
        var kept: [Item] = []
        for item in items {
            if case .moved = item.kind, let last = kept.last, case .step(_, isError: false) = last.kind { kept.removeLast() }
            kept.append(item)
        }
        return kept
    }

    /// A card saved mid-download comes back offered: the wait ended with the app, and a second
    /// click finds the file already here if the download finished on its own.
    static func notWaiting(_ item: Item) -> Item {
        var item = item
        switch item.kind {
        case .download(let download, .downloading):
            item.kind = .download(download, state: .offered)
        case .pdf(var card) where card.state == .running:
            // The app quit while it ran: what it wrote is on disk, but the card hadn't heard yet.
            card.state = .quitWhileRunning
            item.kind = .pdf(card)
        case .pdf(var card) where card.state == .offered:
            // Read again before the button wakes: the files may have changed since.
            card.state = .checking
            item.kind = .pdf(card)
        case .refine(let card):
            // The plan it waited on, or the request it ran, ended with the app: it cannot send now.
            item.kind = .refine(card.restored)
        case .plan(var plan) where plan.state == .applying:
            // The app quit while it applied: what ran is on disk, and its Undo went with the app.
            plan.state = .partlyApplied
            plan.summary = "SyncCloud quit while this was being applied, so some changes may not have run."
            item.kind = .plan(plan)
        default:
            break
        }
        return item
    }

    /// A card turned into another, in its place (Move Here on filing help's card).
    func replace(_ id: UUID, with kind: Item.Kind) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].kind = kind
        if !isRunning { save() }
    }

    /// Removes a store file, saying so only when the removal failed for a reason other than the
    /// file already being gone, which is the usual case: `save()` runs this on every empty save.
    /// A file that stays would bring an old chat or old questions back at the next launch.
    static func removeIfPresent(_ url: URL, what: String) {
        do {
            try FileManager.default.removeItem(at: url)
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
            return
        } catch {
            Logger.shared.warning("Ask Claude: couldn't remove \(what) at \(url.path) — \(error.localizedDescription)")
        }
    }

    /// Set while the saved chat on disk couldn't be read and is still there: no save may write
    /// over it or remove it until it has been moved aside.
    private var storeIsUnreadable = false

    /// Moves the unreadable saved chat out of the way, under a name of its own
    /// (`UnreadableSetAside`), so the chat it held survives the fresh one. A move that fails leaves
    /// `storeIsUnreadable` set, and saves wait; a file gone since leaves nothing to keep.
    @discardableResult
    private func setAsideUnreadableStore(_ storeURL: URL, why: String? = nil) -> Bool {
        let fileManager = FileManager.default
        let reason = why.map { " (\($0))" } ?? ""
        let kept = UnreadableSetAside.destination(for: storeURL, at: now(), fileManager: fileManager)
        do {
            try fileManager.moveItem(at: storeURL, to: kept)
            storeIsUnreadable = false
            Logger.shared.warning("Ask Claude: the saved chat couldn’t be read\(reason), so it has been kept as "
                                  + "\(kept.lastPathComponent) and a new chat starts")
            return true
        } catch {
            if (try? fileManager.attributesOfItem(atPath: storeURL.path)) == nil {
                storeIsUnreadable = false
                return true
            }
            Logger.shared.error("Ask Claude: the saved chat couldn’t be read\(reason) nor set aside "
                                + "(\(error.localizedDescription)); it is NOT overwritten, so this chat isn’t saved until it can be moved")
            return false
        }
    }

    private func save() {
        guard let storeURL else { return }
        if storeIsUnreadable, !setAsideUnreadableStore(storeURL) { return }
        guard let stored = storedNow() else {
            Self.removeIfPresent(storeURL, what: "the emptied saved chat")
            return
        }
        do {
            let data = try JSONEncoder().encode(stored)
            try FileManager.default.createDirectory(at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: storeURL, options: .atomic)
        } catch {
            Logger.shared.warning("Ask Claude: the chat couldn’t be saved — \(error.localizedDescription)")
        }
    }

    /// The chat as it is saved, or nil when it is empty.
    private func storedNow() -> Stored? {
        // An empty chat is saved only while it carries a past one, so the carry outlasts a quit.
        guard !items.isEmpty ? lastActivity != nil : carryFrom != nil else { return nil }
        // What a file said that never went to Claude stays off the disk (decision SY): such a card
        // comes back with its buttons off, as one from an earlier session does.
        var expiredCards = expiredCards
        let items = items.map { item in
            var kept = item
            switch item.kind {
            case .offer(let passage, let sent):
                guard let stripped = passage.keptForDisk(textSent: sent || passage.autoShared == .answerAndText,
                                                         answerSent: passage.answerSent == true,
                                                         wholeSent: passage.wholeSent == true) else { return item }
                kept.kind = .offer(stripped, sent: sent)
            case .reads(let group):
                guard let stripped = group.keptForDisk() else { return item }
                kept.kind = .reads(stripped)
            default:
                return item
            }
            expiredCards.insert(item.id)
            return kept
        }
        return Stored(items: items, lastActivity: lastActivity ?? now(), engine: engine.snapshot,
                      sinceLastAnswer: sinceLastAnswer.isEmpty ? nil : sinceLastAnswer,
                      hiddenAtStart: hiddenAtStart.sorted(), sharesAnswers: sharesAnswers ? true : nil,
                      sharesNames: sharesNames ? true : nil, carried: carried.isEmpty ? nil : carried, talkedAt: talkedAt,
                      folder: folder, id: chatID, earlier: earlierID,
                      expired: expiredCards.isEmpty ? nil : expiredCards.map(\.self),
                      continuing: continuing ? true : nil, carryFrom: carryFrom,
                      takenBackUSD: takenBackUSD > 0 ? takenBackUSD : nil)
    }

    // MARK: Past chats (TE306)

    /// Puts the chat in the panel away in Past Chats. One stopped mid-question can't be read back in:
    /// its transcript may end in a tool call still waiting on its result, so Continue takes it as text.
    @discardableResult
    private func archiveCurrent() -> UUID? {
        guard let pastChats, var stored = storedNow(), AskClaudePastChats.isWorthKeeping(items) else { return nil }
        // An on-device command running asks Claude nothing: the transcript is whole.
        if isRunning, !onDeviceRunning { stored.engine.setting = nil }
        stored.earlier = nil
        stored.continuing = nil
        stored.carryFrom = nil
        pastChats.archive(stored, id: chatID)
        return chatID
    }

    /// An hour since the last question, and Continue not pressed: the next question starts afresh.
    private var idleExpired: Bool {
        guard !continuing, let last = talkedAt else { return false }
        return now().timeIntervalSince(last) > Self.idleReset
    }

    /// Whether coming back to the panel, or something the app puts in it (Refine with Claude, File
    /// With, Ask Claude About This), finds a chat left behind rather than one under way: an hour
    /// since the thread last changed, a card's update or Continue included. Not
    /// `startsOverAtNextQuestion`: an hour past the last question with a Refine card answered
    /// minutes ago is a session under way, and the question that starts over keeps that card
    /// (`aCardsUpdateKeepsTheThreadButNotClaudesChat`).
    ///
    /// Never a chat with a card still at work (a PDF run's progress isn't activity, and it can
    /// outlast the hour), nor one with a question back in the box for Edit, and never one Past
    /// Chats wouldn't keep: one with no question, such as Refine cards alone, would be thrown away
    /// rather than put away.
    var isLeftBehind: Bool {
        guard !isRunning, !items.isEmpty, editing == nil, let last = lastActivity else { return false }
        guard now().timeIntervalSince(last) > Self.idleReset else { return false }
        guard !items.contains(where: { Self.isAtWork($0.kind) }) else { return false }
        return AskClaudePastChats.isWorthKeeping(items)
    }

    /// A card whose work is still going on this Mac: a PDF run, a plan being applied, a Refine
    /// request, a download. A restored chat has none (`notWaiting`).
    static func isAtWork(_ kind: Item.Kind) -> Bool {
        switch kind {
        case .plan(let plan): plan.state == .applying
        case .pdf(let card): card.state == .running
        case .refine(let card): if case .sending = card.phase { true } else { false }
        case .download(_, .downloading): true
        default: false
        }
    }

    /// A chat left behind goes to Past Chats, out of view, and a fresh one starts: they came back,
    /// or the app is starting something of its own, so the old thread is only in the way. A question
    /// typed under it still starts over keeping it in view (decision JK). True when it started one.
    @discardableResult
    func startAfreshIfLeftBehind() -> Bool {
        guard isLeftBehind else { return false }
        startOver()
        Logger.shared.info("Ask Claude: a chat left behind went to Past Chats, and a new one started")
        return true
    }

    /// What Continue does for the chat on screen, when the next question would start a new one;
    /// nil when it carries on anyway.
    var currentResume: AskClaudePastChats.Resume? {
        guard !isRunning, startsOverAtNextQuestion, let stored = storedNow() else { return nil }
        let hidden = AskClaudePrivacy.hiddenFolders(in: defaults)
        let names = AskClaudePastChats.hiddenNames(in: stored, context: .init(hiddenFolders: hidden))
        let way = AskClaudePastChats.way(stored, hiddenNames: names, hiddenSince: hiddenSinceStart, hiddenFolders: hidden)
        return AskClaudePastChats.price(way, model: model, warm: !idleExpired)
    }

    /// What the next question costs to read this chat back in after Continue, as the button said.
    var continuingCost: Double? {
        guard continuing, let tokens = contextTokens else { return nil }
        let warm = talkedAt.map { now().timeIntervalSince($0) <= Self.idleReset } ?? false
        return AskClaudePastChats.readBackCost(tokens: tokens, lastModel: engine.lastKept?.model, model: model, warm: warm)
    }

    /// Continue under the chat on screen after an hour away: the next question reads it back in, or,
    /// when it can't be, a new chat starts and carries it as text.
    func continueThisChat() {
        guard let resume = currentResume else { return }
        switch resume {
        case .readBack:
            continuing = true
            // Choosing to carry on is activity: the chat is under way for the next hour, no longer.
            lastActivity = now()
            expiredCards.formUnion(items.map(\.id))
            save()
            Logger.shared.info("Ask Claude: Continue — the next question reads this chat back in")
        case .asText:
            startOver(keepingInView: true)
            // The chat just put away, now the one shown above the line.
            carryFrom = earlierID
            save()
            Logger.shared.info("Ask Claude: Continue — a new chat carries the last one as text")
        }
    }

    /// Continue on a past chat: it becomes the chat in the panel, and the one there is put away.
    @discardableResult
    func continuePast(_ id: UUID) -> Bool {
        guard !isRunning, let pastChats, let entry = pastChats.entries.first(where: { $0.id == id }),
              let stored = pastChats.chat(id) else { return false }
        switch entry.way {
        case .readBack:
            startOver()
            _ = pastChats.take(id)
            load(stored)
            continuing = true
            carryFrom = nil
            lastActivity = now()
            expiredCards.formUnion(items.map(\.id))
            save()
            Logger.shared.info("Ask Claude: Continue — a past chat is back, and the next question reads it back in")
        case .asText:
            startOver()
            earlierID = entry.id
            earlier = entry
            carryFrom = entry.id
            save()
            Logger.shared.info("Ask Claude: Continue — a new chat carries a past one as text")
        }
        return true
    }

    /// The question before the one in the box (Up), or nil when there's none.
    func recallOlder(than current: String) -> String? { promptHistory.older(than: current) }

    /// The question after the one in the box (Down), ending at the unsent draft; nil at the draft.
    func recallNewer(than current: String) -> String? { promptHistory.newer(than: current) }

    /// A question sent from the box, kept for Up.
    func rememberSent(_ question: String) {
        promptHistory.record(question)
        guard let historyURL else { return }
        do {
            let data = try JSONEncoder().encode(promptHistory.entries)
            try FileManager.default.createDirectory(at: historyURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: historyURL, options: .atomic)
        } catch {
            Logger.shared.warning("Ask Claude: the typed questions couldn’t be saved — \(error.localizedDescription)")
        }
    }

    /// New Chat, the button: a fresh chat, and the questions typed so far forgotten with it. The
    /// chat's own fresh starts (an hour away, a hidden folder, an app update) keep them: they
    /// come as a question is sent, and that question has just been remembered.
    func newChat() {
        startOver()
        promptHistory = AskClaudePromptHistory()
        if let historyURL { Self.removeIfPresent(historyURL, what: "the typed questions") }
    }

    private func restoreHistory() {
        guard let historyURL, let data = try? Data(contentsOf: historyURL) else { return }
        guard let entries = try? JSONDecoder().decode([String].self, from: data) else {
            Logger.shared.warning("Ask Claude: the typed questions couldn’t be read, so Up starts empty")
            return
        }
        promptHistory = AskClaudePromptHistory(entries: entries)
    }

    private func refreshLinkTargets() {
        var byName: [String: [String]] = [:]
        for path in engine.handles.paths {
            let name = (path as NSString).lastPathComponent
            if name.count >= 5 { byName[name, default: []].append(path) }
        }
        linkTargets = byName.compactMapValues { $0.count == 1 ? $0[0] : nil }
    }

    /// A line in the thread from the app itself, such as a folder just hidden.
    func addNote(_ text: String) {
        items.append(Item(kind: .note(text)))
        // Not mid-question: between rounds the transcript ends in tool calls whose results aren't
        // in it yet, and a chat restored from that is refused by the API. The run saves when it ends.
        if !isRunning { save() }
    }

    /// A file's text made safe inside a `<file>` block: a `</file>` in it can't end the block.
    static func fenced(_ text: String) -> String {
        text.replacingOccurrences(of: "</file", with: "<\u{200B}/file", options: .caseInsensitive)
    }

    /// What a click on an offer card sends: the on-device answer it holds, the passage, or all the
    /// text read (Share All Content).
    enum OfferPart {
        case answer, passage, whole
        /// A found-names card's Share Details, or Customize's share: `takeFound`, not
        /// `takeOffer`. Customize with every detail unticked sends the names alone.
        case names
    }

    /// What Customize changes on a found-names card.
    enum FoundEdit: Equatable {
        /// Opens Customize, or Cancel: closes it and forgets its ticks.
        case customize(Bool)
        /// A detail in or out: "folder", "kind", "size", "date", "tags".
        case detail(String)
        /// Select All, or None.
        case all(Bool)
    }

    /// Customize on a found-names card: opening it, a detail's tick, Select All or None. Nothing
    /// changes once the card is shared.
    func editFound(_ id: UUID, _ edit: FoundEdit) {
        guard let index = items.firstIndex(where: { $0.id == id }), case .found(var found) = items[index].kind,
              found.sent != true else { return }
        switch edit {
        case .customize(let open):
            found.customizing = open ? true : nil
            if !open {
                found.unticked = nil
                found.omitted = nil
            }
        case .detail(let key):
            guard AskClaudeFoundNames.detailKeys.contains(key) else { return }
            var out = Set(found.omitted ?? [])
            if out.contains(key) { out.remove(key) } else { out.insert(key) }
            found.omitted = out.isEmpty ? nil : AskClaudeFoundNames.detailKeys.filter(out.contains)
        case .all(let on):
            found.unticked = on ? nil : (found.files ?? []).map(\.path)
        }
        items[index].kind = .found(found)
        if !isRunning { save() }
    }

    /// The question that sends part of an offered card, and what the thread shows for it; marks
    /// that part sent. Nil when that offer is gone or that part already sent, or its file is hidden
    /// from Claude now: then the card goes, with its text, and a note says why.
    /// A share goes only into the chat it was offered in, and is remembered by the files it
    /// carries: a share the next question would carry into a new chat (an hour away, or a folder
    /// hidden since) is refused with a note, and Retry or Ask Again of a share refuses once one of
    /// its files is hidden.
    func takeOffer(_ id: UUID, _ part: OfferPart = .passage) -> (question: String, shown: String)? {
        carry(id) { takeOfferPart(id, part) }
    }

    func takeFound(_ id: UUID) -> (question: String, shown: String)? {
        carry(id) { takeFoundPart(id) }
    }

    /// The files each share's question carries, by its text, for `ask` to check again.
    private var carried: [String: [String]] = [:]

    private func carry(_ id: UUID, _ take: () -> (question: String, shown: String)?) -> (question: String, shown: String)? {
        guard !isRunning, let item = items.first(where: { $0.id == id }) else { return nil }
        let hidden = AskClaudePrivacy.Matcher(AskClaudePrivacy.hiddenFolders(in: defaults))
        // A card whose own file is hidden since says so itself, in the share's own note.
        if let why = startsOverNext, !Self.carriedPaths(item.kind).contains(where: hidden.isHidden) {
            addNote("Didn’t share: \(why), so the next question starts a new chat, without this card. Ask again to read it afresh.")
            return nil
        }
        guard let out = take() else { return nil }
        carried[out.question] = Self.carriedPaths(item.kind)
        return out
    }

    /// The files a share sends: the ticked ones, so a file left out and hidden
    /// since neither stops the share nor a later Retry of it.
    private static func carriedPaths(_ kind: Item.Kind) -> [String] {
        switch kind {
        case .offer(let passage, _): passage.path.map { [$0] } ?? []
        case .reads(let group): group.ticked.compactMap(\.path)
        // And the folder searched: a search that found nothing still says what its files hold.
        case .found(let found): (found.files == nil ? found.paths : found.ticked.map(\.path)) + (found.folderPath.map { [$0] } ?? [])
        default: []
        }
    }

    /// Why the next question will start a new chat, or nil when it carries on in this one.
    /// Every case `startsOverAtNextQuestion` counts, an app update's included:
    /// a share's handles are minted in this chat's table, and a new chat's counts from r1 again.
    private var startsOverNext: String? {
        guard startsOverAtNextQuestion else { return nil }
        if idleExpired { return "this chat is over an hour old" }
        if hiddenSinceStart { return "a folder was hidden from Claude since this chat began" }
        return "SyncCloud was updated since this chat began"
    }

    private func takeOfferPart(_ id: UUID, _ part: OfferPart) -> (question: String, shown: String)? {
        // Not while a question runs: the send would be refused, and the offer marked sent anyway.
        guard !isRunning, let index = items.firstIndex(where: { $0.id == id }) else { return nil }
        if case .reads = items[index].kind { return takeReads(id, index, part) }
        guard case .offer(var passage, let sent) = items[index].kind else { return nil }
        // Each part goes once; sending one leaves the others to send.
        if part == .names { return nil }
        if part == .passage, sent { return nil }
        if part == .answer, passage.answer == nil || passage.answerSent == true { return nil }
        if part == .whole, passage.whole == nil || passage.wholeSent == true { return nil }
        if let path = passage.path, AskClaudePrivacy.Matcher(AskClaudePrivacy.hiddenFolders(in: defaults)).isHidden(path) {
            Logger.shared.info("Ask Claude didn’t send a passage: its file is hidden from Claude now")
            let what = passage.answer == nil ? "\(passage.whereInFile) of \(passage.fileName)" : "what \(passage.fileName) says"
            replace(id, with: .note("Didn’t send \(what): it’s in a folder hidden from Claude now."))
            return nil
        }
        switch part {
        case .answer:
            passage.answerSent = true
            items[index].kind = .offer(passage, sent: sent)
            return (Self.answerQuestion(passage), "Sent what \(passage.fileName) says")
        case .passage:
            items[index].kind = .offer(passage, sent: true)
            return (Self.offerQuestion(passage), "Sent \(passage.whereInFile) of \(passage.fileName)")
        case .names:
            return nil
        case .whole:
            passage.wholeSent = true
            items[index].kind = .offer(passage, sent: sent)
            return (Self.wholeQuestion(passage), "Sent \(passage.wholeWhere ?? "all") of \(passage.fileName)")
        }
    }

    /// Share Details or Customize's share: the rows a search or lookup found, as Claude would have
    /// had them, and what the thread shows; marks the card shared. Nil when it's gone or already
    /// shared, or one of its files is hidden from Claude now: then the card goes, with its names,
    /// and a note says why.
    private func takeFoundPart(_ id: UUID) -> (question: String, shown: String)? {
        guard !isRunning, let index = items.firstIndex(where: { $0.id == id }),
              case .found(var found) = items[index].kind, found.sent != true else { return nil }
        // Customize with every detail unticked sends the names alone. Ticks are set only under
        // Customize, so Share Details sends every file; a saved card with on-card ticks opens in
        // Customize and keeps them.
        let namesOnly = found.customized && found.chosenDetails.isEmpty
        // Only what's ticked goes; a saved card without ticks sends all it held.
        let going = found.files == nil ? found.paths : found.ticked.map(\.path)
        let hidden = AskClaudePrivacy.Matcher(AskClaudePrivacy.hiddenFolders(in: defaults))
        // A search that found nothing still waits for its share: "none" says what the files hold,
        // so it refuses once the folder searched is hidden, as a share of what it found would.
        if found.count == 0, found.files?.isEmpty == true {
            if let folder = found.folderPath, hidden.isHidden(folder) {
                Logger.shared.info("Ask Claude didn’t share a search that found nothing: its folder is hidden from Claude now")
                replace(id, with: .note("Didn’t share that no file mentions “\(found.words)”: the folder searched is hidden from Claude now."))
                return nil
            }
            found.sent = true
            items[index].kind = .found(found)
            return (Self.foundQuestion(found), "Shared that no file mentions “\(found.words)”")
        }
        guard !going.isEmpty else { return nil }
        if going.contains(where: hidden.isHidden) {
            Logger.shared.info("Ask Claude didn’t share search results: a file in them is hidden from Claude now")
            replace(id, with: .note("Didn’t share the \(found.noun)s \(found.brief): one is in a folder hidden from Claude now."))
            return nil
        }
        found.sent = true
        found.namesOnly = namesOnly
        items[index].kind = .found(found)
        // Handles only now, and only with every detail: with one, Claude can read any
        // detail of the file through file_details, so a share that leaves details out has none.
        var handles: [String: String] = [:]
        if !namesOnly, !found.customized || found.chosenDetails.count == AskClaudeFoundNames.detailKeys.count {
            var minting = engine.handles
            for path in going { handles[path] = minting.handle(for: path) }
            engine.handles = minting
        }
        let files = going.count == 1 ? "1 \(found.noun)" : "\(going.count) \(found.noun)s"
        let shown = namesOnly ? "Shared the names of \(files) \(found.brief)" : "Shared \(files) \(found.brief)"
        return (namesOnly ? Self.foundNamesQuestion(found) : Self.foundQuestion(found, handles: handles), shown)
    }

    /// A read joins this question's card: the first makes an offer card,
    /// the next turns it into a group, later ones join it, and the card moves to the foot of the
    /// thread as it grows, under the latest step. Once anything on it is sent, or a read goes
    /// differently (shared without asking, say), a new card starts.
    private func gather(_ passage: AskClaudePassage) {
        if let id = turnReads, let index = items.firstIndex(where: { $0.id == id }) {
            var group: AskClaudeReadGroup?
            switch items[index].kind {
            case .offer(let first, let sent) where !sent && first.answerSent == (first.autoShared != nil ? true : nil)
                && first.wholeSent == nil && first.autoShared == passage.autoShared:
                // The same file read again (another question of it) stays one row: its tick, and
                // its text once in Share All Content.
                if first.path != nil, first.path == passage.path {
                    let item = items.remove(at: index)
                    items.append(Item(id: item.id, kind: .offer(Self.merged(first, passage), sent: false)))
                    return
                }
                group = AskClaudeReadGroup(files: [first, passage])
            case .reads(var existing) where existing.textSent == (existing.autoShared == .answerAndText ? true : nil)
                && existing.wholeSent == nil && (existing.answersSent == nil || existing.autoShared != nil)
                && existing.autoShared == passage.autoShared:
                if passage.path != nil, let same = existing.files.firstIndex(where: { $0.path == passage.path }) {
                    existing.files[same] = Self.merged(existing.files[same], passage)
                } else {
                    existing.files.append(passage)
                }
                group = existing
            default:
                break
            }
            if let group {
                let item = items.remove(at: index)
                items.append(Item(id: item.id, kind: .reads(group)))
                return
            }
        }
        let item = Item(kind: .offer(passage, sent: false))
        items.append(item)
        turnReads = item.id
    }

    /// Two reads of one file as one: both answers, each under its question, and the later read's
    /// passage and whole text when they differ (the whole text is the same file's).
    static func merged(_ first: AskClaudePassage, _ again: AskClaudePassage) -> AskClaudePassage {
        let answer: String? = switch (first.answer, again.answer) {
        case (let a?, let b?) where a != b: "\(a)\n\n\(b)"
        case (let a?, _): a
        case (nil, let b): b
        }
        let asked: String? = switch (first.asked, again.asked) {
        case (let a?, let b?) where a != b: "\(a) / \(b)"
        case (let a?, _): a
        case (nil, let b): b
        }
        let text = first.text == again.text ? first.text : first.text + "\n\n" + again.text
        let place = first.whereInFile == again.whereInFile ? first.whereInFile : "\(first.whereInFile) and \(again.whereInFile)"
        let whole = (first.whole?.count ?? 0) >= (again.whole?.count ?? 0) ? first : again
        return AskClaudePassage(fileName: first.fileName, whereInFile: place, text: text, path: first.path, answer: answer, asked: asked,
                                whole: whole.whole, wholeWhere: whole.wholeWhere, wholeIsAll: whole.wholeIsAll, autoShared: first.autoShared)
    }

    /// The shares of a group card: the ticked files' answers, the passages they came from,
    /// or all their text; each once, refused when a ticked file is hidden from Claude now.
    private func takeReads(_ id: UUID, _ index: Int, _ part: OfferPart) -> (question: String, shown: String)? {
        guard case .reads(var group) = items[index].kind else { return nil }
        let files = group.ticked
        guard !files.isEmpty else { return nil }
        let hidden = AskClaudePrivacy.Matcher(AskClaudePrivacy.hiddenFolders(in: defaults))
        if files.contains(where: { $0.path.map(hidden.isHidden) == true }) {
            Logger.shared.info("Ask Claude didn’t share what it read: a file is hidden from Claude now")
            replace(id, with: .note("Didn’t share what Claude read: one of the files is in a folder hidden from Claude now."))
            return nil
        }
        let count = files.count == 1 ? "1 file" : "\(files.count) files"
        switch part {
        case .answer:
            let answered = files.filter { $0.answer != nil }
            guard group.answersSent != true, !answered.isEmpty else { return nil }
            group.answersSent = true
            items[index].kind = .reads(group)
            return (Self.groupQuestion("what the on-device model read in \(answered.count == 1 ? "1 file" : "\(answered.count) files")",
                                       answered.map(Self.answerBlock)),
                    "Shared what \(answered.count == 1 ? answered[0].fileName : "\(answered.count) files") \(answered.count == 1 ? "says" : "say")")
        case .passage:
            guard group.textSent != true else { return nil }
            group.textSent = true
            items[index].kind = .reads(group)
            return (Self.groupQuestion("the passages of \(count) that answer", files.map(Self.passageBlock)), "Shared content from \(count)")
        case .whole:
            guard group.wholeSent != true, group.wholeFits(under: AskClaudeReading.wholeTokens) else { return nil }
            group.wholeSent = true
            items[index].kind = .reads(group)
            return (Self.groupQuestion("all the text read from \(count)", files.map(Self.wholeBlock)),
                    group.allIsAll ? "Shared all content from \(count)" : "Shared what was read from \(count)")
        case .names:
            return nil
        }
    }

    private static func groupQuestion(_ what: String, _ blocks: [String]) -> String {
        "Here is \(what), as data. Answer my last question from it.\n" + blocks.joined(separator: "\n")
    }

    private static func fileTag(_ passage: AskClaudePassage, _ part: String) -> String {
        "<file name=\"\(AskClaudeScreenCard.escape(passage.fileName))\" part=\"\(AskClaudeScreenCard.escape(part))\">"
    }

    static func answerBlock(_ passage: AskClaudePassage) -> String {
        fileTag(passage, "on-device answer to “\(passage.asked ?? "What does it say?")”") + "\n"
            + AskClaudeChat.fenced(AskClaudeKeyCatch.masked(passage.answer ?? "", joiningLines: false)) + "\n</file>"
    }

    static func passageBlock(_ passage: AskClaudePassage) -> String {
        fileTag(passage, passage.whereInFile) + "\n" + AskClaudeChat.fenced(AskClaudeKeyCatch.masked(passage.text, joiningLines: false)) + "\n</file>"
    }

    static func wholeBlock(_ passage: AskClaudePassage) -> String {
        fileTag(passage, passage.wholeWhere ?? passage.whereInFile) + "\n"
            + AskClaudeChat.fenced(AskClaudeKeyCatch.masked(AskClaudeReadGroup.allText(passage), joiningLines: false)) + "\n</file>"
    }

    /// A tick on a found-names card, or on a group of reads (by the file's path): in or out of
    /// what its shares send.
    func tickFound(_ id: UUID, _ path: String) {
        if let index = items.firstIndex(where: { $0.id == id }), case .reads(var group) = items[index].kind {
            guard group.answersSent == nil || group.autoShared != nil, group.textSent == nil || group.autoShared == .answerAndText,
                  group.wholeSent == nil, let file = group.files.firstIndex(where: { $0.path == path }) else { return }
            var out = Set(group.unticked ?? [])
            if out.contains(file) { out.remove(file) } else { out.insert(file) }
            group.unticked = out.isEmpty ? nil : out.sorted()
            items[index].kind = .reads(group)
            if !isRunning { save() }
            return
        }
        guard let index = items.firstIndex(where: { $0.id == id }), case .found(var found) = items[index].kind,
              found.sent != true else { return }
        var out = Set(found.unticked ?? [])
        if out.contains(path) { out.remove(path) } else { out.insert(path) }
        found.unticked = out.isEmpty ? nil : Array(out).sorted()
        items[index].kind = .found(found)
        if !isRunning { save() }
    }

    /// What Share N Files sends: the ticked files' rows, as data, said as the part of the matches
    /// they are when some were unticked.
    /// Under Customize only the details still ticked go with each name.
    static func foundQuestion(_ found: AskClaudeFoundNames, handles: [String: String] = [:]) -> String {
        let noun = found.noun
        guard let files = found.files, let header = found.header else {
            return "Here are the \(noun)s \(found.subject), as data. Answer my last question from them.\n" + found.rows
        }
        if found.count == 0 {
            return "Spotlight found no \(noun)s \(found.subject) under \(found.folderLabel). Answer my last question from that.\n" + found.rows
        }
        let ticked = found.ticked
        let all = ticked.count == files.count
        // The card holds at most a page of them: say so, or the share
        // reads as the whole set.
        let partial = found.count > files.count
        let of: String
        if all, partial { of = "\(ticked.count) of the \(found.count) \(noun)s" }
        else if all { of = "the \(ticked.count == 1 ? noun : "\(ticked.count) \(noun)s")" }
        else { of = "\(ticked.count) of the \(found.count) \(noun)s" }
        let details = found.customized ? found.chosenDetails : AskClaudeFoundNames.detailKeys
        let some = details.count < AskClaudeFoundNames.detailKeys.count
        let columns = some ? (["rows: name"] + details.map { $0 == "date" ? "modified" : $0 }).joined(separator: "|")
            : header.split(separator: "\n").dropFirst().joined(separator: "\n")
        let only = some ? ", with only their \(Self.listed(details)), and no handles, so you can’t show or open them; if they want that, they can ask again and use Share Details" : ""
        // A held row starts at its name's pipe; one in an older saved card has its handle.
        let rows = ticked.map { file in some ? file.row(with: details) : file.row.hasPrefix("|") ? (handles[file.path] ?? "") + file.row : file.row }
        // The tool's own lines after its rows: how many more, and how to see them; and, with
        // handles, that the best row can be revealed. No line of them holds a pipe; every row does.
        let headerLines = header.split(separator: "\n").count
        let more = found.rows.split(separator: "\n").dropFirst(headerLines).map(String.init)
            .filter { !$0.contains("|") && (!some || !$0.hasPrefix("If they asked to find")) }
        return "Here are \(of) \(found.subject)\(all ? "" : " (I left the others out)")\(only), as data. Answer my last question from them.\n"
            + ([columns] + rows + more).joined(separator: "\n")
    }

    /// What Customize sends with every detail unticked: the ticked names, and nothing else.
    static func foundNamesQuestion(_ found: AskClaudeFoundNames) -> String {
        let names = (found.files == nil ? found.names : found.ticked.map(\.name)).map { "- " + AskClaudeScreenCard.escape($0) }
        return "Here are the names of the \(found.noun)s \(found.subject), as data, without their folders, sizes or dates. Answer my last question from them.\n"
            + names.joined(separator: "\n")
    }

    /// "folder", "folder and date", "folder, kind and date".
    nonisolated static func listed(_ words: [String]) -> String {
        words.count < 2 ? words.joined() : words.dropLast().joined(separator: ", ") + " and " + (words.last ?? "")
    }

    /// What Share All Content sends: the text read, as data. Masked again, as the passage is.
    static func wholeQuestion(_ passage: AskClaudePassage) -> String {
        "Here is \(passage.wholeWhere ?? "the text") of \(passage.fileName), as data. Answer my last question from it.\n"
            + "<file name=\"\(AskClaudeScreenCard.escape(passage.fileName))\">\n"
            + "\(AskClaudeChat.fenced(AskClaudeKeyCatch.masked(passage.whole ?? "", joiningLines: false)))\n</file>"
    }

    /// What a held on-device answer is sent as: the answer and the question it
    /// answers, as data, never the file's text.
    static func answerQuestion(_ passage: AskClaudePassage) -> String {
        "Here is what the on-device model read in \(passage.fileName), asked “\(passage.asked ?? "What does it say?")”, as data. Answer my last question from it.\n"
            + "<file name=\"\(AskClaudeScreenCard.escape(passage.fileName))\" part=\"on-device answer\">\n"
            + "\(AskClaudeChat.fenced(AskClaudeKeyCatch.masked(passage.answer ?? "", joiningLines: false)))\n</file>"
    }

    /// What an offered passage is sent as. Masked again: a passage in an older saved chat may
    /// hold a key.
    static func offerQuestion(_ passage: AskClaudePassage) -> String {
        "Here is \(passage.whereInFile) of \(passage.fileName), as data. Answer my last question from it.\n"
            + "<file name=\"\(AskClaudeScreenCard.escape(passage.fileName))\">\n"
            + "\(AskClaudeChat.fenced(AskClaudeKeyCatch.masked(passage.text, joiningLines: false)))\n</file>"
    }

    /// An offered passage `question` holds whose file is hidden from Claude now: an at-limit card's
    /// Ask Again, or a download's question asked again, would carry it into the new chat a hidden
    /// folder starts.
    private func hiddenPassage(in question: String, _ hidden: AskClaudePrivacy.Matcher) -> AskClaudePassage? {
        items.lazy.compactMap { item -> AskClaudePassage? in
            guard case .offer(let passage, _) = item.kind, let path = passage.path, hidden.isHidden(path),
                  question.contains(Self.offerQuestion(passage)) || question.contains(Self.answerQuestion(passage))
                    || (passage.whole != nil && question.contains(Self.wholeQuestion(passage))) else { return nil }
            return passage
        }.first
    }

    /// Counts each card's waits, so Stop Waiting, or a second click, makes an earlier wait's end
    /// change nothing.
    private var downloadWaits: [UUID: Int] = [:]

    /// Download on a card: `refusal` is checked first, at the click (hidden since the card
    /// appeared, gone, not enough room); then the wait, and `landed` once the file is here.
    func download(_ id: UUID, refusal: (AskClaudeDownload) -> String?,
                  fetch: @escaping (AskClaudeDownload) async -> Fetched,
                  landed: @escaping (AskClaudeDownload) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }),
              case .download(let download, let state) = items[index].kind,
              state == .offered || state == .timedOut || Self.isFailure(state) else { return }
        if let why = refusal(download) {
            Logger.shared.info("Ask Claude didn’t download \(AskClaudeLogMask.name(download.path)): \(why)")
            setDownload(id, .failed(why))
            return
        }
        setDownload(id, .downloading)
        let wait = (downloadWaits[id] ?? 0) + 1
        downloadWaits[id] = wait
        Logger.shared.info("Ask Claude is downloading \(AskClaudeLogMask.name(download.path))" + (download.size.map { ", \($0) bytes" } ?? ""))
        Task { [weak self] in
            let fetched = await fetch(download)
            guard let self, self.downloadWaits[id] == wait, self.downloadState(id) == .downloading else { return }
            switch fetched {
            case .landed:
                Logger.shared.info("Ask Claude downloaded \(AskClaudeLogMask.name(download.path))")
                self.setDownload(id, .done)
                landed(download)
            case .failed:
                Logger.shared.warning("Ask Claude couldn’t download \(AskClaudeLogMask.name(download.path)): the cloud app didn’t deliver it")
                self.setDownload(id, .failed("\(download.sourceName) didn’t deliver it"))
            case .timedOut:
                Logger.shared.warning("Ask Claude stopped waiting for \(AskClaudeLogMask.name(download.path)): it didn’t arrive within ten minutes")
                self.setDownload(id, .timedOut)
            }
        }
    }

    /// Stop Waiting: the card goes back to offering. The download itself can't be stopped.
    func stopWaiting(_ id: UUID) {
        guard downloadState(id) == .downloading else { return }
        downloadWaits[id, default: 0] += 1
        setDownload(id, .offered)
    }

    /// Not Now.
    func declineDownload(_ id: UUID) {
        guard downloadState(id) == .offered else { return }
        setDownload(id, .declined)
    }

    /// The question that goes again once a download for a read lands, and what the thread shows.
    /// The file goes attached and the question it was wanted for goes with it, not as "my last
    /// question": an hour away, a folder hidden or an app update starts a new chat first, which
    /// holds neither the question nor the handle.
    static func reask(after download: AskClaudeDownload) -> (question: String, shown: String) {
        let shown = "Downloaded \(download.fileName)"
        guard let question = download.question else {
            return ("\(download.fileName) (\(download.handle)) is on this Mac now. Read it and answer my last question.", shown)
        }
        return ("\(download.fileName) is on this Mac now; it’s attached. Read it and answer what I asked before it was downloaded:\n\(question)",
                shown)
    }

    func downloadState(_ id: UUID) -> DownloadState? {
        guard let item = items.first(where: { $0.id == id }), case .download(_, let state) = item.kind else { return nil }
        return state
    }

    private static func isFailure(_ state: DownloadState) -> Bool {
        if case .failed = state { return true }
        return false
    }

    private func setDownload(_ id: UUID, _ state: DownloadState) {
        guard let index = items.firstIndex(where: { $0.id == id }), case .download(let download, _) = items[index].kind else { return }
        let before = items[index].kind
        items[index].kind = .download(download, state: state)
        noteRunChange(from: before, to: items[index].kind)
        if !isRunning { save() }
    }

    /// A card's run starting, going or ending is the thread changing: a PDF run that ended a minute
    /// ago, with its Undo, is a chat under way however old its question. A tick, or a card read
    /// again at launch, is not.
    private func noteRunChange(from before: Item.Kind, to after: Item.Kind) {
        if Self.isAtWork(before) || Self.isAtWork(after) { lastActivity = now() }
    }

    /// The person went to this chat on purpose (Organize's link to its Refine card): it is under
    /// way, so the column opening for it doesn't put it away. Nothing in an empty chat.
    func markInUse() {
        guard !items.isEmpty else { return }
        lastActivity = now()
        if !isRunning { save() }
    }

    /// Changes a card's rows (a tick, a folder picked from a row's menu); nothing on disk.
    func updatePlan(_ id: UUID, _ change: (inout AskClaudePlan) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }), case .plan(var plan) = items[index].kind else { return }
        let before = items[index].kind
        change(&plan)
        items[index].kind = .plan(plan)
        noteRunChange(from: before, to: items[index].kind)
        if !isRunning { save() }
    }

    // MARK: Refine cards (TE335)

    /// Puts a Refine plan in the thread. A plan still waiting for the same source is removed: one plan
    /// is open per source, the older one could no longer send, and a card that says so is only
    /// something to read past.
    @discardableResult
    func addRefineCard(_ card: AskClaudeRefineCard) -> UUID {
        let replaced = items.filter {
            if case .refine(let old) = $0.kind, old.sourceName == card.sourceName, case .planned = old.phase { return true }
            return false
        }.map(\.id)
        items.removeAll { replaced.contains($0.id) }
        streamingItem = nil
        let item = Item(kind: .refine(card))
        items.append(item)
        lastActivity = now()
        if !isRunning { save() }
        return item.id
    }

    /// Adds one Try Another that reached Claude to its running line: updated in place, and moved to the
    /// bottom so it is not lost up the thread, except while a question is streaming, whose own item
    /// must stay last.
    func noteTryAnother(_ report: FilingTryAnotherReport) {
        let at = now()
        // The line for this hour; an older one stays as it was, a record of its own hour.
        if let index = items.lastIndex(where: { if case .tryAnother(let line) = $0.kind { line.holds(at) } else { false } }),
           case .tryAnother(var line) = items[index].kind {
            line.add(report)
            items[index].kind = .tryAnother(line)
            if !isRunning, index != items.count - 1 {
                let item = items.remove(at: index)
                items.append(item)
            }
        } else {
            var line = AskClaudeTryAnotherLine()
            line.startedAt = at
            line.add(report)
            items.append(Item(kind: .tryAnother(line)))
        }
        lastActivity = now()
        if !isRunning { save() }
    }

    func refineCard(_ id: UUID) -> AskClaudeRefineCard? {
        guard let item = items.first(where: { $0.id == id }), case .refine(let card) = item.kind else { return nil }
        return card
    }

    /// Changes the Refine card `id` in place: a tick, the request's progress, how it ended.
    func updateRefine(_ id: UUID, _ change: (inout AskClaudeRefineCard) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }), case .refine(var card) = items[index].kind else { return }
        change(&card)
        items[index].kind = .refine(card)
        lastActivity = now()
        if !isRunning { save() }
    }

    /// The PDF card `id`.
    func pdfCard(_ id: UUID) -> AskClaudePDFCard? {
        guard let item = items.first(where: { $0.id == id }), case .pdf(let card) = item.kind else { return nil }
        return card
    }

    /// Changes the PDF card `id` in place — its options, what its files are, how its run ended.
    func updatePDFCard(_ id: UUID, _ change: (inout AskClaudePDFCard) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }), case .pdf(var card) = items[index].kind else { return }
        let before = items[index].kind
        change(&card)
        items[index].kind = .pdf(card)
        noteRunChange(from: before, to: items[index].kind)
        if !isRunning { save() }
    }

    /// The settings card `id`.
    func settingCard(_ id: UUID) -> AskClaudeSettingCard? {
        guard let item = items.first(where: { $0.id == id }), case .settings(let card) = item.kind else { return nil }
        return card
    }

    /// Changes the settings card `id` in place: what it changed from, a refusal.
    func updateSettingCard(_ id: UUID, _ change: (inout AskClaudeSettingCard) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }), case .settings(var card) = items[index].kind else { return }
        change(&card)
        items[index].kind = .settings(card)
        if !isRunning { save() }
    }

    /// Rule cards taught by picks on the card `id`, just after it (TE331); `more` rules weren't
    /// offered. Claude isn't told: the app made them.
    func addRuleCards(_ cards: [AskClaudeRuleCard], after id: UUID, more: Int) {
        guard !cards.isEmpty || more > 0 else { return }
        var at = (items.firstIndex { $0.id == id }).map { $0 + 1 } ?? items.endIndex
        for card in cards {
            items.insert(Item(kind: .rule(card)), at: at)
            at += 1
        }
        if more > 0 {
            items.insert(Item(kind: .note("Your picks taught \(more) more rule\(more == 1 ? "" : "s") than a card offers at once. Tell Claude where those files go to offer \(more == 1 ? "it" : "them").")), at: at)
        }
        if !isRunning { save() }
    }

    /// The rule card `id`, while it is still offered.
    func offeredRule(_ id: UUID) -> AskClaudeRuleCard? {
        guard let item = items.first(where: { $0.id == id }), case .rule(let card) = item.kind, card.state == .offered else { return nil }
        return card
    }

    /// A rule card answered: saved or Not Now.
    func answerRule(_ id: UUID, _ state: AskClaudeRuleCard.State) {
        guard let index = items.firstIndex(where: { $0.id == id }), case .rule(var card) = items[index].kind else { return }
        card.state = state
        items[index].kind = .rule(card)
        if !isRunning { save() }
    }

    /// A card a tool offered. One that updates a selection card (where_to_file asked again about
    /// its files, or adding Claude's folder to it, TE342) takes that card's place while it still
    /// waits for Apply; otherwise, and once that card was applied or put away, it is a new card.
    func showPlan(_ plan: AskClaudePlan) {
        var plan = plan
        let replaces = plan.replaces
        plan.replaces = nil
        if let replaces, let index = items.firstIndex(where: { $0.id == replaces }),
           case .plan(let old) = items[index].kind, old.state == .proposed {
            items[index].kind = .plan(plan)
        } else {
            items.append(Item(kind: .plan(plan)))
        }
    }

    /// The newest selection card still waiting for Apply that holds every one of `files` (TE342).
    func openSelectionCard(holding files: Set<String>) -> (id: UUID, plan: AskClaudePlan)? {
        for item in items.reversed() {
            guard case .plan(let plan) = item.kind, plan.selection == true, plan.state == .proposed else { continue }
            if files.isSubset(of: Set(plan.rows.filter(AskClaudePlan.isFile).map(\.change.path))) { return (item.id, plan) }
        }
        return nil
    }

    func plan(_ id: UUID) -> AskClaudePlan? {
        guard let item = items.first(where: { $0.id == id }), case .plan(let plan) = item.kind else { return nil }
        return plan
    }

    /// A button under Claude's question, clicked: the buttons are used, and it is handed back to
    /// send or to focus the box. Nil while a question runs, or once one was clicked.
    func takeChoice(_ id: UUID, at index: Int) -> AskClaudeChoice? {
        guard !isRunning, let i = items.firstIndex(where: { $0.id == id }),
              case .choices(let choices, let used) = items[i].kind, !used, choices.indices.contains(index) else { return nil }
        items[i].kind = .choices(choices, used: true)
        save()
        return choices[index]
    }

    var model: AskClaudeModels.Option {
        AskClaudeModels.option(for: defaults.string(forKey: AskClaudeModels.defaultsKey))
    }

    /// Where the model and style are kept: the composer's menu reads and writes these, so a test's
    /// chat never touches the app's own.
    var settingsDefaults: UserDefaults { defaults }

    /// Whether the next question starts a new chat rather than carrying this one on: an hour
    /// away, a folder hidden since it began, or an update the API won't continue it under. `ask`
    /// starts over for exactly these, and the menu prices no catch-up for a chat about to go.
    var startsOverAtNextQuestion: Bool {
        guard !items.isEmpty else { return false }
        if idleExpired { return true }
        if hiddenSinceStart { return true }
        if let setting = engine.setting, !AskClaudeEngine.isCurrent(setting: setting) { return true }
        return false
    }

    /// The model the chat's last kept question went to, nil in a new chat or one the next
    /// question replaces: the menu prices a catch-up only for the others.
    var chatModel: String? { items.isEmpty || startsOverAtNextQuestion ? nil : engine.lastKept?.model }

    /// The chat's size as of its last kept round, for the catch-up estimate.
    var contextTokens: Int? { items.isEmpty || startsOverAtNextQuestion ? nil : engine.contextTokens }

    /// Starts a question about `screen`, run with `tools`.
    func ask(_ question: String, shown: String? = nil, spoken: Bool = false, attached: [Attachment] = [], editable: Bool = false,
             typed: Bool = true, screen: AskClaudeScreen, withholdScreen: @escaping @MainActor () async -> Bool = { false },
             tools: AskClaudeToolRunning) {
        ask(question, shown: shown, spoken: spoken, attached: attached, editable: editable, typed: typed, preparing: { screen },
            withholdScreen: withholdScreen, tools: tools)
    }

    /// Starts a question whose screen takes a moment to read (a folder the pane hasn't loaded is
    /// read from disk first). The question shows, and the chat counts as running, at once: a
    /// second Send in that moment would otherwise pass and then be dropped with its draft cleared.
    func ask(_ question: String, shown: String? = nil, spoken: Bool = false, attached: [Attachment] = [], editable: Bool = false,
             typed: Bool = true, preparing screen: @escaping @MainActor () async -> AskClaudeScreen,
             withholdScreen: @escaping @MainActor () async -> Bool = { false }, tools: AskClaudeToolRunning) {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !isRunning else { return }
        // Before any restart below empties the thread this is looked for in.
        if let passage = hiddenPassage(in: question, AskClaudePrivacy.Matcher(AskClaudePrivacy.hiddenFolders(in: defaults))) {
            Logger.shared.info("Ask Claude didn’t ask again: the question holds a passage of a file hidden from Claude now")
            addNote("Didn’t ask again: the question holds \(passage.whereInFile) of \(passage.fileName), which is in a folder hidden from Claude now.")
            return
        }
        let hiddenNow = AskClaudePrivacy.Matcher(AskClaudePrivacy.hiddenFolders(in: defaults))
        if let paths = carried[question], let path = paths.first(where: hiddenNow.isHidden) {
            Logger.shared.info("Ask Claude didn’t ask again: the question carries a share from a folder hidden from Claude now")
            addNote("Didn’t ask again: it shares what was found in \((path as NSString).lastPathComponent), which is in a folder hidden from Claude now.")
            return
        }
        // A share's handles are this chat's (Retry, an at-limit card's Ask Again): a new chat mints
        // its own from r1, so one carried into it could name a different file. Refused as `carry` does.
        if carried[question] != nil, let why = startsOverNext {
            Logger.shared.info("Ask Claude didn’t ask again: the question carries a share and the next question starts a new chat")
            addNote("Didn’t ask again: \(why), so the next question starts a new chat, without what this one shares. Ask again to read it afresh.")
            return
        }
        if idleExpired, !items.isEmpty { startAfterAnHourAway() }
        if hiddenSinceStart, !items.isEmpty {
            // What he did on cards still reaches Claude, less any line naming what he hid.
            let newlyHidden = Set(AskClaudePrivacy.hiddenFolders(in: defaults)).subtracting(hiddenAtStart)
            startOver(carrying: Self.withoutHidden(sinceLastAnswer, newlyHidden), keepingInView: true)
            items.append(Item(kind: .note("Started a new chat: a folder was hidden, so nothing Claude saw of it stays.")))
        }
        // This question may look in anything not hidden now; a chat's first starts with all that is.
        let hiddenAsAsked = Set(AskClaudePrivacy.hiddenFolders(in: defaults))
        if items.isEmpty { hiddenAtStart = hiddenAsAsked } else { hiddenAtStart.formIntersection(hiddenAsAsked) }
        // A change of model or style, from the menu or Settings, carries on in this chat:
        // each question says which in its own block. Only an update that changed the system text
        // or the tools can't: replayed thinking is bound to both.
        let model = self.model
        let detail = AskClaudeDetail.stored(in: defaults)
        if let setting = engine.setting, !AskClaudeEngine.isCurrent(setting: setting), !items.isEmpty {
            startOver(keepingInView: true)
            items.append(Item(kind: .note("Started a new chat: Ask Claude was updated since this one began.")))
        }
        lastActivity = now()
        talkedAt = lastActivity
        askedQuestion = question
        // Taken now and put back if the question never joins the transcript (a failed or stopped
        // request, an empty answer): Claude didn't get them, so they go with the next one.
        let pending = sinceLastAnswer
        sinceLastAnswer = []
        // A file a line names gets its handle now, between runs, never mid-run, where the
        // engine's own handle table would write over it.
        var minting = engine.handles
        let hidden = AskClaudePrivacy.Matcher(AskClaudePrivacy.hiddenFolders(in: defaults))
        // A card's run still going is said every time, so Claude never answers as if it had ended.
        let running = items.compactMap { item -> String? in
            guard case .pdf(let card) = item.kind, card.state == .running else { return nil }
            return Self.stillRunning(card.title, progress: pdfProgress?(item.id))
        }
        let named = Self.minted(pending, handles: &minting, isHidden: hidden.isHidden) + running
        engine.handles = minting
        // Continue on a chat that couldn't be read back in: it goes with this question, once.
        let carry = carryingText
        let carrySource = carry == nil ? nil : carryFrom
        carryFrom = nil
        continuing = false
        let sent = (carry.map { $0 + "\n\n" } ?? "") + Self.withSinceLastAnswer(named, question)

        let questionItem = Item(kind: .user(shown ?? question), spoken: spoken ? true : nil,
                                asked: Asked(question: question, attachments: attached, editable: editable,
                                             typed: typed ? nil : false, carriedFrom: carrySource))
        items.append(questionItem)
        askedItem = questionItem.id
        turnReads = nil
        askedTold = pending
        editing = nil
        streamingItem = nil
        stoppedThisRun = false
        problemThisRun = false
        isRunning = true
        isThinking = true
        run += 1
        let thisRun = run
        let engine = self.engine
        let readKey = self.readKey
        let known = cachedKey
        task = Task { [weak self] in
            let screen = await screen()
            guard let self, self.run == thisRun else { return }
            // The folder relative to its source, or the source at its top level, for Past Chats' row;
            // never one hidden from Claude, whose name the row would show.
            if self.folder == nil, !screen.folderHidden { self.folder = screen.folder.isEmpty ? screen.source : screen.folder }
            // Stopped while the screen was read: the run ends here, as a stop does later on.
            if Task.isCancelled {
                self.sinceLastAnswer = pending + self.sinceLastAnswer
                if let carrySource { self.carryFrom = carrySource }
                self.items.append(Item(kind: .note("Stopped.")))
                Logger.shared.info("Ask Claude question stopped before it was sent")
                self.finishRun()
                return
            }
            var handles = engine.handles
            let rendered = AskClaudeScreenCard.render(screen, handles: &handles)
            engine.handles = handles
            // Whether the question is about their files, guessed on this Mac (TE347c): at most a
            // moment's wait, and the screen goes when there's no answer in time.
            let withhold = await withholdScreen()
            guard self.run == thisRun else { return }
            let block = engine.screenBlock(for: rendered.text, withheld: withhold)
            self.receipt = Receipt(screenText: rendered.text, screenUnchanged: block == AskClaudeEngine.screenUnchanged,
                                   rowsSent: rendered.rowsSent, rowsTotal: rendered.rowsTotal, requested: model.id,
                                   screenWithheld: block == rendered.text || block == AskClaudeEngine.screenUnchanged ? nil : true)
            let key: String?
            let keyChangesBefore = self.keyChanges
            if let known { key = known } else { key = await Task.detached(priority: .userInitiated) { readKey() }.value }
            // Not kept when the key changed during the read: that copy may be the old key.
            if self.run == thisRun, self.keyChanges == keyChangesBefore { self.cachedKey = key }
            // The model and style read above, not again: they can change while the screen is read.
            let joined = await engine.ask(sent, card: rendered.text, key: key, model: model, detail: detail,
                                          withholdScreen: withhold, tools: tools) { [weak self] event in
                // A run New Chat replaced keeps unwinding; nothing it says reaches the new chat.
                guard let self, self.run == thisRun else { return }
                self.apply(event)
            }
            guard self.run == thisRun else { return }
            // Claude has them only if the question joined the transcript: a stop or an empty turn
            // ends without a problem and keeps nothing, and a problem in a later round comes after.
            if !joined {
                self.sinceLastAnswer = pending + self.sinceLastAnswer
                if let carrySource { self.carryFrom = carrySource }
            }
            self.finishRun(joined: joined)
        }
    }

    /// Claude's last word in the chat is a question, or buttons under one, waiting on theirs: their
    /// next words answer it, so they go to Claude, never to the on-device lane ("Downloads" there
    /// is a reply, not a go-to).
    var awaitsAnswer: Bool {
        for item in items.reversed() {
            switch item.kind {
            case .choices(_, let used): return !used
            case .assistant(let text): return text.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?")
            case .user: return false
            default: continue
            }
        }
        return false
    }

    /// A simple command run on this Mac before Claude is asked (TE338): `decide` asks the on-device
    /// model and gives the tool call, or nil for Claude. A call runs through Ask Claude's own tools,
    /// shows as the question and its step line only (no receipt: nothing was sent), and Claude
    /// hears of it with the next question. A call the tool refuses goes to Claude after all, who
    /// can say why or find another way; so does nil, through `otherwise`, as if typed there. A
    /// refusal past their own say (`settled`) is shown instead, and a stop ends it.
    func tryOnDevice(_ question: String, spoken: Bool = false,
                     decide: @escaping @MainActor () async -> AskClaudeToolCall?,
                     tools: AskClaudeToolRunning, otherwise: @escaping @MainActor () -> Void) {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !isRunning else { return }
        // Shown at once, as a question sent to Claude is, and taken back if it goes there. Asked
        // as from the box: a question without that record would stop Edit and Retry on every
        // question before it (`canRewind`); Retry asks Claude.
        let questionItem = Item(kind: .user(question), spoken: spoken ? true : nil,
                                asked: Asked(question: question, attachments: [], editable: true))
        // An hour away starts a new chat here too, the old one kept above the line (decision JK).
        if idleExpired, !items.isEmpty { startAfterAnHourAway() }
        // A chat this opens starts from what is hidden now, as `ask` starts one: an older baseline
        // would count a folder hidden before it as hidden since, and start the chat over.
        if items.isEmpty { hiddenAtStart = Set(AskClaudePrivacy.hiddenFolders(in: defaults)) }
        items.append(questionItem)
        isRunning = true
        isThinking = true
        onDeviceRunning = true
        stoppedThisRun = false
        problemThisRun = false
        run += 1
        let thisRun = run
        let readKey = self.readKey
        let known = cachedKey
        task = Task { [weak self] in
            // No key: nothing runs here either. Claude's way shows where to add one, and a fresh
            // column stays on its key setup until there is one (decision MX).
            let hasKey: Bool
            if known != nil { hasKey = true } else { hasKey = await Task.detached(priority: .userInitiated) { readKey() }.value != nil }
            let call = hasKey ? await decide() : nil
            guard let self, self.run == thisRun else { return }
            @MainActor func end() {
                self.isRunning = false
                self.isThinking = false
                self.onDeviceRunning = false
                self.task = nil
            }
            if Task.isCancelled {
                self.items.append(Item(kind: .note("Stopped.")))
                end()
                self.save()
                return
            }
            guard let call else {
                self.items.removeAll { $0.id == questionItem.id }
                end()
                otherwise()
                return
            }
            var handles = self.engine.handles
            let outcome = await tools.run(call, handles: &handles)
            guard self.run == thisRun else { return }
            // Stopped while it ran: a tool cut short says it didn't get there, which is no reason
            // to ask Claude. What it did do stays done.
            if outcome.isError, Task.isCancelled || self.stoppedThisRun {
                self.items.append(Item(kind: .note("Stopped.")))
                end()
                self.save()
                return
            }
            guard !outcome.isError || outcome.settled else {
                Logger.shared.info("Ask Claude’s on-device command was refused ("
                                   + AskClaudeLogMask.line(outcome.logStep ?? outcome.step, naming: call.namedPaths(handles) + outcome.logPaths) + "); asking Claude")
                self.items.removeAll { $0.id == questionItem.id }
                end()
                otherwise()
                return
            }
            self.engine.handles = handles
            Logger.shared.info("Ask Claude ran \(call.name) on this Mac: "
                               + AskClaudeLogMask.line(outcome.logStep ?? outcome.step, naming: call.namedPaths(handles) + outcome.logPaths))
            self.items.append(Item(kind: outcome.movedView.map { .moved($0) } ?? .step(outcome.step, isError: outcome.isError)))
            self.sinceLastAnswer.append(AskClaudeQuickCommand.toldClaude(question: question, result: outcome.result))
            self.lastActivity = self.now()
            end()
            self.save()
            if self.queued != nil { Task { @MainActor [weak self] in self?.sendQueuedNow() } }
        }
    }

    /// Stops the question running. What already ran stays done.
    func stop() {
        if isRunning { stoppedThisRun = true }
        task?.cancel()
    }

    // MARK: Edit and Retry (TE296)

    /// The question Edit put back in the box: the box's next send takes the chat back to just
    /// before it. Cleared by Cancel, and by any question starting.
    @Published private(set) var editing: UUID?
    /// Asks a question again as it was asked, for Retry; the window installs it. `shown` is what
    /// its bubble said, for a question that didn't come from the box.
    var askAgain: ((_ asked: Asked, _ shown: String, _ spoken: Bool) -> Void)?

    /// Whether the chat can be taken back to just before the question `id`: none runs, and every
    /// question from it on says whether it joined Claude's transcript. An older saved question
    /// can't say, and a rewind that guessed would cut the transcript in the wrong place.
    func canRewind(from id: UUID) -> Bool {
        guard !isRunning, let index = items.firstIndex(where: { $0.id == id }), case .user = items[index].kind else { return false }
        return items[index...].allSatisfy { item in
            if case .user = item.kind { item.asked != nil } else { true }
        }
    }

    /// Edit is for a question typed or said in the box (or a starter or a choice's words).
    func canEdit(_ id: UUID) -> Bool {
        canRewind(from: id) && items.first { $0.id == id }?.asked?.editable == true
    }

    /// The answer the turn holding `id` gave, as Claude wrote it: its text from every round,
    /// between the question before `id` and the next one. Nil when it gave no text.
    func answer(inTurnOf id: UUID) -> String? {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return nil }
        let isQuestion: (Item) -> Bool = { if case .user = $0.kind { true } else { false } }
        let start = items[...index].lastIndex(where: isQuestion).map { $0 + 1 } ?? 0
        let end = items[(index + 1)...].firstIndex(where: isQuestion) ?? items.endIndex
        let texts = items[start..<end].compactMap { item -> String? in
            if case .assistant(let text) = item.kind, !text.isEmpty { text } else { nil }
        }
        return texts.isEmpty ? nil : texts.joined(separator: "\n\n")
    }

    /// A question's words as asked, for Copy: without the "About …" line a chip adds to its bubble.
    func question(_ id: UUID) -> String? {
        guard let item = items.first(where: { $0.id == id }), case .user(let shown) = item.kind else { return nil }
        if let asked = item.asked, asked.editable { return asked.question }
        return shown
    }

    /// The newest question, the one Retry asks again.
    var lastQuestion: UUID? {
        items.last { if case .user = $0.kind { true } else { false } }?.id
    }

    /// Edit: the question's words for the box, and what it was about back above it.
    func beginEdit(_ id: UUID) -> String? {
        guard canEdit(id), let asked = items.first(where: { $0.id == id })?.asked else { return nil }
        editing = id
        attach(asked.attachments)
        return asked.question
    }

    func cancelEdit() { editing = nil }

    /// The box's send while editing: the edited question and what followed go first.
    func finishEdit() {
        guard let id = editing else { return }
        editing = nil
        rewind(from: id)
    }

    /// Retry on the last answer: the question goes again as it was asked, in its place.
    func retryLast() {
        guard let id = lastQuestion, let item = items.first(where: { $0.id == id }), let asked = item.asked,
              case .user(let shown) = item.kind, let askAgain, rewind(from: id) else { return }
        askAgain(asked, shown, item.spoken == true)
    }

    /// The question `id` and everything after it leave the chat (Edit's send, Retry), and
    /// Claude's transcript goes back to just before the first of them that reached it.
    ///
    /// Cards from that part they applied, or that are still running, stay in the thread where
    /// they were, with their Undo; everything else goes. Claude no longer
    /// sees those cards, so it is told again what was done on them — the lines the questions that
    /// went carried, and the changes it made itself there — ahead of anything still to tell.
    @discardableResult
    func rewind(from id: UUID) -> Bool {
        guard canRewind(from: id), let index = items.firstIndex(where: { $0.id == id }) else { return false }
        let gone = Array(items[index...])
        let firstTurn = gone.lazy.compactMap(\.turn).first
        if let firstTurn, !engine.rewind(toTurn: firstTurn) { return false }
        // Notes those questions wrote go with them, newest first; one changed since stays, with its line.
        var notesKept: Set<UUID> = []
        for item in gone.reversed() {
            if case .noted(let noted, undone: false) = item.kind, !notes.undo(noted) { notesKept.insert(item.id) }
        }
        let kept = gone.filter { Self.lasts($0.kind) || notesKept.contains($0.id) }
        if firstTurn != nil {
            var lines: [String] = []
            for line in gone.flatMap({ $0.told ?? [] }) + kept.flatMap({ Self.claudesOwnChanges($0.kind) })
            where !lines.contains(line) && !sinceLastAnswer.contains(line) {
                lines.append(line)
            }
            if !lines.isEmpty, case .user(let shown) = items[index].kind {
                lines.insert(Self.tookBack(shown), at: 0)
            }
            sinceLastAnswer = lines + sinceLastAnswer
        }
        // The question taken back carried an earlier chat: the one asked in its place carries it.
        if let from = items[index].asked?.carriedFrom { carryFrom = from }
        let keptIDs = Set(kept.map(\.id))
        for item in gone where !keptIDs.contains(item.id) {
            if case .receipt(let receipt) = item.kind { takenBackUSD += receipt.costUSD }
            pdfThumbnails[item.id] = nil
            askAgainContexts[item.id] = nil
            caughtMessages[item.id] = nil
        }
        items = Array(items[..<index]) + kept
        if let editing, !items.contains(where: { $0.id == editing }) { self.editing = nil }
        lastActivity = now()
        talkedAt = lastActivity
        refreshLinkTargets()
        save()
        Logger.shared.info("Ask Claude took back \(gone.count) item\(gone.count == 1 ? "" : "s"), kept \(kept.count) card\(kept.count == 1 ? "" : "s")"
            + (firstTurn.map { ", transcript back to question \($0 + 1)" } ?? ""))
        return true
    }

    /// The questions they typed or said in this chat, never a share or a card's button: what a
    /// note of Claude's must quote (TE307).
    var ownWords: [String] {
        items.compactMap { item in item.asked?.editable == true && item.asked?.typed != false ? item.asked?.question : nil }
    }

    /// Their notes, the file Claude's ✎ lines change; a test points it elsewhere.
    var notesFileURL = AskClaudeNotes.defaultFileURL()
    var notes: AskClaudeNotes { AskClaudeNotes(fileURL: notesFileURL, defaults: defaults) }

    /// Undo on a ✎ Noted line: takes the change back if its line is still as Claude left it.
    @discardableResult
    func undoNote(_ id: UUID) -> Bool {
        guard let index = items.firstIndex(where: { $0.id == id }), case .noted(let noted, undone: false) = items[index].kind else {
            return false
        }
        if let refusal = notes.takeBack(noted) {
            let why = switch refusal {
            case .changedSince: "That line has changed since."
            case .full: "Putting that line back would make the notes too long."
            case .unwritable: "The notes file couldn’t be written."
            }
            addNote(why + " Edit them in Notes for Claude, on the General page of Settings ▸ Ask Claude.")
            return false
        }
        items[index].kind = .noted(noted, undone: true)
        save()
        return true
    }

    /// Cards whose work outlives the turns they came in: applied, being applied, running, or a
    /// setting changed. An offer nobody took goes with its turn.
    static func lasts(_ kind: Item.Kind) -> Bool {
        switch kind {
        case .plan(let plan): return [.applying, .applied, .partlyApplied].contains(plan.state)
        case .pdf(let card): return [.running, .done, .partlyDone, .quitWhileRunning].contains(card.state)
        case .rule(let card): return card.state == .saved
        case .settings(let card):
            return card.rows.contains { $0.changedFrom != nil || $0.keySaved == true || !($0.listEdits ?? []).isEmpty || $0.outcome != nil }
        case .refine(let card):
            // Running, or answered: its answers are on the cards in Organize, with its Undo here.
            if case .sending = card.phase { return true }
            return card.answers != nil
        default: return false
        }
    }

    /// What Claude changed itself on a card it no longer sees (`set`): what they did
    /// on cards it was told with their next question, but this was only in its own tool result.
    static func claudesOwnChanges(_ kind: Item.Kind) -> [String] {
        guard case .settings(let card) = kind else { return [] }
        return card.rows.filter { $0.byClaude == true && $0.changedFrom != nil }.map { row in
            "You changed \(SettingsCatalog.entry(row.id)?.label ?? row.id) yourself in that part, and it stays changed."
        }
    }

    /// The line ahead of what Claude is told again after a rewind.
    static func tookBack(_ question: String) -> String {
        let short = question.count > 80 ? String(question.prefix(79)) + "…" : question
        return "They took back their question “\(short.replacingOccurrences(of: "\n", with: " "))” and what followed, so you no longer see that part of the chat. What was done on its cards still stands:"
    }

    /// Report lines with every one that names a newly hidden item left out, and one line saying so:
    /// a restart for privacy must not carry the name into the new chat.
    static func withoutHidden(_ lines: [String], _ hidden: Set<String>) -> [String] {
        let names = hidden.map { ($0 as NSString).lastPathComponent }.filter { !$0.isEmpty }
        let kept = lines.filter { line in !names.contains { line.localizedCaseInsensitiveContains($0) } }
        let dropped = lines.count - kept.count
        guard dropped > 0 else { return kept }
        return kept + ["They hid an item from you; \(dropped == 1 ? "a note about it was" : "\(dropped) notes about it were") left out."]
    }

    /// An hour away: a new chat, the old one kept in view above it (decision JK). Refine cards from
    /// Organize can be newer than the last question: one running or answered keeps its place and its
    /// Undo, and what was done on cards still reaches Claude.
    private func startAfterAnHourAway() {
        let kept = items.filter { if case .refine = $0.kind { return Self.lasts($0.kind) } else { return false } }
        let newlyHidden = Set(AskClaudePrivacy.hiddenFolders(in: defaults)).subtracting(hiddenAtStart)
        startOver(carrying: Self.withoutHidden(sinceLastAnswer, newlyHidden), keepingInView: true)
        items = kept
        // The line over the earlier chat says it; without Past Chats, this does.
        if earlier == nil { items.append(Item(kind: .note("Started a new chat after an hour away."))) }
    }

    /// Clears the thread and the transcript. The handle table goes with it. `lines` are report
    /// lines the new chat sends (a restart for privacy keeps them); every other start drops them.
    ///
    /// The chat goes to Past Chats first. `keepingInView` leaves it on screen above the new one, for a
    /// start the person didn't ask for (an hour away, a hidden folder, an update; decision JK).
    func startOver(carrying lines: [String] = [], keepingInView: Bool = false) {
        let hadItems = !items.isEmpty
        let archived = archiveCurrent()
        if let archived {
            earlierID = keepingInView ? archived : nil
            earlier = keepingInView ? pastChats?.entries.first { $0.id == archived } : nil
        } else if !keepingInView || hadItems {
            // A chat that ended without an answer isn't kept: no older one stands in for it.
            earlierID = nil
            earlier = nil
        }
        expiredCards = []
        chatID = UUID()
        folder = nil
        takenBackUSD = 0
        continuing = false
        carryFrom = nil
        onDeviceRunning = false
        carried = [:]
        task?.cancel()
        task = nil
        run += 1
        warnedNearLimit = false
        engine = makeEngine()
        cachedKey = nil
        pages.removeAll()
        items = []
        pdfThumbnails = [:]
        for step in pdfUndoSteps.values { step.manager.removeAllActions(withTarget: step.target) }
        pdfUndoSteps = [:]
        fillOpened = nil
        // About cards the new chat doesn't have, unless the caller carries them on.
        sinceLastAnswer = lines
        isRunning = false
        isThinking = false
        streamingItem = nil
        receipt = nil
        lastActivity = nil
        talkedAt = nil
        linkTargets = [:]
        hiddenSinceStart = false
        hiddenAtStart = Set(AskClaudePrivacy.hiddenFolders(in: defaults))
        sharesAnswers = false
        sharesNames = false
        // The cards are gone; so are their undo steps. Their changes stay.
        settingsUndo.clear()
        caughtMessages = [:]
        askAgainContexts = [:]
        editing = nil
        save()
    }

    private func apply(_ event: AskClaudeEvent) {
        switch event {
        case .text(let piece):
            isThinking = false
            if let id = streamingItem, let index = items.firstIndex(where: { $0.id == id }),
               case .assistant(let text) = items[index].kind {
                items[index].kind = .assistant(text + piece)
            } else {
                let item = Item(kind: .assistant(piece))
                streamingItem = item.id
                items.append(item)
            }
        case .thinking:
            isThinking = true
        case .screenLooked:
            // Only a screen held back was asked for; one sent already was only looked at again.
            if receipt?.screenWithheld == true { receipt?.screenAsked = true }
        case .retractAnswer:
            if let id = streamingItem { items.removeAll { $0.id == id } }
            streamingItem = nil
        case .step(let label, let isError):
            // Text after a tool call is a new paragraph under the step, not more of the old one.
            streamingItem = nil
            items.append(Item(kind: .step(label, isError: isError)))
        case .offer(let passage):
            streamingItem = nil
            // The card names the file it read, so the read's step line goes.
            if case .step(let label, isError: false)? = items.last?.kind, label.hasPrefix("Read \(passage.fileName) on this Mac") {
                items.removeLast()
            }
            gather(passage)
        case .found(let found):
            streamingItem = nil
            items.append(Item(kind: .found(found)))
        case .offerDownload(var download):
            streamingItem = nil
            download.question = askedQuestion
            items.append(Item(kind: .download(download, state: .offered)))
        case .filing(let card):
            streamingItem = nil
            items.append(Item(kind: .filing(card)))
        case .plan(let plan):
            streamingItem = nil
            showPlan(plan)
        case .choices(let choices):
            streamingItem = nil
            items.append(Item(kind: .choices(choices, used: false)))
        case .rule(let card):
            streamingItem = nil
            items.append(Item(kind: .rule(card)))
        case .settings(let card):
            streamingItem = nil
            let item = Item(kind: .settings(card))
            items.append(item)
            settingsUndo.recordClaude(card.rows, card: item.id)
        case .pdf(let card):
            streamingItem = nil
            // A newer card for the same tool on the same files takes the older one's place.
            for index in items.indices {
                if case .pdf(var old) = items[index].kind, old.isReplaced(by: card) {
                    old.state = .replaced
                    items[index].kind = .pdf(old)
                }
            }
            let item = Item(kind: .pdf(card))
            items.append(item)
            pdfCardOffered?(item.id)
        case .noted(let noted):
            streamingItem = nil
            // The ✎ line says what the step said, so it takes the step's place.
            if let last = items.last, case .step(_, isError: false) = last.kind { items.removeLast() }
            items.append(Item(kind: .noted(noted, undone: false)))
        case .notesSent(let sent):
            receipt?.notes = sent
            if sent != .first, let at = askedItem.flatMap({ id in items.firstIndex { $0.id == id } }) {
                items.insert(Item(kind: .note(sent == .cleared ? "You cleared Notes for Claude." : "You changed Notes for Claude.")), at: at)
            }
        case .kept(let previous, let now):
            // A switch is noted once it reached Claude, at the question that made it. A
            // question that failed, was declined or stopped before joining the chat notes nothing,
            // and the next one that joins makes the note instead.
            guard let at = askedItem.flatMap({ id in items.firstIndex { $0.id == id } }) else { break }
            // Where it joined, for Edit and Retry.
            items[at].turn = engine.turns.count - 1
            items[at].told = askedTold.isEmpty ? nil : askedTold
            guard let previous else { break }
            var notes: [String] = []
            if previous.model != now.model {
                notes.append("Now on \(AskClaudeModels.option(for: now.model).displayName).")
            }
            if previous.detail != now.detail, let detail = AskClaudeDetail(rawValue: now.detail) {
                notes.append("Answers now \(detail.label).")
            }
            if !notes.isEmpty { items.insert(Item(kind: .note(notes.joined(separator: " "))), at: at) }
        case .movedView(let note):
            // The move says what the step said, so it takes the step's place rather than
            // repeating it.
            if let last = items.last, case .step(_, isError: false) = last.kind { items.removeLast() }
            items.append(Item(kind: .moved(note)))
        case .round(let usage, let cost, let model):
            receipt?.promptTokens += usage.promptTokens
            receipt?.outputTokens += usage.outputTokens
            receipt?.costUSD += cost
            receipt?.rounds += 1
            receipt?.model = model
            if let requested = receipt?.requested, model != requested, receipt?.fallbackModel == nil {
                receipt?.fallbackModel = model
            }
        case .finished(let reason):
            if reason == "max_tokens" {
                items.append(Item(kind: .note("The answer hit its length limit and was cut short.")))
            } else if reason == "canceled" {
                items.append(Item(kind: .note("Stopped.")))
            }
        case .problem(let problem):
            problemThisRun = true
            // A key that failed is read again next time: it may have just been fixed in Settings.
            if problem.kind == .keyRejected || problem.kind == .noKey { cachedKey = nil }
            // At the limit, the panel shows the limit itself: raising it there
            // offers Ask Again with the question.
            if problem.kind == .limitReached, case .overLimit(let spent, let limit) = AskClaudeSpend.state(in: defaults, now: now()) {
                let item = Item(kind: .settings(.atLimit(spent: spent, limit: limit,
                                                         resets: AskClaudeSpend.resetDate(after: now()), question: askedQuestion)))
                items.append(item)
                askAgainContexts[item.id] = lastAsked
                break
            }
            items.append(Item(kind: .problem(problem)))
        }
    }

    private func finishRun(joined: Bool = false) {
        if var receipt, receipt.rounds > 0 {
            receipt.kept = joined
            // Compared with the last answer Claude kept, by the model asked for (an older saved
            // receipt has only the one that answered).
            let lastKept = items.reversed().lazy.compactMap { item -> Receipt? in
                if case .receipt(let r) = item.kind, r.kept != false { r } else { nil }
            }.first
            let asked = receipt.requested ?? receipt.model
            let changed = lastKept.map { ($0.requested ?? $0.model) != asked } ?? (asked != AskClaudeModels.defaultModel.id)
            receipt.showsModel = receipt.fallbackModel != nil || changed
            items.append(Item(kind: .receipt(receipt)))
        }
        // The 80% warning, once per chat: the limit itself stops the next question.
        if !warnedNearLimit, case .nearLimit(let spent, let limit) = AskClaudeSpend.state(in: defaults, now: now()) {
            warnedNearLimit = true
            items.append(Item(kind: .note("Ask Claude has used \(AskClaudeSpend.format(spent)) of its \(AskClaudeSpend.format(limit)) limit this month.")))
        }
        receipt = nil
        streamingItem = nil
        isRunning = false
        isThinking = false
        task = nil
        refreshLinkTargets()
        save()
        // The waiting question goes next, a turn later, so the panel sees this answer end first.
        // After a Stop or a problem it waits for them: the same problem would likely meet it.
        if queued != nil {
            Task { @MainActor [weak self] in self?.sendQueuedIfDue() }
        }
    }
}
