// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

#if !EXTENSION

import SwiftUI
import LucidBanner
import NextcloudKit
import NextcloudKitUI

/// The banner asking for a client certificate, shown once per scene while its account's certificate fails.
@MainActor
final class NCClientCertificateBanner {
    static let shared = NCClientCertificateBanner()

    private struct SceneState {
        /// The banner shown and its account, so repeated errors don't show it again.
        var shown: (token: Int, account: String)?
        /// The server check that runs while the banner is up.
        var recheck: Task<Void, Never>?
        /// The user is on the certificate page or adding an account; the banner waits until they are done.
        var isFixing = false
        /// Waits for the scene to become active before it can show the banner.
        var pending: Task<Void, Never>?
    }

    private var scenes: [ObjectIdentifier: SceneState] = [:]

    /// Accounts that already got the banner for a 403 in this launch.
    private var refusedAccounts: Set<String> = []

    private var disconnectObserver: NSObjectProtocol?

    init() {
        disconnectObserver = NotificationCenter.default.addObserver(forName: UIScene.didDisconnectNotification, object: nil, queue: .main) { [weak self] notification in
            guard let windowScene = notification.object as? UIWindowScene else { return }

            MainActor.assumeIsolated {
                self?.sceneDidDisconnect(windowScene)
            }
        }
    }

    /// Shows a banner that blocks the app until the user adds a certificate or moves to another account.
    /// A 403 alone may come from a firewall rather than a certificate check, so its banner can be dismissed and shows once per launch.
    /// - Parameters:
    ///   - account: The account whose request failed; nil means the scene's active account.
    ///   - error: A client certificate error, or a 403 that may hide one.
    func show(windowScene: UIWindowScene?, account: String? = nil, error: NKError) {
        guard let windowScene,
              let window = windowScene.resolvedWindow,
              let controller = SceneManager.shared.getController(scene: windowScene),
              account == nil || account == controller.account,
              let tblAccount = NCManageDatabase.shared.getTableAccount(account: controller.account),
              let serverURL = URL(string: tblAccount.urlBase) else {
            return
        }

        let sceneID = ObjectIdentifier(windowScene)

        if scenes[sceneID]?.isFixing == true {
            return
        }

        guard blocks(for: error, account: tblAccount.account) != nil else { return }

        // LucidBanner drops banners of an inactive scene, e.g. behind Face ID or Control Center.
        if windowScene.activationState != .foregroundActive {
            guard scenes[sceneID]?.pending == nil else { return }

            let account = tblAccount.account

            scenes[sceneID, default: SceneState()].pending = Task { [weak self] in
                for await _ in NotificationCenter.default.notifications(named: UIScene.didActivateNotification, object: windowScene) {
                    break
                }

                guard !Task.isCancelled, let self else { return }

                self.scenes[sceneID]?.pending = nil
                self.show(windowScene: windowScene, account: account, error: error)
            }

            return
        }

        let banner = LucidBannerRegistry.shared.banner(for: windowScene)

        if let shown = scenes[sceneID]?.shown,
           shown.account == tblAccount.account,
           banner.currentHostView(for: shown.token) != nil {
            return
        }

        guard let isBlocking = willShow(for: error, account: tblAccount.account) else { return }

        let horizontalLayout = horizontalLayoutBanner(bounds: window.bounds,
                                                      safeAreaInsets: window.safeAreaInsets,
                                                      idiom: window.traitCollection.userInterfaceIdiom)

        let accountName = tblAccount.alias.isEmpty ? tblAccount.displayName : tblAccount.alias
        let host = serverURL.host ?? tblAccount.urlBase
        let accountLabel = "\(accountName) · \(host)"
        let hasCertificate = NCClientIdentity.store.identity(forAccount: tblAccount.account).map { !$0.isMissing } ?? false
        let text = Self.text(for: error, hasCertificate: hasCertificate)
        let message = NSLocalizedString(text.message, comment: "")

        let payload = LucidBannerPayload(
            title: NSLocalizedString(text.title, comment: ""),
            subtitle: message,
            footnote: accountLabel,
            systemImage: "person.badge.key.fill",
            backgroundColor: Color(.systemBackground).opacity(0.4),
            textColor: Color(uiColor: .label),
            imageColor: Color(uiColor: .red),
            vPosition: .top,
            verticalMargin: 10,
            horizontalLayout: horizontalLayout,
            autoDismissAfter: 0,
            swipeToDismiss: !isBlocking,
            blocksTouches: isBlocking
        )

        let certificateTitle = NSLocalizedString(hasCertificate ? "_client_certificate_replace_" : "_client_certificate_add_", comment: "")
        let otherAccounts = NCManageDatabase.shared.getAllAccountOrderAlias().filter { $0.account != tblAccount.account }

        // Presents right away, so the banner counts as shown at once and no other banner's .replace can drop it from the queue.
        banner.dismissAll(animated: false)

        let token = banner.show(payload: payload, policy: .replace) { state in
            ErrorBannerView(state: state) {
                VStack(spacing: 8) {
                    Button {
                        self.presentImport(account: tblAccount.account, serverURL: serverURL, reason: message, windowScene: windowScene, controller: controller)
                    } label: {
                        Text(certificateTitle)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)

                    // Side by side at equal width while the longer title fits on one line, stacked otherwise.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            self.accountButtons(otherAccounts: otherAccounts, account: tblAccount.account, accountLabel: accountLabel, windowScene: windowScene, controller: controller, isSideBySide: true)
                        }

                        VStack(spacing: 8) {
                            self.accountButtons(otherAccounts: otherAccounts, account: tblAccount.account, accountLabel: accountLabel, windowScene: windowScene, controller: controller, isSideBySide: false)
                        }
                    }

                    if !isBlocking {
                        Button {
                            self.dismiss(windowScene: windowScene)
                        } label: {
                            Text(NSLocalizedString("_close_", comment: ""))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
            .onAppear {
                // LucidBanner makes its view one opaque element; VoiceOver needs the buttons in this modal banner.
                Task { @MainActor in
                    banner.currentHostView()?.isAccessibilityElement = false
                }
            }
        }

        let account = tblAccount.account

        scenes[sceneID, default: SceneState()].shown = (token, account)
        scenes[sceneID]?.recheck?.cancel()
        scenes[sceneID]?.recheck = Task { [weak self] in
            await self?.recheck(account: account, windowScene: windowScene)
        }
    }

    /// Whether the banner for the error blocks the app, or nil when the account already got the dismissable banner of a 403 in this launch.
    func blocks(for error: NKError, account: String) -> Bool? {
        let isBlocking = error.isClientCertificateError

        if !isBlocking, refusedAccounts.contains(account) {
            return nil
        }

        return isBlocking
    }

    /// Like ``blocks(for:account:)``, and remembers that the account got the banner of a 403.
    func willShow(for error: NKError, account: String) -> Bool? {
        guard let isBlocking = blocks(for: error, account: account) else { return nil }

        if !isBlocking {
            refusedAccounts.insert(account)
        }

        return isBlocking
    }

    /// A 403 isn't proof of a certificate problem, so its text only suggests one.
    nonisolated static func text(for error: NKError, hasCertificate: Bool) -> (title: String, message: String) {
        switch error.kind {
        case .clientCertificateRequired:
            return ("_client_certificate_required_", "_client_certificate_required_message_")
        case .clientCertificateRejected:
            return ("_client_certificate_rejected_", "_client_certificate_rejected_message_")
        default:
            return ("_client_certificate_access_refused_", hasCertificate ? "_client_certificate_access_refused_replace_message_" : "_client_certificate_access_refused_add_message_")
        }
    }

    /// Whether the banner is up, dismissable or not; other banners don't replace it.
    func isShown(windowScene: UIWindowScene) -> Bool {
        guard let shown = scenes[ObjectIdentifier(windowScene)]?.shown else { return false }

        return LucidBannerRegistry.shared.banner(for: windowScene).currentHostView(for: shown.token) != nil
    }

    /// Removes the scene's banner.
    /// - Parameters:
    ///   - onlyAccount: Removes the banner only if it belongs to this account.
    ///   - keepingAccount: Keeps the banner if it belongs to this account.
    func dismiss(windowScene: UIWindowScene?, onlyAccount: String? = nil, keepingAccount: String? = nil) {
        guard let windowScene,
              let shown = scenes[ObjectIdentifier(windowScene)]?.shown,
              onlyAccount == nil || shown.account == onlyAccount,
              shown.account != keepingAccount else {
            return
        }

        let sceneID = ObjectIdentifier(windowScene)

        scenes[sceneID]?.shown = nil
        scenes[sceneID]?.recheck?.cancel()
        scenes[sceneID]?.recheck = nil

        let banner = LucidBannerRegistry.shared.banner(for: windowScene)

        if banner.currentHostView(for: shown.token) != nil {
            banner.dismiss()
        }
    }

    /// Hides the banner while the user fixes the certificate or adds an account.
    func beginFix(windowScene: UIWindowScene?) {
        guard let windowScene else { return }

        scenes[ObjectIdentifier(windowScene), default: SceneState()].isFixing = true
        dismiss(windowScene: windowScene)
    }

    /// Checks the server again, so the banner returns if the account is still active and its certificate still fails.
    func endFix(windowScene: UIWindowScene?, account: String) {
        guard let windowScene else { return }

        scenes[ObjectIdentifier(windowScene)]?.isFixing = false

        guard let controller = SceneManager.shared.getController(scene: windowScene),
              controller.account == account,
              NCManageDatabase.shared.getTableAccount(account: account) != nil else {
            return
        }

        Task {
            await NCService().startRequestServicesServer(account: account, controller: controller)
        }
    }

    /// Dismisses the banner and drops the scene's state, whether this runs before or after SceneDelegate's own dismiss.
    private func sceneDidDisconnect(_ windowScene: UIWindowScene) {
        dismiss(windowScene: windowScene)

        let state = scenes.removeValue(forKey: ObjectIdentifier(windowScene))

        state?.pending?.cancel()
        state?.recheck?.cancel()
    }

    /// Checks the account while the banner is up, so it goes away once the server accepts the account again.
    private func recheck(account: String, windowScene: UIWindowScene) async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(15))

            guard !Task.isCancelled,
                  isShown(windowScene: windowScene) else {
                return
            }

            guard windowScene.activationState == .foregroundActive,
                  let controller = SceneManager.shared.getController(scene: windowScene),
                  controller.account == account else {
                continue
            }

            // Its own task, so dismissing the banner on success doesn't cancel the services NCService runs next.
            await Task {
                await NCService().startRequestServicesServer(account: account, controller: controller)
            }.value
        }
    }

    /// Switch account, or Add account when there is no other one, and Remove account.
    @ViewBuilder
    private func accountButtons(otherAccounts: [tableAccount], account: String, accountLabel: String, windowScene: UIWindowScene, controller: NCMainTabBarController, isSideBySide: Bool) -> some View {
        let accountTitle = Self.accountTitle(otherAccounts: otherAccounts)
        let removeTitle = NSLocalizedString("_remove_account_", comment: "")
        let titles = [accountTitle, removeTitle].compactMap { $0 }

        if let accountTitle, !otherAccounts.isEmpty {
            Menu {
                ForEach(otherAccounts, id: \.account) { other in
                    Button {
                        self.dismiss(windowScene: windowScene)

                        Task {
                            await NCAccount().changeAccount(other.account, userProfile: nil, controller: controller)
                        }
                    } label: {
                        Text(other.alias.isEmpty ? other.displayName : other.alias)
                        Text(URL(string: other.urlBase)?.host ?? "")
                    }
                }
            } label: {
                Self.buttonLabel(accountTitle, titles: titles, isSideBySide: isSideBySide)
            }
            .buttonStyle(.bordered)
        } else if let accountTitle {
            Button {
                self.beginFix(windowScene: windowScene)

                let setup = NCAccountSetupView.viewController(controller: controller) {
                    self.endFix(windowScene: windowScene, account: account)
                }

                controller.topMostViewController().present(setup, animated: true)
            } label: {
                Self.buttonLabel(accountTitle, titles: titles, isSideBySide: isSideBySide)
            }
            .buttonStyle(.bordered)
        }

        Button(role: .destructive) {
            self.removeAccount(account: account, accountLabel: accountLabel, windowScene: windowScene, controller: controller)
        } label: {
            Self.buttonLabel(removeTitle, titles: titles, isSideBySide: isSideBySide)
        }
        .buttonStyle(.bordered)
    }

    private static func accountTitle(otherAccounts: [tableAccount]) -> String? {
        if !otherAccounts.isEmpty {
            return NSLocalizedString("_switch_account_", comment: "")
        }

        if !NCBrandOptions.shared.disable_multiaccount {
            return NSLocalizedString("_add_account_", comment: "")
        }

        return nil
    }

    /// Side by side, every label takes the width of the longest title, so the buttons stay equal and ViewThatFits stacks them when it doesn't fit.
    private static func buttonLabel(_ title: String, titles: [String], isSideBySide: Bool) -> some View {
        ZStack {
            if isSideBySide {
                ForEach(titles.indices, id: \.self) { index in
                    Text(titles[index]).hidden()
                }
            }

            Text(title)
        }
        .lineLimit(isSideBySide ? 1 : nil)
        .frame(maxWidth: .infinity)
    }

    /// Asks before removing the account, then switches to another one.
    private func removeAccount(account: String, accountLabel: String, windowScene: UIWindowScene, controller: NCMainTabBarController) {
        // The banner would cover the alert.
        beginFix(windowScene: windowScene)

        let alert = UIAlertController(title: NSLocalizedString("_want_delete_account_", comment: ""), message: accountLabel, preferredStyle: .alert)

        alert.addAction(UIAlertAction(title: NSLocalizedString("_remove_local_account_", comment: ""), style: .destructive) { _ in
            Task { @MainActor in
                await NCAccount().deleteAccount(account)

                self.scenes[ObjectIdentifier(windowScene)]?.isFixing = false

                // Removing an account closes other windows, and this one may be among them.
                for stale in SceneManager.shared.getControllers() where stale.account == account {
                    let scene = SceneManager.shared.getWindowScene(controller: stale)

                    self.dismiss(windowScene: scene)

                    if let scene {
                        self.scenes[ObjectIdentifier(scene)]?.isFixing = false
                    }

                    await NCAccount().switchToFirstAvailableAccount(controller: stale)
                }
            }
        })

        alert.addAction(UIAlertAction(title: NSLocalizedString("_cancel_", comment: ""), style: .cancel) { _ in
            self.endFix(windowScene: windowScene, account: account)
        })

        controller.topMostViewController().present(alert, animated: true)
    }

    /// Opens the import sheet when the account has no certificate, otherwise the certificate page to replace it.
    private func presentImport(account: String, serverURL: URL, reason: String, windowScene: UIWindowScene, controller: NCMainTabBarController) {
        let host = UIHostingController(rootView: AnyView(EmptyView()))

        if NCClientIdentity.store.identity(forAccount: account) == nil {
            host.rootView = AnyView(
                ClientCertificateImportView(store: NCClientIdentity.store, serverURL: serverURL, reason: reason) { [weak host] identity in
                    do {
                        try NextcloudKit.shared.bindClientIdentity(identity.fingerprint, account: account, serverURL: serverURL, store: NCClientIdentity.store)
                    } catch {
                        let alert = UIAlertController(title: NSLocalizedString("_error_", comment: ""), message: error.localizedDescription, preferredStyle: .alert)

                        alert.addAction(UIAlertAction(title: NSLocalizedString("_ok_", comment: ""), style: .default))
                        host?.present(alert, animated: true)

                        return
                    }

                    host?.dismiss(animated: true)

                    // Photos can upload only for an account without a client certificate.
                    if #available(iOS 27, *) {
                        Task {
                            _ = await NCBackgroundUploadExtensionManager.shared.ensureEnabled()
                        }
                    }
                }
                .onDisappear {
                    self.endFix(windowScene: windowScene, account: account)
                }
            )
        } else {
            host.rootView = AnyView(
                NavigationStack {
                    NCAccountSettingsView.clientCertificateSettings(account: account, serverURL: serverURL, onImport: { [weak host] in
                        host?.dismiss(animated: true)
                    })
                    .onDisappear {
                        self.endFix(windowScene: windowScene, account: account)
                    }
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(NSLocalizedString("_done_", comment: "")) { [weak host] in
                                host?.dismiss(animated: true)
                            }
                        }
                    }
                }
            )
        }

        host.isModalInPresentation = true

        beginFix(windowScene: windowScene)
        controller.topMostViewController().present(host, animated: true)
    }
}

#endif
