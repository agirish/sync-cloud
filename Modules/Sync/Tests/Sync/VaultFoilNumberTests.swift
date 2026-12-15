import Foundation
import Testing
@testable import Sync

/// VD9: a US visa's foil number, printed in red on the foil and in no zone, shown once two
/// readings agree. Every number is made up.
@MainActor
@Suite struct VaultFoilNumberTests {
    typealias Rig = VaultModelTests.Rig

    static let control = "20241234560001"
    static let passport = "L8988901"
    static let foilNumber = "K9876543"

    /// A foil as the reader hands it in: the red number's line, then the reader's marker after it.
    static func foil(red: [String] = [foilNumber], control: String = control) -> [String] {
        VaultReadingTests.zone("V", number: passport, born: "740812", expires: "290930", country: "USA")
            + ["Control Number \(control)", "Visa Type/Class H-1B", "Issue Date 02OCT2024", "Passport Number \(passport)"]
            + red.flatMap { [$0, VaultReading.redInkLine($0)] }
    }

    static func foilDetail(_ facts: VaultReadFacts?) -> String? {
        facts?.details.first { $0.label == VaultModel.foilNumberLabel }.flatMap {
            if case .number(let number) = $0.value { return number }
            return nil
        }
    }

    // MARK: Reading one foil

    @Test func aNumberPrintedInRedIsTheFoilsOwnDetailNeverAFind() throws {
        let read = VaultReading.read(pages: [Self.foil()], from: "/Immigration/Visa/H-1B Visa.pdf")
        let find = try #require(read.finds.first)
        #expect(read.finds.count == 1)
        #expect(find.value == Self.control)
        #expect(Self.foilDetail(find.facts) == Self.foilNumber)
        #expect(!read.mentions.contains { $0.value == Self.foilNumber }, "the marker is not a typed paper naming it")
    }

    @Test func noFoilNumberWithoutRedOrWithTwoRedNumbersOrTheZonesOwn() throws {
        func detail(_ page: [String]) -> String? { Self.foilDetail(VaultReading.read(pages: [page], from: "/v.pdf").finds.first?.facts) }
        #expect(detail(Self.foil(red: [])) == nil)
        #expect(detail(Self.foil(red: [Self.foilNumber, "K1111111"])) == nil, "two red numbers: which one is not known")
        #expect(detail(Self.foil(red: [Self.passport])) == nil, "the passport's number is the zone's")
    }

    @Test func twoFoilsOnOnePageGetNoFoilNumber() throws {
        // An old visa beside a new one, read as Vision reads two documents side by side: every
        // field, one number in red, then both zones. Whose the red number is is not known.
        let fields = ["Control Number 20141234560009", "Visa Type/Class F1", "Issue Date 02OCT2014",
                      "Control Number \(Self.control)", "Visa Type/Class H-1B", "Issue Date 02OCT2024",
                      Self.foilNumber, VaultReading.redInkLine(Self.foilNumber)]
        let zones = VaultReadingTests.zone("V", number: "K7654321", born: "740812", expires: "190930", country: "USA")
            + VaultReadingTests.zone("V", number: Self.passport, born: "740812", expires: "290930", country: "USA")
        let read = VaultReading.read(pages: [fields + zones], from: "/Immigration/Passport/Old passport.pdf")
        #expect(!read.finds.isEmpty)
        #expect(read.finds.allSatisfy { Self.foilDetail($0.facts) == nil }, "\(read.finds.map { Self.foilDetail($0.facts) })")
    }

    @Test func foilNumberShapes() {
        #expect(VaultReading.foilNumbers(in: "K9876543") == ["K9876543"])
        #expect(VaultReading.foilNumbers(in: "K 98765 43") == ["K9876543"])
        #expect(VaultReading.foilNumbers(in: "12345678") == ["12345678"])
        #expect(VaultReading.foilNumbers(in: "K98765O3") == ["K9876503"], "a look-alike letter after the first is a digit")
        #expect(VaultReading.foilNumbers(in: "20241234560001").isEmpty, "a Control Number is no foil number")
        #expect(VaultReading.foilNumbers(in: "KK9876543").isEmpty)
        #expect(VaultReading.foilNumbers(in: "No.:L9876543") == ["L9876543"], "a token's own first letter stays as printed")
    }

    @Test func aTypedPaperNamesTheFoilNumber() {
        let ds160 = ["Previous U.S. Travel", "Date the Last Visa Was Issued: 02-OCT-2024", "Visa Number: \(Self.foilNumber)"]
        let read = VaultReading.read(pages: [ds160], from: "/Immigration/Visa/DS-160/Application.pdf")
        #expect(read.mentions.contains { $0.value == Self.foilNumber && $0.source.role == VaultReading.namesFoilNumber })
        // A blank answer: the number on the next line is another field's.
        let blank = VaultReading.read(pages: [["Visa Number:", "Passport Number: \(Self.passport)"]], from: "/GE.pdf")
        #expect(!blank.mentions.contains { $0.source.role == VaultReading.namesFoilNumber })
    }

    // MARK: What the row shows

    static let root = "/Users/anna/Documents"
    static let scanA = root + "/Immigration/Visa/US/H-1B/H-1B Visa.pdf"
    static let scanB = root + "/Immigration/Passport/Anna/Passport with Visa.pdf"
    static let ds160 = root + "/Immigration/Visa/US/H-1B/DS-160/Application.pdf"

    func model(_ pages: [String: [String]]) async throws -> (Rig, VaultModel, VaultShelf) {
        let rig = try Rig()
        VaultReadFolders.add(Self.root, in: rig.defaults)
        let shelf = VaultShelf(pages)
        let model = rig.model()
        await model.opened()
        await model.readDocuments(with: shelf)
        return (rig, model, shelf)
    }

    func visa(_ model: VaultModel) throws -> VaultModel.Row { try #require(model.rows.first { $0.value == Self.control }) }

    @Test func oneScanAloneShowsNoFoilNumber() async throws {
        let (rig, model, _) = try await model([Self.scanA: Self.foil()]); defer { rig.cleanUp() }
        #expect(Self.foilDetail(try visa(model).facts) == nil)
    }

    @Test func twoScansThatAgreeShowIt() async throws {
        let (rig, model, _) = try await model([Self.scanA: Self.foil(), Self.scanB: Self.foil()]); defer { rig.cleanUp() }
        let row = try visa(model)
        #expect(Self.foilDetail(row.facts) == Self.foilNumber)
        let labels = row.facts?.details.map(\.label) ?? []
        #expect(labels.firstIndex(of: VaultModel.foilNumberLabel) == labels.firstIndex(of: "In passport").map { $0 + 1 })
    }

    @Test func oneScanAndATypedPaperShowIt() async throws {
        let (rig, model, _) = try await model([Self.scanA: Self.foil(), Self.ds160: ["Visa Number: \(Self.foilNumber)"]])
        defer { rig.cleanUp() }
        #expect(Self.foilDetail(try visa(model).facts) == Self.foilNumber)
    }

    @Test func aTypedPaperNamingAnotherNumberConfirmsNothing() async throws {
        let (rig, model, _) = try await model([Self.scanA: Self.foil(), Self.ds160: ["Visa Number: K1111111"]])
        defer { rig.cleanUp() }
        #expect(Self.foilDetail(try visa(model).facts) == nil)
    }

    @Test func twoScansThatDisagreeShowNone() async throws {
        let (rig, model, _) = try await model([Self.scanA: Self.foil(), Self.scanB: Self.foil(red: ["K9876548"])])
        defer { rig.cleanUp() }
        #expect(Self.foilDetail(try visa(model).facts) == nil)
    }

    @Test func savedItKeepsTheRuleAndAFieldTypedByHand() async throws {
        let (rig, model, shelf) = try await model([Self.scanA: Self.foil(), Self.scanB: Self.foil()]); defer { rig.cleanUp() }
        let find = try #require(model.finds.first { $0.value == Self.control })
        let id = try #require(model.confirm(find.id, as: VaultModel.Draft(find)))
        #expect(Self.foilDetail(try visa(model).facts) == Self.foilNumber)
        // One scan goes: one reading is left, and the line goes with the agreement.
        shelf.remove(Self.scanB)
        await model.readDocuments(with: shelf)
        #expect(Self.foilDetail(try visa(model).facts) == nil)
        // Typed by hand, it is the user's and always shows.
        #expect(await model.addField(id, label: VaultModel.foilNumberLabel, value: "K2222222"))
        #expect(Self.foilDetail(try visa(model).facts) == "K2222222")
    }

    @Test func aFoilNumberTypedByHandIsTheOneShown() async throws {
        let (rig, model, _) = try await model([Self.scanA: Self.foil(), Self.scanB: Self.foil()]); defer { rig.cleanUp() }
        let find = try #require(model.finds.first { $0.value == Self.control })
        let id = try #require(model.confirm(find.id, as: VaultModel.Draft(find)))
        #expect(await model.addField(id, label: VaultModel.foilNumberLabel, value: "K2222222"))
        let labels = try visa(model).facts?.details.map(\.label) ?? []
        #expect(labels.filter { $0 == VaultModel.foilNumberLabel }.count == 1, "\(labels)")
        #expect(Self.foilDetail(try visa(model).facts) == "K2222222")
    }

    // MARK: Which files are two readings

    typealias Shelf = VaultMovedDocumentTests.Shelf

    func model(on shelf: Shelf) async throws -> (Rig, VaultModel) {
        let rig = try Rig()
        VaultReadFolders.add(Self.root, in: rig.defaults)
        let model = rig.model()
        await model.opened()
        await model.readDocuments(with: shelf)
        return (rig, model)
    }

    @Test func twoFilesOfOneSizeAreOneScanSavedTwice() async throws {
        let shelf = Shelf([:])
        shelf.put(Self.scanA, Self.foil(), stamp: "52000:1")
        shelf.put(Self.scanB, Self.foil(), stamp: "52000:2")
        let (rig, model) = try await model(on: shelf); defer { rig.cleanUp() }
        #expect(Self.foilDetail(try visa(model).facts) == nil, "the same bytes read the same, misread or not")
        // Rescanned, it is another reading.
        shelf.put(Self.scanB, Self.foil(), stamp: "61000:3")
        await model.readDocuments(with: shelf)
        #expect(Self.foilDetail(try visa(model).facts) == Self.foilNumber)
    }

    @Test func aScanRefiledWhereItIsNotReadStillCounts() async throws {
        let shelf = Shelf([Self.scanA: Self.foil(), Self.scanB: Self.foil()])
        let (rig, model) = try await model(on: shelf); defer { rig.cleanUp() }
        let find = try #require(model.finds.first { $0.value == Self.control })
        _ = try #require(model.confirm(find.id, as: VaultModel.Draft(find)))
        #expect(Self.foilDetail(try visa(model).facts) == Self.foilNumber)
        let new = Self.root + "/Travel/Scans/Scan 2.pdf"
        shelf.move(Self.scanB, to: new)
        await model.readDocuments(with: shelf)
        #expect(!shelf.opens.contains(new), "a file not named as an ID is not opened there")
        let entry = try #require(model.entries.first { $0.value == Self.control })
        #expect(entry.facts?.sources.contains { $0.path == new } == true, "followed")
        #expect(Self.foilDetail(try visa(model).facts) == Self.foilNumber, "what it read moves with it")
    }
}
