// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2019 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit
import NextcloudKit

class FileProviderDomain: NSObject {
    /// Returns the name shown for an account in the iOS Files app.
    ///
    /// The user name may be an opaque identifier (e.g. a GUID when the server uses an SSO provider
    /// such as Authentik), so a human readable value is preferred, in this order:
    /// the alias set in the app, the display name of the user profile, the e-mail address,
    /// and only then the user name. The host is appended in brackets: `"name (host)"`.
    ///
    /// - Parameters:
    ///   - alias: The alias set for the account in the app's account settings.
    ///   - displayName: The display name from the user profile.
    ///   - email: The e-mail address from the user profile.
    ///   - user: The user (login name) of the account.
    ///   - host: The host of the Nextcloud server.
    static func domainDisplayName(alias: String, displayName: String, email: String, user: String, host: String) -> String {
        let name = [alias, displayName, email, user]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? user
        return name + " (" + host + ")"
    }

    /// Registers the File Provider domain of an account, or updates its display name.
    ///
    /// Reads the account from the database and calls
    /// `ensureDomainRegistered(userId:user:alias:displayName:email:urlBase:)` with its values.
    ///
    /// - Parameter account: The account identifier.
    func ensureDomainRegistered(account: String) async throws {
        guard let tblAccount = await NCManageDatabase.shared.getTableAccountAsync(account: account) else {
            return
        }
        try await ensureDomainRegistered(userId: tblAccount.userId,
                                         user: tblAccount.user,
                                         alias: tblAccount.alias,
                                         displayName: tblAccount.displayName,
                                         email: tblAccount.email,
                                         urlBase: tblAccount.urlBase)
    }

    /// Registers a File Provider domain for the specified user and server URL, or updates its display name.
    ///
    /// This function constructs a domain identifier using the format `"userId (host)"` based on the provided
    /// `userId` and the host extracted from `urlBase`. The identifier never changes, so local data stays bound
    /// to the domain. The display name shown in the Files app is built by
    /// `domainDisplayName(alias:displayName:email:user:host:)`.
    ///
    /// If no domain with this identifier is registered, a new `NSFileProviderDomain` pointing to the default
    /// document storage path is added. If it is registered with a different display name, it is added again
    /// with the same identifier, which updates its display name.
    ///
    /// - Parameters:
    ///   - userId: The user identifier for the account.
    ///   - user: The user for the account.
    ///   - alias: The alias set for the account in the app, if any.
    ///   - displayName: The display name from the user profile, if known.
    ///   - email: The e-mail address from the user profile, if known.
    ///   - urlBase: The base URL of the Nextcloud server (e.g. `"https://cloud.nextcloud.com"`).
    ///
    /// - Throws: An error if the domain list cannot be retrieved or if the registration of the domain fails.
    ///
    /// - Note: If the domain is already registered with the same display name, the function does nothing.
    func ensureDomainRegistered(userId: String, user: String, alias: String = "", displayName: String = "", email: String = "", urlBase: String) async throws {
        guard let urlBase = NSURL(string: urlBase),
              let host = urlBase.host else {
            return
        }
        let domainIdentifier = userId + " (" + host + ")"
        let domainDisplayName = Self.domainDisplayName(alias: alias, displayName: displayName, email: email, user: user, host: host)
        let relativePath = NCUtilityFileSystem().getPathDomain(userId: userId, host: host)
        let domains = try await NSFileProviderManager.domains()

        if let domain = domains.first(where: { $0.identifier.rawValue == domainIdentifier }),
           domain.displayName == domainDisplayName {
            return
        }

        let newDomain = NSFileProviderDomain(
            identifier: NSFileProviderDomainIdentifier(rawValue: domainIdentifier),
            displayName: domainDisplayName,
            pathRelativeToDocumentStorage: relativePath
        )

        try await NSFileProviderManager.add(newDomain)
    }

    /// Removes the associated File Provider domain for a specific user and server URL, if it is currently registered.
    ///
    /// This function constructs the domain identifier from the given `userId` and `urlBase`,
    /// in the format `"userId (host)"`, and attempts to find and remove the corresponding
    /// `NSFileProviderDomain` from the system.
    ///
    /// - Parameters:
    ///   - userId: The unique identifier for the user account (e.g. `"user"`).
    ///   - urlBase: The base URL of the Nextcloud server (e.g. `"https://cloud.nextcloud.com"`).
    ///
    /// - Throws: An error if the call to `NSFileProviderManager.domains()` or `.remove(...)` fails,
    ///   or if the `urlBase` is invalid.
    ///
    /// - Note: If the domain is not currently registered, the function does nothing.
    func ensureDomainRemoved(userId: String, urlBase: String) async throws {
        guard let urlBase = NSURL(string: urlBase),
              let host = urlBase.host else {
            return
        }
        let domainIdentifier = userId + " (" + host + ")"
        let domains = try await NSFileProviderManager.domains()

        guard let domainToRemove = domains.first(where: { $0.identifier.rawValue == domainIdentifier }) else {
            return
        }

        try await NSFileProviderManager.remove(domainToRemove)
    }

    /// Cleans up all NSFileProviderDomain entries that no longer exist in the tableAccount list.
    /// Compares registered domains with the actual accounts in the database, and removes the obsolete ones.
    func cleanOrphanedFileProviderDomains() async {
        do {
            // Get all registered domains
            let registeredDomains = try await NSFileProviderManager.domains()

            // Get all valid accounts
            let validAccounts = await NCManageDatabase.shared.getAllTableAccountAsync()

            // Build the list of valid domain identifiers
            let validIdentifiers: Set<String> = Set(validAccounts.compactMap { tblAccount -> String? in
                guard let host = NSURL(string: tblAccount.urlBase)?.host else {
                    return nil
                }
                let domainIdentifier = tblAccount.userId + " (" + host + ")"
                return domainIdentifier
            })

            for domain in registeredDomains {
                let identifier = domain.identifier.rawValue
                if !validIdentifiers.contains(identifier) {
                    nkLog(info: "Removing orphaned domain: \(identifier)")
                    try await NSFileProviderManager.remove(domain, mode: .removeAll)
                }
            }
        } catch {
            nkLog(error: "Failed to clean orphaned domains: \(error)")
        }
    }
}
