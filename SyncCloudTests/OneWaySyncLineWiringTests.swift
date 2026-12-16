@testable import SyncCloud
import Testing

/// VW1, VW5 and VW4, read where they are decided: one-way sync's role lines in Compare alone, and
/// only for the sync's two sides; and Compare's all-clear as one line under taller panes.
@MainActor @Suite struct OneWaySyncLineWiringTests {

    /// Browse, Organize and Edit have no Sync Now, no sheet a click away and no Syncs row; the line
    /// there named a button that wasn't on screen. Both sides go, at his call.
    @Test func theRoleLineShowsInCompareAlone() {
        for workspace in Workspace.allCases {
            #expect(ContentView.showsOneWaySyncRoleLine(in: workspace, paneRoles: [.source, .copy]) == (workspace == .compare),
                    "\(workspace)")
        }
    }

    /// VW5: in Compare, only while the panes show the sync's two sides, either way round. Beside
    /// OneDrive "Changes made here" had no copy on screen; beside Dropbox folders the sync leaves
    /// alone, nor did it.
    @Test func theRoleLinesShowOnlyForTheSyncsTwoSides() {
        let shows = { ContentView.showsOneWaySyncRoleLine(in: .compare, paneRoles: $0) }
        #expect(shows([.source, .copy]))
        #expect(shows([.copy, .source]))
        #expect(!shows([.source, nil]), "beside another location")
        #expect(!shows([nil, .copy]), "beside another location")
        #expect(!shows([.source, .source]), "the iCloud side twice")
        #expect(!shows([nil, nil]))
    }

    /// The pane asks the rule, and draws the line in one place: a second, ungated call would bring
    /// it back to every workspace and every pair. The pill asks the panes' roles too.
    @Test func thePaneDrawsTheLineThroughTheRule() throws {
        let source = try macAppFile("ContentView.swift")
        let tree = try declarationBody(of: "private func treeView(_ pane: PaneContext) -> some View {", in: source)
        #expect(tree.contains("if let role = oneWaySyncRoleLine(isLeft: pane.isLeft) {"),
                "the role line is not drawn through its rule")
        let line = try declarationBody(of: "func oneWaySyncRoleLine(isLeft: Bool) -> OneWaySyncPaneRole? {", in: source)
        #expect(line.contains("Self.showsOneWaySyncRoleLine(in: selectedWorkspace, paneRoles: roles)"))
        #expect(sourceCodeOnly(source).contains("}, paneRoles: oneWaySyncPaneRoles) ? AnyView(OneWaySyncStatusPill("),
                "the pill doesn't ask which sides the panes show")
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
