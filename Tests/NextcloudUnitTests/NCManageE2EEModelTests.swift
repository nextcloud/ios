// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import Nextcloud

@MainActor
@Suite("E2EE settings model", .serialized)
struct NCManageE2EEModelTests {
    @Test("A changed server key is shown as stale")
    func showsStaleServerKey() {
        let model = NCManageE2EE(controller: nil)
        let account = model.session.account
        let preferences = NCPreferences()
        let wasStale = preferences.isEndToEndServerKeyStale(account: account)
        defer {
            preferences.setEndToEndServerKeyStale(account: account, stale: wasStale)
        }

        preferences.setEndToEndServerKeyStale(account: account, stale: true)
        model.reloadServerKeyState()

        #expect(model.isServerKeyStale)
        #expect(model.statusOfService == NSLocalizedString("_e2ee_server_key_changed_", comment: ""))
    }

    @Test("A current server key is shown as configured")
    func showsCurrentServerKey() {
        let model = NCManageE2EE(controller: nil)
        let account = model.session.account
        let preferences = NCPreferences()
        let wasStale = preferences.isEndToEndServerKeyStale(account: account)
        defer {
            preferences.setEndToEndServerKeyStale(account: account, stale: wasStale)
        }

        preferences.setEndToEndServerKeyStale(account: account, stale: false)
        model.reloadServerKeyState()

        #expect(!model.isServerKeyStale)
        #expect(model.statusOfService == NSLocalizedString("_status_e2ee_configured_", comment: ""))
    }
}
