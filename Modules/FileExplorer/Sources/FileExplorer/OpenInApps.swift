import AppKit
import Events
import SwiftUI
import Sync
import UniformTypeIdentifiers

// MARK: - Open and Open With (RD71, RD72)

/// Whether a selection is offered Open and Open With ▸, and under what titles: one rule for the row
/// menu and File ▸, so the two can't disagree.
public enum OpenInAppsOffer {
    /// Every row a file or a package (a .key or .app is a folder on disk and one document to the
    /// user). A plain folder opens by moving the pane, which is a different verb, so a selection
    /// holding one is offered neither item.
    public static func offers(_ nodes: [FileNode]) -> Bool {
        !nodes.isEmpty && nodes.allSatisfy { !$0.isDirectory || $0.isPackage }
    }

    /// Finder's words: "Open" for one, "Open 3 Items" for several.
    public static func openTitle(count: Int) -> String { count == 1 ? "Open" : "Open \(count) Items" }

    public static let openWithTitle = "Open With"
    public static let otherTitle = "Other…"
    /// Finder's title for going inside a package, in place of the rail's "Open", which on a package
    /// now means its app.
    public static let showPackageContentsTitle = "Show Package Contents"
    /// The glyph Organize's filing cards give their Open item.
    public static let openGlyph = "arrow.up.forward.app"
    public static let openWithGlyph = "list.bullet.rectangle"

    static func openHelp(count: Int) -> String {
        count == 1 ? "Opens it in its own app, as a double-click does in Finder."
                   : "Opens each one in its own app, as a double-click does in Finder."
    }
}

/// One line of Open With ▸.
public struct OpenWithApp: Equatable, Sendable {
    public let url: URL
    public let name: String
    /// The first file's default app, drawn first as "Name (default)".
    public let isDefault: Bool
    /// This app itself. Listed only as the default (SA); picked, it takes every file to this
    /// running copy, and one text file to Edit, as Open does.
    public let isSelf: Bool

    public var title: String { isDefault ? "\(name) (default)" : name }
}

/// The apps Open With ▸ lists for a selection, read from Launch Services by content type: path math
/// on the row, never a read of the file, so a cloud-only placeholder is never touched at the
/// right-click.
@MainActor
public struct OpenWithApps {
    /// The default app for a type, and every app that opens it.
    var appsForType: (UTType) -> (default: URL?, all: [URL]) = { type in
        (NSWorkspace.shared.urlForApplication(toOpen: type), NSWorkspace.shared.urlsForApplications(toOpen: type))
    }
    var bundleID: (URL) -> String? = { Bundle(url: $0)?.bundleIdentifier }
    var name: (URL) -> String = { FileManager.default.displayName(atPath: $0.path) }
    var ownBundleID: String? = Bundle.main.bundleIdentifier

    public init() {}

    /// The default for the first file on top, when it opens every file; then the others that open
    /// every file, by name; this app only as the default. Several copies of one app (two Xcodes,
    /// worktree builds of this one) are one line, the copy in /Applications when there is one.
    public func list(for paths: [String]) -> [OpenWithApp] {
        guard !paths.isEmpty else { return [] }
        // One Launch Services question per type, not per file (FR61-P3): 400 PDFs selected asked it
        // 400 times at the right-click, on the main thread. The intersection below is the same
        // over each distinct type once as over every file.
        var types: [UTType] = []
        for path in paths {
            let type = Self.contentType(ofPath: path)
            if !types.contains(type) { types.append(type) }
        }
        let answers = types.map { appsForType($0) }
        let firstDefault = answers[0].default
        // Apps that open every file, by bundle id where there is one, so copies of an app count
        // once and a copy listed for one type matches another listed for the next. A default
        // counts as opening its own file, listed or not.
        func key(_ url: URL) -> String { bundleID(url) ?? url.standardizedFileURL.path }
        func opens(_ answer: (default: URL?, all: [URL])) -> Set<String> {
            Set((answer.all + [answer.default].compactMap { $0 }).map(key))
        }
        let common = answers.dropFirst().reduce(opens(answers[0])) { $0.intersection(opens($1)) }

        var chosen: [String: URL] = [:]
        for url in answers[0].all + [firstDefault].compactMap({ $0 }) {
            let k = key(url)
            guard common.contains(k) else { continue }
            if let held = chosen[k], held.path.hasPrefix("/Applications/") { continue }
            chosen[k] = url
        }
        var lines: [OpenWithApp] = []
        let defaultKey = firstDefault.map(key)
        if let defaultKey, let url = chosen[defaultKey] {
            lines.append(OpenWithApp(url: url, name: name(url), isDefault: true,
                                     isSelf: ownBundleID != nil && bundleID(url) == ownBundleID))
        }
        let others = chosen
            .filter { $0.key != defaultKey && (ownBundleID == nil || bundleID($0.value) != ownBundleID) }
            .map { OpenWithApp(url: $0.value, name: name($0.value), isDefault: false, isSelf: false) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return lines + others
    }

    /// The type a file's name says it is. A package's extension names its type as a file's does;
    /// a name with none reads as plain data.
    nonisolated static func contentType(ofPath path: String) -> UTType {
        let ext = (path as NSString).pathExtension
        return ext.isEmpty ? .data : (UTType(filenameExtension: ext) ?? .data)
    }
}

/// App icons for Open With ▸, filled in the background: an icon costs a few milliseconds the first
/// time, and the menu is built on the main thread at the right-click. A menu drawn before an icon
/// is ready shows the name alone; nothing is swapped into an open menu.
@MainActor
final class OpenWithIconStore {
    static let shared = OpenWithIconStore()
    private var icons: [String: NSImage] = [:]
    private var pending: Set<String> = []

    func icon(for app: URL) -> NSImage? {
        let path = app.path
        if let icon = icons[path] { return icon }
        guard pending.insert(path).inserted else { return nil }
        Task.detached(priority: .utility) {
            let image = NSWorkspace.shared.icon(forFile: path)
            image.size = NSSize(width: 16, height: 16)
            await MainActor.run {
                OpenWithIconStore.shared.icons[path] = image
                OpenWithIconStore.shared.pending.remove(path)
            }
        }
        return nil
    }
}

/// Opening files in their apps: Open, a line of Open With ▸, and its Other…. The system's parts are
/// passed in, so a test can see what each one asked for without launching anything.
@MainActor
public struct FileOpener {
    var defaultApp: (URL) -> URL? = { NSWorkspace.shared.urlForApplication(toOpen: $0) }
    var bundleID: (URL) -> String? = { Bundle(url: $0)?.bundleIdentifier }
    var ownBundleID: String? = Bundle.main.bundleIdentifier
    /// This running copy, where Open With ▸ sends files picked for this app: the listed copy may
    /// be another one (the one in /Applications, while a worktree build runs).
    var ownBundleURL: URL = Bundle.main.bundleURL
    /// False when Launch Services refused: no app for it, or the file is gone.
    var openInDefaultApp: (URL) -> Bool = { NSWorkspace.shared.open($0) }
    /// Calls back on the main actor with the system's reason when the app couldn't open them.
    var openWithApp: ([URL], URL, @escaping @MainActor (String?) -> Void) -> Void = { urls, app, done in
        NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            let reason = error?.localizedDescription
            Task { @MainActor in done(reason) }
        }
    }
    var opensInEdit: (String) -> Bool = { EditableText.opensInEdit(path: $0) }

    public init() {}

    /// Open: each file in its own default app. One file whose default is this app goes straight to
    /// Edit, as Open in Edit does, rather than out through Launch Services and back in. Several
    /// files go out, each to its own app, this one included.
    ///
    /// `app` set: every file in that app, once; the default never changes. This app is its running
    /// copy, and one text file in it is Edit, as Open does.
    ///
    /// `onFailure` gets the sentence to show when the system couldn't open something (no app for
    /// it, the file gone, the app refused); the reason is in the log at WARN.
    public func open(_ paths: [String], with app: URL?, openInEditor: (String) -> Void,
                     onFailure: @escaping @MainActor (String) -> Void = { _ in }) {
        let urls = paths.map { URL(fileURLWithPath: $0) }
        if let app {
            guard isSelf(app) else { open(urls, inApp: app, onFailure: onFailure); return }
            if paths.count == 1, opensInEdit(paths[0]) { log("Open With: in Edit", paths); openInEditor(paths[0]); return }
            open(urls, inApp: ownBundleURL, onFailure: onFailure)
            return
        }
        if paths.count == 1, let url = urls.first, let app = defaultApp(url), isSelf(app), opensInEdit(paths[0]) {
            log("Open: in Edit", paths)
            openInEditor(paths[0])
            return
        }
        log("User opened, each in its default app", paths)
        let refused = urls.filter { !openInDefaultApp($0) }
        guard !refused.isEmpty else { return }
        for url in refused {
            Logger.shared.warning("Open: the system couldn’t open \(url.path) in its default app")
        }
        onFailure(Self.openFailure(refused.map(\.lastPathComponent), of: urls.count, app: nil))
    }

    private func open(_ urls: [URL], inApp app: URL, onFailure: @escaping @MainActor (String) -> Void) {
        let appName = app.deletingPathExtension().lastPathComponent
        log("User opened with \(appName)", urls.map(\.path))
        openWithApp(urls, app) { reason in
            guard let reason else { return }
            Logger.shared.warning("Open With: \(appName) couldn’t open \(urls.map(\.path).joined(separator: ", ")): \(reason)")
            onFailure(Self.openFailure(urls.map(\.lastPathComponent), of: urls.count, app: appName))
        }
    }

    /// What the banner says when the system couldn't open `names` of `total` items, in `app` or,
    /// nil, each in its default app.
    static func openFailure(_ names: [String], of total: Int, app: String?) -> String {
        let what = names.count == 1 ? "“\(names[0])”"
            : names.count == total ? "\(total) items" : "\(names.count) of \(total) items"
        return "Couldn’t open \(what)" + (app.map { " in \($0)" } ?? "") + ". The reason is in ~/sync-cloud.log."
    }

    /// One INFO line per way out, naming every file: Launch Services keeps no record of the command.
    private func log(_ how: String, _ paths: [String]) {
        for line in LogNames.lines("\(how), \(paths.count) item(s)", paths) { Logger.shared.info(line) }
    }

    /// Other…: any app, picked from /Applications.
    public func chooseApplication(for paths: [String], onFailure: @escaping @MainActor (String) -> Void = { _ in }) {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Open"
        panel.message = paths.count == 1
            ? "Choose an app to open “\((paths[0] as NSString).lastPathComponent)”."
            : "Choose an app to open \(paths.count) items."
        guard panel.runModal() == .OK, let app = panel.url else { return }
        open(paths.map { URL(fileURLWithPath: $0) }, inApp: app, onFailure: onFailure)
    }

    private func isSelf(_ app: URL) -> Bool {
        guard let ownBundleID else { return false }
        return bundleID(app) == ownBundleID
    }
}

// MARK: - Menu items

/// Open and Open With ▸, for the row menu: nothing for a host with no handler behind it, or a
/// selection holding a plain folder.
struct OpenInAppsMenuItems: View {
    let nodes: [FileNode]
    let delegate: FileActionDelegate
    /// The one file Edit opens, whose Open in Edit leads Open With ▸ (SV); nil for anything else.
    var editPath: String? = nil

    var body: some View {
        if delegate.canOpenInApps, OpenInAppsOffer.offers(nodes) {
            Button {
                delegate.handleOpenInApps(nodes, with: nil)
            } label: {
                Label(OpenInAppsOffer.openTitle(count: nodes.count), systemImage: OpenInAppsOffer.openGlyph)
            }
            .help(OpenInAppsOffer.openHelp(count: nodes.count))
            OpenWithSubmenu(nodes: nodes, delegate: delegate, editPath: editPath)
        }
    }
}

/// Open With ▸: the first file's default, then every app that opens all of them, then Other….
/// Public so File ▸ Open With draws the same submenu.
///
/// The row menu passes `editPath` for one file Edit opens, and Open in Edit leads (SV). This
/// app's own line then goes: it is listed only as the default, and for that file it opens Edit
/// too. File ▸ passes none, since its own Open in Edit, with ⌘O, sits beside the submenu.
public struct OpenWithSubmenu: View {
    let nodes: [FileNode]
    let delegate: FileActionDelegate
    let editPath: String?
    var apps: OpenWithApps = OpenWithApps()

    public init(nodes: [FileNode], delegate: FileActionDelegate) {
        self.init(nodes: nodes, delegate: delegate, editPath: nil)
    }

    init(nodes: [FileNode], delegate: FileActionDelegate, editPath: String?) {
        self.nodes = nodes
        self.delegate = delegate
        self.editPath = editPath.flatMap { EditableText.opensInEdit(path: $0) ? $0 : nil }
    }

    public var body: some View {
        let listed = apps.list(for: nodes.map(\.id))
        let lines = editPath == nil ? listed : listed.filter { !$0.isSelf }
        Menu {
            if let editPath {
                SharedFileMenuItems.openInEditor(editPath, delegate: delegate)
                Divider()
            }
            ForEach(Array(lines.enumerated()), id: \.offset) { index, app in
                Button {
                    // Every file in the app on the line, this one included: Open would send the
                    // others in a mixed selection to their own defaults.
                    delegate.handleOpenInApps(nodes, with: app.url)
                } label: {
                    if let icon = OpenWithIconStore.shared.icon(for: app.url) {
                        Label { Text(app.title) } icon: { Image(nsImage: icon) }
                    } else {
                        Text(app.title)
                    }
                }
                if index == 0, app.isDefault, lines.count > 1 { Divider() }
            }
            if !lines.isEmpty { Divider() }
            Button(OpenInAppsOffer.otherTitle) { delegate.handleOpenWithOtherApp(nodes) }
        } label: {
            Label(OpenInAppsOffer.openWithTitle, systemImage: OpenInAppsOffer.openWithGlyph)
        }
        .help("Opens \(nodes.count == 1 ? "it" : "them") in the app you pick, this once. The default doesn’t change.")
    }
}
