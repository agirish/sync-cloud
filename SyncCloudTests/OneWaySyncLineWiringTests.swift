import Foundation
@testable import SyncCloud
import Sync
import Testing

/// VW1, VW5, VW13, VW14b, VW16 and VW4, read where they are decided: one-way sync's bar in
/// Compare alone, and only for the sync's two sides, with no line in the panes; the selection bar's
/// synced mode; and Compare's all-clear as one line under taller panes.
@MainActor @Suite struct OneWaySyncLineWiringTests {

    /// Browse, Organize and Edit have no Sync Now, no sheet a click away and no Syncs row.
    @Test func theSyncsBarShowsInCompareAlone() {
        for workspace in Workspace.allCases {
            #expect(ContentView.comparesOneWaySyncPair(in: workspace, paneRoles: [.source, .copy], counterparts: true)
                    == (workspace == .compare), "\(workspace)")
        }
    }

    /// VW5: in Compare, only while the panes show the sync's two sides, either way round, at the
    /// same place on both. Beside OneDrive there is no copy on screen; beside Dropbox folders the
    /// sync leaves alone, nor is there; and iCloud's Finance against Dropbox's Taxes is no pair.
    @Test func theSyncsBarShowsOnlyForTheSyncsTwoSides() {
        let shows = { ContentView.comparesOneWaySyncPair(in: .compare, paneRoles: $0, counterparts: true) }
        #expect(shows([.source, .copy]))
        #expect(shows([.copy, .source]))
        #expect(!shows([.source, nil]), "beside another location")
        #expect(!shows([nil, .copy]), "beside another location")
        #expect(!shows([.source, .source]), "the iCloud side twice")
        #expect(!shows([nil, nil]))
        #expect(!ContentView.comparesOneWaySyncPair(in: .compare, paneRoles: [.source, .copy], counterparts: false),
                "two sides, but not the same place on both")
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
        #expect(source.contains(": oneWaySyncStatusPillIsShown ? AnyView(OneWaySyncStatusPill("))
        let shown = try declarationBody(of: "var oneWaySyncStatusPillIsShown: Bool {", in: try macAppFile("ContentView.swift"))
        #expect(shown.contains("}, paneRoles: oneWaySyncPaneRoles)"), "the pill doesn't ask which sides the panes show")
        let pair = try declarationBody(of: "var comparesOneWaySyncPair: Bool {", in: try macAppFile("ContentView.swift"))
        #expect(pair.contains("oneWaySync.showsCounterparts(shownFolder(isLeft: true), shownFolder(isLeft: false))"),
                "two sides at different places count as the pair")
    }

    /// Over the sync's two sides, the all-clear is the sync's bar with nothing to count; every
    /// other pair names its two sides by the panes' sources (VW10b), beside the sync's status pill
    /// when it would show. Both say how old the scan is (`CompareAllClearBar`).
    @Test func theAllClearSpeaksForTheSyncOverItsTwoSides() throws {
        let strip = try declarationBody(of: "var compareAllClearStrip: some View {", in: try macAppFile("ContentView.swift"))
        #expect(strip.contains("let syncPair = comparesOneWaySyncPair"))
        #expect(strip.contains("CompareAllClearBar(syncManager: syncManager,"))
        #expect(strip.contains("leftName: providerDisplayName(leftProviderId),"))
        #expect(strip.contains("rightName: providerDisplayName(rightProviderId),"))
        #expect(strip.contains("syncPair: syncPair,"))
        #expect(strip.contains("accessory: !syncPair && oneWaySyncStatusPillIsShown"),
                "a stopped sync goes unsaid when Compare finds nothing")
        #expect(!strip.contains("No differences between"), "the old line's words are back")
    }

    /// VW16: the selection bar asks the sync's refusal, the one the operations ask, and says so
    /// in place of the size; a selection past the check's limit keeps the full bar.
    @Test func theSelectionBarAsksTheSyncsRefusal() throws {
        let toolbar = try macAppFile("ContentView+Toolbar.swift")
        let bar = try declarationBody(of: "func paneActionBar(isLeft: Bool, selectionNodes: [FileNode]) -> some View {", in: toolbar)
        #expect(bar.contains("syncedFromICloud: synced,"))
        #expect(bar.contains("summaryText: Self.selectionSummary(selectionNodes, synced: synced != nil),"))
        let synced = try declarationBody(of: "func syncedFromICloud(_ nodes: [FileNode]) -> PaneActionBar.SyncedFromICloud? {", in: toolbar)
        #expect(synced.contains("nodes.allSatisfy({ oneWaySync.isSyncedCopy($0.id) })"),
                "a folder that only holds the copies reads as synced from iCloud")
        #expect(synced.contains("nodes.count <= Self.syncedSelectionCheckLimit"))
        #expect(synced.contains("Self.nearestExisting(path)"))
    }

    /// The synced mode says so in place of the size; any other selection keeps its size.
    @Test func theSummarySaysSyncedOnlyForSyncedCopies() {
        let nodes = [FileNode(id: "/x/Will.pdf", name: "Will.pdf", isDirectory: false, fileSize: 2_048)]
        #expect(ContentView.selectionSummary(nodes, synced: true) == "1 selected · synced from iCloud")
        #expect(ContentView.selectionSummary(nodes, synced: false) == SelectionSummary.text(for: nodes))
        #expect(!SelectionSummary.text(for: nodes).contains("synced"), "the guard on the guard")
    }

    /// Show in iCloud on a file gone from iCloud since the last sync opens where it was.
    @Test func showInICloudOpensTheNearestFolderStillThere() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NearestExisting-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Legal"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(ContentView.nearestExisting(root.appendingPathComponent("Legal/Gone.pdf").path).path
                == root.appendingPathComponent("Legal").path)
        #expect(ContentView.nearestExisting(root.appendingPathComponent("Legal").path).path == root.appendingPathComponent("Legal").path)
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
