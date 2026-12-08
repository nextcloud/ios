// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import LucidBanner
import NextcloudKit
#if !EXTENSION
import NextcloudKitUI
#endif

@MainActor
func showErrorBanner(windowScene: UIWindowScene?,
                     error: NKError,
                     context: NCErrorContext = .generic) async {
    guard let text = error.userFriendlyMessage(for: context) else { return }

    nkLog(error: "Error shown for \(context): \(error.logDescription)")

#if !EXTENSION
    // Login offers the import itself; elsewhere the error repeats with every request until a certificate is fixed.
    if error.isClientCertificateError, context != .login {
        showClientCertificateBanner(windowScene: windowScene, error: error)
        return
    }
#endif

    await showErrorBanner(windowScene: windowScene,
                          title: context.failureTitle ?? "_error_",
                          text: text,
                          errorCode: error.errorCode)
}

@MainActor
func showErrorBanner(windowScene: UIWindowScene?,
                     title: String = "_error_",
                     text: String,
                     footnote: String? = nil,
                     errorCode: Int? = nil) async {
    guard let windowScene,
          let window = windowScene.resolvedWindow else {
        return
    }

#if !EXTENSION
    if isClientCertificateBannerShown(windowScene: windowScene) {
        return
    }

    if let errorCode,
       let controller = SceneManager.shared.getController(scene: windowScene) {
        if await !ErrorBannerGate.shared.shouldShow(errorCode: errorCode, account: controller.account) {
            return
        }
    }
#endif

    let banner = LucidBannerRegistry.shared.banner(for: windowScene)
    let horizontalLayout = horizontalLayoutBanner(bounds: window.bounds,
                                                  safeAreaInsets: window.safeAreaInsets,
                                                  idiom: window.traitCollection.userInterfaceIdiom)

    try? await Task.sleep(for: .seconds(0.5))

#if !EXTENSION
    if isClientCertificateBannerShown(windowScene: windowScene) {
        return
    }
#endif

    let payload = LucidBannerPayload(
        title: NSLocalizedString(title, comment: ""),
        subtitle: NSLocalizedString(text, comment: ""),
        footnote: NSLocalizedString(footnote ?? "", comment: ""),
        systemImage: "xmark.circle.fill",
        backgroundColor: Color(.systemBackground).opacity(0.4),
        textColor: Color(uiColor: .label),
        imageColor: Color(uiColor: .red),
        vPosition: .top,
        verticalMargin: 10,
        horizontalLayout: horizontalLayout,
        autoDismissAfter: NCGlobal.shared.dismissAfterSecond,
        swipeToDismiss: true,
    )

    banner.show(
        payload: payload,
        policy: .replace,
        onTap: { token, _ in
            banner.dismiss(for: token)
        }
    ) { state in
        ErrorBannerView(state: state)
    }
}

#if !EXTENSION

// MARK: - Client certificate

/// The client certificate banner shown in each scene and its account, so repeated errors don't show it again.
@MainActor private var clientCertificateBanners: [ObjectIdentifier: (token: Int, account: String)] = [:]

/// The server checks that run in each scene while its banner is up.
@MainActor private var clientCertificateRechecks: [ObjectIdentifier: Task<Void, Never>] = [:]

/// Scenes where the user is on the certificate page or adding an account; the banner waits until they are done.
@MainActor private var clientCertificateFixScenes: Set<ObjectIdentifier> = []

/// Scenes waiting to become active before they can show the banner.
@MainActor private var clientCertificatePendingScenes: Set<ObjectIdentifier> = []

/// Accounts that already got the banner for a 403 in this launch.
@MainActor private var clientCertificateRefusalAccounts: Set<String> = []

/// Shows a banner that blocks the app until the user adds a certificate or moves to another account.
/// A 403 alone may come from a firewall rather than a certificate check, so its banner can be dismissed and shows once per launch.
/// - Parameters:
///   - account: The account whose request failed; nil means the scene's active account.
///   - error: A client certificate error, or a 403 that may hide one.
@MainActor
func showClientCertificateBanner(windowScene: UIWindowScene?, account: String? = nil, error: NKError) {
    guard let windowScene,
          let window = windowScene.resolvedWindow,
          let controller = SceneManager.shared.getController(scene: windowScene),
          account == nil || account == controller.account,
          let tblAccount = NCManageDatabase.shared.getTableAccount(account: controller.account),
          let serverURL = URL(string: tblAccount.urlBase) else {
        return
    }

    let sceneID = ObjectIdentifier(windowScene)

    if clientCertificateFixScenes.contains(sceneID) {
        return
    }

    guard let isBlocking = clientCertificateBannerBlocks(for: error, account: tblAccount.account, refusedAccounts: clientCertificateRefusalAccounts) else { return }

    // LucidBanner drops banners of an inactive scene, e.g. behind Face ID or Control Center.
    if windowScene.activationState != .foregroundActive {
        guard clientCertificatePendingScenes.insert(sceneID).inserted else { return }

        Task {
            for await _ in NotificationCenter.default.notifications(named: UIScene.didActivateNotification, object: windowScene) {
                break
            }

            clientCertificatePendingScenes.remove(sceneID)
            showClientCertificateBanner(windowScene: windowScene, account: tblAccount.account, error: error)
        }

        return
    }

    let banner = LucidBannerRegistry.shared.banner(for: windowScene)

    if let shown = clientCertificateBanners[sceneID],
       shown.account == tblAccount.account,
       banner.currentHostView(for: shown.token) != nil {
        return
    }

    let horizontalLayout = horizontalLayoutBanner(bounds: window.bounds,
                                                  safeAreaInsets: window.safeAreaInsets,
                                                  idiom: window.traitCollection.userInterfaceIdiom)

    let accountName = tblAccount.alias.isEmpty ? tblAccount.displayName : tblAccount.alias
    let host = serverURL.host ?? tblAccount.urlBase
    let accountLabel = "\(accountName) · \(host)"
    let hasCertificate = NCClientIdentity.store.identity(forAccount: tblAccount.account).map { !$0.isMissing } ?? false
    let text = clientCertificateBannerText(for: error, hasCertificate: hasCertificate)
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
    if !isBlocking {
        clientCertificateRefusalAccounts.insert(tblAccount.account)
    }

    // Presents right away, so the banner counts as shown at once and no other banner's .replace can drop it from the queue.
    banner.dismissAll(animated: false)

    let token = banner.show(payload: payload, policy: .replace) { state in
        ErrorBannerView(state: state) {
            VStack(spacing: 8) {
                Button {
                    presentClientCertificateImport(account: tblAccount.account, serverURL: serverURL, reason: message, windowScene: windowScene, controller: controller)
                } label: {
                    Text(certificateTitle)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)

                // Side by side at equal width while the longer title fits on one line, stacked otherwise.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        clientCertificateAccountButtons(otherAccounts: otherAccounts, account: tblAccount.account, accountLabel: accountLabel, windowScene: windowScene, controller: controller, isSideBySide: true)
                    }

                    VStack(spacing: 8) {
                        clientCertificateAccountButtons(otherAccounts: otherAccounts, account: tblAccount.account, accountLabel: accountLabel, windowScene: windowScene, controller: controller, isSideBySide: false)
                    }
                }

                if !isBlocking {
                    Button {
                        dismissClientCertificateBanner(windowScene: windowScene)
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

    clientCertificateBanners[sceneID] = (token, account)
    clientCertificateRechecks[sceneID]?.cancel()
    clientCertificateRechecks[sceneID] = Task {
        await recheckClientCertificate(account: account, windowScene: windowScene)
    }
}

/// The banner blocks every touch and nothing else reaches the server meanwhile, so it checks the account itself.
@MainActor
private func recheckClientCertificate(account: String, windowScene: UIWindowScene) async {
    while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(15))

        guard !Task.isCancelled,
              isClientCertificateBannerShown(windowScene: windowScene) else {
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

/// Whether the banner for the error blocks the app, or nil when the account already got the dismissable banner of a 403 in this launch.
func clientCertificateBannerBlocks(for error: NKError, account: String, refusedAccounts: Set<String>) -> Bool? {
    let isBlocking = error.isClientCertificateError

    if !isBlocking, refusedAccounts.contains(account) {
        return nil
    }

    return isBlocking
}

/// A 403 isn't proof of a certificate problem, so its text only suggests one.
func clientCertificateBannerText(for error: NKError, hasCertificate: Bool) -> (title: String, message: String) {
    switch error.kind {
    case .clientCertificateRequired:
        return ("_client_certificate_required_", "_client_certificate_required_message_")
    case .clientCertificateRejected:
        return ("_client_certificate_rejected_", "_client_certificate_rejected_message_")
    default:
        return ("_client_certificate_access_refused_", hasCertificate ? "_client_certificate_access_refused_replace_message_" : "_client_certificate_access_refused_add_message_")
    }
}

/// Whether the blocking client certificate banner is up, which other banners must not replace.
@MainActor
func isClientCertificateBannerShown(windowScene: UIWindowScene) -> Bool {
    guard let shown = clientCertificateBanners[ObjectIdentifier(windowScene)] else { return false }

    return LucidBannerRegistry.shared.banner(for: windowScene).currentHostView(for: shown.token) != nil
}

/// Switch account, or Add account when there is no other one, and Remove account.
@MainActor
@ViewBuilder
private func clientCertificateAccountButtons(otherAccounts: [tableAccount], account: String, accountLabel: String, windowScene: UIWindowScene, controller: NCMainTabBarController, isSideBySide: Bool) -> some View {
    let accountTitle = clientCertificateAccountTitle(otherAccounts: otherAccounts)
    let removeTitle = NSLocalizedString("_remove_account_", comment: "")
    let titles = [accountTitle, removeTitle].compactMap { $0 }

    if let accountTitle, !otherAccounts.isEmpty {
        Menu {
            ForEach(otherAccounts, id: \.account) { other in
                Button {
                    dismissClientCertificateBanner(windowScene: windowScene)

                    Task {
                        await NCAccount().changeAccount(other.account, userProfile: nil, controller: controller)
                    }
                } label: {
                    Text(other.alias.isEmpty ? other.displayName : other.alias)
                    Text(URL(string: other.urlBase)?.host ?? "")
                }
            }
        } label: {
            clientCertificateButtonLabel(accountTitle, titles: titles, isSideBySide: isSideBySide)
        }
        .buttonStyle(.bordered)
    } else if let accountTitle {
        Button {
            beginClientCertificateFix(windowScene: windowScene)

            let setup = NCAccountSetupView.viewController(controller: controller) {
                endClientCertificateFix(windowScene: windowScene, account: account)
            }

            controller.topMostViewController().present(setup, animated: true)
        } label: {
            clientCertificateButtonLabel(accountTitle, titles: titles, isSideBySide: isSideBySide)
        }
        .buttonStyle(.bordered)
    }

    Button(role: .destructive) {
        removeClientCertificateAccount(account: account, accountLabel: accountLabel, windowScene: windowScene, controller: controller)
    } label: {
        clientCertificateButtonLabel(removeTitle, titles: titles, isSideBySide: isSideBySide)
    }
    .buttonStyle(.bordered)
}

private func clientCertificateAccountTitle(otherAccounts: [tableAccount]) -> String? {
    if !otherAccounts.isEmpty {
        return NSLocalizedString("_switch_account_", comment: "")
    }

    if !NCBrandOptions.shared.disable_multiaccount {
        return NSLocalizedString("_add_account_", comment: "")
    }

    return nil
}

/// Side by side, every label takes the width of the longest title, so the buttons stay equal and ViewThatFits stacks them when it doesn't fit.
private func clientCertificateButtonLabel(_ title: String, titles: [String], isSideBySide: Bool) -> some View {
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
@MainActor
private func removeClientCertificateAccount(account: String, accountLabel: String, windowScene: UIWindowScene, controller: NCMainTabBarController) {
    // The banner would cover the alert.
    beginClientCertificateFix(windowScene: windowScene)

    let alert = UIAlertController(title: NSLocalizedString("_want_delete_account_", comment: ""), message: accountLabel, preferredStyle: .alert)

    alert.addAction(UIAlertAction(title: NSLocalizedString("_remove_local_account_", comment: ""), style: .destructive) { _ in
        Task { @MainActor in
            await NCAccount().deleteAccount(account)

            clientCertificateFixScenes.remove(ObjectIdentifier(windowScene))

            // Removing an account closes other windows, and this one may be among them.
            for stale in SceneManager.shared.getControllers() where stale.account == account {
                let scene = SceneManager.shared.getWindowScene(controller: stale)

                dismissClientCertificateBanner(windowScene: scene)

                if let scene {
                    clientCertificateFixScenes.remove(ObjectIdentifier(scene))
                }

                await NCAccount().switchToFirstAvailableAccount(controller: stale)
            }
        }
    })

    alert.addAction(UIAlertAction(title: NSLocalizedString("_cancel_", comment: ""), style: .cancel) { _ in
        endClientCertificateFix(windowScene: windowScene, account: account)
    })

    controller.topMostViewController().present(alert, animated: true)
}

/// Removes the scene's client certificate banner.
/// - Parameters:
///   - onlyAccount: Removes the banner only if it belongs to this account.
///   - keepingAccount: Keeps the banner if it belongs to this account.
@MainActor
func dismissClientCertificateBanner(windowScene: UIWindowScene?, onlyAccount: String? = nil, keepingAccount: String? = nil) {
    guard let windowScene,
          let shown = clientCertificateBanners[ObjectIdentifier(windowScene)],
          onlyAccount == nil || shown.account == onlyAccount,
          shown.account != keepingAccount else {
        return
    }

    clientCertificateBanners.removeValue(forKey: ObjectIdentifier(windowScene))
    clientCertificateRechecks.removeValue(forKey: ObjectIdentifier(windowScene))?.cancel()

    let banner = LucidBannerRegistry.shared.banner(for: windowScene)

    if banner.currentHostView(for: shown.token) != nil {
        banner.dismiss()
    }
}

/// Hides the banner while the user fixes the certificate or adds an account.
@MainActor
func beginClientCertificateFix(windowScene: UIWindowScene?) {
    guard let windowScene else { return }

    clientCertificateFixScenes.insert(ObjectIdentifier(windowScene))
    dismissClientCertificateBanner(windowScene: windowScene)
}

/// Checks the server again, so the banner returns if the account is still active and its certificate still fails.
@MainActor
func endClientCertificateFix(windowScene: UIWindowScene?, account: String) {
    guard let windowScene else { return }

    clientCertificateFixScenes.remove(ObjectIdentifier(windowScene))

    guard let controller = SceneManager.shared.getController(scene: windowScene),
          controller.account == account,
          NCManageDatabase.shared.getTableAccount(account: account) != nil else {
        return
    }

    Task {
        await NCService().startRequestServicesServer(account: account, controller: controller)
    }
}

/// Opens the import sheet when the account has no certificate, otherwise the certificate page to replace it.
@MainActor
private func presentClientCertificateImport(account: String, serverURL: URL, reason: String, windowScene: UIWindowScene, controller: NCMainTabBarController) {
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
                endClientCertificateFix(windowScene: windowScene, account: account)
            }
        )
    } else {
        host.rootView = AnyView(
            NavigationStack {
                NCAccountSettingsView.clientCertificateSettings(account: account, serverURL: serverURL, onImport: { [weak host] in
                    host?.dismiss(animated: true)
                })
                .onDisappear {
                    endClientCertificateFix(windowScene: windowScene, account: account)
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

    beginClientCertificateFix(windowScene: windowScene)
    controller.topMostViewController().present(host, animated: true)
}

#endif

// MARK: - SwiftUI

struct ErrorBannerView<Actions: View>: View {
    @ObservedObject var state: LucidBannerState
    @ViewBuilder var actions: Actions

    var body: some View {
        let showTitle = !(state.payload.title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let showSubtitle = !(state.payload.subtitle?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let showFootnote = !(state.payload.footnote?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)

        containerView(state: state, coordinator: nil, allowMinimizeOnTap: false) {
            VStack(spacing: 15) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: state.payload.systemImage ?? "info.circle")
                        .applyBannerAnimation(state.payload.imageAnimation)
                        .font(.icon(26))
                        .foregroundStyle(state.payload.imageColor)

                    VStack(alignment: .leading, spacing: 7) {
                        if showTitle, let title = state.payload.title {
                            Text(title)
                                .cappedFont(.headline, maxDynamicType: .accessibility2)
                                .fontWeight(.semibold)
                                .multilineTextAlignment(.leading)
                                .truncationMode(.tail)
                                .foregroundStyle(state.payload.textColor)
                        }

                        if showSubtitle, let subtitle = state.payload.subtitle {
                            Text(subtitle)
                                .cappedFont(.subheadline, maxDynamicType: .accessibility1)
                                .multilineTextAlignment(.leading)
                                .truncationMode(.tail)
                                .foregroundStyle(state.payload.textColor)
                        }
                        if showFootnote, let footnote = state.payload.footnote {
                            Text(footnote)
                                .cappedFont(.footnote, maxDynamicType: .xxxLarge)
                                .multilineTextAlignment(.leading)
                                .truncationMode(.tail)
                                .foregroundStyle(state.payload.textColor)
                        }
                    }
                }

                if Actions.self != EmptyView.self {
                    actions
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

extension ErrorBannerView where Actions == EmptyView {
    init(state: LucidBannerState) {
        self.init(state: state) { EmptyView() }
    }
}

// MARK: - Preview

#Preview {
    ZStack {
        Text(
            Array(0...500)
                .map(String.init)
                .joined(separator: "  ")
            )
            .font(.system(size: 16, design: .monospaced))
            .foregroundStyle(.primary)
            .padding()

        let state = LucidBannerState(
            payload: LucidBannerPayload(
                title: "Error",
                subtitle: "Subtitle",
                footnote: "footnote",
                systemImage: "xmark.circle.fill",
                backgroundColor: Color(UIColor.red.withAlphaComponent(0.12)),
                textColor: Color(uiColor: .label),
                imageColor: Color(uiColor: .red)
            )
        )

        ErrorBannerView(state: state)
        .padding()
    }
}
