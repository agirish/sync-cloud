import AppKit
import SwiftUI
import Sync
import Testing
@testable import FileExplorer

/// The row menu's Compress and Expand (RD74): after Duplicate, in Finder's words, outside Compare
/// (SH), for rows in one folder, greyed for a cloud-only file. Read off the real row menu.
@MainActor
@Suite struct ArchiveMenuTests {

    private final class Host: NoOpFileActions {
        var canDuplicate: Bool { true }
        var canArchive: Bool { true }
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

    private static let x = FileNode(id: "/a/x.txt", name: "x.txt", isDirectory: false)
    private static let y = FileNode(id: "/a/y.txt", name: "y.txt", isDirectory: false)
    private static let zip = FileNode(id: "/a/Taxes.zip", name: "Taxes.zip", isDirectory: false)

    /// A bare verb, as Duplicate is, for one item or several: a file's name ran the menu wide.
    @Test func compressFollowsDuplicateAsABareVerb() throws {
        for nodes in [[Self.x], [Self.x, Self.y]] {
            let titles = Self.titles(Self.menu(selecting: nodes, delegate: Host()))
            let item = try #require(titles.firstIndex(of: "Compress"), "the menu reads \(titles)")
            #expect(!titles.contains { $0.contains("x.txt") }, "no title names the file: \(titles)")
            #expect(titles[item - 1] == "Duplicate", "the menu reads \(titles)")
            #expect(!titles.contains { $0.hasPrefix("Expand") }, "only a .zip is offered Expand: \(titles)")
        }
    }

    @Test func aZipIsOfferedExpandAfterCompress() throws {
        let titles = Self.titles(Self.menu(selecting: [Self.zip], delegate: Host()))
        let item = try #require(titles.firstIndex(of: "Expand"), "the menu reads \(titles)")
        #expect(titles[item - 1] == "Compress", "the menu reads \(titles)")
    }

    @Test func rowsInTwoFoldersAreNotOfferedCompress() {
        let elsewhere = FileNode(id: "/b/z.txt", name: "z.txt", isDirectory: false)
        let titles = Self.titles(Self.menu(selecting: [Self.x, elsewhere], delegate: Host()))
        #expect(!titles.contains { $0.hasPrefix("Compress") }, "the menu reads \(titles)")
    }

    @Test func compareAndAHostWithoutArchivingOfferNeither() {
        for titles in [Self.titles(Self.menu(selecting: [Self.zip], delegate: Host(), singleSource: false)),
                       Self.titles(Self.menu(selecting: [Self.zip], delegate: NoOpFileActionDelegate()))] {
            #expect(!titles.contains { $0.hasPrefix("Compress") || $0.hasPrefix("Expand") }, "the menu reads \(titles)")
        }
    }

    @Test func aCloudOnlyFileGreysBoth() throws {
        let path = "/a/cloud-\(UUID().uuidString).zip"
        let cloud = FileNode(id: path, name: (path as NSString).lastPathComponent, isDirectory: false)
        CloudOnlyBadgeCache.record(path, isCloudOnly: true)
        let items = Self.menu(selecting: [cloud], delegate: Host())
        let compress = try #require(items.first { $0.title.hasPrefix("Compress") }, "the menu reads \(Self.titles(items))")
        let expand = try #require(items.first { $0.title.hasPrefix("Expand") }, "the menu reads \(Self.titles(items))")
        #expect(!compress.isEnabled && !expand.isEnabled)
        #expect(compress.toolTip == ArchiveOffer.downloadFirst)

        let here = Self.menu(selecting: [Self.zip], delegate: Host())
        #expect(here.first { $0.title.hasPrefix("Expand") }?.isEnabled == true, "a file on this Mac is offered as usual")
    }
}
