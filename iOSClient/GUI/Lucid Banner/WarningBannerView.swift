// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import LucidBanner
import NextcloudKit
import Alamofire

// MARK: - Show Banner

@MainActor
func showWarningBanner(windowScene: UIWindowScene?,
                       subtitle: String,
                       systemImage: String,
                       imageAnimation: LucidBanner.LucidBannerAnimationStyle,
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

    let payload = LucidBannerPayload(
        title: NSLocalizedString("_warning_", comment: ""),
        subtitle: NSLocalizedString(subtitle, comment: ""),
        systemImage: systemImage,
        imageAnimation: imageAnimation,
        backgroundColor: Color(.systemBackground).opacity(0.4),
        textColor: Color(uiColor: .label),
        imageColor: Color(uiColor: .systemOrange),
        vPosition: .top,
        verticalMargin: 10,
        horizontalLayout: horizontalLayout,
        autoDismissAfter: NCGlobal.shared.dismissAfterSecond,
        swipeToDismiss: true
    )

    banner.show(
        payload: payload,
        policy: .replace,
        onTap: { token, _ in
            banner.dismiss(for: token)
        }
    ) { state in
        WarningBannerView(state: state)
    }
}

// MARK: - SwiftUI

struct WarningBannerView: View {
    @ObservedObject var state: LucidBannerState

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
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Preview

#Preview("maintenance mode") {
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
                title: "_warning_",
                subtitle: "_maintenance_mode_",
                systemImage: "xmark.icloud.fill",
                imageAnimation: .none,
                backgroundColor: Color(UIColor.systemOrange.withAlphaComponent(0.12)),
                textColor: Color(uiColor: .label),
                imageColor: Color(uiColor: .systemOrange),
            )
        )

        BannerView(state: state)
        .padding()
    }
}

#Preview("creating db photo") {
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
                title: "_info_",
                subtitle: "_creating_db_photo_progress_",
                systemImage: "photo.on.rectangle.angled",
                imageAnimation: .none,
                backgroundColor: Color(UIColor.systemBlue.withAlphaComponent(0.12)),
                textColor: Color(uiColor: .label),
                imageColor: Color(uiColor: .systemBlue),
            )
        )

        BannerView(state: state)
        .padding()
    }
}
