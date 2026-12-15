import Foundation
import Testing
@testable import Sync

/// A third review's findings in the Vault's kinds. Every number and name here is invented.
@MainActor
@Suite struct VaultReviewThreeKindTests {
    typealias Rig = VaultModelTests.Rig

    /// v7.2's Customize Groups took any name for a kind (no app-kind check in setKinds or in its
    /// name field), so a household could rename its kind for Visa credit cards to "Visa". Visas
    /// were an app kind long before, so the help's "made before the Vault had its own of that
    /// name" does not cover it; it must not be folded, least of all into an identity kind.
    @Test func aV72KindNamedVisaIsNotFoldedIntoUSVisas() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        let visa = VaultCustomKind(id: "kind-visa", name: "Visa", group: "home")
        let card = VaultKindFoldTests.account("4111-0000-1111-2222", note: "Rewards card", on: .custom(visa.id))
        try VaultKindFoldTests.seed(rig, [card], kinds: [visa])
        let model = VaultDocumentModelTests.model(rig)
        await model.opened()
        let after = try #require(model.entries.first)
        #expect(after.category == .other, "a credit card account stays an account; got \(after.category)")
        #expect(after.card == .custom(visa.id), "stays on the user's own kind; got \(String(describing: after.card))")
        #expect(model.kinds.custom == [visa], "the user's kind is kept")
    }

    /// Once folded into Visas, Kind cannot take it back: a visa is a kind its reader decides.
    @Test func aFoldedVisaCardCannotBeMovedBackWithKind() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        let visa = VaultCustomKind(id: "kind-visa", name: "Visa", group: "home")
        let card = VaultKindFoldTests.account("4111-0000-1111-2222", note: "Rewards card", on: .custom(visa.id))
        try VaultKindFoldTests.seed(rig, [card], kinds: [visa])
        let model = VaultDocumentModelTests.model(rig)
        await model.opened()
        model.setKind(card.id, to: .builtIn(.other))
        #expect(model.rows.first { $0.id == card.id }?.card == .builtIn(.other), "Kind puts it back on Other")
    }
}
