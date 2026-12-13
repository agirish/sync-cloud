import Foundation
import Testing
@testable import Sync

/// Ask Claude's log names a file from a folder the Vault reads with its numbers hidden whole, as
/// the Vault's own lines do; any other file keeps its name. Every number is made up.
@Suite struct AskClaudeLogMaskTests {

    private func defaults(reading folders: [String]) -> UserDefaults {
        let d = ScratchDefaults("AskClaudeLogMaskTests")
        for folder in folders { VaultReadFolders.add(folder, in: d) }
        return d
    }

    @Test func aNameInAFolderTheVaultReadsIsMaskedWhole() {
        let d = defaults(reading: ["/Users/me/Documents/IDs"])
        let masked = AskClaudeLogMask.name("/Users/me/Documents/IDs/Passport A38291647.pdf", in: d)
        #expect(!masked.contains("1647") && !masked.contains("A382"), "\(masked)")
        #expect(masked.hasPrefix("Passport ") && masked.hasSuffix(".pdf"), "the words around the number stay: \(masked)")
        // Case and a folder's own name count too: masking more than asked is the safe side.
        #expect(!AskClaudeLogMask.name("/users/me/documents/ids/sub/I-94 Z12345678.pdf", in: d).contains("5678"))
        #expect(!AskClaudeLogMask.path("/Users/me/Documents/IDs/Visa 99887766/scan.pdf", in: d).contains("7766"))
        // A folder's label, as a step shows it, by where the folder is.
        #expect(!AskClaudeLogMask.path("IDs/Visa 99887766", under: "/Users/me/Documents/IDs/Visa 99887766", in: d).contains("7766"))
        #expect(AskClaudeLogMask.path("Invoices/2024 12345678", under: "/Users/me/Documents/Invoices/2024 12345678", in: d)
                == "Invoices/2024 12345678")
    }

    @Test func anyOtherNameIsLeftAsItIs() {
        let d = defaults(reading: ["/Users/me/Documents/IDs"])
        #expect(AskClaudeLogMask.name("/Users/me/Documents/Invoices/Invoice 12345678.pdf", in: d) == "Invoice 12345678.pdf")
        #expect(AskClaudeLogMask.name("/Users/me/Documents/IDsOld/Passport A38291647.pdf", in: d) == "Passport A38291647.pdf",
                "a sibling with the same start is not inside")
        // With no folder to read, nothing is masked.
        #expect(AskClaudeLogMask.name("/Users/me/Documents/IDs/Passport A38291647.pdf", in: defaults(reading: []))
                == "Passport A38291647.pdf")
    }

    /// A tool's step names its file, not where it is: the line is masked when the call's file is.
    @Test func aStepIsMaskedByTheFileItsCallNames() {
        let d = defaults(reading: ["/Users/me/Documents/IDs"])
        let step = "Read Passport A38291647.pdf on this Mac, 1 page by OCR"
        let masked = AskClaudeLogMask.line(step, naming: ["/Users/me/Documents/IDs/Passport A38291647.pdf"], in: d)
        #expect(!masked.contains("1647"), "\(masked)")
        #expect(masked.contains("by OCR"))
        #expect(AskClaudeLogMask.line(step, naming: ["/Users/me/Downloads/Passport A38291647.pdf"], in: d) == step)
        #expect(AskClaudeLogMask.line(step, naming: [], in: d) == step)
    }
}
