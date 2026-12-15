import Foundation
import Testing
@testable import Sync

/// Refresh: only the documents IDs came from, what it changes and what it never does. Every
/// number is made up.
@MainActor
@Suite struct VaultRefreshTests {
    typealias Rig = VaultModelTests.Rig

    typealias Shelf = VaultShelf

    static let root = "/Users/anna/Documents"
    static let dental = root + "/Health/Dental/ID Cards/card.pdf"
    static let passport = root + "/Immigration/Passport/Anna/scan.pdf"
    static let letter = root + "/Immigration/Letters/cover.pdf"
    static func card(group: String) -> [String] {
        ["Larkfield Dental", "Member Name: ANNA ERIKSSON", "Member ID: XZB123456789", "Group Number: \(group)"]
    }

    /// A Vault that has read a dental card and a passport, and a letter that gives nothing.
    static func rig() async throws -> (rig: Rig, model: VaultModel, shelf: Shelf) {
        let rig = try Rig()
        VaultReadFolders.add(root, in: rig.defaults)
        let shelf = Shelf([dental: card(group: "0012345"), passport: VaultToConfirmTests.passportPage,
                           letter: ["Nothing to see here"]])
        let model = rig.model()
        await model.opened()
        await model.readDocuments(with: shelf)
        shelf.forgetOpened()
        return (rig, model, shelf)
    }

    static func row(_ model: VaultModel, _ value: String) -> VaultModel.Row? { model.rows.first { $0.value == value } }

    /// A shelf that says what the model showed as it opened each document.
    final class Watched: VaultDocumentReading, @unchecked Sendable {
        let shelf: Shelf
        let onOpen: @MainActor @Sendable () -> Void
        init(_ shelf: Shelf, onOpen: @escaping @MainActor @Sendable () -> Void) {
            self.shelf = shelf
            self.onOpen = onOpen
        }
        func files() async -> [URL] { await shelf.files() }
        func pages(in file: URL) async -> [[String]] {
            await onOpen()
            return await shelf.pages(in: file)
        }
        func stamp(of file: URL) -> String? { shelf.stamp(of: file) }
        func modified(of file: URL) -> Date? { nil }
        func exists(_ file: URL) -> Bool { shelf.exists(file) }
    }

    /// VT107 (owner): Refresh opens only the document each ID is read from. Its other copies
    /// are checked, not opened, and one that changed is left for Discover More, which the panel
    /// then offers.
    @Test func refreshOpensOnlyEachIDsOwnDocumentAndLeavesACopyForDiscoverMore() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        VaultReadFolders.add(Self.root, in: rig.defaults)
        let copy = Self.root + "/Health/Dental/Supporting Documents/card.pdf"
        let shelf = Shelf([Self.dental: Self.card(group: "0012345"), copy: Self.card(group: "0012345")])
        let model = rig.model()
        await model.opened()
        await model.readDocuments(with: shelf)
        shelf.forgetOpened()
        let row = try #require(Self.row(model, "XZB123456789"))
        #expect(Set(row.documents.map(\.path)) == [Self.dental, copy], "read from both")
        #expect(model.refreshSources == [Self.dental], "the card's own document is what Refresh opens")
        // The ID's own document changed: it alone is opened, and nothing waits for Discover More.
        shelf.write(Self.dental, Self.card(group: "0055555"))
        await model.readDocuments(with: shelf, scope: .refresh())
        #expect(shelf.opened == [Self.dental])
        #expect(!model.needsDiscover)
        // The copy changed: not opened, but Discover More is offered for it.
        shelf.forgetOpened()
        shelf.write(copy, Self.card(group: "0099999"))
        await model.readDocuments(with: shelf, scope: .refresh())
        #expect(shelf.opened.isEmpty, "a copy is left for Discover More")
        #expect(model.needsDiscover)
        #expect(model.copiesChanged, "the banner says it is for copies")
        #expect(rig.store.readingOnDisk()?.needsDiscover == true, "and that is sealed")
        // Not Now holds: the same change does not ask again at the next Refresh.
        model.dismissDiscover()
        await model.readDocuments(with: shelf, scope: .refresh())
        #expect(!model.needsDiscover, "asked again for a copy it had already asked about")
        // A copy gone is still noticed, and counted apart from the documents Refresh reads.
        shelf.remove(copy)
        await model.readDocuments(with: shelf, scope: .refresh())
        #expect(model.missingDocuments.contains(copy))
        #expect((model.lastReading?.missing ?? 0) == 0, "the footer counts only what Refresh reads")
    }

    /// The copy chosen with Read from This Copy is the one Refresh opens; the document it was
    /// first read from is then the other copy (the 2026-11-25 review).
    @Test func refreshOpensTheCopyChosenToReadFrom() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        VaultReadFolders.add(Self.root, in: rig.defaults)
        let copy = Self.root + "/Immigration/H-1B/Petition/passport.pdf"
        let shelf = Shelf([Self.passport: VaultToConfirmTests.passportPage, copy: VaultToConfirmTests.passportPage])
        let model = rig.model()
        await model.opened()
        await model.readDocuments(with: shelf)
        let row = try #require(model.rows.first { $0.category == .passport })
        try #require(row.sourceChoices == [copy], "a copy it can be read from")
        #expect(model.refreshSources == [Self.passport])
        model.readFrom(row.id, copy: copy)
        #expect(model.refreshSources == [copy], "the chosen copy is the one it is read from")
        shelf.forgetOpened()
        shelf.write(copy, VaultToConfirmTests.passportPage)
        shelf.write(Self.passport, VaultToConfirmTests.passportPage)
        await model.readDocuments(with: shelf, scope: .refresh())
        #expect(shelf.opened == [copy])
        // Saved, it keeps the choice: Refresh still opens the chosen copy alone.
        let find = try #require(model.finds.first { $0.facts.category == .passport })
        let saved = try #require(model.confirm(find.id, as: model.confirmationDraft(find)))
        try #require(model.entries.first { $0.id == saved }?.chosenSource == copy, "saved with the copy chosen")
        #expect(model.refreshSources == [copy])
        shelf.forgetOpened()
        shelf.write(copy, VaultToConfirmTests.passportPage)
        shelf.write(Self.passport, VaultToConfirmTests.passportPage)
        await model.readDocuments(with: shelf, scope: .refresh())
        #expect(shelf.opened == [copy])
    }

    /// A saved ID read from a chosen copy is asked about when that copy now reads another number:
    /// Refresh opens the chosen copy alone, so the question looks there, not at the document it
    /// was first saved from (the final review, 2026-11-26).
    @Test func aChosenCopyThatNowReadsAnotherNumberIsAskedAbout() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        VaultReadFolders.add(Self.root, in: rig.defaults)
        let copy = Self.root + "/Immigration/H-1B/Petition/passport.pdf"
        func page(_ number: String) -> [String] {
            ["PASSPORT"] + VaultReadingTests.zone("P", number: number, born: "740812", expires: "320415")
        }
        let shelf = Shelf([Self.passport: page("X1234567"), copy: page("X1234567")])
        let model = rig.model()
        await model.opened()
        await model.readDocuments(with: shelf)
        let find = try #require(model.finds.first { $0.value == "X1234567" })
        let saved = try #require(model.confirm(find.id, as: model.confirmationDraft(find)))
        let chosen = try #require(model.rows.first { $0.id == saved }?.sourceChoices.first, "a copy it can be read from")
        model.readFrom(saved, copy: chosen)
        let entry = try #require(model.entries.first { $0.id == saved })
        try #require(entry.chosenSource == chosen && entry.savedFrom != chosen, "read from a copy it was not saved from")
        shelf.write(chosen, page("X1234568"))
        shelf.forgetOpened()
        await model.readDocuments(with: shelf, scope: .refresh())
        #expect(shelf.opened == [chosen])
        #expect(model.entries.first { $0.id == saved }?.value == "X1234567", "the saved ID stands")
        let waiting = try #require(model.finds.first { $0.value == "X1234568" })
        #expect(model.rereads[saved] == waiting.id, "the chosen copy's new reading is asked about")
    }

    /// After a Forget nothing is marked read: the next Refresh opens each ID's own document, and
    /// says nothing of copies, which are unread, not changed (the 2026-11-25 review).
    @Test func afterAForgetRefreshSaysNothingOfCopies() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        VaultReadFolders.add(Self.root, in: rig.defaults)
        let copy = Self.root + "/Health/Dental/Supporting Documents/card.pdf"
        let shelf = Shelf([Self.dental: Self.card(group: "0012345"), copy: Self.card(group: "0012345")])
        let model = rig.model()
        await model.opened()
        await model.readDocuments(with: shelf)
        await rig.forgetSetAside()
        await model.readDocuments(with: shelf, scope: .refresh())
        #expect(!model.needsDiscover && !model.copiesChanged)
    }

    /// A one-ID Refresh reads that ID's copies too: once every copy the banner was for is read,
    /// the banner goes.
    @Test func theBannerForCopiesGoesOnceTheyAreRead() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        VaultReadFolders.add(Self.root, in: rig.defaults)
        let copy = Self.root + "/Health/Dental/Supporting Documents/card.pdf"
        let shelf = Shelf([Self.dental: Self.card(group: "0012345"), copy: Self.card(group: "0012345")])
        let model = rig.model()
        await model.opened()
        await model.readDocuments(with: shelf)
        shelf.write(copy, Self.card(group: "0012345"))
        await model.readDocuments(with: shelf, scope: .refresh())
        #expect(model.copiesChanged)
        let row = try #require(Self.row(model, "XZB123456789"))
        await model.readDocuments(with: shelf, scope: .refresh(only: row.id))
        #expect(!model.needsDiscover && !model.copiesChanged)
    }

    /// A copy outside the folders chosen to read never asks for Discover More, which would not
    /// look there (the 2026-11-25 review).
    @Test func aChangedCopyOutsideTheReadFoldersAsksNothing() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        VaultReadFolders.add(Self.root, in: rig.defaults)
        let copy = Self.root + "/Health/Dental/Supporting Documents/card.pdf"
        let shelf = Shelf([Self.dental: Self.card(group: "0012345"), copy: Self.card(group: "0012345")])
        let model = rig.model()
        await model.opened()
        await model.readDocuments(with: shelf)
        // Only the cards' own folder is read now.
        VaultReadFolders.remove(Self.root, in: rig.defaults)
        VaultReadFolders.add(Self.root + "/Health/Dental/ID Cards", in: rig.defaults)
        shelf.write(copy, Self.card(group: "0099999"))
        await model.readDocuments(with: shelf, scope: .refresh())
        #expect(!model.needsDiscover)
    }

    /// A shelf on which one document gives nothing back, as a locked PDF does.
    final class Locked: VaultDocumentReading, @unchecked Sendable {
        let shelf: Shelf
        let path: String
        private let lock = NSLock()
        private var triedIt = false
        var tried: Bool { lock.withLock { triedIt } }
        init(_ shelf: Shelf, path: String) { self.shelf = shelf; self.path = path }
        func files() async -> [URL] { await shelf.files() }
        func pages(in file: URL) async -> [[String]] {
            if file.path == path { lock.withLock { triedIt = true }; return [] }
            return await shelf.pages(in: file)
        }
        func stamp(of file: URL) -> String? { shelf.stamp(of: file) }
        func modified(of file: URL) -> Date? { nil }
        func exists(_ file: URL) -> Bool { shelf.exists(file) }
    }

    /// A copy Discover More cannot read (locked, damaged) is not marked read: Refresh asks about
    /// it once per change all the same, never at every Refresh (the 2026-11-25 review).
    @Test func aChangedCopyDiscoverMoreCannotReadAsksOnce() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        VaultReadFolders.add(Self.root, in: rig.defaults)
        let copy = Self.root + "/Health/Dental/Supporting Documents/card.pdf"
        let shelf = Shelf([Self.dental: Self.card(group: "0012345"), copy: Self.card(group: "0012345")])
        let model = rig.model()
        await model.opened()
        await model.readDocuments(with: shelf)
        shelf.write(copy, Self.card(group: "0066666"))
        await model.readDocuments(with: shelf, scope: .refresh())
        #expect(model.needsDiscover)
        // Locked now: nothing comes back from it.
        let locked = Locked(shelf, path: copy)
        await model.readDocuments(with: locked)
        #expect(locked.tried, "Discover More tried the copy")
        #expect(!model.needsDiscover && !model.copiesChanged, "Discover More ran")
        await model.readDocuments(with: shelf, scope: .refresh())
        #expect(!model.needsDiscover, "the copy it could not read asked again")
        // Changed again: it asks again.
        shelf.write(copy, Self.card(group: "0077777"))
        await model.readDocuments(with: shelf, scope: .refresh())
        #expect(model.needsDiscover)
    }

    /// A Refresh with nothing to open still keeps when it ran: the footer's time outlives the
    /// next lock, not only the panel's session (the 2026-11-23 review).
    @Test func aRefreshWithNothingToOpenKeepsWhenItRan() async throws {
        let (rig, model, shelf) = try await Self.rig(); defer { rig.cleanUp() }
        rig.clock.advance(3_600)
        await model.readDocuments(with: shelf, scope: .refresh())
        #expect(shelf.opened.isEmpty, "nothing had changed, so nothing was opened")
        #expect(rig.store.readingOnDisk()?.lastRefreshed == rig.clock.now)
    }

    /// The panel's "Updating… Stop" line shows while a refresh is what is running. The progress
    /// was rebuilt after each document without saying so, and from the second document on a
    /// refresh looked like Discover More: the line and its Stop went, and the read carried on.
    @Test func aRefreshIsStillARefreshAfterItsFirstDocument() async throws {
        let (rig, model, shelf) = try await Self.rig(); defer { rig.cleanUp() }
        shelf.write(Self.dental, Self.card(group: "0099999"))
        shelf.write(Self.passport, VaultToConfirmTests.passportPage)
        var seen: [VaultModel.ReadingProgress] = []
        let watched = Watched(shelf) { if let reading = model.reading { seen.append(reading) } }
        await model.readDocuments(with: watched, scope: .refresh())
        #expect(seen.map(\.done) == [0, 1] && seen.map(\.total) == [2, 2], "two changed documents, one at a time")
        #expect(seen.allSatisfy { $0.scope.isRefresh }, "a refresh, for as long as it runs")
        #expect(model.reading == nil)
        // Discover More says what it is all the way through too.
        seen = []
        shelf.write(Self.dental, Self.card(group: "0011111"))
        shelf.write(Self.letter, ["Member ID: NEW000111222"])
        await model.readDocuments(with: watched)
        #expect(seen.count >= 2 && seen.allSatisfy { $0.scope == .discover })
    }

    // MARK: What it opens

    @Test func refreshOpensOnlyChangedDocumentsThatGaveAnIDAndWalksNoFolder() async throws {
        let (rig, model, shelf) = try await Self.rig(); defer { rig.cleanUp() }
        #expect(model.refreshSources == [Self.dental, Self.passport], "the letter gave nothing: it is not a source")
        let walksBefore = shelf.walked

        await model.readDocuments(with: shelf, scope: .refresh())
        #expect(shelf.opened.isEmpty, "nothing changed, so nothing is opened")
        #expect(model.reading == nil)

        shelf.write(Self.dental, Self.card(group: "0099999"))
        shelf.write(Self.letter, ["Member ID: NEW000111222"])   // a number in a file that is not a source
        await model.readDocuments(with: shelf, scope: .refresh())
        #expect(shelf.opened == [Self.dental], "only the changed source; never the letter")
        #expect(shelf.walked == walksBefore, "and no folder was walked")
        #expect(Self.row(model, "NEW000111222") == nil, "an ID in another file waits for Discover More")
    }

    @Test func refreshingOneIDReadsItsDocumentsWhetherOrNotTheyChanged() async throws {
        let (rig, model, shelf) = try await Self.rig(); defer { rig.cleanUp() }
        let id = try #require(Self.row(model, "XZB123456789")?.id)
        await model.readDocuments(with: shelf, scope: .refresh(only: id))
        #expect(shelf.opened == [Self.dental])
    }

    // MARK: What it changes

    @Test func aDetailThatReadsDifferentlyIsMarkedWithWhatItWas() async throws {
        let (rig, model, shelf) = try await Self.rig(); defer { rig.cleanUp() }
        let id = try #require(Self.row(model, "XZB123456789")?.id)
        #expect(model.changes.isEmpty)

        shelf.write(Self.dental, Self.card(group: "0099999"))
        await model.readDocuments(with: shelf, scope: .refresh())
        #expect(model.changes[id] == [VaultChange(label: "Group number", was: .number("0012345"), now: .number("0099999"))])
        #expect(model.lastReading?.updated == 1)
        #expect(model.lastReading?.scope == .refresh())
        #expect(model.lastReading?.documents == 2, "two documents IDs came from")
        #expect(model.lastReading?.opened == 1)
        let other = try #require(model.rows.first { $0.value != "XZB123456789" })
        #expect(model.changes[other.id] == nil, "the passport was not touched")
    }

    @Test func whatARefreshChangedIsLetGoWithTheNumbers() async throws {
        let (rig, model, shelf) = try await Self.rig(); defer { rig.cleanUp() }
        shelf.write(Self.dental, Self.card(group: "0099999"))
        await model.readDocuments(with: shelf, scope: .refresh())
        #expect(!model.changes.isEmpty)
        model.systemLocked()
        #expect(model.changes.isEmpty, "a change holds the detail in full")
    }

    @Test func aSavedIDWhoseDocumentNowReadsAsAnotherIsAskedAboutNotChanged() async throws {
        let (rig, model, shelf) = try await Self.rig(); defer { rig.cleanUp() }
        let find = try #require(model.finds.first { $0.value == "XZB123456789" })
        let saved = try #require(model.confirm(find.id, as: VaultModel.Draft(find)))

        var misread = Self.card(group: "0012345")
        misread[2] = "Member ID: XZB123456780"
        shelf.write(Self.dental, misread)
        await model.readDocuments(with: shelf, scope: .refresh())
        #expect(model.entries.first { $0.id == saved }?.value == "XZB123456789", "the saved ID stands")
        let waiting = try #require(model.finds.first { $0.value == "XZB123456780" })
        #expect(model.rereads[saved] == waiting.id, "and the panel is told which reading to ask about")

        model.keepSaved(saved)
        #expect(model.rereads[saved] == nil)
        #expect(!model.finds.contains { $0.value == "XZB123456780" }, "Keep Mine sets the other reading aside")
    }

    /// Stops the read it serves as it opens `stopAt`, as Stop on the banner does.
    final class StopsAt: VaultDocumentReading, @unchecked Sendable {
        let shelf: Shelf
        let stopAt: String
        init(_ shelf: Shelf, stopAt: String) { self.shelf = shelf; self.stopAt = stopAt }
        func files() async -> [URL] { await shelf.files() }
        func pages(in file: URL) async -> [[String]] {
            if file.path == stopAt { withUnsafeCurrentTask { $0?.cancel() } }
            return await shelf.pages(in: file)
        }
        func stamp(of file: URL) -> String? { shelf.stamp(of: file) }
        func modified(of file: URL) -> Date? { shelf.modified(of: file) }
        var followsReadPlan: Bool { shelf.followsReadPlan }
        func exists(_ file: URL) -> Bool { shelf.exists(file) }
    }

    /// Keep Mine or Use the New Reading is asked as a refresh finishes. Stopped after it opened a
    /// saved ID's own document, the refresh leaves that document to be opened again, so the next
    /// one, after a quit, still asks (the review of VT68).
    @Test func aStoppedRefreshStillAsksAboutASavedIDsDocumentNextTime() async throws {
        let (rig, model, shelf) = try await Self.rig(); defer { rig.cleanUp() }
        let find = try #require(model.finds.first { $0.value == "XZB123456789" })
        let saved = try #require(model.confirm(find.id, as: VaultModel.Draft(find)))
        var misread = Self.card(group: "0012345")
        misread[2] = "Member ID: XZB123456780"
        shelf.write(Self.dental, misread)
        shelf.write(Self.passport, VaultToConfirmTests.passportPage)   // changed too, and opened after

        await Task { await model.readDocuments(with: StopsAt(shelf, stopAt: Self.passport), scope: .refresh()) }.value
        #expect(shelf.opened.contains(Self.dental), "the saved ID's document was opened before Stop")
        #expect(model.rereads.isEmpty, "a stopped refresh asks nothing")

        let after = rig.model()
        await after.opened()
        await after.readDocuments(with: shelf, scope: .refresh())
        let waiting = try #require(after.finds.first { $0.value == "XZB123456780" })
        #expect(after.rereads[saved] == waiting.id, "the question was lost with the Stop")
    }

    /// A refresh stopped after it opened a changed document: the next one, which opens it again,
    /// still marks the ID Updated and says what changed (the second review: the new reading,
    /// sealed as it went, left nothing to compare).
    @Test func aStoppedRefreshStillMarksWhatChangedNextTime() async throws {
        let (rig, model, shelf) = try await Self.rig(); defer { rig.cleanUp() }
        let card = try #require(Self.row(model, "XZB123456789")).id
        shelf.write(Self.dental, Self.card(group: "0099999"))
        shelf.write(Self.passport, VaultToConfirmTests.passportPage)   // changed too, and opened after
        await Task { await model.readDocuments(with: StopsAt(shelf, stopAt: Self.passport), scope: .refresh()) }.value
        #expect(shelf.opened.contains(Self.dental), "the card's document was opened before Stop")
        shelf.write(Self.passport, VaultToConfirmTests.passportPage)
        await model.readDocuments(with: shelf, scope: .refresh())
        #expect(model.changes[card]?.isEmpty == false, "the change the stopped refresh read is not shown")
    }

    /// A refresh that finishes marks the saved IDs' own documents read, so the next one, with
    /// nothing changed, opens none of them again.
    @Test func aFinishedRefreshMarksASavedIDsDocumentRead() async throws {
        let (rig, model, shelf) = try await Self.rig(); defer { rig.cleanUp() }
        let find = try #require(model.finds.first { $0.value == "XZB123456789" })
        _ = try #require(model.confirm(find.id, as: VaultModel.Draft(find)))
        shelf.write(Self.dental, Self.card(group: "0099999"))
        await model.readDocuments(with: shelf, scope: .refresh())
        #expect(shelf.opened.contains(Self.dental))
        shelf.forgetOpened()
        await model.readDocuments(with: shelf, scope: .refresh())
        #expect(!shelf.opened.contains(Self.dental), "opened again with nothing changed")
    }

    /// The same past the seal every 25 files: a saved ID's own document opened first, sealed with
    /// the 25th, then Stop. Its read mark waits for the refresh's end, so the next one still asks.
    @Test func aRefreshStoppedAfterItsSealStillAsksNextTime() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        VaultReadFolders.add(Self.root, in: rig.defaults)
        let plans = (10..<40).map { Self.root + "/Health/Plan \($0)/ID Cards/card.pdf" }
        var pages = [Self.dental: Self.card(group: "0012345")]
        for (n, path) in zip(10..<40, plans) {
            pages[path] = ["Larkfield Dental", "Member Name: ANNA ERIKSSON", "Member ID: XZB1000000\(n)"]
        }
        let shelf = Shelf(pages)
        let model = rig.model()
        await model.opened()
        await model.readDocuments(with: shelf)
        let find = try #require(model.finds.first { $0.value == "XZB123456789" })
        let saved = try #require(model.confirm(find.id, as: VaultModel.Draft(find)))
        var misread = Self.card(group: "0012345")
        misread[2] = "Member ID: XZB123456780"
        shelf.write(Self.dental, misread)
        for path in plans { shelf.write(path, pages[path]!) }   // all changed, opened after the card

        await Task { await model.readDocuments(with: StopsAt(shelf, stopAt: plans[27]), scope: .refresh()) }.value
        #expect(shelf.opened.count >= 27, "the refresh stopped before the seal it is about")

        shelf.forgetOpened()
        let after = rig.model()
        await after.opened()
        await after.readDocuments(with: shelf, scope: .refresh())
        let waiting = try #require(after.finds.first { $0.value == "XZB123456780" })
        #expect(after.rereads[saved] == waiting.id, "sealed as read with the 25th, the card was never asked about")
        // Only the saved ID's own document waits: what else the stopped refresh read is kept, the
        // last of it sealed on the way out.
        #expect(!shelf.opened.contains(plans[0]), "read before the seal, and opened again")
        #expect(!shelf.opened.contains(plans[26]), "read after the seal, before Stop, and opened again")
    }

    @Test func useTheNewReadingChangesTheSavedIDAfterItsProof() async throws {
        let (rig, model, shelf) = try await Self.rig(); defer { rig.cleanUp() }
        let find = try #require(model.finds.first { $0.value == "XZB123456789" })
        let saved = try #require(model.confirm(find.id, as: VaultModel.Draft(find)))
        var reread = Self.card(group: "0012345")
        reread[2] = "Member ID: XZB123456780"
        shelf.write(Self.dental, reread)
        await model.readDocuments(with: shelf, scope: .refresh())

        #expect(await model.useReread(saved))
        #expect(model.entries.first { $0.id == saved }?.value == "XZB123456780")
        #expect(model.rereads.isEmpty)
        #expect(!model.finds.contains { $0.value == "XZB123456780" }, "it is saved now, not waiting")
    }

    // MARK: What it never does

    @Test func aDocumentThatMovedIsMarkedAndItsIDKept() async throws {
        let (rig, model, shelf) = try await Self.rig(); defer { rig.cleanUp() }
        shelf.remove(Self.dental)
        await model.readDocuments(with: shelf, scope: .refresh())
        let row = try #require(Self.row(model, "XZB123456789"), "a refresh never lets an ID go for a missing file")
        #expect(row.documentMissing)
        #expect(model.missingDocuments == [Self.dental])
        #expect(model.lastReading?.missing == 1)

        // Put back: the next refresh finds it, and the mark goes.
        shelf.write(Self.dental, Self.card(group: "0012345"))
        await model.readDocuments(with: shelf, scope: .refresh())
        #expect(model.missingDocuments.isEmpty)
        #expect(Self.row(model, "XZB123456789")?.documentMissing == false)
    }

    @Test func discoverMoreFindsAMovedDocumentAgainByItsNumber() async throws {
        let (rig, model, shelf) = try await Self.rig(); defer { rig.cleanUp() }
        let find = try #require(model.finds.first { $0.value == "XZB123456789" })
        _ = try #require(model.confirm(find.id, as: VaultModel.Draft(find)))
        let moved = Self.root + "/Health/Dental/ID Cards/2026 card.pdf"
        shelf.remove(Self.dental)
        shelf.write(moved, Self.card(group: "0012345"))

        await model.readDocuments(with: shelf, scope: .refresh())
        #expect(Self.row(model, "XZB123456789")?.documentMissing == true)

        await model.readDocuments(with: shelf)
        let row = try #require(Self.row(model, "XZB123456789"))
        #expect(!row.documentMissing, "read from where it is now")
        #expect(row.documents.first?.path == moved)
    }

    /// A scan renamed (by Ask Claude's naming, File with Claude, Browse or Finder) and found again
    /// by Discover More: every later Refresh opens it where it is now, rather than looking for the
    /// path it was saved from and saying "1 file not found" with no row marked.
    @Test func refreshAfterDiscoverMoreOpensAMovedDocumentWhereItIsNow() async throws {
        let (rig, model, shelf) = try await Self.rig(); defer { rig.cleanUp() }
        let find = try #require(model.finds.first { $0.value == "XZB123456789" })
        _ = try #require(model.confirm(find.id, as: VaultModel.Draft(find)))
        let moved = Self.root + "/Health/Dental/ID Cards/2026 card.pdf"
        shelf.remove(Self.dental)
        shelf.write(moved, Self.card(group: "0012345"))
        await model.readDocuments(with: shelf)
        #expect(model.refreshSources.contains(moved))
        #expect(!model.refreshSources.contains(Self.dental), "the saved-from path is gone")

        // The moved card changes (a new group, the same ID): Refresh reads it, and nothing is
        // reported missing.
        shelf.write(moved, Self.card(group: "0099999"))
        shelf.forgetOpened()
        await model.readDocuments(with: shelf, scope: .refresh())
        #expect(shelf.opened.contains(moved), "opened where it is now")
        #expect(model.lastReading?.missing == 0)
        #expect(Self.row(model, "XZB123456789")?.documentMissing == false)
    }

    /// The passport's scan deleted, and only a letter that names its number left: Refresh doesn't
    /// take the letter for the passport's own document, and opens nothing in its place.
    @Test func aDocumentThatOnlyNamesTheIDIsNeverReadInPlaceOfAMissingOne() async throws {
        let (rig, model, shelf) = try await Self.rig(); defer { rig.cleanUp() }
        let find = try #require(model.finds.first { $0.facts.category == .passport })
        _ = try #require(model.confirm(find.id, as: VaultModel.Draft(find)))
        shelf.write(Self.letter, ["Petition for Anna", "Passport Number: \(find.value)"])
        shelf.remove(Self.passport)
        await model.readDocuments(with: shelf)
        let row = try #require(Self.row(model, find.value))
        #expect(row.facts?.sources.contains { $0.path == Self.letter } == true, "the letter names it")
        #expect(!model.refreshSources.contains(Self.letter), "\(model.refreshSources)")
        shelf.forgetOpened()
        await model.readDocuments(with: shelf, scope: .refresh())
        #expect(!shelf.opened.contains(Self.letter), "\(shelf.opened)")
    }

    // MARK: After a change of rules

    @Test func afterAChangeOfRulesRefreshReadsEverySourceThenOffersDiscoverOnce() async throws {
        let (rig, model, shelf) = try await Self.rig(); defer { rig.cleanUp() }
        // Seal what was read as an older build would have, and open the Vault again.
        model.systemLocked()
        var state = try #require(rig.store.readingOnDisk())
        state.version = VaultReading.version - 1
        try rig.store.writeReadingOnDisk(state)
        let again = rig.model()
        await again.opened()
        #expect(again.needsReadAgain)
        #expect(again.finds.isEmpty, "what the older rules read is let go")
        #expect(again.refreshSources == [Self.dental, Self.passport], "but where they read it is kept")

        await again.readDocuments(with: shelf, scope: .refresh())
        #expect(Set(shelf.opened) == [Self.dental, Self.passport], "every source, changed or not; never the letter")
        #expect(again.finds.count == 2, "the IDs are back")
        #expect(again.changes.isEmpty, "with nothing to compare against, nothing is called changed")
        #expect(!again.needsReadAgain)
        #expect(again.needsDiscover, "the rest of the folders have not been read with the new rules")

        again.dismissDiscover()
        #expect(!again.needsDiscover)
        again.systemLocked()
        let third = rig.model()
        await third.opened()
        #expect(!third.needsDiscover && !third.needsReadAgain, "Not Now is kept")
    }

    @Test func aFullReadSettlesWhatARefreshLeftToOffer() async throws {
        let (rig, model, shelf) = try await Self.rig(); defer { rig.cleanUp() }
        model.systemLocked()
        var state = try #require(rig.store.readingOnDisk())
        state.version = VaultReading.version - 1
        try rig.store.writeReadingOnDisk(state)
        let again = rig.model()
        await again.opened()
        await again.readDocuments(with: shelf, scope: .refresh())
        #expect(again.needsDiscover)
        await again.readDocuments(with: shelf)
        #expect(!again.needsDiscover)
        #expect(again.lastDiscovered != nil && again.lastRefreshed != nil)
    }

    // MARK: By itself

    @Test func refreshRunsByItselfUnlessTurnedOff() async throws {
        let (rig, model, shelf) = try await Self.rig(); defer { rig.cleanUp() }
        shelf.write(Self.dental, Self.card(group: "0099999"))
        rig.defaults.set(false, forKey: VaultRefresh.automaticKey)
        model.refreshIfWanted(with: shelf)
        #expect(model.readingTask == nil, "off: nothing starts")

        rig.defaults.removeObject(forKey: VaultRefresh.automaticKey)
        model.refreshIfWanted(with: shelf)
        await model.readingTask?.value
        #expect(shelf.opened == [Self.dental])
    }

    // MARK: The pure rule

    @Test func aChangeIsADetailThatReadsDifferentlyOrIsNewNeverOneThatWent() {
        let old = VaultReadFacts(category: .driversLicense, details: [
            VaultDetail("State", .text("California")), VaultDetail("Class", .text("C")),
            VaultDetail("Valid until", .date(VaultReadingTests.day(2027, 3, 14)))])
        let new = VaultReadFacts(category: .driversLicense, details: [
            VaultDetail("State", .text("California")),
            VaultDetail("Valid until", .date(VaultReadingTests.day(2031, 3, 14))),
            VaultDetail("Issued", .date(VaultReadingTests.day(2026, 11, 12)))])
        #expect(VaultRefresh.changes(from: old, to: new) == [
            VaultChange(label: "Valid until", was: .date(VaultReadingTests.day(2027, 3, 14)), now: .date(VaultReadingTests.day(2031, 3, 14))),
            VaultChange(label: "Issued", was: nil, now: .date(VaultReadingTests.day(2026, 11, 12)))])
        #expect(VaultRefresh.changes(from: nil, to: new).isEmpty, "a first read is not a change")
        #expect(VaultRefresh.changes(from: old, to: nil).isEmpty)
        #expect(VaultRefresh.changes(from: old, to: old).isEmpty)
    }
}
