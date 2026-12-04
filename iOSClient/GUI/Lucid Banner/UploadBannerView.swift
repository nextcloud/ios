// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2025 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import LucidBanner

@MainActor
func showUploadBanner(windowScene: UIWindowScene?,
                      payload: LucidBannerPayload,
                      allowMinimizeOnTap: Bool,
                      onButtonTap: (() -> Void)? = nil) -> (banner: LucidBanner?, token: Int?) {
    guard let windowScene,
          let window = windowScene.resolvedWindow else {
        return (nil, nil)
    }
    let horizontalLayout = horizontalLayoutBanner(bounds: window.bounds,
                                                  safeAreaInsets: window.safeAreaInsets,
                                                  idiom: window.traitCollection.userInterfaceIdiom)
    let banner = LucidBannerRegistry.shared.banner(for: windowScene)
    let bannerCoordinator = LucidBannerVariantCoordinator(banner: banner)
    var payload = payload

    payload.backgroundColor = Color(.systemBackground).opacity(0.4)
    payload.horizontalLayout = horizontalLayout

    let token = banner.show(
        payload: payload,
        policy: .replace) { state in
        UploadBannerView(state: state,
                         coordinator: bannerCoordinator,
                         allowMinimizeOnTap: allowMinimizeOnTap,
                         onButtonTap: onButtonTap)
    }

#if !EXTENSION
    if allowMinimizeOnTap {
        // Minimized pill: placed automatically away from the tab bar, the
        // navigation bar and the + button. When no spot is free, it shrinks
        // to the icon only (state.isCompact).
        bannerCoordinator.register(token: token) { _ in
            return .init(
                placement: .automatic,
                payloadUpdate: .init(
                    horizontalLayout: .centered(width: 100),
                    swipeToDismiss: false,
                    draggable: false
                ),
                compactPayloadUpdate: .init(
                    horizontalLayout: .centered(width: 56)
                )
            )
        }
        UploadBannerLayout.coordinator = bannerCoordinator
    }
#endif
    return (banner, token)
}

/// Keeps the coordinator of the last upload banner, so layout changes the
/// banner cannot observe (tab bar hidden or shown, tab switch) can re-place
/// the minimized pill.
@MainActor
enum UploadBannerLayout {
    static weak var coordinator: LucidBannerVariantCoordinator?

    /// Re-places the minimized pill once the current layout animation ends.
    static func notifyLayoutChanged() {
        guard coordinator != nil else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            coordinator?.notifyLayoutChanged(animated: true)
        }
    }
}

// MARK: - SwiftUI

struct UploadBannerView: View {
    @ObservedObject var state: LucidBannerState
    @State var trigger = true
    var coordinator: LucidBannerVariantCoordinator?
    let onButtonTap: (() -> Void)?
    let allowMinimizeOnTap: Bool
    let textColor = Color(.label)

    init(state: LucidBannerState, coordinator: LucidBannerVariantCoordinator?, allowMinimizeOnTap: Bool = false, onButtonTap: (() -> Void)? = nil) {
        self.state = state
        self.coordinator = coordinator
        self.allowMinimizeOnTap = allowMinimizeOnTap
        self.onButtonTap = onButtonTap
    }

    var body: some View {
        let showTitle = !(state.payload.title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let showSubtitle = !(state.payload.subtitle?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let showFootnote = !(state.payload.footnote?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)

        let isSuccess = (state.payload.stage == .success)
        let isError = (state.payload.stage == .error)
        let isButton = (state.payload.stage == .button)

        containerView(state: state, coordinator: coordinator, allowMinimizeOnTap: allowMinimizeOnTap) {
            if state.variant == .alternate {
                HStack(spacing: 5) {
                    Image(systemName: state.payload.systemImage ?? "arrow.up.circle")
                        .applyBannerAnimation(state.payload.imageAnimation)
                        .font(.icon(26))
                        .foregroundStyle(state.payload.imageColor)

                    if let p = state.payload.progress, !state.isCompact {
                        Text("\(Int(p * 100))%")
                            .cappedFont(.body, maxDynamicType: .accessibility2)
                            .monospacedDigit()
                            .foregroundStyle(state.payload.textColor)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
                .clipShape(Capsule())
            } else if isSuccess {
                 HStack(alignment: .center, spacing: 10) {
                     if #available(iOS 26, *) {
                         Image(systemName: "checkmark")
                             .font(.icon(30, weight: .semibold))
                             .foregroundStyle(.green)
                             .symbolEffect(.drawOn, isActive: trigger)
                             .task {
                                 try? await Task.sleep(for: .seconds(0.1))
                                 trigger = false
                             }
                     } else {
                         Image(systemName: "checkmark")
                             .font(.icon(30, weight: .semibold))
                             .foregroundStyle(.green)
                     }
                 }
                 .padding(.horizontal, 20)
                 .padding(.vertical, 20)
            } else if isError {
                VStack(spacing: 15) {
                    HStack(alignment: .center, spacing: 10) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.icon(30, weight: .semibold))
                            .foregroundStyle(.white)

                        VStack(alignment: .leading, spacing: 7) {
                            Text(state.payload.title ?? NSLocalizedString("_error_", comment: ""))
                                .cappedFont(.subheadline, maxDynamicType: .accessibility1)
                                .multilineTextAlignment(.leading)
                                .truncationMode(.tail)
                                .minimumScaleFactor(0.9)
                                .foregroundStyle(.white)
                            if showSubtitle, let subtitle = state.payload.subtitle {
                                Text(subtitle)
                                    .font(.subheadline)
                                    .multilineTextAlignment(.leading)
                                    .truncationMode(.tail)
                                    .foregroundStyle(.white)
                            }
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(spacing: 15) {
                    HStack(alignment: .top, spacing: 10) {
                        if let systemImage = state.payload.systemImage {
                            Image(systemName: systemImage)
                                .applyBannerAnimation(state.payload.imageAnimation)
                                .font(.icon(26))
                                .foregroundStyle(state.payload.imageColor)
                        }

                        VStack(alignment: .leading, spacing: 7) {
                            if showTitle, let title = state.payload.title {
                                Text(title)
                                    .cappedFont(.headline, maxDynamicType: .accessibility2)
                                    .fontWeight(.semibold)
                                    .multilineTextAlignment(.leading)
                                    .truncationMode(.tail)
                                    .minimumScaleFactor(0.9)
                                    .foregroundStyle(textColor)
                            }
                            if showSubtitle, let subtitle = state.payload.subtitle {
                                Text(subtitle)
                                    .cappedFont(.subheadline, maxDynamicType: .accessibility1)
                                    .multilineTextAlignment(.leading)
                                    .truncationMode(.tail)
                                    .foregroundStyle(textColor)
                            }
                            if showFootnote, let footnote = state.payload.footnote {
                                Text(footnote)
                                    .cappedFont(.footnote, maxDynamicType: .xxxLarge)
                                    .multilineTextAlignment(.leading)
                                    .truncationMode(.tail)
                                    .foregroundStyle(textColor)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    ProgressView(value: state.payload.progress ?? 0)
                        .tint(.accentColor)
                        .opacity(state.payload.progress == nil ? 0 : 1)
                        .animation(.easeInOut(duration: 0.2), value: state.payload.progress == nil)
                        .padding(.horizontal, 5)

                    if isButton {
                        VStack {
                            Button("_cancel_") {
                                onButtonTap?()
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(textColor)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 10)
                            .background(
                                Capsule()
                                    .stroke(.gray, lineWidth: 1)
                            )
                        }
                        .padding(15)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

// MARK: - Preview

#Preview {
    let payload = LucidBannerPayload(title: "Uploading…",
                                     subtitle: "Minimized style preview",
                                     systemImage: "arrowshape.up.circle",
                                     imageAnimation: .none,
                                     progress: 0.4,
                                     stage: .error)
    let state = LucidBannerState(payload: payload)
   // state.variant = .alternate

    return ZStack {
        Text(
            Array(0...500)
                .map(String.init)
                .joined(separator: "  ")
            )
            .font(.system(size: 16, design: .monospaced))
            .foregroundStyle(.primary)
            .padding()

        UploadBannerView(
            state: state,
            coordinator: nil,
            allowMinimizeOnTap: false
        )
        .padding()
    }
}
