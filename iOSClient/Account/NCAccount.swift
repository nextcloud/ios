// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2024 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import UIKit
import NextcloudKit
import NextcloudKitUI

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

    /// Binds the client certificate the login presented to the account, if that is stored.
    func bindClientCertificate(of context: AddAccountContext, account: String) async {
        guard await database.getTableAccountAsync(account: account) != nil else { return }

        do {
            try context.bindClientCertificate(to: account)
        } catch {
            // The login attempt still presents the certificate for a day; the account settings can import it again.
            nkLog(error: "Binding the client certificate to \(account) failed: \(error)")
        }
    }

    /// - Parameter context: Binds the client certificate the login presented to the server, once the account is stored.
    func createAccount(viewController: UIViewController, urlBase: String, user: String, password: String, context: AddAccountContext, controller: NCMainTabBarController?) async throws {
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

        // An account added again presents the certificate this login imported, if any, instead of the one bound to it before.
        await bindClientCertificate(of: context, account: account)

        let resultsGetUserProfile = await NextcloudKit.shared.getUserProfileAsync(account: account)

        guard resultsGetUserProfile.error == .success, let userProfile = resultsGetUserProfile.userProfile else {
            // A stored account goes on with the login it had before.
            if let tblAccount = await database.getTableAccountAsync(account: account) {
                Self.appendNextcloudKitSession(for: tblAccount)
            } else {
                NextcloudKit.shared.nkCommonInstance.nksessions.remove(account: account)
            }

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

        await bindClientCertificate(of: context, account: account)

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
            // After a first login nothing else starts the queue: it may have been created when the app was already active.
            await NCNetworkingProcess.shared.startTimer(interval: NCNetworkingProcess.shared.maxInterval)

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

    func deleteAccount(_ account: String, wipe: Bool = true, clientIdentity: NKClientIdentityRemoval = .delete) async {
        UIApplication.shared.allSceneSessionDestructionExceptFirst()
        let tblAccount = await database.getTableAccountAsync(predicate: NSPredicate(format: "account == %@", account))

        // Unsubscribing Push Notification & Domain
        if let tblAccount {
            await NCPushNotification.shared.unsubscribingNextcloudServerPushNotification(account: tblAccount.account, urlBase: tblAccount.urlBase)
            try? await FileProviderDomain().ensureDomainRemoved(userId: tblAccount.userId, urlBase: tblAccount.urlBase)
        }
        FileProviderFavoriteRanks.shared.removeAll(for: account)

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

        // Remove or keep the client certificate
        NCClientIdentity.store.accountRemoved(account, identity: clientIdentity)
        // Remove Account Server in Error
        NCNetworking.shared.removeServerErrorAccount(account)
        // Remove the labels found in the account's photos
        await NCMediaLabelIndex.shared.removeAccount(account)
        // Remove what was kept to find the account's duplicate photos
        await NCMediaDuplicateIndex.shared.removeAccount(account)
        // Stop offering the account to other apps
        _ = await updateAppsShareAccounts()

        ClientCertificateBanner.shared.dismiss(account: account)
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
            NCClientIdentity.store.accountRemoved(account)
        }

        if controller == nil {
            await switchToFirstAvailableAccount(controller: nil)
        } else if controller?.account != account {
            // The account menu still lists the removed account until it is rebuilt.
            await (controller?.currentNavigationController() as? NCMainNavigationController)?.setNavigationLeftItems()
        }

        // deleteAccount keeps only one window, maybe not the one that noticed the removal.
        for controller in SceneManager.shared.getControllers() where controller.account == account {
            await switchToFirstAvailableAccount(controller: controller)
        }
    }

    /// Checks the accounts that are not in use. They make almost no requests, so without this
    /// a remote wipe requested for one of them would never be noticed.
    func checkRemoteUsers(except activeAccount: String, controller: NCMainTabBarController?) async {
        guard let accounts = await database.getAccountsAsync() else {
            return
        }
        for account in accounts where account != activeAccount {
            await checkRemoteUser(account: account, controller: controller)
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
        } else if let controller, !NCAccountSetupView.isShown(in: controller.window) {
            // UIKit doesn't present on a controller that still shows a sheet.
            controller.dismiss(animated: false)
            controller.present(NCAccountSetupView.viewController(controller: controller), animated: true)
        }
    }
}
