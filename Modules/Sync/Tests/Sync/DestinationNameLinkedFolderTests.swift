import Foundation
import Testing
@testable import Sync

/// The name check's relative path and sanitized URL through a folder the root links in from
/// outside (`Documents` → `/home/Documents`): the path is not prefixed by the root, so prefix math
/// would cut it at the wrong place.
@Suite struct DestinationNameLinkedFolderTests {
    let links: PathBoundary.LinkedFolders = ["/cloud": ["Documents": "/home/Documents"]]

    func providers() -> (left: CloudProvider, right: CloudProvider) {
        (CloudProvider(id: "L", displayName: "Left", imageName: "", rootPath: "/left", type: .iCloud),
         CloudProvider(id: "R", displayName: "OneDrive", imageName: "", rootPath: "/cloud", type: .oneDrive))
    }

    @Test func aLinkedDestinationIsCheckedAndSanitizedThroughTheLink() throws {
        let url = URL(fileURLWithPath: "/home/Documents/Taxes/a:b.pdf")
        let found = try #require(FileSyncManager.nameViolationPrompt(forDestination: url, providers: providers(),
                                                                     isMove: false, links: links))
        #expect(found.prompt.itemName == "a:b.pdf")
        #expect(found.sanitizedURL.path.hasPrefix("/home/Documents/Taxes/"), "\(found.sanitizedURL.path)")
        #expect(found.sanitizedURL.lastPathComponent == found.prompt.sanitizedName)
    }

    @Test func aDirectDestinationStillWorks() throws {
        let url = URL(fileURLWithPath: "/cloud/Taxes/a:b.pdf")
        let found = try #require(FileSyncManager.nameViolationPrompt(forDestination: url, providers: providers(),
                                                                     isMove: false, links: links))
        #expect(found.sanitizedURL.path == "/cloud/Taxes/" + found.prompt.sanitizedName)
    }
}
