// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NextcloudKit

/// Moves the client certificates older versions stored per account into ``NCClientIdentity/store``.
enum NCLegacyClientCertificateMigration {
    struct Account: Sendable {
        let account: String
        let urlBase: String
    }

    @MainActor private static var hasStarted = false

    /// Migrates once per launch in the background, so the keychain never holds up the launch.
    @MainActor
    static func start(accounts: [tableAccount]) {
        guard !hasStarted else { return }

        hasStarted = true

        let accounts = accounts.map { Account(account: $0.account, urlBase: $0.urlBase) }

        Task.detached(priority: .utility) {
            migrate(accounts)
        }
    }

    /// An account that fails keeps its legacy certificate, to try again at the next launch.
    static func migrate(_ accounts: [Account], store: NKClientIdentityStore = NCClientIdentity.store, preferences: NCPreferences = NCPreferences()) {
        for account in accounts {
            do {
                guard let certificate = try preferences.legacyClientCertificate(account: account.account) else {
                    continue
                }

                // An identity bound since, or by a run whose cleanup failed, is newer than the legacy copy.
                if store.identity(forAccount: account.account) == nil {
                    guard let serverURL = URL(string: account.urlBase) else {
                        throw NKError.urlError
                    }

                    try store.migrateLegacyPKCS12(data: certificate.data, password: certificate.password, account: account.account, serverURL: serverURL)

                    nkLog(info: "Moved the client certificate of \(account.account) into the identity store")
                }

                try preferences.removeLegacyClientCertificate(account: account.account)
            } catch {
                nkLog(error: "Moving the client certificate of \(account.account) failed, keeping it: \(error)")
            }
        }
    }
}
