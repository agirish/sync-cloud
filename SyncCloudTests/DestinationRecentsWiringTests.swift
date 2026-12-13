@testable import SyncCloud
import Testing
import Foundation

/// The destination picker's recents hold folders something was moved or copied into (FR61 U14).
/// `ContentView` records a recent only from the `landed` callback a commit is handed, which the
/// transfer calls once something arrived; recording at the click put a folder in recents when the
/// move was refused, its confirmation declined, or nothing landed. Source-scanned because
/// `ContentView` is a `View` with `@State` and can't be built here; `FileActionHandler`'s side
/// (`onLanded` only after a landed transfer) has its own Dashboard test.
@Suite struct DestinationRecentsWiringTests {

    @Test func aRecentIsRecordedOnlyOnceTheTransferLanded() throws {
        let lines = sourceCodeOnly(try macAppFile("ContentView.swift")).components(separatedBy: "\n")
        let sites = lines.indices.filter { lines[$0].contains("DestinationRecents.record(") }
        #expect(sites.count == 3, "premise: the picker's commit, its Other… and its new folder each record")
        for site in sites {
            let opener = lines[site - 1].trimmingCharacters(in: .whitespaces)
            #expect((opener.hasPrefix("pending.onCommit(") || opener.hasPrefix("pending.onCommitIntoNewFolder(")) && opener.hasSuffix(") {"),
                    "line \(site + 1) records a recent outside the commit's landed callback: \(opener)")
        }
    }
}

/// Open and Open With ▸ that the system refused say so in the banner (FR61 U8): `FileOpener` hands
/// the sentence to `onFailure`, and a delegate that drops it is the old silence again.
@Suite struct OpenFailureWiringTests {

    @Test func everyOpenHandsItsFailureToTheBanner() throws {
        let code = try macAppCode("PaneActionDelegate.swift")
        #expect(code.contains("openInEditor: onOpenInEditor, onFailure: showOpenFailure"), "Open drops its failure")
        #expect(code.contains("chooseApplication(for: nodes.map(\\.id), onFailure: showOpenFailure)"),
                "Open With ▸ Other… drops its failure")
        #expect(code.contains("syncManager.banner = .warning(message, log: .info)"),
                "the failure never reaches the banner")
    }
}
