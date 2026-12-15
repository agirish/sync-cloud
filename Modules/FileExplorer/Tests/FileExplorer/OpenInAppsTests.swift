import AppKit
import SwiftUI
import Sync
import Testing
import UniformTypeIdentifiers
@testable import FileExplorer

/// RD71 Open and RD72 Open With ▸: who is offered them, where they sit in the row menu, the list
/// Open With draws, and what a click hands to the system. Nothing here launches an app: the system's
/// parts are injected, and the menu tests only read titles.
@MainActor
@Suite struct OpenInAppsTests {

    // MARK: Who is offered them

    private static let pdf = FileNode(id: "/a/Statement.pdf", name: "Statement.pdf", isDirectory: false)
    private static let txt = FileNode(id: "/a/notes.txt", name: "notes.txt", isDirectory: false)
    private static let folder = FileNode(id: "/a/Taxes", name: "Taxes", isDirectory: true, children: [],
                                         kind: "public.folder")
    private static let keynote = FileNode(id: "/a/Calculator.app", name: "Calculator.app", isDirectory: true,
                                          children: [], kind: UTType.applicationBundle.identifier)

    @Test func filesAndPackagesAreOfferedAndAPlainFolderIsNot() {
        #expect(OpenInAppsOffer.offers([Self.pdf]))
        #expect(OpenInAppsOffer.offers([Self.pdf, Self.txt]))
        #expect(Self.keynote.isPackage, "the fixture must be a package, or the next line proves nothing")
        #expect(OpenInAppsOffer.offers([Self.keynote]))
        #expect(!OpenInAppsOffer.offers([Self.folder]))
        #expect(!OpenInAppsOffer.offers([Self.pdf, Self.folder]))
        #expect(!OpenInAppsOffer.offers([]))
    }

    @Test func titlesAreFindersWords() {
        #expect(OpenInAppsOffer.openTitle(count: 1) == "Open")
        #expect(OpenInAppsOffer.openTitle(count: 3) == "Open 3 Items")
    }

    // MARK: The row menu

    private final class Host: NoOpFileActions {
        var canOpenInApps: Bool { true }
        var opened: [([String], URL?)] = []
        var others: [[String]] = []
        func handleOpenInApps(_ nodes: [FileNode], with app: URL?) { opened.append((nodes.map(\.id), app)) }
        func handleOpenWithOtherApp(_ nodes: [FileNode]) { others.append(nodes.map(\.id)) }
        func handleOpenInEditor(_ path: String) {}
    }

    private static func menu(selecting nodes: [FileNode], row: FileNode, delegate: FileActionDelegate,
                             singleSource: Bool = true) -> NSMenu {
        let menu = NSHostingMenu(rootView: FileContextMenu(
            row: PaneRow(side: .left, version: 1, node: row, children: nil),
            selection: Set(nodes.map(\.id)),
            tree: PaneTree(side: .left, version: 1, nodes: nodes),
            otherTree: PaneTree(side: .right, version: 1, nodes: []),
            otherSelection: [], isLeft: true, currentPath: "/a",
            delegate: delegate, otherPaneName: "Right", isSingleSource: singleSource,
            onQuickLook: { _ in }, selectionResolver: PaneSelectionResolver()))
        menu.update()
        return menu
    }

    private static func titles(_ menu: NSMenu) -> [String] {
        menu.items.map { $0.isSeparatorItem ? "" : $0.title }
    }

    /// SJ: Open, then Open With, first on the menu and a section of their own. Open in Edit is
    /// not on the menu itself: it leads Open With (SV).
    @Test func oneFileLeadsWithOpenThenOpenWith() {
        for singleSource in [true, false] {
            let titles = Self.titles(Self.menu(selecting: [Self.pdf], row: Self.pdf, delegate: Host(),
                                               singleSource: singleSource))
            #expect(Array(titles.prefix(3)) == ["Open", "Open With", ""], "the menu reads \(titles)")
            #expect(!titles.contains("Open in Edit"), "the menu reads \(titles)")
        }
    }

    /// R73.14: with several rows, the same slot, then a divider.
    @Test func severalFilesGetTheSameSlot() throws {
        let titles = Self.titles(Self.menu(selecting: [Self.pdf, Self.txt], row: Self.pdf, delegate: Host()))
        #expect(Array(titles.prefix(3)) == ["Open 2 Items", "Open With", ""], "the menu reads \(titles)")
    }

    // MARK: Open in Edit, in Open With (SV)

    private static func openWith(_ menu: NSMenu) throws -> [String] {
        let sub = try #require(menu.items.first { $0.title == "Open With" }?.submenu, "no Open With in \(titles(menu))")
        sub.update()
        return titles(sub)
    }

    /// A file Edit opens, text or PDF: Open in Edit leads Open With, apart from the apps.
    @Test func aFileEditOpensHasOpenInEditFirstInOpenWith() throws {
        for file in [Self.pdf, Self.txt] {
            let sub = try Self.openWith(Self.menu(selecting: [file], row: file, delegate: Host()))
            #expect(Array(sub.prefix(2)) == ["Open in Edit", ""], "Open With reads \(sub)")
            #expect(sub.filter { $0 == "Open in Edit" }.count == 1)
        }
    }

    /// The control: a photo, and several files, have no Edit line; Edit opens one file.
    @Test func aPhotoOrSeveralFilesHaveNoEditLine() throws {
        let photo = FileNode(id: "/a/beach.jpg", name: "beach.jpg", isDirectory: false)
        let photoSub = try Self.openWith(Self.menu(selecting: [photo], row: photo, delegate: Host()))
        #expect(photoSub.last == "Other…", "the premise: a real submenu — \(photoSub)")
        #expect(!photoSub.contains("Open in Edit"), "Open With reads \(photoSub)")
        let several = try Self.openWith(Self.menu(selecting: [Self.pdf, Self.txt], row: Self.pdf, delegate: Host()))
        #expect(!several.contains("Open in Edit"), "Open With reads \(several)")
    }

    /// This app's own line, listed only as the default (SA), goes when the Edit line is there: for a
    /// file Edit opens, both did the same thing. With no Edit line it stays.
    @Test func thisAppsDefaultLineGivesWayToTheEditLine() throws {
        let table: [String: (URL?, [URL])] = ["txt": (Self.me, [Self.textEdit, Self.me])]
        var withEdit = OpenWithSubmenu(nodes: [Self.txt], delegate: Host(), editPath: Self.txt.id)
        withEdit.apps = Self.apps(table)
        let edited = NSHostingMenu(rootView: withEdit)
        edited.update()
        let editSub = try #require(edited.items.first?.submenu)
        editSub.update()
        #expect(Self.titles(editSub) == ["Open in Edit", "", "TextEdit", "", "Other…"], "Open With reads \(Self.titles(editSub))")

        var plain = OpenWithSubmenu(nodes: [Self.txt], delegate: Host())
        plain.apps = Self.apps(table)
        let menu = NSHostingMenu(rootView: plain)
        menu.update()
        let sub = try #require(menu.items.first?.submenu)
        sub.update()
        #expect(Self.titles(sub) == ["SyncCloud (default)", "", "TextEdit", "", "Other…"], "Open With reads \(Self.titles(sub))")
    }

    @Test func aFolderInTheSelectionDrawsNeither() {
        for nodes in [[Self.folder], [Self.pdf, Self.folder]] {
            let titles = Self.titles(Self.menu(selecting: nodes, row: nodes[0], delegate: Host()))
            #expect(!titles.contains { $0.hasPrefix("Open ") || $0 == "Open With" }, "the menu reads \(titles)")
            #expect(titles.filter { $0 == "Open" }.count == (nodes.count == 1 ? 1 : 0),
                    "only the rail's go-inside Open, for one folder; the menu reads \(titles)")
        }
    }

    /// SI: a package opens in its app, and its go-inside item says so in Finder's words.
    @Test func aPackageOpensInItsAppAndShowsItsContentsBySeparateItem() {
        let titles = Self.titles(Self.menu(selecting: [Self.keynote], row: Self.keynote, delegate: Host()))
        #expect(titles.filter { $0 == "Open" }.count == 1, "the menu reads \(titles)")
        #expect(titles.contains("Open With"), "the menu reads \(titles)")
        #expect(titles.contains(OpenInAppsOffer.showPackageContentsTitle), "the menu reads \(titles)")
    }

    @Test func aHostWithNothingBehindItDrawsNeither() {
        let titles = Self.titles(Self.menu(selecting: [Self.pdf], row: Self.pdf, delegate: NoOpFileActionDelegate()))
        #expect(!titles.contains("Open") && !titles.contains("Open With"), "the menu reads \(titles)")
    }

    @Test func openWithEndsInOther() throws {
        let menu = Self.menu(selecting: [Self.pdf], row: Self.pdf, delegate: Host())
        let sub = try #require(menu.items.first { $0.title == "Open With" }?.submenu)
        sub.update()
        #expect(sub.items.last?.title == "Other…", "the submenu reads \(Self.titles(sub))")
    }

    // MARK: The list Open With draws

    private static let preview = URL(fileURLWithPath: "/System/Applications/Preview.app")
    private static let acrobat = URL(fileURLWithPath: "/Applications/Adobe Acrobat.app")
    private static let safari = URL(fileURLWithPath: "/Applications/Safari.app")
    private static let textEdit = URL(fileURLWithPath: "/System/Applications/TextEdit.app")
    private static let me = URL(fileURLWithPath: "/Applications/SyncCloud.app")
    private static let meInAWorktree = URL(fileURLWithPath: "/Users/x/wt/.dd/Build/Products/Debug/SyncCloud.app")

    private static func apps(_ table: [String: (URL?, [URL])]) -> OpenWithApps {
        var apps = OpenWithApps()
        apps.appsForType = { type in
            let answer = table[type.preferredFilenameExtension ?? ""] ?? (nil, [])
            return (answer.0, answer.1)
        }
        apps.bundleID = { url in
            switch url.lastPathComponent {
            case "SyncCloud.app": return "me"
            default: return "id." + url.deletingPathExtension().lastPathComponent
            }
        }
        apps.name = { $0.deletingPathExtension().lastPathComponent }
        apps.ownBundleID = "me"
        return apps
    }

    /// FR61-P3: Launch Services is asked once per type, not once per file, and the list is the
    /// one the per-file reading drew.
    @Test func severalFilesOfOneTypeAskLaunchServicesOnce() {
        var apps = Self.apps(["pdf": (Self.acrobat, [Self.safari, Self.acrobat, Self.preview]),
                              "txt": (Self.textEdit, [Self.textEdit, Self.safari])])
        var asked: [String] = []
        let table = apps.appsForType
        apps.appsForType = { type in
            asked.append(type.preferredFilenameExtension ?? "")
            return table(type)
        }
        let paths = (1...300).map { "/a/s\($0).pdf" } + ["/a/n.txt", "/a/m.txt"]
        let list = apps.list(for: paths)
        #expect(asked == ["pdf", "txt"], "asked \(asked.count) times")
        #expect(list.map(\.title) == ["Safari"], "the apps that open both types, the PDF default not among them")
    }

    @Test func theDefaultComesFirstThenTheOthersByName() {
        let list = Self.apps(["pdf": (Self.acrobat, [Self.safari, Self.acrobat, Self.preview])])
            .list(for: ["/a/x.pdf"])
        #expect(list.map(\.title) == ["Adobe Acrobat (default)", "Preview", "Safari"])
        #expect(list.map(\.isDefault) == [true, false, false])
    }

    /// SA: this app only on the default line, where it acts as Open; never among the others, and
    /// its worktree builds are the same app.
    @Test func thisAppIsListedOnlyAsTheDefault() {
        let asDefault = Self.apps(["txt": (Self.me, [Self.textEdit, Self.me, Self.meInAWorktree])])
            .list(for: ["/a/x.txt"])
        #expect(asDefault.map(\.title) == ["SyncCloud (default)", "TextEdit"])
        #expect(asDefault.first?.isSelf == true)
        #expect(asDefault.first?.url == Self.me, "the copy in /Applications")

        let notDefault = Self.apps(["txt": (Self.textEdit, [Self.textEdit, Self.me])]).list(for: ["/a/x.txt"])
        #expect(notDefault.map(\.title) == ["TextEdit (default)"])
    }

    @Test func severalFilesListOnlyTheAppsThatOpenEveryOne() {
        let apps = Self.apps([
            "pdf": (Self.acrobat, [Self.acrobat, Self.preview, Self.safari]),
            "png": (Self.preview, [Self.preview, Self.safari]),
        ])
        #expect(apps.list(for: ["/a/x.pdf", "/a/y.png"]).map(\.title) == ["Preview", "Safari"],
                "Acrobat is the first file's default but opens no PNG, so no line is the default")
        #expect(apps.list(for: ["/a/y.png", "/a/x.pdf"]).map(\.title) == ["Preview (default)", "Safari"])
    }

    @Test func theTypeComesFromTheNameNotTheFile() {
        #expect(OpenWithApps.contentType(ofPath: "/nowhere/x.pdf") == .pdf)
        #expect(OpenWithApps.contentType(ofPath: "/nowhere/README") == .data)
    }

    // MARK: What a click hands to the system

    private final class Calls {
        var editor: [String] = []
        var defaults: [URL] = []
        var withApp: [([URL], URL)] = []
        var refusedDefaults: Set<String> = []
        var appRefusal: String?
        var failures: [String] = []
    }

    private static func opener(default app: URL?, calls: Calls) -> FileOpener {
        var opener = FileOpener()
        opener.defaultApp = { _ in app }
        opener.bundleID = { $0.lastPathComponent == "SyncCloud.app" ? "me" : "other" }
        opener.ownBundleID = "me"
        opener.openInDefaultApp = { calls.defaults.append($0); return !calls.refusedDefaults.contains($0.lastPathComponent) }
        opener.openWithApp = { urls, app, done in calls.withApp.append((urls, app)); done(calls.appRefusal) }
        opener.opensInEdit = { $0.hasSuffix(".txt") }
        return opener
    }

    @Test func aTextFileWhoseDefaultIsThisAppGoesStraightToEdit() {
        let calls = Calls()
        Self.opener(default: Self.me, calls: calls).open(["/a/x.txt"], with: nil, openInEditor: { calls.editor.append($0) })
        #expect(calls.editor == ["/a/x.txt"])
        #expect(calls.defaults.isEmpty && calls.withApp.isEmpty)
    }

    @Test func anotherDefaultOpensThroughTheSystem() {
        let calls = Calls()
        Self.opener(default: Self.textEdit, calls: calls).open(["/a/x.txt"], with: nil, openInEditor: { calls.editor.append($0) })
        #expect(calls.editor.isEmpty)
        #expect(calls.defaults == [URL(fileURLWithPath: "/a/x.txt")])
    }

    @Test func severalFilesEachOpenInTheirOwnDefault() {
        let calls = Calls()
        Self.opener(default: Self.me, calls: calls).open(["/a/x.txt", "/a/y.txt"], with: nil,
                                                         openInEditor: { calls.editor.append($0) })
        #expect(calls.editor.isEmpty, "Edit holds one file; several go out to their apps")
        #expect(calls.defaults.map(\.path) == ["/a/x.txt", "/a/y.txt"])
    }

    @Test func aPickedAppTakesThemAllAtOnce() {
        let calls = Calls()
        Self.opener(default: Self.acrobat, calls: calls).open(["/a/x.pdf", "/a/y.pdf"], with: Self.preview,
                                                              openInEditor: { calls.editor.append($0) })
        #expect(calls.withApp.count == 1)
        #expect(calls.withApp.first?.0.map(\.path) == ["/a/x.pdf", "/a/y.pdf"])
        #expect(calls.withApp.first?.1 == Self.preview)
        #expect(calls.defaults.isEmpty)
    }

    /// Open With ▸ SyncCloud (default) over x.txt and y.md, whose default is another app: both come
    /// here, to this running copy, rather than y.md to its own default.
    @Test func thisAppPickedTakesThemAllToThisRunningCopy() {
        let calls = Calls()
        var opener = Self.opener(default: Self.textEdit, calls: calls)
        let running = URL(fileURLWithPath: "/worktree/Build/SyncCloud.app")
        opener.ownBundleURL = running
        opener.open(["/a/x.txt", "/a/y.md"], with: Self.me, openInEditor: { calls.editor.append($0) })
        #expect(calls.defaults.isEmpty, "no file goes to its own default")
        #expect(calls.withApp.count == 1)
        #expect(calls.withApp.first?.0.map(\.path) == ["/a/x.txt", "/a/y.md"])
        #expect(calls.withApp.first?.1 == running)
        #expect(calls.editor.isEmpty)

        let one = Calls()
        Self.opener(default: Self.textEdit, calls: one).open(["/a/x.txt"], with: Self.me, openInEditor: { one.editor.append($0) })
        #expect(one.editor == ["/a/x.txt"], "one text file picked for this app is Edit")
    }

    @Test func aFileEditCannotOpenLeavesThroughTheSystemEvenWhenThisAppIsItsDefault() {
        let calls = Calls()
        Self.opener(default: Self.me, calls: calls).open(["/a/x.bin"], with: nil, openInEditor: { calls.editor.append($0) })
        #expect(calls.editor.isEmpty)
        #expect(calls.defaults.map(\.path) == ["/a/x.bin"])
    }

    // MARK: An Open the system refused says so (FR61 U8)

    @Test func aDefaultAppRefusalNamesTheFilesThatDidntOpen() {
        let calls = Calls()
        calls.refusedDefaults = ["y.xyz"]
        Self.opener(default: Self.textEdit, calls: calls).open(["/a/x.pdf", "/a/y.xyz"], with: nil, openInEditor: { _ in },
                                                               onFailure: { calls.failures.append($0) })
        #expect(calls.defaults.count == 2, "the one that opened still opened")
        #expect(calls.failures == ["Couldn’t open “y.xyz”. The reason is in ~/sync-cloud.log."])

        let all = Calls()
        all.refusedDefaults = ["x.pdf", "y.xyz", "z.xyz"]
        Self.opener(default: Self.textEdit, calls: all).open(["/a/x.pdf", "/a/y.xyz", "/a/z.xyz"], with: nil,
                                                            openInEditor: { _ in }, onFailure: { all.failures.append($0) })
        #expect(all.failures == ["Couldn’t open 3 items. The reason is in ~/sync-cloud.log."])
        #expect(FileOpener.openFailure(["y", "z"], of: 3, app: nil) == "Couldn’t open 2 of 3 items. The reason is in ~/sync-cloud.log.")
    }

    @Test func aPickedAppsRefusalNamesTheApp() {
        let calls = Calls()
        calls.appRefusal = "The application can’t open this kind of file."
        Self.opener(default: Self.acrobat, calls: calls).open(["/a/x.pdf"], with: Self.preview, openInEditor: { _ in },
                                                              onFailure: { calls.failures.append($0) })
        #expect(calls.failures == ["Couldn’t open “x.pdf” in \(Self.preview.deletingPathExtension().lastPathComponent). The reason is in ~/sync-cloud.log."])
    }

    @Test func anOpenThatWorkedSaysNothing() {
        let calls = Calls()
        Self.opener(default: Self.textEdit, calls: calls).open(["/a/x.pdf"], with: nil, openInEditor: { _ in },
                                                               onFailure: { calls.failures.append($0) })
        Self.opener(default: Self.textEdit, calls: calls).open(["/a/x.pdf"], with: Self.preview, openInEditor: { _ in },
                                                               onFailure: { calls.failures.append($0) })
        #expect(calls.defaults.count == 1 && calls.withApp.count == 1)
        #expect(calls.failures.isEmpty)
    }
}
