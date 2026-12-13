import AppKit
import SwiftUI
import Sync
import Testing
@testable import FileExplorer

/// The row menu's clipboard section reads Cut, Copy, Copy Path, then Paste Here, and the transfers
/// follow in a section of their own. Paste Here ends its section because it is the one item that
/// acts on the clicked folder rather than the selection. Read off the real row menu through
/// `NSHostingMenu`, where a divider is an untitled separator item.
@MainActor
@Suite struct RowTransferSectionTests {

    /// The titles from Cut through the second separator after it, separators included as "".
    private static func section(selecting nodes: [FileNode], row: FileNode,
                                isSingleSource: Bool) throws -> [String] {
        let menu = NSHostingMenu(rootView: FileContextMenu(
            row: PaneRow(side: .left, version: 1, node: row, children: nil),
            selection: Set(nodes.map(\.id)),
            tree: PaneTree(side: .left, version: 1, nodes: nodes),
            otherTree: PaneTree(side: .right, version: 1, nodes: []),
            otherSelection: [], isLeft: true, currentPath: "/a",
            delegate: NoOpFileActionDelegate(), otherPaneName: "Right", isSingleSource: isSingleSource,
            onQuickLook: { _ in }, selectionResolver: PaneSelectionResolver()))
        menu.update()
        let titles = menu.items.map { $0.isSeparatorItem ? "" : $0.title }
        let cut = try #require(titles.firstIndex { $0.hasPrefix("Cut") }, "the menu reads \(titles)")
        // First on the menu, or after a separator: Cut opens its section.
        try #require(cut == 0 || titles[cut - 1] == "", "Cut does not open a section: \(titles)")
        let first = try #require(titles[cut...].firstIndex(of: ""), "the menu reads \(titles)")
        let second = try #require(titles[(first + 1)...].firstIndex(of: ""), "the menu reads \(titles)")
        return Array(titles[cut...second])
    }

    private static let file = FileNode(id: "/a/never-on-disk-report.txt",
                                       name: "never-on-disk-report.txt", isDirectory: false)

    /// One pane: the transfers open a folder picker. Two panes: they send to the other pane, in
    /// the same slot.
    @Test(arguments: [
        (true, ["Cut", "Copy", "Copy Path", "Paste Here", "", "Copy to…", "Move to…", ""]),
        (false, ["Cut", "Copy", "Copy Path", "Paste Here", "", "Copy to Right", "Move to Right", ""]),
    ])
    func theSectionsReadClipboardThenTransfers(isSingleSource: Bool, expected: [String]) throws {
        let section = try Self.section(selecting: [], row: Self.file, isSingleSource: isSingleSource)
        #expect(section == expected)
    }

    /// A batch keeps the order with counted titles, and has no Copy Path.
    @Test func aBatchKeepsTheOrder() throws {
        let a = FileNode(id: "/a/x.txt", name: "x.txt", isDirectory: false)
        let b = FileNode(id: "/a/y.txt", name: "y.txt", isDirectory: false)
        let section = try Self.section(selecting: [a, b], row: a, isSingleSource: true)
        #expect(section == ["Cut 2 Items", "Copy 2 Items", "Paste Here", "", "Copy 2 Items to…", "Move 2 Items to…", ""])
    }
}
