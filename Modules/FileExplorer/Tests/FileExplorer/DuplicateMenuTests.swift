import AppKit
import SwiftUI
import Sync
import Testing
@testable import FileExplorer

/// The row menu's Duplicate (RD73): after New Folder with Selection, before Paste Here, outside
/// Compare only (SH), and only from a host that can duplicate. Read off the real row menu.
@MainActor
@Suite struct DuplicateMenuTests {

    private final class Host: NoOpFileActions {
        var canDuplicate: Bool { true }
        var canMakeFolderWithSelection: Bool { true }
    }

    private static func titles(selecting nodes: [FileNode], delegate: FileActionDelegate,
                               singleSource: Bool = true) -> [String] {
        let menu = NSHostingMenu(rootView: FileContextMenu(
            row: PaneRow(side: .left, version: 1, node: nodes[0], children: nil),
            selection: Set(nodes.map(\.id)),
            tree: PaneTree(side: .left, version: 1, nodes: nodes),
            otherTree: PaneTree(side: .right, version: 1, nodes: []),
            otherSelection: [], isLeft: true, currentPath: "/a",
            delegate: delegate, otherPaneName: "Right", isSingleSource: singleSource,
            onQuickLook: { _ in }, selectionResolver: PaneSelectionResolver()))
        menu.update()
        return menu.items.map { $0.isSeparatorItem ? "" : $0.title }
    }

    private static let x = FileNode(id: "/a/x.txt", name: "x.txt", isDirectory: false)
    private static let y = FileNode(id: "/a/y.txt", name: "y.txt", isDirectory: false)

    @Test func itSitsBetweenNewFolderWithSelectionAndPasteHere() throws {
        for nodes in [[Self.x], [Self.x, Self.y]] {
            let titles = Self.titles(selecting: nodes, delegate: Host())
            let item = try #require(titles.firstIndex(of: "Duplicate"), "the menu reads \(titles)")
            #expect(titles[item - 1].hasPrefix("New Folder with Selection"), "the menu reads \(titles)")
            #expect(titles[item + 1] == "Paste Here", "the menu reads \(titles)")
        }
    }

    @Test func compareDoesNotOfferIt() {
        let titles = Self.titles(selecting: [Self.x], delegate: Host(), singleSource: false)
        #expect(!titles.contains("Duplicate"), "the menu reads \(titles)")
    }

    @Test func aHostThatCannotDuplicateDrawsNoItem() {
        let titles = Self.titles(selecting: [Self.x], delegate: NoOpFileActionDelegate())
        #expect(!titles.contains("Duplicate"), "the menu reads \(titles)")
    }
}
