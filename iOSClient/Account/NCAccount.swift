// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2024 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import UIKit
import NextcloudKit

@MainActor
class NCAccount: NSObject {
    private static var accountsCheckingRemoteUser: Set<String> = []
    let database = NCManageDatabase.shared
    let global = NCGlobal.shared
    let utilityFileSystem = NCUtilityFileSystem()

    /// Adds the NextcloudKit session of a stored account, or updates it when it exists.
    static func appendNextcloudKitSession(for tblAccount: tableAccount) {
        NextcloudKit.shared.appendSession(account: tblAccount.account,
                                          urlBase: tblAccount.urlBase,
                                          user: tblAccount.user,
                                          userId: tblAccount.userId,
                                          password: NCPreferences().getPassword(account: tblAccount.account),
                                          userAgent: userAgent,
                                          httpMaximumConnectionsPerHost: NCBrandOptions.shared.httpMaximumConnectionsPerHost,
                                          httpMaximumConnectionsPerHostInDownload: NCBrandOptions.shared.httpMaximumConnectionsPerHostInDownload,
                                          httpMaximumConnectionsPerHostInUpload: NCBrandOptions.shared.httpMaximumConnectionsPerHostInUpload,
                                          groupIdentifier: NCBrandOptions.shared.capabilitiesGroup)
    }

    /// The account whose background session has this identifier; `nil` for the File Provider's shared sessions.
    nonisolated static func account(forBackgroundSessionIdentifier identifier: String, among accounts: [String]) -> String? {
        let nkCommon = NextcloudKit.shared.nkCommonInstance
        let sessions = [nkCommon.identifierSessionDownloadBackground,
                        nkCommon.identifierSessionUploadBackground,
                        nkCommon.identifierSessionUploadBackgroundWWan]

        return accounts.first { account in
            sessions.contains { nkCommon.getSessionConfigurationIdentifier($0, account: account) == identifier }
        }
    }

    /// Binds the client certificate the login presented to the new account once it is stored.
    nonisolated static func adoptClientIdentity(_ fingerprint: String?,
                                                account: String,
                                                urlBase: String,
                                                isAccountStored: Bool,
                                                store: NKClientIdentityStore = NCClientIdentity.store) {
        guard isAccountStored, let fingerprint else { return }

        do {
            guard let serverURL = URL(string: urlBase) else {
                throw NKError.urlError
            }

            try store.bind(fingerprint, account: account, serverURL: serverURL)
        } catch {
            // The login attempt still presents the certificate for a day; the account settings can import it again.
            nkLog(error: "Binding the client certificate to \(account) failed: \(error)")
        }
    }

    /// - Parameter clientIdentityFingerprint: The client certificate the login presented to the server, bound to the account once it is stored.
    func createAccount(viewController: UIViewController, urlBase: String, user: String, password: String, clientIdentityFingerprint: String?, controller: NCMainTabBarController?) async throws {
        nkLog(debug: "Creating account...")

        var urlBase = urlBase
        if urlBase.last == "/" { urlBase = String(urlBase.dropLast()) }
        let account: String = "\(user) \(urlBase)"

        // Remove Account Server in Error
        NCNetworking.shared.removeServerErrorAccount(account)

        NextcloudKit.shared.appendSession(account: account,
                                          urlBase: urlBase,
                                          user: user,
                                          userId: user,
                                          password: password,
                                          userAgent: userAgent,
                                          httpMaximumConnectionsPerHost: NCBrandOptions.shared.httpMaximumConnectionsPerHost,
                                          httpMaximumConnectionsPerHostInDownload: NCBrandOptions.shared.httpMaximumConnectionsPerHostInDownload,
                                          httpMaximumConnectionsPerHostInUpload: NCBrandOptions.shared.httpMaximumConnectionsPerHostInUpload,
                                          groupIdentifier: NCBrandOptions.shared.capabilitiesGroup)

        // An account added again presents the certificate of this login instead of the one bound to it before.
        Self.adoptClientIdentity(clientIdentityFingerprint, account: account, urlBase: urlBase, isAccountStored: await database.getTableAccountAsync(account: account) != nil)

        let resultsGetUserProfile = await NextcloudKit.shared.getUserProfileAsync(account: account)

        guard resultsGetUserProfile.error == .success, let userProfile = resultsGetUserProfile.userProfile else {
            NextcloudKit.shared.nkCommonInstance.nksessions.remove(account: account)

            nkLog(error: "Getting the user profile failed: \(resultsGetUserProfile.error.logDescription)")

            // A reply that is no profile, such as the login page of a proxy, has no kind and so no message to show.
            let isUnclassified = resultsGetUserProfile.error == .success || resultsGetUserProfile.error.kind == nil
            let error = isUnclassified ? NKError.invalidData : resultsGetUserProfile.error

            throw error
        }

        // Login log debug
        nkLog(debug: "Got user profile, creating new account \(account) with user \(user) and userId \(userProfile.userId)")

        NextcloudKit.shared.updateSession(account: account, userId: userProfile.userId)
        NCSession.shared.appendSession(account: account, urlBase: urlBase, user: user, userId: userProfile.userId)
        await self.database.addAccountAsync(account, urlBase: urlBase, user: user, userId: userProfile.userId, password: password)

        let isAccountStored = await database.getTableAccountAsync(predicate: NSPredicate(format: "account == %@", account)) != nil

        Self.adoptClientIdentity(clientIdentityFingerprint, account: account, urlBase: urlBase, isAccountStored: isAccountStored)

        // FPE Domains
        try? await FileProviderDomain().ensureDomainRegistered(userId: userProfile.userId,
                                                                 user: "\(user)",
                                                                 displayName: userProfile.displayName,
                                                                 email: userProfile.email,
                                                                 urlBase: urlBase)

        await changeAccount(account, userProfile: userProfile, controller: controller)
        nkLog(debug: "NCAccount changed user profile to \(userProfile.userId).")

        if let controller {
            controller.account = account
            nkLog(debug: "Dismissing login provider view controller...")
            // From its presenter, so a sheet the login still shows, such as the QR code scanner, closes too.
            (viewController.presentingViewController ?? viewController).dismiss(animated: true)
        } else if let controller = UIStoryboard(name: "Main", bundle: nil).instantiateInitialViewController() as? NCMainTabBarController {
            nkLog(debug: "Presenting initial view controller from main storyboard...")
            controller.account = account
            controller.modalPresentationStyle = .fullScreen
            controller.view.alpha = 0

            // A sheet the replaced login still shows, such as the QR code scanner, would stay on screen.
            UIApplication.shared.mainAppWindow?.rootViewController?.dismiss(animated: false)
            UIApplication.shared.mainAppWindow?.rootViewController = controller
            UIApplication.shared.mainAppWindow?.makeKeyAndVisible()

            if let scene = UIApplication.shared.mainAppWindow?.windowScene {
                SceneManager.shared.register(scene: scene, withRootViewController: controller)
            }

            UIView.animate(withDuration: 0.5) {
                controller.view.alpha = 1
            }
        }
    }

    func changeAccount(_ account: String, userProfile: NKUserProfile?, controller: NCMainTabBarController?) async {
        if let tblAccount = await database.setAccountActiveAsync(account) {
            // Set User Profile
            if let userProfile {
                await database.setAccountUserProfileAsync(account: account, userProfile: userProfile)
            }
            // Capabilities
            if let capabilities = await self.database.getCapabilities(account: account) {
                // set theming color
                NCBrandColor.shared.settingThemingColor(account: account, capabilities: capabilities)
            }
            // Networking Process
            await NCNetworkingProcess.shared.setCurrentAccount(account)

            // Update the account and the file context together, before starting network requests.
            controller?.account = account

            // Color
            NotificationCenter.default.postOnMainThread(name: self.global.notificationCenterChangeTheming, userInfo: ["account": account])
            // Notification
            if let controller {
                NotificationCenter.default.post(name: Notification.Name(self.global.notificationCenterChangeUser), object: nil, userInfo: ["account": account, "controller": controller])
            } else {
                NotificationCenter.default.post(name: Notification.Name(self.global.notificationCenterChangeUser), object: nil, userInfo: ["account": account])
            }

            // Subscribing Push Notification
            await NCPushNotification.shared.subscribingNextcloudServerPushNotification(account: tblAccount.account, urlBase: tblAccount.urlBase)
            // Start the service
            Task(priority: .utility) {
                await NCService().startRequestServicesServer(account: account, controller: controller)
            }
        }
    }

    func deleteAccount(_ account: String, wipe: Bool = true, clientIdentity: NCAccountClientIdentityRemoval = .delete) async {
        UIApplication.shared.allSceneSessionDestructionExceptFirst()
        let tblAccount = await database.getTableAccountAsync(predicate: NSPredicate(format: "account == %@", account))

        // Unsubscribing Push Notification & Domain
        if let tblAccount {
            await NCPushNotification.shared.unsubscribingNextcloudServerPushNotification(account: tblAccount.account, urlBase: tblAccount.urlBase)
            try? await FileProviderDomain().ensureDomainRemoved(userId: tblAccount.userId, urlBase: tblAccount.urlBase)
        }

        // Remove al local files
        if wipe {
            // Remove user domain directory
            if let tblAccount {
                let path = utilityFileSystem.getDocumentStorage(userId: tblAccount.userId, urlBase: tblAccount.urlBase)
                do {
                    try FileManager.default.removeItem(atPath: path)
                } catch {
                    print(error)
                }
            }
            // Remove account in all database
            database.clearDatabase(account: account)
            do {
                try await NCLocalDatabase.shared.clearDatabase(account: account)
            } catch {
                nkLog(error: "Unable to clear GRDB data for account \(account): \(error)")
            }
        } else {
            // Remove account
            await database.clearTableAsync(tableAccount.self, account: account)
            // Remove autoupload
            await database.clearTableAsync(tableAutoUploadTransfer.self, account: account)
            do {
                try await NCLocalDatabase.shared.removeAutoUploadResources(account: account)
            } catch {
                nkLog(error: "Unable to remove background upload history for account \(account): \(error)")
            }
        }
        // Remove session in NextcloudKit, which still presents the client certificate when its removal is deferred
        if clientIdentity != .deferred {
            NextcloudKit.shared.nkCommonInstance.nksessions.remove(account: account)
        }
        // Remove session
        NCSession.shared.removeSession(account: account)
        // Remove capabilities
        await NKCapabilities.shared.removeCapabilities(for: account)
        NCNetworking.shared.capabilities.removeValue(forKey: account)
        // Remove keychain security
        NCPreferences().setPassword(account: account, password: nil)
        NCPreferences().clearAllKeysEndToEnd(account: account)
        NCPreferences().clearAllKeysPushNotification(account: account)

        switch clientIdentity {
        case .delete:
            Self.unbindClientIdentity(account: account, deleteIdentity: true)
        case .keepForServer:
            Self.unbindClientIdentity(account: account, deleteIdentity: false)
        case .deferred:
            // Finished at the next launch if the app ends before the caller removes it.
            NCPreferences().setPendingClientIdentityRemoval(account: account, deleteIdentity: true)
        }

        // Remove Account Server in Error
        NCNetworking.shared.removeServerErrorAccount(account)
        // Stop offering the account to other apps
        _ = await updateAppsShareAccounts()
    }

    /// Binds the client certificate of a removed account to the remaining accounts on its server that would be left without one.
    static func shareClientIdentity(of account: String, with others: [(account: String, urlBase: String)], store: NKClientIdentityStore = NCClientIdentity.store) {
        guard let fingerprint = store.identity(forAccount: account)?.fingerprint else { return }

        let serversWithIdentity = Set(others.filter { store.identity(forAccount: $0.account) != nil }.map(\.urlBase))

        for other in others where !serversWithIdentity.contains(other.urlBase) {
            guard let url = URL(string: other.urlBase), store.identity(for: url, account: other.account)?.fingerprint == fingerprint else { continue }

            adoptClientIdentity(fingerprint, account: other.account, urlBase: other.urlBase, isAccountStored: true, store: store)
        }
    }

    /// Removes the client certificate binding of a removed account, or keeps the removal for the next launch when it fails.
    static func unbindClientIdentity(account: String, deleteIdentity: Bool, store: NKClientIdentityStore = NCClientIdentity.store, preferences: NCPreferences = NCPreferences()) {
        shareClientIdentity(of: account, with: NCManageDatabase.shared.getAllTableAccount().map { ($0.account, $0.urlBase) }, store: store)

        do {
            try store.unbind(account: account, deleteIdentity: deleteIdentity)
            preferences.setPendingClientIdentityRemoval(account: account, deleteIdentity: nil)
        } catch {
            nkLog(error: "Removing the client certificate of \(account) failed: \(error)")
            preferences.setPendingClientIdentityRemoval(account: account, deleteIdentity: deleteIdentity)
        }
    }

    /// Finishes the client certificate removals of accounts that are gone, e.g. after the app ended during a remote wipe.
    static func finishClientIdentityRemovals(accounts: [String], store: NKClientIdentityStore = NCClientIdentity.store, preferences: NCPreferences = NCPreferences()) {
        for (account, deleteIdentity) in preferences.pendingClientIdentityRemovals {
            guard !accounts.contains(account) else {
                // Added again since, with a binding of its own.
                preferences.setPendingClientIdentityRemoval(account: account, deleteIdentity: nil)
                continue
            }

            unbindClientIdentity(account: account, deleteIdentity: deleteIdentity, store: store, preferences: preferences)
        }
    }

    func deleteAllAccounts() async {
        if let accounts = await database.getAccountsAsync() {
            for account in accounts {
                await deleteAccount(account)
            }
        }
    }

    func updateAppsShareAccounts() async -> Error? {
        guard let dirGroupApps = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: NCBrandOptions.shared.capabilitiesGroupApps) else { return nil }
        var accounts = [NKShareAccounts.DataAccounts]()

        for account in await database.getAllTableAccountAsync() {
            let name = account.alias.isEmpty ? account.displayName : account.alias
            let fileName = NCSession.shared.getFileName(urlBase: account.urlBase, user: account.user)
            let fileNamePath = self.utilityFileSystem.createServerUrl(serverUrl: self.utilityFileSystem.directoryUserData, fileName: fileName)
            let image = UIImage(contentsOfFile: fileNamePath)
            accounts.append(NKShareAccounts.DataAccounts(withUrl: account.urlBase, user: account.user, name: name, image: image))
        }
        return NKShareAccounts().putShareAccounts(at: dirGroupApps, app: global.appScheme, dataAccounts: accounts)
    }

    func checkRemoteUser(account: String, controller: NCMainTabBarController?) async {
        guard Self.accountsCheckingRemoteUser.insert(account).inserted else {
            return
        }
        defer { Self.accountsCheckingRemoteUser.remove(account) }

        let token = NCPreferences().getPassword(account: account)
        guard let tblAccount = await NCManageDatabase.shared.getTableAccountAsync(predicate: NSPredicate(format: "account == %@", account)) else {
            return
        }
        guard let session = NextcloudKit.shared.nkCommonInstance.nksessions.session(forAccount: account),
              session.password == token else {
            return
        }

        // A stored 401 may belong to an inconsistent or outdated request. Verify with the server.
        let result = await NextcloudKit.shared.getUserProfileAsync(account: account, options: NKRequestOptions(checkInterceptor: false))
        guard !Task.isCancelled,
              remoteUserCredentialsMatch(session, token: token) else {
            return
        }
        if result.error == .success, result.userProfile?.userId == session.userId {
            NCNetworking.shared.removeUnauthorizedAccount(account)
            return
        }
        guard result.responseData?.response?.statusCode == NCGlobal.shared.errorUnauthorized else {
            // Network failures and other responses do not confirm invalid credentials.
            return
        }

        let windowScene = SceneManager.shared.getWindowScene(controller: controller)
        await showErrorBanner(windowScene: windowScene, text: String(format: NSLocalizedString("_account_unauthorized_", comment: ""), account), errorCode: NCGlobal.shared.errorUnauthorized)

        let resultsWipe = await NextcloudKit.shared.getRemoteWipeStatusAsync(serverUrl: tblAccount.urlBase, token: token, account: account)

        // REMOVE ACCOUNT
        guard !Task.isCancelled,
              remoteUserCredentialsMatch(session, token: token) else {
            return
        }
        // Revoked credentials keep the client certificate for logging in again; a wipe removes it once the server got the completion.
        await NCAccount().deleteAccount(account, wipe: resultsWipe.wipe, clientIdentity: resultsWipe.wipe ? .deferred : .keepForServer)
        if resultsWipe.wipe {
            let resultsSetWipe = await NextcloudKit.shared.setRemoteWipeCompletitionAsync(serverUrl: tblAccount.urlBase, token: token, account: tblAccount.account)
            nkLog(debug: "Set Remote Wipe Completition result: \(resultsSetWipe.error.logDescription)")

            NextcloudKit.shared.nkCommonInstance.nksessions.remove(account: account)
            Self.unbindClientIdentity(account: account, deleteIdentity: true)
        }

        if !account.isEmpty, controller == nil || controller?.account == account {
            await switchToFirstAvailableAccount(controller: controller)
        }
    }

    private func remoteUserCredentialsMatch(_ session: NKSession, token: String) -> Bool {
        guard let currentSession = NextcloudKit.shared.nkCommonInstance.nksessions.session(forAccount: session.account) else {
            return false
        }
        return currentSession.urlBase == session.urlBase
            && currentSession.user == session.user
            && currentSession.userId == session.userId
            && currentSession.password == session.password
            && NCPreferences().getPassword(account: session.account) == token
    }

    /// Presents the account setup if no account remains.
    func switchToFirstAvailableAccount(controller: NCMainTabBarController?) async {
        let accounts = await NCManageDatabase.shared.getAccountsAsync()

        if let accounts,
           let account = accounts.first {
                await changeAccount(account, userProfile: nil, controller: controller)
        } else {
            controller?.present(NCAccountSetupView.viewController(controller: controller), animated: true)
        }
    }
}
