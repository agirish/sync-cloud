@testable import SyncCloud
import Testing

/// VW1 and VW4, read where they are decided: one-way sync's role line in Compare alone, and
/// Compare's all-clear as one line under taller panes.
@MainActor @Suite struct OneWaySyncLineWiringTests {

    /// Browse, Organize and Edit have no Sync Now, no sheet a click away and no Syncs row; the line
    /// there named a button that wasn't on screen. Both sides go, at his call.
    @Test func theRoleLineShowsInCompareAlone() {
        for workspace in Workspace.allCases {
            #expect(ContentView.showsOneWaySyncRoleLine(in: workspace) == (workspace == .compare), "\(workspace)")
        }
    }

    /// The pane asks the rule, and draws the line in one place: a second, ungated call would bring
    /// it back to every workspace.
    @Test func thePaneDrawsTheLineThroughTheRule() throws {
        let tree = try declarationBody(of: "private func treeView(_ pane: PaneContext) -> some View {",
                                       in: macAppFile("ContentView.swift"))
        #expect(tree.contains("if Self.showsOneWaySyncRoleLine(in: selectedWorkspace),"),
                "the role line is not gated on the workspace")
        // The view's initializer, not the rule's name, which contains it.
        let calls = sourceCodeOnly(try macAppFile("ContentView.swift")).components(separatedBy: "OneWaySyncRoleLine(role:").count - 1
        #expect(calls == 1, "the role line is drawn \(calls)× in ContentView")
    }

    /// The all-clear is the bottom pane's last branch after a scan: never while a scan shows its
    /// progress, never before the first scan (that is "Compare ↔" and its Scan), and never in place
    /// of a list, a lens or a person gather. Each refusal flips one input from the one acceptance.
    @Test func theAllClearIsTheLastBranchAfterAScan() {
        let clear = ContentView.isCompareAllClear
        #expect(clear(false, false, false, false, true))
        #expect(!clear(false, false, false, false, false), "before any scan")
        #expect(!clear(false, false, false, true, true), "while a scan shows")
        #expect(!clear(false, false, true, false, true), "over the differences list")
        #expect(!clear(true, false, false, false, true), "over a person gather")
        #expect(!clear(false, true, false, false, true), "over a lens")
    }

    /// The panes take the height: the all-clear hugs its line as a collapsed list hugs its bar, and
    /// the old panel's words are gone from the bottom pane.
    @Test func theAllClearHugsItsLineAsACollapsedListDoes() throws {
        #expect(sourceCodeOnly(try macAppFile("ContentView+SplitLayout.swift"))
                    .contains("let collapsed = bottomPaneIsCollapsed || compareAllClear"),
                "the split gives the all-clear a panel's height")
        let pane = try declarationBody(of: "var bottomPaneView: some View {", in: macAppFile("ContentView.swift"))
        #expect(pane.contains("} else if compareAllClear {"))
        #expect(pane.contains("compareAllClearStrip"))
        #expect(!pane.contains("Everything is in sync"))
    }
}
