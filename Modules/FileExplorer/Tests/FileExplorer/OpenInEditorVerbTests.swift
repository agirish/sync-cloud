import Testing
import Foundation
import SwiftUI
import AppKit
import Sync
@testable import FileExplorer
import FileExplorerTestSupport

/// The verb that hands a row to the Editor, and the rows it is offered on.
///
/// The gate is `PairContentKind`'s text set, the same table the rail filters on. A menu item that
/// opened a JPEG into a text editor would offer something the editor then refuses, so the two
/// surfaces must agree about what "a text file" means.
@MainActor
@Suite struct OpenInEditorVerbTests {

    /// The text kind the doors outside this package rest on, over the whole table: the Info
    /// inspector and the File menu gate their Open in Edit on `EditableText.opensInEdit`, whose
    /// text half must accept exactly what the table lists.
    /// It loops over `textExtensions`, not a hand-written sample (unlike
    /// `theRailListsTheTextFilesAndPDFsAndOnlyThose`), because the claim is that no entry is
    /// missed.
    @Test func thePublicPredicateAnswersForEveryTextExtensionAndNoOther() {
        for ext in PairContentKind.textExtensions {
            #expect(PairContentKind.classify(path: "/a/notes.\(ext)") == .text,
                    "the table lists .\(ext) but the predicate refuses it — a door would withhold it")
        }
        for name in ["photo.jpg", "report.pdf", "archive.zip", "clip.mov", "app.dmg", "Makefile", "/a/Downloads"] {
            #expect(PairContentKind.classify(path: name) != .text,
                    "\(name) reads as text — a door would offer it and the editor would refuse")
        }
        // Case, because a door is handed whatever the filesystem spells.
        #expect(PairContentKind.classify(path: "/a/READ.MD") == .text, "an upper-cased extension is not matched")
    }

    /// The predicate and the menu item's own gate are one answer, not two that agree today. Checked
    /// against each other over the same inputs, since each against its own list would miss them
    /// drifting apart. The menu is read as drawn, because the item asks `opensInEdit` (text, or a
    /// PDF read-only) rather than the text kind. `openInEditor` is a `@ViewBuilder` that builds
    /// nothing for a row Edit can't open, and an empty build has no size, so deleting the item or
    /// dropping the `if` that gates it fails here.
    @Test func thePredicateAgreesWithTheGateTheRowMenuApplies() {
        let delegate = NoOpFileActionDelegate()
        for name in ["notes.md", "readme.txt", "Package.swift", "photo.jpg", "report.pdf", "noext"] {
            let drawn = NSHostingView(rootView: AnyView(
                SharedFileMenuItems.openInEditor(name, delegate: delegate).labelsHidden())).fittingSize.height > 0
            #expect(EditableText.opensInEdit(path: name) == drawn,
                    "the predicate and the row menu's gate disagree about \(name)")
        }
        // And the predicate is text OR PDF, nothing wider.
        #expect(EditableText.opensInEdit(path: "notes.md"), "no item was built for a text row — the verb is gone")
        #expect(EditableText.opensInEdit(path: "/a/report.pdf") && EditableText.isPDF(path: "/a/report.pdf"))
        #expect(PairContentKind.classify(path: "/a/report.pdf") != .text, "a PDF must not classify as text")
        #expect(!EditableText.opensInEdit(path: "/a/photo.jpg"))
    }

    /// The rail lists exactly the text files and the PDFs, spelled out rather than re-derived: an
    /// expectation built with `PairContentKind.classify`, which `EditorRail.entries` filters on,
    /// would move with the code. The photo is not listed.
    @Test func theRailListsTheTextFilesAndPDFsAndOnlyThose() throws {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("editor-verb-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["notes.md", "readme.txt", "photo.jpg", "paper.pdf"] {
            try Data("x".utf8).write(to: folder.appendingPathComponent(name))
        }
        let listed = Set(EditorRail.entries(in: folder.path, showsHidden: false,
                                            isCloudOnly: { _ in false }).map(\.name))
        #expect(listed == ["notes.md", "readme.txt", "paper.pdf"], "the rail lists \(listed)")
    }

    /// The menu as drawn, in order, not the source that describes it (a source read can't see a
    /// `@ViewBuilder` branch that never builds). The hosted rows carry no readable text, so a row is
    /// recognised by its width: each item rendered alone, then matched in the whole menu.
    @Test func theDrawnMenuLeadsWithOpenInEditWhereThereIsNoOpenWith() throws {
        // `NoOpFileActionDelegate` opens no apps, so it draws no Open With ▸, where Open in Edit
        // otherwise lives (SV): the item stays on the menu itself (CR4), first.
        let delegate = NoOpFileActionDelegate()
        #expect(!delegate.canOpenInApps, "the premise: a host with no Open With")
        let editorWidth = Self.soloWidth(SharedFileMenuItems.openInEditor("/a/notes.md", delegate: delegate))
        let getInfoWidth = Self.soloWidth(SharedFileMenuItems.getInfo(for: "/a/notes.md", delegate: delegate))
        let quickLookWidth = Self.soloWidth(Button(action: {}) { Label("Quick Look", systemImage: "doc.viewfinder") })
        #expect(editorWidth > 0 && getInfoWidth > 0 && quickLookWidth > 0, "an item drew nothing at all")
        #expect(Set([editorWidth, getInfoWidth, quickLookWidth]).count == 3,
                "two of these labels now measure the same, so a row cannot be told from its neighbour")

        let drawn = Self.drawnRowWidths(for: "/a/notes.md", delegate: delegate)
        #expect(drawn.filter { $0 == editorWidth }.count == 1, "Open in Edit is drawn \(drawn.filter { $0 == editorWidth }.count) times")
        let editor = try #require(drawn.firstIndex(of: editorWidth), "Open in Edit is not drawn at all")
        let getInfo = try #require(drawn.firstIndex(of: getInfoWidth), "Get Info is not drawn at all")
        #expect(editor < getInfo, "Open in Edit is drawn below Get Info")
        #expect(editor == 0, "Open in Edit is the \(editor + 1)th item drawn, not the first")
        #expect(drawn.dropFirst().first == quickLookWidth, "Quick Look no longer follows it")

        // …and the same menu over an archive draws no editor row at all, which makes the index
        // above a fact about this item rather than about whatever sits first.
        let archive = Self.drawnRowWidths(for: "/a/bundle.zip", delegate: delegate)
        #expect(!archive.contains(editorWidth), "an archive row draws Open in Edit")
        #expect(archive.first == quickLookWidth, "with no editor item, Quick Look should lead the menu")
        // A PDF row draws it, in the same place.
        let pdf = Self.drawnRowWidths(for: "/a/report.pdf", delegate: delegate)
        #expect(pdf.firstIndex(of: editorWidth) == 0, "a PDF row does not lead with Open in Edit")
    }

    /// One item hosted alone, measured at the width the menu gives it.
    private static func soloWidth<V: View>(_ item: V) -> CGFloat {
        focusRingFrames(in: AnyView(VStack(alignment: .leading) { item }.frame(width: 260)), height: 80)
            .first?.width ?? 0
    }

    /// Every item of the row menu for `path`, in drawn order, as widths.
    private static func drawnRowWidths(for path: String, delegate: FileActionDelegate) -> [CGFloat] {
        let node = FileNode(id: path, name: (path as NSString).lastPathComponent, isDirectory: false)
        let menu = FileContextMenu(row: PaneRow(side: .left, version: 1, node: node, children: nil),
                                   selection: [],
                                   tree: PaneTree(side: .left, version: 1, nodes: [node]),
                                   otherTree: PaneTree(side: .right, version: 1, nodes: []),
                                   otherSelection: [], isLeft: true, currentPath: "/a",
                                   delegate: delegate, otherPaneName: "Right", isSingleSource: false,
                                   onQuickLook: { _ in }, selectionResolver: PaneSelectionResolver())
        return focusRingFrames(in: AnyView(VStack(alignment: .leading, spacing: 0) { menu }.frame(width: 260)),
                               height: 600).map(\.width)
    }

    /// The hosted focus-ring view of every `Button`, top to bottom. The one handle AppKit gives on
    /// a SwiftUI menu item's box: a `Divider` has none, so these are the items and nothing else.
    private static func focusRingFrames(in view: AnyView, height: CGFloat) -> [CGRect] {
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(x: 0, y: 0, width: 260, height: height)
        host.layoutSubtreeIfNeeded()
        return FocusRings.frames(in: host).sorted { $0.minY < $1.minY }
    }
}
