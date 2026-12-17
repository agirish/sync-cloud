@testable import SyncCloud
import Testing

/// VW1, VW5, VW13, VW14b, VW16 and VW4, read where they are decided: one-way sync's bar in
/// Compare alone, and only for the sync's two sides, with no line in the panes; the selection bar's
/// synced mode; and Compare's all-clear as one line under taller panes.
@MainActor @Suite struct OneWaySyncLineWiringTests {

    /// Browse, Organize and Edit have no Sync Now, no sheet a click away and no Syncs row.
    @Test func theSyncsBarShowsInCompareAlone() {
        for workspace in Workspace.allCases {
            #expect(ContentView.comparesOneWaySyncPair(in: workspace, paneRoles: [.source, .copy]) == (workspace == .compare),
                    "\(workspace)")
        }
    }

    /// VW5: in Compare, only while the panes show the sync's two sides, either way round. Beside
    /// OneDrive there is no copy on screen; beside Dropbox folders the sync leaves alone, nor is
    /// there.
    @Test func theSyncsBarShowsOnlyForTheSyncsTwoSides() {
        let shows = { ContentView.comparesOneWaySyncPair(in: .compare, paneRoles: $0) }
        #expect(shows([.source, .copy]))
        #expect(shows([.copy, .source]))
        #expect(!shows([.source, nil]), "beside another location")
        #expect(!shows([nil, .copy]), "beside another location")
        #expect(!shows([.source, .source]), "the iCloud side twice")
        #expect(!shows([nil, nil]))
    }

    /// VW13: the panes draw no line for the sync; the differences list takes the sync through the
    /// rule, and its pill gives way to the verdict only where the rows compare the two sides. The
    /// status pill still asks which sides the panes show.
    @Test func theListTakesTheSyncThroughTheRuleAndThePanesDrawNoLine() throws {
        let source = sourceCodeOnly(try macAppFile("ContentView.swift"))
        let tree = try declarationBody(of: "private func treeView(_ pane: PaneContext) -> some View {",
                                       in: try macAppFile("ContentView.swift"))
        #expect(!tree.contains("OneWaySync"), "a pane draws a line for the sync again")
        #expect(source.contains("oneWaySync: comparesOneWaySyncPair ? OneWaySyncCompareHookup() : nil,"),
                "the differences list doesn't take the sync through the rule")
        #expect(source.contains("let pairRows = comparesOneWaySyncPairRows"))
        #expect(source.contains("accessory: pairRows ? AnyView(OneWaySyncComparePill(syncManager: syncManager))"))
        #expect(source.contains("}, paneRoles: oneWaySyncPaneRoles) ? AnyView(OneWaySyncStatusPill("),
                "the pill doesn't ask which sides the panes show")
        let pair = try declarationBody(of: "var comparesOneWaySyncPair: Bool {", in: try macAppFile("ContentView.swift"))
        #expect(pair.contains("Self.comparesOneWaySyncPair(in: selectedWorkspace, paneRoles: oneWaySyncPaneRoles)"))
    }

    /// Over the sync's two sides, the all-clear is the sync's bar with nothing to count; every
    /// other pair names its two sides by the panes' sources (VW10b).
    @Test func theAllClearSpeaksForTheSyncOverItsTwoSides() throws {
        let strip = try declarationBody(of: "var compareAllClearStrip: some View {", in: try macAppFile("ContentView.swift"))
        #expect(strip.contains("if comparesOneWaySyncPair {"))
        #expect(strip.contains("OneWaySyncCompareBar(counts: [:], total: 0,"))
        #expect(strip.contains("CompareAllClearBar(syncManager: syncManager,"))
        #expect(strip.contains("leftName: providerDisplayName(leftProviderId),"))
        #expect(strip.contains("rightName: providerDisplayName(rightProviderId),"))
        #expect(!strip.contains("No differences between"), "the old line's words are back")
    }

    /// VW16: the selection bar asks the sync's refusal, the one the operations ask, and says so
    /// in place of the size; a selection past the check's limit keeps the full bar.
    @Test func theSelectionBarAsksTheSyncsRefusal() throws {
        let toolbar = try macAppFile("ContentView+Toolbar.swift")
        let bar = try declarationBody(of: "func paneActionBar(isLeft: Bool, selectionNodes: [FileNode]) -> some View {", in: toolbar)
        #expect(bar.contains("syncedFromICloud: synced,"))
        #expect(bar.contains("selected · synced from iCloud"))
        let synced = try declarationBody(of: "func syncedFromICloud(_ nodes: [FileNode]) -> PaneActionBar.SyncedFromICloud? {", in: toolbar)
        #expect(synced.contains("oneWaySync.refusal(forChanging: nodes.map(\\.id)) != nil"))
        #expect(synced.contains("nodes.count <= Self.syncedSelectionCheckLimit"))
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
