import Foundation
import Testing
@testable import Sync

/// TB (2026-12-13): issuers the user names hold on every row and at every later read. Every name
/// and number is made up.
@MainActor @Suite struct VaultIssuersTests {

    @Test func aRenameKeepsTheOldNameAndOneOntoASavedNameMergesTheTwo() {
        var issuers = VaultIssuers()
        issuers.rename("Norvo General Insurance Company", to: "NORVO")
        #expect(issuers.canonical("NORVO GENERAL INSURANCE COMPANY") == "NORVO", "case and spaces aside")
        issuers.rename("NORVO-Roofline", to: "Roofline")
        #expect(issuers.list.count == 2)
        // Renamed onto a saved name: one issuer, every name kept.
        issuers.rename("Roofline", to: "NORVO")
        #expect(issuers.list.count == 1)
        #expect(issuers.canonical("Norvo Roofline") == "NORVO")
        #expect(issuers.canonical("Roofline") == "NORVO")
        #expect(issuers.canonical("Fairpoint") == "Fairpoint", "an issuer nobody named keeps its name")
        // Renaming the saved name keeps the one before as another name.
        issuers.rename("NORVO", to: "Norvo")
        #expect(issuers.list.map(\.name) == ["Norvo"])
        #expect(issuers.canonical("Norvo General Insurance Company") == "Norvo")
    }

    @Test func mergeAddSetAndRemoveAreSettingsList() throws {
        var issuers = VaultIssuers()
        issuers.add("Marten")
        issuers.add("marten")
        #expect(issuers.list.count == 1, "a name saved already is not added again")
        issuers.add("Crowsnest Insurance Company")
        let marten = try #require(issuers.issuer(named: "Marten")), crowsnest = try #require(issuers.issuer(named: "Crowsnest Insurance Company"))
        issuers.merge(crowsnest.id, into: marten.id)
        #expect(issuers.list.count == 1)
        #expect(issuers.canonical("Crowsnest Insurance Company") == "Marten")
        issuers.set(marten.id, name: "Marten Insurance", alsoKnownAs: ["Marten", " ", "Marten Insurance", "Crowsnest"])
        #expect(issuers.list[0].alsoKnownAs == ["Marten", "Crowsnest"], "no blank, and not its own name")
        issuers.remove(marten.id)
        #expect(issuers.list.isEmpty)
    }

    @Test func theyAreKeptInThePreferences() throws {
        let defaults = try #require(UserDefaults(suiteName: "VaultIssuersTests-\(UUID().uuidString)"))
        var issuers = VaultIssuers()
        issuers.rename("Wrenfield Home Mortgage Corp", to: "Wrenfield Home")
        issuers.save(to: defaults)
        #expect(VaultIssuers.load(from: defaults) == issuers)
        VaultIssuers().save(to: defaults)
        #expect(defaults.object(forKey: VaultIssuers.key) == nil, "none saved leaves nothing behind")
    }

    @Test func theReaderGivesEachIssuerItsSavedNameAndLooksForSavedNamesOnThePaper() {
        let root = "/Users/anna/Documents/"
        var issuers = VaultIssuers()
        issuers.rename("Crowsnest Insurance Company", to: "Marten")
        issuers.rename("NORVO Documents", to: "NORVO")
        issuers.add("Larkfield Dental")
        // A company line, a folder and a file's name, each given the saved name.
        let declarations = PrintedPage(["CROWSNEST INSURANCE COMPANY", "Policy number: H12345678"])
        #expect(VaultReading.accountIssuer(root + "Home/Insurance/2024/a.pdf", page: declarations, issuers: issuers) == "Marten")
        #expect(VaultReading.accountIssuer(root + "Home/Insurance/2024/a.pdf", page: declarations) == "Crowsnest Insurance Company")
        #expect(VaultReading.accountIssuer(root + "Vehicles/NORVO Documents/Rate Class.pdf", issuers: issuers) == "NORVO")
        // A saved name the paper prints, under a folder of the kind, where nothing else names it.
        let eob = PrintedPage(["P.O. Box 551200", "ANNA LINDQVIST", "Your Larkfield Dental plan paid $120"])
        #expect(VaultReading.accountIssuer(root + "Health/Dental/2024/EOB.pdf", page: eob, issuers: issuers) == "Larkfield Dental")
        #expect(VaultReading.accountIssuer(root + "Health/Dental/2024/EOB.pdf", page: eob) == "Dental")
    }

    @Test func aKindWordOrANameWithNoLettersIsNeverSavedNorLookedFor() {
        var issuers = VaultIssuers()
        issuers.add("Insurance")
        issuers.add("Cars")
        issuers.add("Vehicle")
        issuers.add("---")
        issuers.rename("Crowsnest Insurance Company", to: "Dental")
        #expect(issuers.list.isEmpty)
        issuers.rename("Car", to: "NORVO")
        #expect(issuers.canonical("Car") == "NORVO", "a folder renamed keeps its old name")
        // But a word for a kind of paper is never looked for on one, nor a saved name below the top.
        let page = PrintedPage(["Corvane Mortgage Servicing", "Escrow: your car and home insurers", "NORVO"])
        #expect(issuers.printed(on: page) == nil || issuers.printed(on: page) == "NORVO")
        #expect(issuers.printed(on: PrintedPage(["Your car is insured"])) == nil)
        let deep = PrintedPage(Array(repeating: "Statement line", count: 15) + ["NORVO"])
        #expect(issuers.printed(on: deep) == nil)
        // Settings' edit keeps a name another issuer goes by with that issuer.
        issuers.add("Roofline")
        let roofline = issuers.issuer(named: "Roofline")!
        issuers.set(roofline.id, name: "Car", alsoKnownAs: [])
        #expect(issuers.issuer(named: "Roofline") != nil)
    }

    @Test func aSavedNameOnAPaperComesAfterTheCompanyOnTop() {
        var issuers = VaultIssuers()
        issuers.rename("Crowsnest Insurance Company", to: "Marten")
        // A mortgage statement that names the home insurer in its escrow section is the lender's.
        let statement = PrintedPage(["Corvane Home Loans, Inc.", "Escrow: Crowsnest Insurance Company"])
        #expect(VaultReading.accountIssuer("/Users/anna/Documents/Home/Mortgage/2024/a.pdf", page: statement,
                                           issuers: issuers) == "Corvane Home Loans")
    }

    // MARK: Rename Issuer…

    static let paper = "/Users/anna/Documents/Home/Insurance/2024/a.pdf"

    static func entry(_ issuer: String, _ value: String, title: String? = nil, paper: String = paper,
                      category: VaultCategory = .other) -> VaultEntry {
        VaultEntry(title: title ?? "\(issuer) · Policy number", value: value, addedAt: Date(timeIntervalSince1970: 1_700_000_000),
                   category: category,
                   facts: VaultReadFacts(category: category, form: "Policy number",
                                         details: [VaultDetail("Issued by", .text(issuer))],
                                         sources: [VaultSource(path: paper, role: "Policy", rank: VaultReading.IDRank.letter)]))
    }

    static func row(_ model: VaultModel, _ id: UUID) -> VaultModel.Row? { model.rows.first { $0.id == id } }

    @Test func renameIssuerNamesEveryRowItIssuedAsItIsDrawnAndAtTheNextOpen() async throws {
        let (rig, _, model) = try VaultActivityTests.rig(); defer { rig.cleanUp() }
        let a = Self.entry("Crowsnest Insurance Company", "H12345678"), b = Self.entry("Crowsnest Insurance Company", "H12345679")
        let own = Self.entry("Crowsnest Insurance Company", "H12345670", title: "Home policy")
        let other = Self.entry("Fairpoint", "A99887766")
        try rig.seed([a, b, own, other])
        await model.opened()
        let before = try rig.store.savedOnDisk()
        model.renameIssuer(of: a.id, to: "Marten")
        #expect(Self.row(model, a.id)?.title == "Marten · Policy number")
        #expect(Self.row(model, b.id)?.title == "Marten · Policy number")
        #expect(VaultModel.issuer(of: Self.row(model, b.id)?.facts) == "Marten")
        #expect(Self.row(model, own.id)?.title == "Home policy", "a title the user wrote stays")
        #expect(VaultModel.issuer(of: Self.row(model, own.id)?.facts) == "Marten")
        #expect(Self.row(model, other.id)?.title == "Fairpoint · Policy number")
        #expect(VaultIssuers.load(from: rig.defaults).canonical("Crowsnest Insurance Company") == "Marten")
        // Drawn, not written: the sealed file is as it was, and the next open draws it the same.
        #expect(try rig.store.savedOnDisk() == before)
        model.closed()
        await model.opened()
        #expect(Self.row(model, b.id)?.title == "Marten · Policy number")
    }

    @Test func anIssuerReadOnlyFromItsKindsFolderNamesThatRowsPapers() async throws {
        let (rig, _, model) = try VaultActivityTests.rig(); defer { rig.cleanUp() }
        let other = "/Users/anna/Documents/Home/Insurance/2024/b.pdf"
        let a = Self.entry("Insurance", "H12345678"), b = Self.entry("Insurance", "G55512345", paper: other)
        let same = Self.entry("Insurance", "H12345600")
        try rig.seed([a, b, same])
        await model.opened()
        model.renameIssuer(of: a.id, to: "Marten")
        #expect(Self.row(model, a.id)?.title == "Marten · Policy number")
        #expect(Self.row(model, same.id)?.title == "Marten · Policy number", "another number from the same paper")
        #expect(Self.row(model, b.id)?.title == "Insurance · Policy number", "\"Insurance\" names no one: another paper's stays")
        let saved = VaultIssuers.load(from: rig.defaults)
        #expect(saved.issuer(ofPaper: Self.paper)?.name == "Marten")
        #expect(saved.canonical("Insurance") == "Insurance")
        // A later read of that paper names it so too.
        #expect(VaultReading.accountIssuer(Self.paper, page: PrintedPage(["Evidence of Insurance"]), issuers: saved) == "Marten")
    }

    @Test func renameIssuerIsOfferedOnlyForAnAccount() async throws {
        let (rig, _, model) = try VaultActivityTests.rig(); defer { rig.cleanUp() }
        let passport = Self.entry("Corvane Passport Office", "X1234567", category: .passport)
        try rig.seed([passport])
        await model.opened()
        let row = try #require(Self.row(model, passport.id))
        #expect(VaultModel.issuer(of: row.facts) == "Corvane Passport Office")
        #expect(VaultModel.readIssuer(of: row) == nil)
    }

    @Test func issuersRenamedInSettingsWhileTheVaultWasClosedShowWhenItOpens() async throws {
        let (rig, _, model) = try VaultActivityTests.rig(); defer { rig.cleanUp() }
        let a = Self.entry("Wrenfield Home Mortgage Corp", "0123456789")
        try rig.seed([a])
        var issuers = VaultIssuers()
        issuers.rename("Wrenfield Home Mortgage Corp", to: "Wrenfield Home")
        // Settings with no Vault: straight to the preferences, which the model follows.
        issuers.save(to: rig.defaults)
        #expect(model.issuers == issuers)
        await model.opened()
        #expect(Self.row(model, a.id)?.title == "Wrenfield Home · Policy number")
    }

    @Test func aReadNamesThePaperAsSavedAndAWaitingRowKeepsItsNameThroughARebuild() async throws {
        let (rig, _, model) = try VaultActivityTests.rig(); defer { rig.cleanUp() }
        let root = VaultAccountModelTests.root
        VaultReadFolders.add(root, in: rig.defaults)
        await model.opened()
        let named = root + "/Home/Insurance/2024/a.pdf", plain = root + "/Home/Insurance/2024/b.pdf"
        var issuers = VaultIssuers()
        issuers.name("Marten", issued: [named])
        model.setIssuers(issuers)
        await model.readDocuments(with: VaultAccountModelTests.PlannedDocuments(pages: [
            named: ["Evidence of Insurance", "Policy Number: MT12345678"],
            plain: ["CROWSNEST INSURANCE COMPANY", "Policy Number: SP87654321"],
        ]))
        // The reader was given the issuers: what it stored names the paper so.
        let marten = try #require(model.finds.first { $0.value == "MT12345678" })
        #expect(VaultModel.issuer(of: marten.facts) == "Marten")
        // A waiting row renamed stays renamed when it is rebuilt from its papers.
        let crowsnest = try #require(model.finds.first { $0.value == "SP87654321" })
        model.renameIssuer(of: crowsnest.id, to: "Marten")
        model.people = [Person(id: "anna", displayName: "Anna")]
        #expect(VaultModel.issuer(of: Self.row(model, crowsnest.id)?.facts) == "Marten")
        #expect(Self.row(model, crowsnest.id)?.title.hasPrefix("Marten · ") == true)
        model.closed()
        await model.opened()
        #expect(VaultModel.issuer(of: Self.row(model, crowsnest.id)?.facts) == "Marten")
    }
}
