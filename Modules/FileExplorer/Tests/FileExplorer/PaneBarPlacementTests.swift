import Testing
import CoreGraphics
@testable import FileExplorer

/// The action bar's top/bottom placement math. Geometry convention: a 600pt viewport with a 64pt
/// measured bar, so a selected row ending past 300 (the middle) puts the bar at the top, and a
/// bottom-docked bar would cover rows ending past 536.
@Suite struct PaneBarPlacementTests {

    private func makePlacement(viewport: CGFloat = 600, coverage: CGFloat = 64) -> PaneBarPlacement {
        let p = PaneBarPlacement()
        p.viewportHeight = viewport
        p.coverage = coverage
        return p
    }

    @Test func testGlobalOffsetDoesNotShiftTheThreshold() {
        // Rows report in window coordinates, so a list 210pt below the window top must not flip
        // 210pt early: the origin is subtracted before the on-screen clamp.
        let p = makePlacement(viewport: 430)
        p.viewportGlobalMinY = 210
        p.rowBottoms = ["/5": 210 + 190]    // visual 190, above the middle (215); global 400 is not
        #expect(p.resolveAtTop(selection: ["/5"]) == false)
        p.rowBottoms = ["/10": 210 + 240]   // visual 240, below the middle
        #expect(p.resolveAtTop(selection: ["/10"]) == true)
    }

    @Test func testExitNeedsClearanceBeyondTheMiddle() {
        // A row reaching into the lower half flips the bar to the top. Then move the row just above
        // the middle, inside the exit hysteresis, so the bar must STAY at the top rather than bounce.
        let p = makePlacement()
        p.rowBottoms = ["/a": 310]
        #expect(p.resolveAtTop(selection: ["/a"]) == true)
        p.rowBottoms = ["/a": 280]
        #expect(p.resolveAtTop(selection: ["/a"]) == true)
        // Well above the middle (300 - 44 = 256 threshold): back to the bottom.
        p.rowBottoms = ["/a": 240]
        #expect(p.resolveAtTop(selection: ["/a"]) == false)
    }

    @Test func testMultiSelectionFollowsTheLowestVisibleRow() {
        // Any selected row in the lower half flips it — the lowest row decides.
        let p = makePlacement()
        p.rowBottoms = ["/a": 100, "/b": 340]
        #expect(p.resolveAtTop(selection: ["/a", "/b"]) == true)
        p.rowBottoms = ["/a": 100, "/b": 240]   // past the exit hysteresis (256)
        #expect(p.resolveAtTop(selection: ["/a", "/b"]) == false)
    }

    @Test func testClearingTheSelectionResetsTheAnchor() {
        // atTop must not leak hysteresis into the NEXT selection: after a clear, a fresh click on
        // a mid-list row resolves bottom from a clean anchor.
        let p = makePlacement()
        p.rowBottoms = ["/a": 560]
        #expect(p.resolveAtTop(selection: ["/a"]) == true)
        #expect(p.resolveAtTop(selection: []) == false)
        p.rowBottoms = ["/b": 280]   // inside the exit hysteresis: only a leaked anchor keeps it up
        #expect(p.resolveAtTop(selection: ["/b"]) == false)
    }

    @Test func testResolveIsIdempotentForUnchangedInputs() {
        // The host calls this on every render; repeated calls with the same geometry and
        // selection must keep returning the same edge (no self-oscillation).
        let p = makePlacement()
        p.rowBottoms = ["/a": 560]
        let first = p.resolveAtTop(selection: ["/a"])
        for _ in 0..<5 {
            #expect(p.resolveAtTop(selection: ["/a"]) == first)
        }
    }

    /// One resolve from a fresh placement: (why, viewport, coverage, row bottoms, selection, at top).
    @Test(arguments: [
        ("no selection", 600, 64, [:], [], false),
        // Not in rowBottoms: nothing on screen to cover.
        ("selected but scrolled out of view", 600, 64, [:], ["/a"], false),
        ("a row ending in the upper half keeps the bar at the bottom", 600, 64, ["/a": 290], ["/a"], false),
        // The bar would not cover it, but it would cover the rows just below, where the next click goes.
        ("a row reaching into the lower half puts the bar at the top", 600, 64, ["/a": 310], ["/a"], true),
        // A short pane: the middle is 100, but a 120pt bar covers everything below 80.
        ("a bar taller than half the pane flips for an upper-half row it would cover", 200, 120,
         ["/a": 90], ["/a"], true),
        // rowBottoms also carries rows laid out past the fold; flipping would cover visible rows.
        ("a selected row past the fold is invisible", 600, 64, ["/a": 900], ["/a"], false),
        ("an off-screen sibling must not drag the bar over the visible row", 600, 64,
         ["/visible": 40, "/offscreen": 3000], ["/visible", "/offscreen"], false),
        // The clamp must not exclude the boundary row it exists to protect.
        ("a row exactly at the viewport's bottom edge is on screen and covered", 600, 64, ["/a": 600], ["/a"], true),
        // Covered end to end at either edge; a negative `coveredFrom` would pin it to the top.
        ("a pane shorter than the bar stays at the resting bottom", 50, 64, ["/a": 10], ["/a"], false),
    ] as [(String, CGFloat, CGFloat, [String: CGFloat], Set<String>, Bool)])
    func aSingleResolve(why: String, viewport: CGFloat, coverage: CGFloat, rowBottoms: [String: CGFloat],
                        selection: Set<String>, atTop: Bool) {
        let p = makePlacement(viewport: viewport, coverage: coverage)
        p.rowBottoms = rowBottoms
        #expect(p.resolveAtTop(selection: selection) == atTop, "\(why)")
    }
}
