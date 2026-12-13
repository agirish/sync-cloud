import AppKit

/// Ask Claude's place in the main window: it holds the hosting view, and it is the keyboard's anchor
/// for the keys the panel needs.
///
/// The panel is inside the main window, so its typing, its undo, its ⌘W, Esc and ⌥Space would
/// otherwise reach the file list or the window. So the column answers them, wherever in it the
/// keyboard is, and takes the keyboard on any click inside it so Space, the arrows and Delete never
/// act on files by surprise. Modelled on Edit's `EditorUndoAnchorView`.
final class AskClaudeColumnView: NSView, NSUserInterfaceValidations {
    weak var controller: AskClaudeDock?

    /// The window is busy: the column stays in place and takes nothing.
    var isPaused = false {
        didSet {
            guard isPaused != oldValue else { return }
            alphaValue = isPaused ? 0.5 : 1
            // VoiceOver and Voice Control stop at it too, as the pointer does: a card's Apply or
            // Settings link is not pressed behind the Vault, Settings or a sheet.
            NSAccessibility.post(element: self, notification: .layoutChanged)
            // The keyboard never stays in a column that is paused, and a question being spoken stops.
            if isPaused {
                onGone()
                if holdsKeyboard { window?.makeFirstResponder(nil) }
            }
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { isPaused ? nil : super.hitTest(point) }
    override func accessibilityChildren() -> [Any]? { isPaused ? [] : super.accessibilityChildren() }

    // MARK: Hosting

    /// Takes the hosting view in. `addSubview` removes it from wherever it was, as one move.
    func adopt(_ host: NSView) {
        guard host.superview !== self else { return }
        addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: leadingAnchor),
            host.trailingAnchor.constraint(equalTo: trailingAnchor),
            host.topAnchor.constraint(equalTo: topAnchor),
            host.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    // MARK: The keyboard

    /// What the panel does with ⌥Space and Esc while a question is spoken, set by its talk hook.
    var onTalkKey: ((AskClaudeTalkKey) -> Bool)?
    /// Esc with nothing spoken: stops an edit. True when it did something.
    var onEscape: (() -> Bool)?
    /// The panel is going quiet (paused, or its window gone): a spoken question stops.
    var onGone: () -> Void = {}

    /// A view takes the keyboard when clicked on its empty parts, so the file list never keeps it
    /// while the pointer is in the column.
    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { false }
    override func isAccessibilityElement() -> Bool { false }

    /// Nothing typed at the column itself does anything: Space, the arrows, Delete and type-to-select
    /// stop here instead of reaching the window and its file list.
    override func keyDown(with event: NSEvent) {}

    /// The column in `responder`'s chain, if it is inside one.
    static func enclosing(_ responder: NSResponder?) -> AskClaudeColumnView? {
        var current = responder
        while let candidate = current {
            if let column = candidate as? AskClaudeColumnView { return column }
            current = (candidate as? NSView)?.superview ?? candidate.nextResponder
        }
        return nil
    }

    /// The column holding `window`'s keyboard, if any.
    @MainActor
    static func holder(in window: NSWindow?) -> AskClaudeColumnView? {
        enclosing(window?.firstResponder)
    }

    var holdsKeyboard: Bool { Self.enclosing(window?.firstResponder) === self }

    private var monitors: [Any] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        NotificationCenter.default.addObserver(forName: .NSUndoManagerDidCloseUndoGroup, object: typingUndo, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.typingChangedAt = Date() }
        }
    }

    required init?(coder: NSCoder) { fatalError("not from a nib") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        guard window != nil else { return }
        // Keys first, for Esc and ⌥Space: caught ahead of the field editor, where ⌥Space types a
        // non-breaking space and Esc does nothing.
        if let key = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handle(keyDown: event) ?? event }
        }) { monitors.append(key) }
        // A click anywhere in the column leaves the keyboard in it.
        if let click = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.noteClick(event) }
            return event
        }) { monitors.append(click) }
    }

    deinit {
        monitors.forEach { NSEvent.removeMonitor($0) }
    }

    /// Esc and ⌥Space while the keyboard is here. Esc stops a spoken question, else an edit, else
    /// nothing: it never closes the panel. Text being composed (an IME) is left alone.
    func handle(keyDown event: NSEvent) -> NSEvent? {
        guard event.window === window, !isPaused, holdsKeyboard,
              let key = AskClaudeTalkKey(event),
              (window?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return event }
        if onTalkKey?(key) == true { return nil }
        if key == .cancel {
            _ = onEscape?()
            return nil
        }
        return event
    }

    /// The column is drawn over the workspace (a window too narrow to share the row): a click in the
    /// workspace tucks it away, and does its own job as well.
    var tucksOnOutsideClick = false
    var onTuck: () -> Void = {}

    /// The column's resize handle, on its seam: it reaches this far past the column's leading edge,
    /// and a press there is the column's own, never a click in the workspace.
    static let resizeHandleThickness: CGFloat = 10
    /// How far inside the window's edges a press may be a resize rather than a click in the workspace.
    static let windowEdgeMargin: CGFloat = 5

    /// A click in the workspace outside an overlaid column tucks it away. The click itself goes on to
    /// what it was aimed at. A press in the titlebar or toolbar (◨ among them), at the window's edge
    /// (a resize) or on the column's own resize handle is not a click in the workspace.
    func tuckIfOutside(_ event: NSEvent) {
        guard tucksOnOutsideClick, event.window === window, !isPaused, let window else { return }
        let point = event.locationInWindow
        let workspace = window.contentLayoutRect.insetBy(dx: Self.windowEdgeMargin, dy: 0)
        guard workspace.contains(point), point.y >= workspace.minY + Self.windowEdgeMargin else { return }
        if !pressIsInside(convert(point, from: nil)) { onTuck() }
    }

    /// The column, and its resize handle on the leading edge.
    private func pressIsInside(_ point: NSPoint) -> Bool {
        var inside = bounds
        inside.origin.x -= Self.resizeHandleThickness
        inside.size.width += Self.resizeHandleThickness
        return inside.contains(point)
    }

    /// After the click is handled, the keyboard is in the column if nothing in it took it.
    private func noteClick(_ event: NSEvent) {
        tuckIfOutside(event)
        guard event.window === window, !isPaused, let window else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.contains(point) else { return }
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window, !self.isPaused, !self.holdsKeyboard else { return }
            window.makeFirstResponder(self)
        }
    }

    // MARK: Undo

    /// Typing's own steps, apart from the file operations' that the window's stack holds. A text
    /// field inside asks its enclosing views for its stack, so ⌘Z in the box never reaches a move.
    private let typingUndo = UndoManager()
    override var undoManager: UndoManager? { typingUndo }
    private var typingChangedAt = Date.distantPast

    private var settings: AskClaudeSettingsUndo? { AskClaudeDock.settingsUndo() }

    /// Whether Undo belongs to the draft: the box holds text with a step to take, and it is newer
    /// than the settings change ⌘Z would take. Steps come back in the order they were made, so a
    /// setting applied after typing is undone first.
    private var typingTakesUndo: Bool {
        guard let text = window?.firstResponder as? NSTextView, !text.string.isEmpty, typingUndo.canUndo else { return false }
        return Self.typingIsNewer(typingChangedAt: typingChangedAt, settingsLatest: settings?.undoRecordedAt)
    }

    /// Typing goes first when it is at least as new as the settings change ⌘Z would take.
    static func typingIsNewer(typingChangedAt: Date, settingsLatest: Date?) -> Bool {
        typingChangedAt >= (settingsLatest ?? .distantPast)
    }

    private var typingTakesRedo: Bool {
        guard let text = window?.firstResponder as? NSTextView, !text.string.isEmpty, typingUndo.canRedo else { return false }
        return !(settings?.canRedo ?? false)
    }

    @objc func undo(_ sender: Any?) {
        if !typingTakesUndo, let settings, settings.canUndo { settings.undo() } else { typingUndo.undo() }
    }

    @objc func redo(_ sender: Any?) {
        if !typingTakesRedo, let settings, settings.canRedo { settings.redo() } else { typingUndo.redo() }
    }

    func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        let menuItem = item as? NSMenuItem
        switch item.action {
        case #selector(undo(_:)):
            if !typingTakesUndo, let settings, let title = settings.undoTitle {
                menuItem?.title = title
                return true
            }
            menuItem?.title = typingUndo.undoMenuItemTitle
            return typingUndo.canUndo
        case #selector(redo(_:)):
            if !typingTakesRedo, let settings, let title = settings.redoTitle {
                menuItem?.title = title
                return true
            }
            menuItem?.title = typingUndo.redoMenuItemTitle
            return typingUndo.canRedo
        default:
            return true
        }
    }

    /// Writes into the column's typing stack, for the tests: a change as typing would register it.
    func registerTypingStepForTesting(_ name: String) {
        typingUndo.beginUndoGrouping()
        typingUndo.registerUndo(withTarget: self) { _ in }
        typingUndo.setActionName(name)
        typingUndo.endUndoGrouping()
    }
}
