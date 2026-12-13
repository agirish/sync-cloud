import Design
import SwiftUI
import Sync

/// Settings ▸ Vault ▸ Read's issuers (TB, 2026-12-13): who issued each account, as the user named
/// them with Rename Issuer… or here. The Vault gives every row from an issuer its name, and looks
/// for these names on the papers it reads (``VaultIssuers``).
struct VaultIssuersSection: View {
    var vault: VaultModel?
    @State private var issuers = VaultIssuers.load(from: .standard)
    @State private var naming: Naming?
    @State private var typed = ""

    enum Naming: Equatable {
        case add
        case rename(String)
    }

    var body: some View {
        SettingsSection(
            "Issuers",
            caption: "Who issued each account, as you named them. Every ID from an issuer shows its name here, and the Vault looks for these names on the documents it reads."
        ) {
            SettingsRow("Issuers") {
                VStack(alignment: .trailing, spacing: 6) {
                    if issuers.list.isEmpty {
                        Text("None yet").foregroundStyle(.secondary)
                    }
                    ForEach(issuers.list) { issuer in
                        HStack(spacing: 8) {
                            VStack(alignment: .trailing, spacing: 1) {
                                Text(issuer.name).lineLimit(1).truncationMode(.middle)
                                if !issuer.alsoKnownAs.isEmpty {
                                    Text("Also " + issuer.alsoKnownAs.joined(separator: ", "))
                                        .scaledFont(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1).truncationMode(.tail)
                                }
                            }
                            Menu("Edit") {
                                Button("Rename…") {
                                    typed = issuer.name
                                    naming = .rename(issuer.name)
                                }
                                Menu("Merge Into") {
                                    ForEach(issuers.list.filter { $0.id != issuer.id }) { other in
                                        Button(other.name) { change { $0.merge(issuer.id, into: other.id) } }
                                    }
                                }
                                .disabled(issuers.list.count < 2)
                                Divider()
                                Button("Remove") { change { $0.remove(issuer.id) } }
                            }
                            .controlSize(.small)
                            .fixedSize()
                            .frame(minWidth: 70, alignment: .trailing)
                            .accessibilityLabel("Edit \(issuer.name)")
                        }
                    }
                    Button("Add…") {
                        typed = ""
                        naming = .add
                    }
                    .controlSize(.small)
                    .frame(minWidth: 70, alignment: .trailing)
                }
                .help("Rename Issuer… on an ID’s menu in the Vault adds one here. Merge two that are one company, such as an insurer and the company that underwrites it.")
            }
        }
        .alert(naming == .add ? "Add an Issuer" : "Rename Issuer",
               isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("Name", text: $typed)
            Button(naming == .add ? "Add" : "Rename") {
                let name = typed
                switch naming {
                case .add?: change { $0.add(name) }
                case .rename(let old)?: change { $0.rename(old, to: name) }
                case nil: break
                }
                naming = nil
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(naming == .add ? "The Vault looks for this name on the documents it reads."
                 : "Every ID from this issuer takes the new name. The old one is kept, so documents that print it still count.")
        }
        .onAppear { issuers = VaultIssuers.load(from: .standard) }
        // Rename Issuer… in the Vault saves to the preferences too: the list follows it.
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
            let stored = VaultIssuers.load(from: .standard)
            if stored != issuers { issuers = stored }
        }
    }

    /// Saves an edit through the Vault, which renames its rows at once, or to the preferences
    /// when there is none, for the Vault to take when it opens.
    private func change(_ edit: (inout VaultIssuers) -> Void) {
        // From the issuers as they stand, not as this list last drew them: a rename made in the
        // Vault since is kept.
        let current = vault?.issuers ?? VaultIssuers.load(from: .standard)
        var new = current
        edit(&new)
        guard new != current else { return }
        issuers = new
        if let vault { vault.setIssuers(new) } else { new.save(to: .standard) }
        SettingsWindowLog.log("vault.issuers", "changed")
    }
}
