import Events
import Foundation

// MARK: - Pre-write destination-name check
//
// Every transfer entry point (`syncFile`, `transferItems`, `syncAll`) runs the destination
// through this check before any I/O. A name the provider forbids (a trailing space on Dropbox)
// is written locally but never uploaded, leaving a local-only look-alike beside the original.
// The `invalidNameResolver` prompt offers a sanitized name; if that collides with an existing
// item, the normal collision handling takes over.

extension FileSyncManager {

    /// Outcome of the pre-write name check for one destination URL.
    enum DestinationNameDecision: Equatable {
        /// The name is acceptable to the destination provider (or the destination isn't
        /// inside a known provider root); write as planned.
        case clean
        /// The user chose the sanitized name; write to this URL instead.
        case sanitized(URL)
        /// The user insisted on the original, provider-invalid name.
        case keepOriginal
        /// The user skipped this item; write nothing.
        case skip
    }

    /// The scanned pane provider owning `path`, or nil when the path lies outside both roots.
    nonisolated static func destinationProvider(
        forPath path: String,
        providers: (left: CloudProvider, right: CloudProvider)?,
        links: PathBoundary.LinkedFolders = PathBoundary.discoveredLinkedFolders
    ) -> CloudProvider? {
        guard let providers else { return nil }
        for provider in [providers.left, providers.right] {
            let root = PathBoundary.normalizedRoot(provider.rootPath)
            guard !root.isEmpty else { continue }
            // Boundary-safe on "/", and aware of the folders a root links in from outside (iCloud
            // Drive's `~/Documents`), which a prefix test would place outside both panes.
            if PathBoundary.contains(path, under: root, links: links) { return provider }
        }
        return nil
    }

    /// The prompt saying why `url`'s provider rejects its name, plus the sanitized URL to offer,
    /// or nil when the name is fine or no provider owns it. Static and pure, so tests drive it
    /// without a manager.
    ///
    /// The relative path comes from `PathBoundary`, as the owner test does: a destination in a
    /// folder the root links in from outside (`~/Documents` under iCloud Drive) is not prefixed by
    /// the root, and plain prefix math would cut its path at the wrong place.
    nonisolated static func nameViolationPrompt(
        forDestination url: URL,
        providers: (left: CloudProvider, right: CloudProvider)?,
        isMove: Bool,
        links: PathBoundary.LinkedFolders = PathBoundary.discoveredLinkedFolders
    ) -> (prompt: NameViolationPrompt, sanitizedURL: URL)? {
        guard let provider = destinationProvider(forPath: url.path, providers: providers, links: links) else { return nil }
        let root = PathBoundary.normalizedRoot(provider.rootPath)
        let destinationPath = url.path
        guard let relativePath = PathBoundary.relativize(destinationPath, under: root, links: links),
              !relativePath.isEmpty else { return nil }
        guard let violation = ProviderNameRules.violation(inRelativePath: relativePath, for: provider.type) else {
            return nil
        }
        let sanitizedRelative = ProviderNameRules.sanitizedRelativePath(relativePath, for: provider.type)
        let sanitizedURL = URL(fileURLWithPath: PathBoundary.join(root: root, relative: sanitizedRelative, links: links))
        let prompt = NameViolationPrompt(
            itemName: violation.componentName,
            sanitizedName: violation.sanitizedName,
            providerName: provider.displayName,
            reason: violation.reason,
            destinationPath: destinationPath,
            isMove: isMove
        )
        return (prompt, sanitizedURL)
    }

    /// Checks one destination against its provider's name rules, consulting the
    /// `invalidNameResolver` when they reject it, and logs the outcome. MainActor because the
    /// resolver presents UI; `transferItems` asks it through a `@MainActor` closure.
    func checkDestinationName(for url: URL, isMove: Bool) -> DestinationNameDecision {
        guard let (prompt, sanitizedURL) = Self.nameViolationPrompt(
            forDestination: url,
            providers: lastScanProviders,
            isMove: isMove
        ) else { return .clean }

        switch invalidNameResolver(prompt) {
        case .useSanitizedName:
            Logger.shared.info(
                "Destination name \"\(prompt.itemName)\" is not allowed by \(prompt.providerName); "
                + "writing as \"\(prompt.sanitizedName)\" instead")
            return .sanitized(sanitizedURL)
        case .keepOriginalName:
            Logger.shared.info(
                "Writing \"\(prompt.itemName)\" to \(prompt.providerName) despite its name rules "
                + "(user's choice) — the item may stay local-only: \(prompt.destinationPath)")
            return .keepOriginal
        case .skip:
            Logger.shared.info(
                "Skipped writing \"\(prompt.itemName)\": \(prompt.reason) (\(prompt.destinationPath))")
            return .skip
        }
    }
}
