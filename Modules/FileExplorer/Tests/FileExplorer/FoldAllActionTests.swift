import Testing
@testable import FileExplorer

/// Pins the master disclosure's rules. The control is one button standing in for two menu items,
/// so the interesting cases are the ones the items never face: a partly-folded table, and a table
/// with no sections at all.
@Suite struct FoldAllActionTests {

    // MARK: What a click does

    @Test func aFullyCollapsedTableOffersExpand() {
        #expect(FoldAllAction.next(collapsedOnScreen: 4, sectionCount: 4) == .expand)
    }

    /// Any expanded section offers Collapse, at any ratio: mixed is what you get after collapsing
    /// everything and opening one folder, and a majority-flip would get it backwards.
    @Test func anyExpandedSectionOffersCollapse() {
        for collapsed in 0..<4 {
            #expect(FoldAllAction.next(collapsedOnScreen: collapsed, sectionCount: 4) == .collapse,
                    "\(collapsed) of 4 collapsed should still offer Collapse")
        }
    }

    /// Nothing to expand. Unreachable while `isOffered` gates the control; pinned so a future caller
    /// can't be handed a surprising `.expand`.
    @Test func anUnsectionedTableOffersCollapseRatherThanExpand() {
        #expect(FoldAllAction.next(collapsedOnScreen: 0, sectionCount: 0) == .collapse)
    }

    /// A stale count can arrive one render early; saturating rather than trapping keeps that cosmetic.
    @Test func aCountAboveTheSectionTotalStillResolves() {
        #expect(FoldAllAction.next(collapsedOnScreen: 9, sectionCount: 4) == .expand)
    }

    // MARK: When it is offered at all

    @Test func anUnsectionedTableIsOfferedNoControl() {
        // Empty covers both "Group by folder is off" and "isWorthGrouping declined it".
        #expect(!FoldAllAction.isOffered(sectionCount: 0, compaction: .full))
    }

    @Test func aSectionedTableIsOfferedTheControlAtFullWidth() {
        #expect(FoldAllAction.isOffered(sectionCount: 1, compaction: .full))
    }

    /// It survives every rung down to the one where the filter beside it drops to a bare funnel,
    /// and yields there rather than pairing two anonymous glyphs.
    @Test func itYieldsFromTheRungThatMakesTheFilterAGlyph() {
        for compaction in HeaderCompaction.allCases {
            let offered = FoldAllAction.isOffered(sectionCount: 3, compaction: compaction)
            #expect(offered == (compaction < .glyphFilter),
                    "\(compaction) should \(compaction < .glyphFilter ? "offer" : "withhold") the toggle")
        }
        // Spelled out, so the boundary is pinned by name and not only by the loop's own predicate.
        #expect(FoldAllAction.isOffered(sectionCount: 3, compaction: .shortReverse))
        #expect(!FoldAllAction.isOffered(sectionCount: 3, compaction: .glyphFilter))
        #expect(!FoldAllAction.isOffered(sectionCount: 3, compaction: .shortPrimary))
    }

    // MARK: How it presents

    /// The section triangles and the pane's show/hide control are chevrons; this one must not be.
    @Test func theGlyphsAreNotChevrons() {
        #expect(!FoldAllAction.collapse.systemImage.contains("chevron"))
        #expect(!FoldAllAction.expand.systemImage.contains("chevron"))
        #expect(FoldAllAction.collapse.systemImage != FoldAllAction.expand.systemImage)
    }

    /// The label names the click, not the current state, and names what it folds so it can never
    /// be read as the pane toggle's "Hide the differences list": folders, or the sync's groups when
    /// the list is grouped by what the sync does.
    @Test func theTitleNamesTheActionAndItsSubject() {
        #expect(FoldAllAction.collapse.title == "Collapse all folders")
        #expect(FoldAllAction.expand.title == "Expand all folders")
        #expect(FoldAllAction.collapse.title(groups: false) == FoldAllAction.collapse.title)
        #expect(FoldAllAction.collapse.title(groups: true) == "Collapse all groups")
        #expect(FoldAllAction.expand.title(groups: true) == "Expand all groups")
    }
}
