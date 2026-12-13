import Foundation
import Testing
@testable import Sync

/// A pane whose folder couldn't be listed says why (FR61 U2): `adoptRawTree` unwraps the
/// unreadable-root marker into an empty tree, and before this the pane read "Folder is empty".
@MainActor
@Suite(.serialized) struct PaneFocusProblemTests {

    private static func marker(_ path: String) -> [FileNode] {
        [FileNode(id: path, name: (path as NSString).lastPathComponent, isDirectory: true, children: [],
                  isUnexplored: true)]
    }

    @Test func anUnreadableOrVanishedFolderIsToldApartFromAnEmptyOne() throws {
        let root = try makeCanonicalTempRoot(prefix: "focus-problem")
        defer { try? FileManager.default.removeItem(at: root) }
        let m = FileSyncManager()

        m.adoptRawTree(Self.marker(root.path), isLeft: true, focusPath: root.path)
        #expect(m.rawLeftTree.isEmpty, "the marker is unwrapped, as before")
        #expect(m.leftFocusProblem == .unreadable)
        #expect(m.rightFocusProblem == nil, "only the side adopted")

        let gone = root.appendingPathComponent("Gone").path
        m.adoptRawTree(Self.marker(gone), isLeft: false, focusPath: gone)
        #expect(m.rightFocusProblem == .missing)

        // A listed folder, even an empty one, has no problem.
        m.adoptRawTree([], isLeft: true, focusPath: root.path)
        #expect(m.leftFocusProblem == nil)

        // It travels with the tree on a swap, and goes with it when the tree is dropped.
        m.adoptRawTree(Self.marker(root.path), isLeft: true, focusPath: root.path)
        #expect(m.swapPanes())
        #expect(m.leftFocusProblem == .missing && m.rightFocusProblem == .unreadable)
        m.invalidatePaneTree(isLeft: true)
        #expect(m.leftFocusProblem == nil && m.rightFocusProblem == .unreadable)
    }
}
