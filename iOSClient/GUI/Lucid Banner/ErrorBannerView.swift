// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import LucidBanner
import NextcloudKit

/// - Parameter account: The account whose request failed; nil means the scene's active account.
@MainActor
func showErrorBanner(windowScene: UIWindowScene?,
                     account: String? = nil,
                     error: NKError,
                     context: NCErrorContext = .generic) async {
    guard let text = error.userFriendlyMessage(for: context) else { return }

    nkLog(error: "Error shown for \(context): \(error.logDescription)")

#if !EXTENSION
    // Login offers the import itself; elsewhere the error repeats with every request until a certificate is fixed.
    if error.isClientCertificateError, context != .login {
        NCClientCertificateBanner.shared.show(windowScene: windowScene, account: account, error: error)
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
    if NCClientCertificateBanner.shared.isShown(windowScene: windowScene) {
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
    if NCClientCertificateBanner.shared.isShown(windowScene: windowScene) {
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
