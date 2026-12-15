import AppKit
import SwiftUI
import Sync
import Testing
@testable import SyncCloud

/// People's tiles open in the details pane, as an ID does. Every name and number is made up.
@MainActor
@Suite struct VaultPeopleTilesTests {
    typealias People = VaultPeopleViewPanelTests

    static func anna(_ model: VaultModel) throws -> VaultPersonSection {
        try #require(model.peopleSections.first { $0.id == .person("anna") })
    }

    /// A name and a date of birth always open; an address, a phone and an email once there is one.
    @Test func aTileOpensOnceItHoldsSomething() async throws {
        let two = try await People.twoDates(); defer { two.cleanUp() }
        var anna = try Self.anna(two.model)
        #expect([.name, .birth, .address, .phone, .email].map { VaultCard.opens($0, in: anna, tab: .current) }
                == [true, true, false, false, false], "Add Address…, Add Phone… and Add Email… are all those tiles hold")
        #expect(two.model.setPhone("4085550142", label: "Mobile", for: "anna"))
        #expect(two.model.setEmail("anna@example.com", label: "Personal", for: "anna"))
        #expect(two.model.setAddress(VaultAddress(street: "2841 Larkspur Lane", city: "San Marel", state: "CA", zip: "95132"), for: "anna"))
        anna = try Self.anna(two.model)
        #expect([.address, .phone, .email].map { VaultCard.opens($0, in: anna, tab: .current) } == [true, true, true])
        #expect(!VaultCard.opens(.address, in: anna, tab: .archive), "she has left no address: Archive's tile holds none")
    }

    /// An address, a phone and an email are drawn as a Contact card's row is, the person's alone.
    @Test func aContactTileIsItsPersonsContactRow() async throws {
        let two = try await People.twoDates(); defer { two.cleanUp() }
        #expect(two.model.setPhone("4085550142", label: "Mobile", for: "anna"))
        #expect(two.model.setEmail("anna@example.com", label: "Personal", for: "anna"))
        #expect(two.model.setAddress(VaultAddress(street: "2841 Larkspur Lane", city: "San Marel", state: "CA", zip: "95132"), for: "anna"))
        let anna = try Self.anna(two.model)
        let contacts = try #require(two.model.contacts["anna"])
        func item(_ slot: VaultFactsLayout.Slot) -> VaultContactCard.Item? {
            VaultCard.contactItem(slot, in: anna, tab: .current, contacts: contacts)
        }
        #expect(item(.name) == nil && item(.birth) == nil)
        let phone = try #require(item(.phone))
        #expect(phone.kind == .phones && phone.people == ["anna"] && phone.value == "(408) 555-0142")
        #expect(phone.typed?.label == "Mobile" && phone.index == 0, "what Edit… opens")
        let email = try #require(item(.email))
        #expect(email.kind == .emails && email.value == "anna@example.com" && email.index == 0)
        let address = try #require(item(.address))
        #expect(address.kind == .addresses && !address.past && address.address?.address.street == "2841 Larkspur Lane")
        // The same ids the Contact cards list, so the details pane shows that row (`asListed`).
        let listed = two.model.contactItems
        #expect(listed.first { $0.kind == .phones }?.id == phone.id)
        #expect(listed.first { $0.kind == .emails }?.id == email.id)
        #expect(listed.first { $0.kind == .addresses }?.id == address.id)
        // Nobody's in People: nothing to edit for anyone.
        var household = anna
        household.id = .household
        #expect(VaultCard.contactItem(.address, in: household, tab: .current, contacts: VaultContacts())?.people == [])
    }

    /// A date of birth lists the IDs it was read from, each once.
    @Test func aDateOfBirthsDetailsListEveryIDItCameFrom() async throws {
        let two = try await People.twoDates(); defer { two.cleanUp() }
        let anna = try Self.anna(two.model)
        let rows = VaultCard.factRows(.birth, in: anna)
        #expect(rows.count == 2 && Set(rows.map(\.id)).count == 2, "both passports, the leading date's first")
        #expect(rows.first?.id == anna.births.first?.rows.first?.id)
        #expect(VaultCard.factRows(.address, in: anna).isEmpty, "a contact lists its own")
        #expect(Set(VaultCard.factRows(.name, in: anna).map(\.id)) == Set(anna.names.flatMap(\.rows).map(\.id)))
    }

    /// A card of someone who is not in People offers to add them, by the name its IDs print.
    @Test func aCardOfSomeoneNotInPeopleOffersToAddThem() async throws {
        let (rig, relative, _) = try await VaultBelongsToTests.read(); defer { rig.cleanUp() }
        rig.model.layout = .people
        let holder = try #require(rig.model.rows.first { $0.id == relative }?.facts?.holder)
        let theirs = try #require(rig.model.peopleSections.first { $0.rows.contains { $0.id == relative } })
        guard case .unnamed = theirs.id else { Issue.record("a card of their own, by the name as read: \(theirs.id)"); return }
        #expect(VaultCard.nameToAdd(theirs, people: rig.model.people) == theirs.title)
        #expect(theirs.title.caseInsensitiveCompare(holder) == .orderedSame, "the whole name its card prints")
        // IDs that print no name share a card with nobody to add.
        let unknown = try #require(rig.model.peopleSections.first { $0.title == "Unknown" })
        #expect(VaultCard.nameToAdd(unknown, people: rig.model.people) == nil)
        #expect(VaultCard.nameToAdd(try Self.anna(rig.model), people: rig.model.people) == nil, "Anna is in People")
        rig.model.people = rig.model.people + [Person(id: "greta", displayName: "Greta", fullNames: [holder])]
        let now = try #require(rig.model.peopleSections.first { $0.rows.contains { $0.id == relative } })
        #expect(now.id == .person("greta"))
        #expect(VaultCard.nameToAdd(now, people: rig.model.people) == nil)
    }

    /// The details pane draws the tile chosen, and the tile is drawn chosen.
    @Test func aChosenTileIsDrawnInTheDetails() async throws {
        let two = try await People.twoDates(); defer { two.cleanUp() }
        #expect(two.model.setPhone("4085550142", label: "Mobile", for: "anna"))
        // The first ID chosen, as the Vault opens.
        two.model.selection = nil
        two.model.moveSelection(by: 0)
        let none = try VaultPanelRenderTests.render(two.model, defaults: two.defaults, name: "tile-none")
        // As a click leaves it: the tile in place of any ID.
        two.model.showsAContact = true
        two.model.selection = nil
        let birth = try VaultPanelRenderTests.render(two.model, defaults: two.defaults, name: "tile-birth",
                                                     openFact: .init(owner: .person("anna"), slot: .birth))
        let phone = try VaultPanelRenderTests.render(two.model, defaults: two.defaults, name: "tile-phone",
                                                     openFact: .init(owner: .person("anna"), slot: .phone))
        let name = try VaultPanelRenderTests.render(two.model, defaults: two.defaults, name: "tile-name",
                                                    openFact: .init(owner: .person("anna"), slot: .name))
        // The details pane alone, right of the list, and the list alone: the tile's wash is not
        // what the pane is judged by.
        func details(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep) -> Int {
            PixelDifference(a, b).count(rows: 0..<a.pixelsHigh, columns: (a.pixelsWide * 68 / 100)..<a.pixelsWide)
        }
        func list(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep) -> Int {
            PixelDifference(a, b).count(rows: 0..<a.pixelsHigh, columns: 0..<(a.pixelsWide * 66 / 100))
        }
        #expect(details(none, birth) > 1500, "both dates and their IDs, in place of the first ID's details")
        #expect(details(none, phone) > 1000)
        #expect(details(birth, phone) > 1000, "each tile's own details")
        #expect(details(birth, name) > 1000)
        #expect(list(none, birth) > 1000, "the tile is drawn chosen, and no ID beside it")
        #expect(list(birth, phone) > 1000, "one tile at a time")
        // A tile with nothing to open draws nothing chosen: the pane is as it was.
        two.model.showsAContact = false
        two.model.moveSelection(by: 0)
        #expect(two.model.selection != nil)
        let email = try VaultPanelRenderTests.render(two.model, defaults: two.defaults, name: "tile-email-empty",
                                                     openFact: .init(owner: .person("anna"), slot: .email))
        #expect(differingPixels(none, email) < 50)
    }

    /// A person's card is drawn in pieces, each over its slice of the card's ground, and the
    /// ground reaches past its piece so the slices meet. The reach is drawn clipped, and a click
    /// was not: from 2026-11-23 every piece took the clicks of the one above, so only a card's
    /// last line of IDs chose anything and Add Phone… and Add Email… did nothing.
    @Test func aClickReachesARowAndATileWithAPieceBelowThem() async throws {
        let two = try await People.twoDates(); defer { two.cleanUp() }
        let anna = try Self.anna(two.model)
        let group = try #require(anna.groups.first)
        try #require(group.rows.count > 2, "a second line of IDs under the first")
        let firstLine = Set(group.rows.prefix(2).map(\.id))
        two.model.selection = anna.rows.last?.id
        try #require(two.model.selection.map { !firstLine.contains($0) } == true)
        let size = VaultPanelRenderTests.size
        let panel = VaultCard(model: two.model, glassHue: .blue, onClose: {}, onOpenSettings: { _ in },
                              onQuickLook: { _ in }, onReveal: { _ in }, onAddPerson: { _, _ in nil },
                              quickLookPath: nil, onCloseQuickLook: {})
            .frame(width: size.width, height: size.height)
            .background(Color.white)
            .defaultAppStorage(two.defaults)
        let host = NSHostingView(rootView: panel)
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        // Ordered in, as a click needs, but beneath every other window, so nothing shows on
        // screen (VT97); never made key (`clickDown`).
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.minimumWindow)))
        host.layoutSubtreeIfNeeded()
        window.orderFrontRegardless()
        defer { window.orderOut(nil); window.close() }
        try await Task.sleep(for: .milliseconds(300))

        // Down the left column, from her tiles' end through her first line of IDs.
        var chosen = false
        for y in stride(from: 400.0, through: 470, by: 8) where !chosen {
            click(NSPoint(x: 150, y: size.height - y), in: window)
            for _ in 0..<10 where !chosen {
                try await Task.sleep(for: .milliseconds(50))
                chosen = two.model.selection.map(firstLine.contains) == true
            }
        }
        #expect(chosen, "an ID on her first line, with a line under it, was not chosen by a click")

        // Add Email…, in the last line of tiles: a heading's piece follows them. Its editor is
        // the one popover with a field to type in; a list of IDs or of dates has none.
        func field(in view: NSView?) -> Bool {
            guard let view else { return false }
            if let text = view as? NSTextField, text.isEditable { return true }
            return view.subviews.contains { field(in: $0) }
        }
        func popover() -> NSWindow? {
            (window.childWindows ?? []).first { $0.isVisible && $0.className.contains("Popover") && field(in: $0.contentView) }
        }
        #expect((window.childWindows ?? []).allSatisfy { !$0.className.contains("Popover") }, "nothing was opened by the clicks before")
        var editor: NSWindow?
        for y in stride(from: 330.0, through: 384, by: 6) where editor == nil {
            click(NSPoint(x: 385, y: size.height - y), in: window)
            for _ in 0..<10 where editor == nil {
                try await Task.sleep(for: .milliseconds(50))
                editor = popover()
            }
        }
        #expect(editor != nil, "Add Email… opened no editor")
        editor?.performClose(nil)
        editor?.close()
    }
    /// A click on a tile chooses it in place of any ID; a space typed into the search, which
    /// searches for nothing, leaves it chosen, and a search lets it go.
    @Test func aClickChoosesATileAndOnlyARealSearchLetsItGo() async throws {
        let two = try await People.twoDates(); defer { two.cleanUp() }
        two.model.selection = nil
        two.model.moveSelection(by: 0)
        try #require(two.model.selection != nil && !two.model.showsAContact, "the first ID chosen, as the Vault opens")
        let size = VaultPanelRenderTests.size
        let panel = VaultCard(model: two.model, glassHue: .blue, onClose: {}, onOpenSettings: { _ in },
                              onQuickLook: { _ in }, onReveal: { _ in }, onAddPerson: { _, _ in nil },
                              quickLookPath: nil, onCloseQuickLook: {})
            .frame(width: size.width, height: size.height)
            .background(Color.white)
            .defaultAppStorage(two.defaults)
        let host = NSHostingView(rootView: panel)
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.minimumWindow)))
        host.layoutSubtreeIfNeeded()
        window.orderFrontRegardless()
        defer { window.orderOut(nil); window.close() }
        try await Task.sleep(for: .milliseconds(300))

        func settles(_ condition: () -> Bool) async throws -> Bool {
            for _ in 0..<20 where !condition() { try await Task.sleep(for: .milliseconds(50)) }
            return condition()
        }
        // Down her Name tile, the first of her card, right of its text and left of its copy icon.
        var chosen = false
        for y in stride(from: 196.0, through: 244, by: 8) where !chosen {
            click(NSPoint(x: 220, y: size.height - y), in: window)
            for _ in 0..<10 where !chosen {
                try await Task.sleep(for: .milliseconds(50))
                chosen = two.model.showsAContact && two.model.selection == nil
            }
        }
        try #require(chosen, "a click on a tile chose no tile")
        #expect((window.childWindows ?? []).allSatisfy { !$0.className.contains("Popover") }, "the click chose the tile and opened nothing")

        two.model.query = " "
        try await Task.sleep(for: .milliseconds(400))
        #expect(two.model.showsAContact && two.model.selection == nil, "a space searches for nothing, and the tile stays")
        two.model.query = " passport"
        #expect(try await settles { !two.model.showsAContact && two.model.selection != nil },
                "a search is for an ID: the tile lets go, and the first hit is chosen")
        #expect(two.model.selectedRow?.category == .passport)
    }
}
