import Testing
import Foundation
@testable import FileExplorer

/// Every picker the Lens opens hands its New Folder to the filing (`onCommitIntoNewFolder`, which
/// the picker requires), and the filing makes it: undoable, and never left behind, empty, by a
/// refused filing.
@Suite struct LensPickerNewFolderWiringTests {

    @Test func everyLensPickerLetsTheFilingMakeItsNewFolder() throws {
        let view = try SourceText.fileExplorer("LensWorkspaceView.swift")
        let requests = view.components(separatedBy: "PendingDestination(").count - 1
        #expect(requests >= 2, "premise: the Lens opens the picker for a card and for a group")
        #expect(view.components(separatedBy: "onCommitIntoNewFolder:").count - 1 == requests,
                "a Lens picker makes its own new folder again")
        #expect(view.contains("makesFolder: true"), "the group's new folder is not handed to the filing")
        #expect(view.contains("newSegments: [name]"), "the card's new folder is not handed to the filing")
    }
}
