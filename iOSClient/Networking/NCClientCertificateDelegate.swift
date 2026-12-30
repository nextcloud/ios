// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import NextcloudKit
import NextcloudKitUI
import UIKit

/// The app's accounts and account actions for NextcloudKit's client certificate banner.
final class NCClientCertificateDelegate: ClientCertificateBannerDelegate {
    static let shared = NCClientCertificateDelegate()

    nonisolated func allAccounts() -> [(account: String, serverURL: URL)] {
        NCManageDatabase.shared.getAllTableAccount().compactMap { tblAccount in
            URL(string: tblAccount.urlBase).map { (tblAccount.account, $0) }
        }
    }

    func activeAccount(in windowScene: UIWindowScene) -> String? {
        SceneManager.shared.getController(scene: windowScene)?.account
    }

    func displayName(of account: String) -> String {
        guard let tblAccount = NCManageDatabase.shared.getTableAccount(account: account) else { return account }

        // Accounts restored from the backup file have no display name yet.
        return [tblAccount.alias, tblAccount.displayName].first { !$0.isEmpty } ?? tblAccount.user
    }

    func switchAccount(to account: String, in windowScene: UIWindowScene) {
        Task {
            await NCAccount().changeAccount(account, userProfile: nil, controller: SceneManager.shared.getController(scene: windowScene))
        }
    }

    func removeAccount(_ account: String) async {
        await NCAccount().deleteAccount(account)
        ClientCertificateBanner.shared.dismiss(account: account)

        for controller in SceneManager.shared.getControllers() where controller.account == account {
            await NCAccount().switchToFirstAvailableAccount(controller: controller)
        }
    }

    var canAddAccount: Bool {
        !NCBrandOptions.shared.disable_multiaccount
    }

    func addAccount(in windowScene: UIWindowScene, onClose: @escaping @MainActor () -> Void) {
        guard let controller = SceneManager.shared.getController(scene: windowScene) else { return onClose() }

        controller.topMostViewController().present(NCAccountSetupView.viewController(controller: controller, onClose: onClose), animated: true)
    }

    func checkServer(of account: String, in windowScene: UIWindowScene) async {
        guard let controller = SceneManager.shared.getController(scene: windowScene) else { return }

        // Without the banner, the user just changed the certificate. Photos can upload only for an account without one.
        if #available(iOS 27, *), !windowScene.showsClientCertificateBanner {
            Task {
                _ = await NCBackgroundUploadExtensionManager.shared.ensureEnabled()
            }
        }

        await NCService().startRequestServicesServer(account: account, controller: controller)
    }
}

extension UIWindowScene {
    /// Whether the client certificate banner is up, which other banners must not replace.
    var showsClientCertificateBanner: Bool {
        ClientCertificateBanner.shared.isShown(in: self)
    }
}
