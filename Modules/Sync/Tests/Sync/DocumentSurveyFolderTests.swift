import Foundation
import Testing
import Events
import EventsTestSupport
@testable import Sync

/// A document survey reads the profile's own folder, whatever it was asked about. What it learns
/// is keyed by paths relative to the folder it walks, and To File reads that memory by the
/// profile's paths, so surveying any other folder (another source, or a subfolder) writes a
/// memory that lines up with nothing, and the next Refresh reads nearly all of it as gone.
///
/// The sibling of `FilingResurveyTests`' "the profile's own folder" cases, on the same fixture.
@Suite @MainActor struct DocumentSurveyFolderTests {

    /// The four documents `FilingResurveyTests.makeTree()` puts in the profile's folder.
    static let own: Set<String> = ["Home/PV&E/2024/jan.pdf", "Home/PV&E/2024/feb.pdf",
                                   "Health/Corvane/eob-1.pdf", "Health/Corvane/eob-2.pdf"]

    /// A folder beside the profile's: one document at a path the profile also has, so a survey of
    /// the wrong tree keys it exactly where a right one would, and one only this folder has.
    static func elsewhere(beside docs: URL) throws -> URL {
        let elsewhere = docs.deletingLastPathComponent().appendingPathComponent("Elsewhere")
        try FilingResurveyTests.write(elsewhere.appendingPathComponent("Health/Corvane/eob-1.pdf"),
                                      FilingResurveyTests.page("Vestra dental claim"))
        try FilingResurveyTests.write(elsewhere.appendingPathComponent("Finance/Hollis/statement.pdf"),
                                      FilingResurveyTests.page("Hollis checking"))
        return elsewhere
    }

    /// Asked about another folder, it plans, reads and records the profile's. Every artifact is
    /// checked, since each can go wrong on its own: the plan, the documents opened, the corpus
    /// keys, and the root the memory and the receipt name.
    @Test func aSurveyAskedAboutAnotherFolderReadsTheProfilesOwn() async throws {
        let (manager, docs, profiles, reads, root) = try FilingResurveyTests.makeTree()
        defer { try? FileManager.default.removeItem(at: root) }
        let elsewhere = try Self.elsewhere(beside: docs)

        let plan = try await manager.planDocumentSurvey(root: elsewhere).get()
        #expect(Set(plan.paths) == Self.own, "planned the documents of the folder it was asked about")
        #expect(plan.root.path == docs.path)
        // What the card matches its receipt against, so the two must be the same value.
        #expect(plan.root == manager.documentSurveyFolder)

        let report = try await manager.runDocumentSurvey(plan: plan).get()

        #expect(!reads.paths.contains { $0.hasPrefix(elsewhere.path + "/") },
                "opened documents from the folder it was asked about: \(reads.paths)")
        #expect(Set(reads.paths) == Set(Self.own.map { docs.appendingPathComponent($0).path }))
        let corpus = try #require(FilingSurveyStore.corpus(id: "t", in: profiles))
        #expect(Set(corpus.documents.keys) == Self.own, "the corpus does not describe the profile's folder")
        let memory = try Data(contentsOf: profiles.appendingPathComponent("t/filing-memory.json"))
        let header = try #require(try JSONSerialization.jsonObject(with: memory) as? [String: Any])
        #expect(header["root"] as? String == docs.path, "the memory names another folder as its root")
        #expect(report.rootPath == docs.path, "the receipt describes another folder")
    }

    /// Real profiles record `~/Documents`, while the fixtures use absolute paths, so a survey that
    /// skipped expanding the tilde would resolve it against the working directory and refuse every
    /// real reading with the test above green. Spelled through `~` back down to the temp folder,
    /// and asked about another folder, so only the expansion makes the plan come out right.
    @Test func aRootRecordedThroughTheTildeIsExpandedAndSurveyed() async throws {
        let (manager, docs, _, reads, root) = try FilingResurveyTests.makeTree()
        defer { try? FileManager.default.removeItem(at: root) }
        let elsewhere = try Self.elsewhere(beside: docs)
        let depth = NSHomeDirectory().split(separator: "/").count
        let spelled = "~/" + String(repeating: "../", count: depth) + docs.path.dropFirst()
        #expect((spelled as NSString).expandingTildeInPath != spelled, "premise: the tilde is what expands")
        manager.filingFolderProfile = FolderProfile(profileId: "t", root: spelled, folders: [:],
                                                    personTokens: [])

        let plan = try await manager.planDocumentSurvey(root: elsewhere).get()
        _ = try await manager.runDocumentSurvey(plan: plan).get()

        #expect(Set(plan.paths) == Self.own)
        #expect(reads.paths.count == Self.own.count
                && reads.paths.allSatisfy { $0.contains("/Documents/") }, "\(reads.paths)")
    }

    /// A profile that doesn't say which folder it describes is not surveyed. No `root` decodes as
    /// `~`, a placeholder, and reading the whole home folder on that guess spends hours on a
    /// memory keyed to the wrong tree. A root that isn't absolute once `~` is expanded is refused
    /// too: it would resolve against the working directory. Refresh refuses both.
    ///
    /// The probe is tiny and the confirmer declines, so a walk of a guessed folder asks here and
    /// stops before opening a document. The refusal is read from the log by the sentence only this
    /// pass writes; Refresh's names the same two failures.
    @Test(arguments: [(#"{"profileId": "t", "folders": []}"#,
                       "does not record which folder it describes"),
                      (#"{"profileId": "t", "root": "Documents", "folders": []}"#,
                       "names “Documents” as its folder")])
    func aProfileThatRecordsNoFolderIsNotSurveyed(profileJSON: String, refusal: String) async throws {
        let (manager, docs, profiles, reads, root) = try FilingResurveyTests.makeTree()
        defer { try? FileManager.default.removeItem(at: root) }
        manager.filingFolderProfile = try JSONDecoder().decode(FolderProfile.self,
                                                               from: Data(profileJSON.utf8))
        manager.wholeTreeProbeBudget = 1
        var asked: LargeWalkPreflight?
        manager.largeWalkConfirmer = { asked = $0; return false }
        let log = LogCapture()

        let result = await manager.planDocumentSurvey(root: docs)

        #expect(asked == nil, "walked \(asked?.rootPath ?? "") on a guess")
        guard case .failure(let reason) = result else {
            Issue.record("planned a survey for a profile that names no folder")
            return
        }
        #expect(reason == .noRecordedFolder)
        #expect(await log.holds(.warning, containing: "Document survey: the filing profile " + refusal))
        #expect(reads.paths.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: profiles.path),
                "wrote something for a profile that names no folder")
    }
}
