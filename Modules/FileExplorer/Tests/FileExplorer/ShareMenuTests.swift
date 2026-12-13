import AppKit
import SwiftUI
import Sync
import Testing
@testable import FileExplorer

/// The row menu's Share… (RD75): one item, last of the send-it section after Move to…, in Compare
/// too (SH), greyed for a cloud-only file. Read off the real row menu.
@MainActor
@Suite struct ShareMenuTests {

    private final class Host: NoOpFileActions {
        var canShare: Bool { true }
    }

    private static func menu(selecting nodes: [FileNode], delegate: FileActionDelegate,
                             singleSource: Bool = true) -> [NSMenuItem] {
        let menu = NSHostingMenu(rootView: FileContextMenu(
            row: PaneRow(side: .left, version: 1, node: nodes[0], children: nil),
            selection: Set(nodes.map(\.id)),
            tree: PaneTree(side: .left, version: 1, nodes: nodes),
            otherTree: PaneTree(side: .right, version: 1, nodes: []),
            otherSelection: [], isLeft: true, currentPath: "/a",
            delegate: delegate, otherPaneName: "Right", isSingleSource: singleSource,
            onQuickLook: { _ in }, selectionResolver: PaneSelectionResolver()))
        menu.update()
        return menu.items
    }

    private static func titles(_ items: [NSMenuItem]) -> [String] {
        items.map { $0.isSeparatorItem ? "" : $0.title }
    }

    private static let x = FileNode(id: "/a/x.pdf", name: "x.pdf", isDirectory: false)
    private static let folder = FileNode(id: "/a/Taxes", name: "Taxes", isDirectory: true, children: [])

    @Test func itIsLastOfTheSendSectionAfterMoveTo() throws {
        for (nodes, single) in [([Self.x], true), ([Self.x, Self.folder], true), ([Self.x], false)] {
            let titles = Self.titles(Self.menu(selecting: nodes, delegate: Host(), singleSource: single))
            let item = try #require(titles.firstIndex(of: "Share…"), "the menu reads \(titles)")
            try #require(item > 0 && item + 1 < titles.count, "the menu reads \(titles)")
            #expect(titles[item - 1].hasPrefix("Move") && !titles[item - 1].hasSuffix("to Trash…"),
                    "Share… does not follow the Move transfer: \(titles)")
            #expect(titles[item + 1] == "", "Share… does not end its section: \(titles)")
            #expect(titles.last?.hasSuffix("to Trash…") == true, "the menu reads \(titles)")
            #expect(titles.filter { $0 == "Share…" }.count == 1)
        }
    }

    @Test func aHostThatCannotShareDrawsNoItem() {
        let titles = Self.titles(Self.menu(selecting: [Self.x], delegate: NoOpFileActionDelegate()))
        #expect(!titles.contains("Share…"), "the menu reads \(titles)")
    }

    @Test func aCloudOnlyFileGreysIt() throws {
        let path = "/a/cloud-\(UUID().uuidString).pdf"
        CloudOnlyBadgeCache.record(path, isCloudOnly: true)
        let items = Self.menu(selecting: [FileNode(id: path, name: "c.pdf", isDirectory: false)], delegate: Host())
        let share = try #require(items.first { $0.title == "Share…" }, "the menu reads \(Self.titles(items))")
        #expect(!share.isEnabled)
        let here = try #require(Self.menu(selecting: [Self.x], delegate: Host()).first { $0.title == "Share…" })
        #expect(here.isEnabled, "a file on this Mac is offered as usual")
    }

    @Test func eachRowIsHandedOverOnce() {
        let inside = FileNode(id: "/a/Taxes/W-2.pdf", name: "W-2.pdf", isDirectory: false)
        #expect(ShareOffer.urls([Self.folder, inside, Self.x]).map(\.path) == ["/a/Taxes", "/a/x.pdf"])
    }
}
