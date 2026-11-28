import Foundation
import Testing
@testable import Sync

@Suite struct FilingEngineTests {

    // Mid-2024 so the year is 2024 in every timezone.
    private let y2024 = Date(timeIntervalSince1970: 1_720_000_000)

    // MARK: Flagship — Toyota insurance into an existing Vehicles folder

    @Test func toyotaInsuranceProposesNewSubPathUnderVehicles() throws {
        let taxonomy = [dir("/root/Documents", [dir("/root/Documents/Vehicles", [])])]
        let loose = [file("/root/Downloads/Toyota — Auto Policy 2024.pdf", modified: y2024)]

        let suggestions = FilingEngine.suggest(looseFiles: loose, taxonomy: taxonomy, providerRoot: "/root")
        #expect(suggestions.count == 1)
        let best = try #require(suggestions[0].best)
        #expect(best.path == "/root/Documents/Vehicles/Toyota/Insurance")
        #expect(best.newSegments == ["Toyota", "Insurance"])   // created only on apply
        #expect(best.isNew)
        #expect(best.confidence == .medium)
    }

    // MARK: Taxonomy match into an existing folder wins (high confidence, no new folders)

    @Test func matchesAnExistingFolderByName() throws {
        let taxonomy = [dir("/root/Documents", [dir("/root/Documents/Vehicles",
                          [dir("/root/Documents/Vehicles/Toyota", [])])])]
        let loose = [file("/root/Downloads/toyota vehicles registration card.pdf", modified: y2024)]

        let best = try #require(FilingEngine.suggest(looseFiles: loose, taxonomy: taxonomy, providerRoot: "/root").first?.best)
        #expect(best.path == "/root/Documents/Vehicles/Toyota")
        #expect(best.newSegments.isEmpty)
        #expect(best.confidence == .high)   // two of the folder's words; one alone is Medium
    }

    // MARK: A package is a document, not a home (FR3)

    /// `Budget 2025.numbers` and its `Data/` folder both carry "budget" — the package by name, the
    /// folder through its ancestor. Neither may be offered as the PDF's home: a file filed into a
    /// package vanishes from Finder. The plain `Budget` folder beside them still is.
    @Test func aPackageIsNeverAHome() throws {
        let numbers = FileNode(id: "/root/Finance/Budget 2025.numbers", name: "Budget 2025.numbers",
                               isDirectory: true,
                               children: [dir("/root/Finance/Budget 2025.numbers/Data", [])],
                               kind: "com.apple.iwork.numbers.numbers")
        let taxonomy = [dir("/root/Finance", [numbers, dir("/root/Finance/Budget", [])])]
        let loose = [file("/root/Downloads/Budget 2025.pdf", modified: y2024)]

        let suggestions = FilingEngine.suggest(looseFiles: loose, taxonomy: taxonomy, providerRoot: "/root")
        let paths = suggestions.flatMap(\.candidates).map(\.path)
        #expect(!paths.contains { $0.contains(".numbers") }, "offered a document as a folder: \(paths)")
        #expect(paths.contains("/root/Finance/Budget"), "the premise: a budget folder is still found")
        #expect(!FilingEngine.relativeFolderPaths(of: taxonomy).contains { $0.contains(".numbers") },
                "a classifier is never offered a package either")
    }

    /// The backstop every route ends at: a destination that is, or is inside, a package on disk.
    @Test func enclosingPackageFindsTheDocumentAroundAPath() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("fr3-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let data = base.appendingPathComponent("Budget 2025.numbers/Data")
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: base.appendingPathComponent("Plain"), withIntermediateDirectories: true)

        #expect(FileSyncManager.enclosingPackage(of: data.appendingPathComponent("New"))?.lastPathComponent
                == "Budget 2025.numbers", "a folder still to be created inside a package")
        #expect(FileSyncManager.enclosingPackage(of: base.appendingPathComponent("Budget 2025.numbers"))?
                .lastPathComponent == "Budget 2025.numbers")
        #expect(FileSyncManager.enclosingPackage(of: base.appendingPathComponent("Plain/Sub")) == nil)
    }

    // MARK: A bare year must not stand up a batch-eligible taxonomy home

    @Test func bareYearMatchIsNotBatchEligible() throws {
        // Two same-year folders and a file whose only overlap is the year: filing on it would move
        // the file into whichever folder sorts first (Archive < Projects).
        let taxonomy = [dir("/root/Archive", [dir("/root/Archive/2024", [])]),
                        dir("/root/Projects", [dir("/root/Projects/2024", [])])]
        let loose = [file("/root/Downloads/2024-overview.pdf", modified: y2024)]

        let suggestion = try #require(FilingEngine.suggest(looseFiles: loose, taxonomy: taxonomy, providerRoot: "/root").first)
        #expect(!suggestion.isBatchEligible)
        #expect(!suggestion.candidates.contains { $0.path.hasSuffix("/2024") })
    }

    // MARK: A year in the name that the folder contradicts is not a sure home

    /// Shared words can outvote the year: `Experian … Jul 2023` led High into
    /// `Credit Reports/2021/Experian`. The folder stays on offer at Medium, out of the blind batch.
    /// The controls keep the rule narrow: the same year, no year in the name, a year inside a
    /// span folder and a folder under no year are all still High.
    @Test(arguments: [
        ("Credit Reports/2021/Experian", "Experian Credit Report - Jul 2023.pdf", FilingConfidence.medium),
        ("Credit Reports/2021/Experian", "Experian Credit Report - Jul 2021.pdf", .high),
        ("Credit Reports/2021/Experian", "Experian Credit Report.pdf", .high),
        ("Credit Reports/Experian", "Experian Credit Report - Jul 2023.pdf", .high),
        // A span covers the years between its ends, and a name with two years needs only one in it.
        ("Credit Reports/2024-2026/Experian", "Experian Credit Report - Jul 2025.pdf", .high),
        ("Credit Reports/2024-2026/Experian", "Experian Credit Report - Jul 2023.pdf", .medium),
        ("Credit Reports/2021/Experian", "Experian Credit Report - Dec 2020 to Jan 2021.pdf", .high),
        // The year may sit on the folder itself or anywhere above it.
        ("Credit Reports/Experian 2021", "Experian Credit Report - Jul 2023.pdf", .medium),
        ("2021/Credit Reports/Experian", "Experian Credit Report - Jul 2023.pdf", .medium),
    ])
    func aYearTheFolderContradictsIsNotASureHome(folder: String, name: String,
                                                 expected: FilingConfidence) throws {
        var path = "/root"
        var nodes: [String] = []
        for part in folder.split(separator: "/") { path += "/" + part; nodes.append(path) }
        // The leaf, wrapped in each folder above it.
        let taxonomy = [nodes.reversed().dropFirst().reduce(dir(nodes[nodes.count - 1], [])) { child, parent in
            dir(parent, [child])
        }]
        let loose = [file("/root/Downloads/" + name, modified: y2024)]

        let suggestion = try #require(FilingEngine.suggest(looseFiles: loose, taxonomy: taxonomy,
                                                           providerRoot: "/root").first)
        let home = try #require(suggestion.candidates.first { $0.path == "/root/" + folder },
                                "the folder must still be offered")
        #expect(home.confidence == expected)
        if expected == .medium { #expect(!suggestion.isBatchEligible) }
    }

    // MARK: Universal rules

    @Test func photoIsFiledByYearUnderExistingPhotos() throws {
        let taxonomy = [dir("/root/Photos", [dir("/root/Photos/2023", [])])]   // files by year
        let loose = [file("/root/Downloads/IMG_2831.HEIC", modified: y2024)]
        let best = try #require(FilingEngine.suggest(looseFiles: loose, taxonomy: taxonomy, providerRoot: "/root").first?.best)
        #expect(best.path == "/root/Photos/2024")
        #expect(best.newSegments == ["2024"])
        #expect(best.confidence == .high)
    }

    @Test func photoWithoutAPhotosFolderProposesOneAtRoot() throws {
        let loose = [file("/root/Downloads/IMG_9.HEIC", modified: y2024)]
        let best = try #require(FilingEngine.suggest(looseFiles: loose, taxonomy: [], providerRoot: "/root").first?.best)
        #expect(best.path == "/root/Photos/2024")
        #expect(best.newSegments == ["Photos", "2024"])   // both proposed
        #expect(best.confidence == .medium)
    }

    @Test func cameraSequenceYearIsAShotCounterNotAFilingYear() throws {
        // IMG_2023.jpg is shot #2023, not a 2023 photo: read as the filename year it would file
        // whole camera rolls into Photos/2023, batch eligible. DSC_1995 too ("dsc" is not a
        // stopword, so the token guard alone can't catch it). "Wedding 2023" still wins.
        let taxonomy = [dir("/root/Photos", [])]
        let loose = [
            file("/root/Downloads/IMG_2023.jpg", modified: y2024),
            file("/root/Downloads/DSC_1995.jpg", modified: y2024),
            file("/root/Downloads/Wedding 2023.jpg", modified: y2024),
        ]
        let suggestions = FilingEngine.suggest(looseFiles: loose, taxonomy: taxonomy, providerRoot: "/root")
        #expect(suggestions[0].best?.path == "/root/Photos/2024")   // IMG_2023 → mtime year
        #expect(suggestions[1].best?.path == "/root/Photos/2024")   // DSC_1995 → mtime year
        #expect(suggestions[2].best?.path == "/root/Photos/2023")   // Wedding 2023 → filename year
    }

    @Test func cameraSequenceStemDetectionMatchesDeviceNamesOnly() {
        #expect(FilingEngine.isCameraSequenceStem("IMG_2023"))
        #expect(FilingEngine.isCameraSequenceStem("img 2023"))
        #expect(FilingEngine.isCameraSequenceStem("DSC-1995"))
        #expect(FilingEngine.isCameraSequenceStem("DSCN0042"))
        #expect(FilingEngine.isCameraSequenceStem("DSCF123456"))
        #expect(FilingEngine.isCameraSequenceStem("DCIM0424"))
        #expect(FilingEngine.isCameraSequenceStem("PXL_0421"))
        #expect(FilingEngine.isCameraSequenceStem("MVIMG_2020"))
        #expect(FilingEngine.isCameraSequenceStem("GOPR0042"))
        // GoPro shapes as written: GOPR + 4 digits, or GP/GH/GX/GS + 2-digit chapter + 4 digits.
        #expect(FilingEngine.isCameraSequenceStem("GOPR0001"))
        #expect(FilingEngine.isCameraSequenceStem("GP010001"))
        #expect(FilingEngine.isCameraSequenceStem("GH010001"))
        #expect(FilingEngine.isCameraSequenceStem("GX010023"))
        #expect(FilingEngine.isCameraSequenceStem("GS010001"))
        #expect(!FilingEngine.isCameraSequenceStem("Wedding 2023"))
        #expect(!FilingEngine.isCameraSequenceStem("2023"))            // bare year, no device prefix
        #expect(!FilingEngine.isCameraSequenceStem("IMG_12"))          // counter too short
        #expect(!FilingEngine.isCameraSequenceStem("IMG_1234567"))     // counter too long
        #expect(!FilingEngine.isCameraSequenceStem("IMG_2023 edit"))   // trailing words = a real name
        #expect(!FilingEngine.isCameraSequenceStem("screenshot 2023"))
        // Hand-named files are never camera sequences: a loose `gopr\w*` backtracks through
        // "o_hawaii"/"o_Backup" and eats the real year, breaking year filing and automation rules.
        #expect(!FilingEngine.isCameraSequenceStem("gopro_hawaii_2023"))
        #expect(!FilingEngine.isCameraSequenceStem("GoPro_Backup_2023"))
        #expect(!FilingEngine.isCameraSequenceStem("gopro_2023"))      // gopro-the-word + year is a real name
        #expect(!FilingEngine.isCameraSequenceStem("GX01002"))         // chaptered counter is exactly 6 digits
        #expect(!FilingEngine.isCameraSequenceStem("GP_010001"))       // GoPro never writes a separator
    }

    @Test func cameraSequenceTokensDropTheYearShapedCounter() {
        // The guard lives in fileTokens (the one shared entry point), so the heuristic year,
        // the automations' {year} template, and mentionsAll matching all agree.
        #expect(!FilingEngine.fileTokens("IMG_2023.jpg").contains("2023"))
        #expect(!FilingEngine.fileTokens("DSC_1995.jpg").contains("1995"))
        #expect(FilingEngine.fileTokens("Wedding 2023.jpg").contains("2023"))
        // A hand-named GoPro video keeps its real year token, which a loose `gopr\w*` stem match
        // would swallow.
        #expect(FilingEngine.fileTokens("gopro_hawaii_2023.mp4").contains("2023"))
        #expect(FilingEngine.fileTokens("GoPro_Backup_2023").contains("2023"))
        #expect(FilingEngine.filenameYear(in: FilingEngine.fileTokens("IMG_2023.jpg"),
                                          now: Date(timeIntervalSince1970: 1_720_000_000)) == nil)
    }

    @Test func receiptIsFiledByYearUnderExistingReceipts() throws {
        let taxonomy = [dir("/root/Documents", [dir("/root/Documents/Receipts",
                                                    [dir("/root/Documents/Receipts/2023", [])])])]
        let loose = [file("/root/Downloads/amazon order 114.pdf", modified: y2024)]
        let best = try #require(FilingEngine.suggest(looseFiles: loose, taxonomy: taxonomy, providerRoot: "/root").first?.best)
        #expect(best.path == "/root/Documents/Receipts/2024")
        #expect(best.confidence == .high)
    }

    @Test func taxDocProposesTaxesUnderFinanceWhenNoTaxesFolder() throws {
        let taxonomy = [dir("/root/Finance", [])]
        let loose = [file("/root/Downloads/1099-INT 2024.pdf", modified: y2024)]
        let best = try #require(FilingEngine.suggest(looseFiles: loose, taxonomy: taxonomy, providerRoot: "/root").first?.best)
        #expect(best.path == "/root/Finance/Taxes/2024")
        #expect(best.newSegments == ["Taxes", "2024"])
    }

    // MARK: Filename year beats modification date for the year segment

    /// Rows: (a folder chain under /root, each holding the next; the loose file's name; the home).
    /// Every file's mtime is 2024.
    @Test(arguments: [
        // The filename names the document's year; the mtime only says when the bytes last changed.
        (["Documents", "Receipts"], "amazon invoice 2022.pdf", "/root/Documents/Receipts/2022"),
        (["Taxes"], "1099-INT 2023.pdf", "/root/Taxes/2023"),
        // A range names no single year, so the mtime year stands.
        (["Statements"], "statement 2021-2022.pdf", "/root/Statements/2024"),
        // "2098" passes the tokenizer's year net (1900–2099) but is not a plausible filing year.
        (["Documents", "Receipts"], "receipt 2098.pdf", "/root/Documents/Receipts/2024"),
    ])
    func aFilenameYearBeatsTheMtimeOnlyWhenItIsOneAndPlausible(chain: [String], name: String,
                                                                expected: String) throws {
        let paths = chain.indices.map { "/root/" + chain[...$0].joined(separator: "/") }
        let taxonomy = [paths.reversed().reduce(nil as FileNode?) { child, path in
            dir(path, child.map { [$0] } ?? [])
        }!]
        let loose = [file("/root/Downloads/\(name)", modified: y2024)]
        let best = try #require(FilingEngine.suggest(looseFiles: loose, taxonomy: taxonomy, providerRoot: "/root").first?.best)
        #expect(best.path == expected)
    }

    @Test func filenameYearHelperRequiresExactlyOnePlausibleYear() {
        let now = Date(timeIntervalSince1970: 1_720_000_000)   // mid-2024
        #expect(FilingEngine.filenameYear(in: ["tax", "2023"], now: now) == "2023")
        #expect(FilingEngine.filenameYear(in: ["report", "2025"], now: now) == "2025")   // current+1 ok
        #expect(FilingEngine.filenameYear(in: ["report", "2026"], now: now) == nil)      // beyond current+1
        #expect(FilingEngine.filenameYear(in: ["scan", "1989"], now: now) == nil)        // before 1990
        #expect(FilingEngine.filenameYear(in: ["fy", "2021", "2022"], now: now) == nil)  // ambiguous range
        #expect(FilingEngine.filenameYear(in: ["notes"], now: now) == nil)               // no year at all
    }

    // MARK: Content signals (F2)

    @Test func contentTokensUpgradeAFileWhoseNameSaysNothing() throws {
        let taxonomy = [dir("/root/Documents", [dir("/root/Documents/Vehicles", [])])]
        let loose = [file("/root/Downloads/scan0012.pdf", modified: y2024)]

        let byName = FilingEngine.suggest(looseFiles: loose, taxonomy: taxonomy, providerRoot: "/root")
        #expect(byName[0].candidates.isEmpty)

        let content = ["/root/Downloads/scan0012.pdf": Set(["toyota", "policy", "corvex"])]
        let best = try #require(FilingEngine.suggest(looseFiles: loose, taxonomy: taxonomy,
                                                     providerRoot: "/root", contentTokens: content).first?.best)
        #expect(best.path == "/root/Documents/Vehicles/Toyota/Insurance")
        #expect(best.reasons.first?.contains("read from the file") == true)
    }

    @Test func contentTokensImproveAnExistingFolderMatch() throws {
        let taxonomy = [dir("/root/Documents", [dir("/root/Documents/Invoices", [])])]
        let loose = [file("/root/Downloads/scan.pdf", modified: y2024)]
        let content = ["/root/Downloads/scan.pdf": Set(["invoices", "acme"])]

        let s = try #require(FilingEngine.suggest(looseFiles: loose, taxonomy: taxonomy,
                                                  providerRoot: "/root", contentTokens: content).first)
        let best = try #require(s.best)
        #expect(best.path == "/root/Documents/Invoices")
        #expect(best.confidence == .medium)   // content-derived matches are capped to medium
        #expect(s.hasConfidentHome)            // still offers a per-file "File here"
        #expect(s.isBatchEligible == false)    // but never auto-filed by the batch
        #expect(best.fromContent == true)
        #expect(best.reasons.first?.contains("read from the file") == true)
        #expect(best.evidenceToken == "Invoices")   // the read-from-content word is surfaced for highlighting
        #expect(best.neighborMatches == 0)          // the target has no files, so no neighbor corroboration
    }

    // MARK: Content evidence (G4)

    @Test func contentMatchSurfacesEvidenceTokenAndSimilarNeighbors() throws {
        // The target already holds three invoices: a content match names the word AND the count.
        let invoiceFolder = dir("/root/Documents/Invoice", [
            file("/root/Documents/Invoice/Invoice-Jan.pdf"),
            file("/root/Documents/Invoice/Invoice-Feb.pdf"),
            file("/root/Documents/Invoice/Invoice-Mar.pdf"),
        ])
        let taxonomy = [dir("/root/Documents", [invoiceFolder])]
        let loose = [file("/root/Downloads/scan0003.pdf", modified: y2024)]   // name says nothing
        let content = ["/root/Downloads/scan0003.pdf": Set(["invoice"])]      // read from the file

        let best = try #require(FilingEngine.suggest(looseFiles: loose, taxonomy: taxonomy,
                                                     providerRoot: "/root", contentTokens: content).first?.best)
        #expect(best.path == "/root/Documents/Invoice")
        #expect(best.fromContent == true)
        #expect(best.evidenceToken == "Invoice")            // display-ready highlight token
        #expect(best.neighborMatches == 3)                  // three similar files already in the target
        #expect(best.reasons.first?.contains("3 similar files") == true)
        #expect(best.reasons.first?.contains("read from the file") == true)
    }

    @Test func nameMatchHasNoEvidenceToken() throws {
        // A plain filename match carries no evidence token: that is reserved for the content signal.
        let taxonomy = [dir("/root/Documents", [dir("/root/Documents/Vehicles",
                          [dir("/root/Documents/Vehicles/Toyota", [])])])]
        let loose = [file("/root/Downloads/toyota registration card.pdf", modified: y2024)]
        let best = try #require(FilingEngine.suggest(looseFiles: loose, taxonomy: taxonomy, providerRoot: "/root").first?.best)
        #expect(best.fromContent == false)
        #expect(best.evidenceToken == nil)
        #expect(best.neighborMatches == 0)
    }

    // MARK: Provider-relative breadcrumb (G10)

    @Test func reasonIsNotContentWhenTokenIsAlsoInTheName() throws {
        let taxonomy = [dir("/root/Car Insurance", [])]
        let loose = [file("/root/Downloads/car insurance.pdf", modified: y2024)]
        let content = ["/root/Downloads/car insurance.pdf": Set(["car", "insurance"])]   // also in the name
        let best = try #require(FilingEngine.suggest(looseFiles: loose, taxonomy: taxonomy,
                                                     providerRoot: "/root", contentTokens: content).first?.best)
        #expect(best.confidence == .high)                                     // name-derived → not capped
        #expect(best.reasons.first?.contains("read from the file") == false)
    }

    @Test func rankPrefersTheShallowerNamesakeFolder() throws {
        // A generic doc should land in top-level /Insurance, not a nested /Health/Insurance namesake.
        let taxonomy = [dir("/root/Insurance", []),
                        dir("/root/Health", [dir("/root/Health/Insurance", [])])]
        let loose = [file("/root/Downloads/insurance renewal.pdf", modified: y2024)]
        let best = try #require(FilingEngine.suggest(looseFiles: loose, taxonomy: taxonomy, providerRoot: "/root").first?.best)
        #expect(best.path == "/root/Insurance")
    }

    @Test func returnIsNoLongerATaxSignal() {
        let taxonomy = [dir("/root/Taxes", [])]
        let loose = [file("/root/Downloads/product return form.pdf", modified: y2024)]
        let s = FilingEngine.suggest(looseFiles: loose, taxonomy: taxonomy, providerRoot: "/root")
        #expect(!(s.first?.candidates.contains { $0.path.contains("Taxes") } ?? false))
    }

    // MARK: No confident home

    @Test func unrecognizedFileGetsNoConfidentHome() {
        let taxonomy = [dir("/root/Documents", [])]
        let loose = [file("/root/Downloads/zxqw.bin", modified: y2024)]
        let s = FilingEngine.suggest(looseFiles: loose, taxonomy: taxonomy, providerRoot: "/root")
        #expect(s.count == 1)
        #expect(s[0].candidates.isEmpty)
        #expect(s[0].hasConfidentHome == false)
    }

    @Test func directoriesAndIgnoredFilesAreSkipped() {
        let loose = [dir("/root/Downloads/SomeFolder", []),
                     file("/root/Downloads/.DS_Store", modified: y2024)]
        let s = FilingEngine.suggest(looseFiles: loose, taxonomy: [], providerRoot: "/root")
        #expect(s.isEmpty)
    }

    // MARK: Tokenization

    @Test func tokenizationSplitsAndFiltersSensibly() {
        #expect(FilingEngine.fileTokens("Q3 Report-Final.docx") == ["q3", "report"])   // "final" is a stopword
        #expect(FilingEngine.fileTokens("Toyota — Auto Policy 2024.pdf") == ["toyota", "auto", "policy", "2024"])
        #expect(FilingEngine.nameTokens("bankStatement") == ["bank", "statement"])     // camelCase split
        #expect(!FilingEngine.fileTokens("order 114").contains("114"))                 // non-year number dropped
        #expect(FilingEngine.fileTokens("photos from 2001").contains("2001"))          // year kept
    }

    // MARK: Remembered rules (F3)

    @Test func rememberedRuleFilesAMatchingFileTheHeuristicsWouldMiss() throws {
        // No Vehicles folder, so the heuristics give this no confident home…
        let taxonomy = [dir("/root/Documents", [])]
        let loose = [file("/root/Downloads/Toyota renewal.pdf", modified: y2024)]
        #expect(FilingEngine.suggest(looseFiles: loose, taxonomy: taxonomy, providerRoot: "/root")[0].candidates.isEmpty)

        // …but a remembered rule keyed on "toyota" files it, high-confidence and batch-eligible.
        let rule = rememberedRule(["toyota"], "/root/Documents/Vehicles/Toyota")
        let s = try #require(FilingEngine.suggest(looseFiles: loose, taxonomy: taxonomy,
                                                  providerRoot: "/root", automations: [rule]).first)
        #expect(s.best?.path == "/root/Documents/Vehicles/Toyota")
        #expect(s.best?.confidence == .high)
        #expect(s.best?.remembered == true)
        #expect(s.isBatchEligible)
        #expect(s.best?.reasons.first?.contains("Your rule") == true)
    }

    @Test func rememberedRuleOutranksAHeuristicMatchOfEqualConfidence() throws {
        // The heuristic picks the existing Toyota folder (high); a rule saying otherwise must win.
        let taxonomy = [dir("/root/Documents", [dir("/root/Documents/Vehicles",
                          [dir("/root/Documents/Vehicles/Toyota", [])])])]
        let loose = [file("/root/Downloads/toyota registration.pdf", modified: y2024)]
        let rule = rememberedRule(["toyota"], "/root/Archive/Cars")
        let best = try #require(FilingEngine.suggest(looseFiles: loose, taxonomy: taxonomy,
                                                     providerRoot: "/root", automations: [rule]).first?.best)
        #expect(best.path == "/root/Archive/Cars")
        #expect(best.remembered)
    }

    @Test func ruleMatchesOnlyWhenAllTriggerTokensPresent() {
        let taxonomy = [dir("/root/Documents", [])]
        let rule = rememberedRule(["corvex", "policy"], "/root/Insurance/Corvex")
        let miss = FilingEngine.suggest(looseFiles: [file("/root/Downloads/corvex letter.pdf", modified: y2024)],
                                        taxonomy: taxonomy, providerRoot: "/root", automations: [rule])
        #expect(!(miss.first?.candidates.contains { $0.remembered } ?? false))
        let hit = FilingEngine.suggest(looseFiles: [file("/root/Downloads/corvex policy renewal.pdf", modified: y2024)],
                                       taxonomy: taxonomy, providerRoot: "/root", automations: [rule])
        #expect(hit.first?.best?.path == "/root/Insurance/Corvex")
    }

    /// Only the tail past the deepest existing folder is NEW, under a bare root and under a
    /// realistic one ("/Users/x/Dropbox") whose own ancestors are never in the walked taxonomy.
    @Test(arguments: ["/root", "/Users/x/Dropbox"])
    func rememberedRuleRecreatesAMissingFolder(root: String) throws {
        let taxonomy = [dir("\(root)/Documents", [])]   // the remembered folder no longer exists
        let loose = [file("\(root)/Downloads/toyota.pdf", modified: y2024)]
        let rule = rememberedRule(["toyota"], "\(root)/Documents/Vehicles/Toyota")
        let best = try #require(FilingEngine.suggest(looseFiles: loose, taxonomy: taxonomy,
                                                     providerRoot: root, automations: [rule]).first?.best)
        #expect(best.newSegments == ["Vehicles", "Toyota"])   // Documents exists; the tail is recreated on apply
        #expect(best.isNew)
    }

    // MARK: Rule construction

    @Test func ruleBuilderPicksTheDistinctiveAnchor() throws {
        // The rule keys on the one token the filename shares with the destination ("toyota"), so it
        // generalizes, not on incidental words ("auto", "policy") or the year.
        let rule = try #require(FilingEngine.rule(forFileNamed: "Toyota — Auto Policy 2024.pdf",
                                                  filedInto: "/root/Documents/Vehicles/Toyota/Insurance"))
        #expect(rule.tokens == ["toyota"])
        #expect(!rule.tokens.contains("2024"))           // the year is never a trigger
        #expect(rule.destinationPath == "/root/Documents/Vehicles/Toyota/Insurance")
    }

    @Test func ruleBuilderFallsBackToSalientNameTokens() throws {
        // The folder name shares nothing with the file, so the rule keys on the single salient token.
        let rule = try #require(FilingEngine.rule(forFileNamed: "paystub.pdf", filedInto: "/root/Finance/Pay"))
        #expect(rule.tokens == ["paystub"])
    }

    @Test func ruleBuilderReturnsNilForANamelessFile() {
        // "IMG_0007" tokenizes to nothing (img = stopword, 0007 = non-year number), so no rule.
        #expect(FilingEngine.rule(forFileNamed: "IMG_0007.pdf", filedInto: "/root/Documents/Medical") == nil)
        #expect(FilingEngine.canRemember(fileName: "IMG_0007.pdf") == false)
        #expect(FilingEngine.canRemember(fileName: "Toyota Policy.pdf") == true)
    }

    // MARK: Intelligent classification overlay (AI)

    @Test func relativeFolderPathsAreRootRelativeAndShallowFirst() {
        let taxonomy = [dir("/root/Documents", [
            dir("/root/Documents/Family", [dir("/root/Documents/Family/Son", [])]),
            dir("/root/Documents/Health", []),
        ])]
        let rels = FilingEngine.relativeFolderPaths(of: taxonomy)
        #expect(rels.contains("Documents"))
        #expect(rels.contains("Documents/Family/Son"))
        #expect(!rels.contains { $0.hasPrefix("/") })              // relative, no leading slash
        #expect(rels.first == "Documents")                          // shallowest first
    }

    @Test func verdictOverridesTheHeuristicSuggestion() throws {
        // The keyword engine can't reason "Son is a person"; the classifier can.
        let taxonomy = [dir("/root/Documents", [dir("/root/Documents/Family",
                          [dir("/root/Documents/Family/Son", [])])])]
        let loose = [file("/root/Downloads/Physician's Report - Son.pdf", modified: y2024)]
        let base = FilingEngine.suggest(looseFiles: loose, taxonomy: taxonomy, providerRoot: "/root")

        let verdicts = ["/root/Downloads/Physician's Report - Son.pdf":
            FilingVerdict(relativePath: "Documents/Family/Son", confidence: .high, reason: "Son’s medical record")]
        let out = FilingEngine.applyVerdicts(verdicts, to: base, taxonomy: taxonomy, providerRoot: "/root")
        let best = try #require(out.first?.best)
        #expect(best.path == "/root/Documents/Family/Son")
        #expect(best.fromAI)
        #expect(best.confidence == .high)
        #expect(out.first?.hasConfidentHome == true)
        #expect(out.first?.isBatchEligible == false)                // AI picks need a per-file glance
        #expect(out.first?.providerRoot == "/root")                 // overlay preserves the provider root
    }

    @Test func verdictSanitizesModelPathAndProposesNewFolders() throws {
        let taxonomy = [dir("/root/Documents", [dir("/root/Documents/Vehicles", [])])]
        let loose = [file("/root/Downloads/toyota.pdf", modified: y2024)]
        let base = FilingEngine.suggest(looseFiles: loose, taxonomy: taxonomy, providerRoot: "/root")
        // Model echoed the absolute path with a trailing slash — sanitize back to relative.
        let verdicts = ["/root/Downloads/toyota.pdf":
            FilingVerdict(relativePath: "/root/Documents/Vehicles/Toyota/", confidence: .medium, reason: "Vehicle doc",
                          proposesNewFolder: true)]
        let best = try #require(FilingEngine.applyVerdicts(verdicts, to: base, taxonomy: taxonomy, providerRoot: "/root").first?.best)
        #expect(best.path == "/root/Documents/Vehicles/Toyota")
        #expect(best.newSegments == ["Toyota"])                      // created on apply
    }

    @Test func verdictEchoingASiblingOfTheRootIsNotStrippedIntoASubfolder() {
        // "/rootArchive/Foo" is a SIBLING of "/root" sharing its string prefix. Stripping the root
        // on a raw-string boundary would rewrite it to "/root/Archive/Foo" and misfile the document
        // into a real subfolder; only a path-component boundary may strip.
        let taxonomy = [dir("/root/Archive", [])]
        let loose = [file("/root/Downloads/x.pdf", modified: y2024)]
        let base = FilingEngine.suggest(looseFiles: loose, taxonomy: taxonomy, providerRoot: "/root")
        let v = ["/root/Downloads/x.pdf": FilingVerdict(relativePath: "/rootArchive/Foo", confidence: .high, reason: "x")]
        let best = FilingEngine.applyVerdicts(v, to: base, taxonomy: taxonomy, providerRoot: "/root").first?.best
        #expect(best?.path != "/root/Archive/Foo")
    }

    @Test func verdictWithNoUsablePathIsIgnored() {
        let taxonomy = [dir("/root/Documents", [])]
        let loose = [file("/root/Downloads/toyota.pdf", modified: y2024)]
        let base = FilingEngine.suggest(looseFiles: loose, taxonomy: taxonomy, providerRoot: "/root")
        // Empty and traversal paths must never produce a destination.
        for bad in ["", "  ", "../../etc", "/root"] {
            let v = ["/root/Downloads/toyota.pdf": FilingVerdict(relativePath: bad, confidence: .high, reason: "x")]
            let out = FilingEngine.applyVerdicts(v, to: base, taxonomy: taxonomy, providerRoot: "/root")
            #expect(!(out.first?.candidates.contains { $0.fromAI } ?? false), "should ignore bad path: “\(bad)”")
        }
    }

    // MARK: Rejections ("Try another")

    @Test func rejectedFolderIsDroppedFromCandidates() throws {
        let taxonomy = [dir("/root/Insurance", []),
                        dir("/root/Health", [dir("/root/Health/Insurance", [])])]
        let loose = [file("/root/Downloads/insurance renewal.pdf", modified: y2024)]
        // Baseline: shallower /root/Insurance leads, with /root/Health/Insurance as an alternate.
        let base = FilingEngine.suggest(looseFiles: loose, taxonomy: taxonomy, providerRoot: "/root")
        #expect(base.first?.best?.path == "/root/Insurance")

        let rejected = ["/root/Downloads/insurance renewal.pdf": Set(["/root/Insurance"])]
        let out = FilingEngine.suggest(looseFiles: loose, taxonomy: taxonomy,
                                       providerRoot: "/root", rejectedByFile: rejected)
        #expect(out.first?.candidates.allSatisfy { $0.path != "/root/Insurance" } == true)
        #expect(out.first?.best?.path == "/root/Health/Insurance")

        // With the cap pressed to 1, filtering after the cap would strip the sole survivor and
        // leave no home; filtering the pool first keeps the deeper valid folder.
        let capped = FilingEngine.suggest(looseFiles: loose, taxonomy: taxonomy, providerRoot: "/root",
                                          rejectedByFile: rejected,
                                          options: FilingOptions(maxCandidates: 1))
        #expect(capped.first?.candidates.count == 1)
        #expect(capped.first?.best?.path == "/root/Health/Insurance")
    }

    @Test func aVerdictToARejectedFolderIsIgnored() throws {
        let taxonomy = [dir("/root/Documents", [dir("/root/Documents/Family", [])])]
        let loose = [file("/root/Downloads/report.pdf", modified: y2024)]
        let base = FilingEngine.suggest(looseFiles: loose, taxonomy: taxonomy, providerRoot: "/root")
        let verdicts = ["/root/Downloads/report.pdf":
            FilingVerdict(relativePath: "Documents/Family", confidence: .high, reason: "x")]

        // Normally the model verdict applies…
        let applied = FilingEngine.applyVerdicts(verdicts, to: base, taxonomy: taxonomy, providerRoot: "/root")
        #expect(applied.first?.best?.path == "/root/Documents/Family")
        // …but not when that folder was rejected for this file.
        let rejected = ["/root/Downloads/report.pdf": Set(["/root/Documents/Family"])]
        let out = FilingEngine.applyVerdicts(verdicts, to: base, taxonomy: taxonomy,
                                             providerRoot: "/root", rejectedByFile: rejected)
        #expect(out.first?.best?.path != "/root/Documents/Family")
    }

    @Test func rejectedPathsMatchBySalientTokenSignature() {
        let rejections = [FilingRejection(tokens: ["policy", "toyota"], path: "/p/Wrong")]
        #expect(FileSyncManager.rejectedPaths(forFileNamed: "Toyota Policy Renewal.pdf", in: rejections).contains("/p/Wrong"))
        #expect(FileSyncManager.rejectedPaths(forFileNamed: "Toyota Insurance.pdf", in: rejections).isEmpty)
    }

    @Test func aVerdictNeverOverridesARememberedRule() throws {
        // A remembered rule is an explicit user correction — the model must not displace it.
        let taxonomy = [dir("/root/Documents", [dir("/root/Documents/Vehicles",
                          [dir("/root/Documents/Vehicles/Toyota", [])])])]
        let loose = [file("/root/Downloads/toyota.pdf", modified: y2024)]
        let rule = rememberedRule(["toyota"], "/root/Documents/Vehicles/Toyota")
        let base = FilingEngine.suggest(looseFiles: loose, taxonomy: taxonomy, providerRoot: "/root", automations: [rule])
        #expect(base.first?.best?.remembered == true)

        let v = ["/root/Downloads/toyota.pdf": FilingVerdict(relativePath: "Documents/Elsewhere", confidence: .high, reason: "x")]
        let best = try #require(FilingEngine.applyVerdicts(v, to: base, taxonomy: taxonomy, providerRoot: "/root").first?.best)
        #expect(best.remembered)                                    // still the user's rule
        #expect(best.path == "/root/Documents/Vehicles/Toyota")
    }
}

/// What a correction saves (`rememberAutomationRule`): a rule that files every file mentioning all
/// of `tokens` into the absolute `path`. The only way a remembered rule reaches the engine.
func rememberedRule(_ tokens: [String], _ path: String) -> AutomationRule {
    AutomationRule(name: tokens.map(\.capitalized).joined(separator: " "), matchMode: .all,
                   conditions: [.mentionsAll(tokens)], destinationTemplate: path)
}
