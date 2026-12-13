import AppKit
import SwiftUI
import Sync
import Testing
@testable import FileExplorer

/// The row menu's sections, read off the real menu through `NSHostingMenu`: Open · look at it ·
/// tools · change it · clipboard · send it · compare it · Trash. Open in Edit lives in Open With ▸
/// (SV), the Claude items in Claude ▸ (SW), Refresh only on the pane's background menu (CM3).
@MainActor
@Suite struct RowMenuSectionsTests {

    /// A host that offers everything a row menu can draw without a file on disk.
    private final class Everything: NoOpFileActions {
        var canOpenInApps: Bool { true }
        var canAskClaude: Bool { true }
        var canDuplicate: Bool { true }
        var canArchive: Bool { true }
        var canMakeFolderWithSelection: Bool { true }
        var canShare: Bool { true }
        var canCompareFilePair: Bool { true }
        var canFindDuplicates: Bool { true }
        var canOrganizeFolder: Bool { true }
        var canFavoriteFolder: Bool { true }
        var canOpenInNewTab: Bool { true }
    }

    private static func titles(selecting nodes: [FileNode], row: FileNode, delegate: FileActionDelegate,
                               singleSource: Bool = true) -> [String] {
        let menu = NSHostingMenu(rootView: FileContextMenu(
            row: PaneRow(side: .left, version: 1, node: row, children: nil),
            selection: Set(nodes.map(\.id)),
            tree: PaneTree(side: .left, version: 1, nodes: nodes.isEmpty ? [row] : nodes),
            otherTree: PaneTree(side: .right, version: 1, nodes: []),
            otherSelection: [], isLeft: true, currentPath: "/a",
            delegate: delegate, otherPaneName: "Right", isSingleSource: singleSource,
            onQuickLook: { _ in }, selectionResolver: PaneSelectionResolver()))
        menu.update()
        return menu.items.map { $0.isSeparatorItem ? "" : $0.title }
    }

    private static let file = FileNode(id: "/a/never-on-disk-notes.txt", name: "never-on-disk-notes.txt", isDirectory: false)
    private static let other = FileNode(id: "/a/never-on-disk-other.txt", name: "never-on-disk-other.txt", isDirectory: false)
    private static let folder = FileNode(id: "/a/Taxes", name: "Taxes", isDirectory: true, children: [])

    @Test func oneFileReadsInSections() {
        let titles = Self.titles(selecting: [], row: Self.file, delegate: Everything())
        #expect(titles == [
            "Open", "Open With", "",
            "Quick Look", "Get Info", "Reveal in Finder", "",
            "Claude", "",
            "Rename", "Duplicate", "Compress “never-on-disk-notes.txt”", "New Folder with Selection (1 Item)", "",
            "Cut", "Copy", "Copy Path", "Paste Here", "",
            "Copy to…", "Move to…", "Share…", "",
            "Compare with…", "Find Duplicates of This", "",
            "Move to Trash…",
        ], "the menu reads \(titles)")
    }

    /// CM3: Refresh refreshes the pane, not the row; the pane's background menu keeps it, and
    /// File ▸ Rescan (⌘R) does the same.
    @Test func noRowMenuDrawsRefresh() {
        let cases: [([FileNode], FileNode, Bool)] = [
            ([], Self.file, true), ([], Self.file, false), ([Self.file, Self.other], Self.file, true),
            ([], Self.folder, true), ([], Self.folder, false),
        ]
        for (nodes, row, single) in cases {
            let titles = Self.titles(selecting: nodes, row: row, delegate: Everything(), singleSource: single)
            #expect(titles.contains { $0.hasSuffix("to Trash…") }, "the premise: a real menu — \(titles)")
            #expect(!titles.contains("Refresh"), "the menu reads \(titles)")
        }
    }

    /// Whatever a section leaves out, the separators never stack, lead or trail.
    @Test func separatorsNeverStackLeadOrTrail() {
        let hosts: [FileActionDelegate] = [Everything(), NoOpFileActionDelegate()]
        let cases: [([FileNode], FileNode, Bool)] = [
            ([], Self.file, true), ([], Self.file, false),
            ([Self.file, Self.other], Self.file, true), ([Self.file, Self.other], Self.file, false),
            ([], Self.folder, true), ([], Self.folder, false),
            ([Self.file, Self.folder], Self.file, true),
        ]
        for host in hosts {
            for (nodes, row, single) in cases {
                let titles = Self.titles(selecting: nodes, row: row, delegate: host, singleSource: single)
                #expect(titles.first != "" && titles.last != "", "the menu reads \(titles)")
                #expect(!zip(titles, titles.dropFirst()).contains { $0 == "" && $1 == "" }, "the menu reads \(titles)")
            }
        }
    }

    /// Compare panes: the transfers name the other pane, and Ignore in Comparison joins the
    /// compare section.
    @Test func compareReadsTheSameSectionsWithItsOwnItems() {
        let titles = Self.titles(selecting: [], row: Self.file, delegate: Everything(), singleSource: false)
        let tail = Array(titles.drop { $0 != "Cut" })
        #expect(tail == [
            "Cut", "Copy", "Copy Path", "Paste Here", "",
            "Copy to Right", "Move to Right", "Share…", "",
            "Compare with…", "Find Duplicates of This", "Ignore in Comparison", "",
            "Move to Trash…",
        ], "the menu reads \(titles)")
    }

    /// A folder: the look-at-it section opens with Open in New Tab, and its own blocks follow
    /// Rename's section.
    @Test func aFolderKeepsItsOwnBlocksAfterRename() {
        let titles = Self.titles(selecting: [], row: Self.folder, delegate: Everything())
        let head = Array(titles.prefix { $0 != "Cut" })
        #expect(head == [
            "Open in New Tab", "Quick Look", "Get Info", "Reveal in Finder", "",
            "Claude", "",
            "Rename", "Duplicate", "Compress “Taxes”", "New Folder with Selection (1 Item)", "",
            "Organize This Folder…", "Check This Folder’s Shape", "",
            "Add to Favorites", "",
            "New Folder", "",
            "Open", "",
        ], "the menu reads \(titles)")
    }
}
