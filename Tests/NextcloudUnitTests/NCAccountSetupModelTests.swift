// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NextcloudKit
import NextcloudKitUI
import Testing
import UIKit
@testable import Nextcloud

@MainActor
@Suite("Account setup prompts")
struct NCAccountSetupModelTests {
    private let serverURL = URL(string: "https://cloud.example.com/")!
    private let untrustedCertificate = NKError(errorCode: NSURLErrorServerCertificateUntrusted)

    private func waitUntil(_ condition: @MainActor () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)

        while condition() == false {
            guard ContinuousClock.now < deadline else {
                Issue.record("Timed out waiting for the condition.")
                return
            }

            try await Task.sleep(for: .milliseconds(20))
        }
    }

    @Test("Declining the certificate prompt cancels the login")
    func decliningCancels() async throws {
        let model = NCAccountSetupModel(controller: nil)
        let recovery = Task { await model.recover(from: untrustedCertificate, serverURL: serverURL) }

        try await waitUntil { model.isPresentingCertificatePrompt }

        #expect(model.certificateHost == "cloud.example.com")

        model.answer(false)

        guard case .cancel = await recovery.value else {
            Issue.record("The login must be cancelled.")
            return
        }

        #expect(model.isPresentingCertificatePrompt == false)
    }

    @Test("Closing the certificate details asks again")
    func certificateDetailsAskAgain() async throws {
        let model = NCAccountSetupModel(controller: nil)
        let recovery = Task { await model.recover(from: untrustedCertificate, serverURL: serverURL) }

        try await waitUntil { model.isPresentingCertificatePrompt }

        // The alert closes itself when one of its buttons is tapped.
        model.isPresentingCertificatePrompt = false
        model.presentCertificateDetails()
        model.certificateDetailsDidClose()

        #expect(model.isPresentingCertificateDetails == false)
        #expect(model.isPresentingCertificatePrompt)

        model.answer(false)
        _ = await recovery.value

        model.certificateDetailsDidClose()

        #expect(model.isPresentingCertificatePrompt == false)
    }

    @Test("Errors https can't avoid are shown")
    func otherErrorsAreShown() async {
        let model = NCAccountSetupModel(controller: nil)

        guard case .presentError = await model.recover(from: NKError(errorCode: NSURLErrorNotConnectedToInternet), serverURL: serverURL) else {
            Issue.record("The error must be shown.")
            return
        }

        #expect(model.isPresentingCertificatePrompt == false)
        #expect(model.isPresentingInsecureConnectionPrompt == false)
    }

    @Test("A stored account gets the client certificate its login imported")
    func storedAccountGetsClientCertificate() async throws {
        let store = NKClientIdentityStore.inMemory()
        let fingerprint = try store.importPKCS12(ClientCertificateFixtures.legacy, password: ClientCertificateFixtures.password).fingerprint
        let account = UUID().uuidString

        try store.setLoginAttempt(fingerprint, hosts: [serverURL])
        await NCManageDatabase.shared.addAccountAsync(account, urlBase: serverURL.absoluteString, user: "admin", userId: "admin", password: "")
        await NCAccount().bindClientCertificate(of: AddAccountContext(serverURL: serverURL, clientIdentityStore: store), account: account)
        await NCManageDatabase.shared.clearTableAsync(tableAccount.self, account: account)
        NCPreferences().setPassword(account: account, password: nil)

        #expect(store.identity(forAccount: account)?.fingerprint == fingerprint)
    }

    @Test("A stored account keeps its session when logging in again fails")
    func failedLoginKeepsStoredSession() async throws {
        // Nothing listens on this port.
        let serverURL = try #require(URL(string: "https://127.0.0.1:1"))
        let user = UUID().uuidString
        let account = "\(user) \(serverURL.absoluteString)"
        let context = AddAccountContext(serverURL: serverURL, clientIdentityStore: .inMemory())

        await NCManageDatabase.shared.addAccountAsync(account, urlBase: serverURL.absoluteString, user: user, userId: "stored", password: "")

        await #expect(throws: NKError.self) {
            try await NCAccount().createAccount(viewController: UIViewController(), urlBase: serverURL.absoluteString, user: user, password: "new", context: context, controller: nil)
        }

        let session = NextcloudKit.shared.nkCommonInstance.nksessions.session(forAccount: account)

        NextcloudKit.shared.nkCommonInstance.nksessions.remove(account: account)
        await NCManageDatabase.shared.clearTableAsync(tableAccount.self, account: account)
        NCPreferences().setPassword(account: account, password: nil)

        #expect(session?.userId == "stored")
    }

    @Test("An account that wasn't stored gets no client certificate")
    func unstoredAccountGetsNoClientCertificate() async throws {
        let store = NKClientIdentityStore.inMemory()
        let fingerprint = try store.importPKCS12(ClientCertificateFixtures.legacy, password: ClientCertificateFixtures.password).fingerprint

        try store.setLoginAttempt(fingerprint, hosts: [serverURL])
        await NCAccount().bindClientCertificate(of: AddAccountContext(serverURL: serverURL, clientIdentityStore: store), account: "not stored")

        #expect(store.identity(forAccount: "not stored") == nil)
        #expect(store.identity(for: serverURL)?.fingerprint == fingerprint)
    }
}
