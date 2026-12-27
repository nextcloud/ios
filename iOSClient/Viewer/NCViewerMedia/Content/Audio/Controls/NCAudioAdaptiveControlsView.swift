// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// Lower audio panel. Observes the existing player model; never owns player creation or loading.
struct NCAudioAdaptiveControlsView: View {
    var playbackProgressTint: Color = .accentColor
    @ObservedObject var playbackModel: NCAudioViewerModel
    let isSelected: Bool
    let canGoPrevious: Bool
    let canGoNext: Bool
    /// False with a single file: the row is left out and its room goes to the controls above.
    var showsPageNavigation = true
    let onPrevious: () -> Void
    let onNext: () -> Void

    var body: some View {
        GeometryReader { geometry in
            let navigationHeight = showsPageNavigation ? NCMediaAdaptiveControlsLayout.navigationHeight(availableHeight: geometry.size.height) : 0
            let playbackHeight = showsPageNavigation ? max(0, geometry.size.height - navigationHeight - NCMediaAdaptiveControlsLayout.spacing) : geometry.size.height
            VStack(spacing: NCMediaAdaptiveControlsLayout.spacing) {
                playbackControls(progressHeight: min(NCMediaAdaptiveControlsLayout.actionsHeight, max(0, playbackHeight - NCMediaAdaptiveControlsLayout.spacing)))
                    .frame(height: playbackHeight)
                    .background { Color.clear.contentShape(Rectangle()).gesture(pageSwipe) }
                    .ncAdaptiveControlReliefClipped()

                if showsPageNavigation {
                    HStack(spacing: NCMediaAdaptiveControlsLayout.spacing) {
                        pageButton(systemName: "chevron.left", title: "_previous_media_", isEnabled: canGoPrevious, action: onPrevious)
                        pageButton(systemName: "chevron.right", title: "_next_media_", isEnabled: canGoNext, action: onNext)
                    }
                    .frame(height: navigationHeight)
                    .simultaneousGesture(pageSwipe)
                }
            }
        }
        .foregroundStyle(Color.ncViewerAdaptiveControlForeground)
        .fontWeight(.bold)
        .tint(Color.ncViewerAdaptiveControlForeground)
    }

    private func playbackControls(progressHeight: CGFloat) -> some View {
        VStack(spacing: NCMediaAdaptiveControlsLayout.spacing) {
            HStack(spacing: NCMediaAdaptiveControlsLayout.spacing) {
                controlButton(systemName: "gobackward.10", title: "_seek_backward_10_", isEnabled: isSelected && playbackModel.duration > 0) {
                    playbackModel.seek(to: playbackModel.currentTime - 10)
                }
                controlButton(
                    systemName: playbackModel.isPlaying ? "pause.fill" : "play.fill",
                    title: playbackModel.isPlaying ? "_pause_" : "_play_", isEnabled: isSelected, action: playbackModel.togglePlayback
                )
                controlButton(systemName: "goforward.10", title: "_seek_forward_10_", isEnabled: isSelected && playbackModel.duration > 0) {
                    playbackModel.seek(to: playbackModel.currentTime + 10)
                }
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .simultaneousGesture(pageSwipe)

            // No page gesture on this row: horizontal drags seek within the current audio.
            HStack(spacing: NCMediaAdaptiveControlsLayout.spacing) {
                NCAdaptiveControlSlider(value: Binding(get: { playbackModel.currentTime }, set: { playbackModel.seek(to: $0) }), in: 0...max(playbackModel.duration, 1))
                    .tint(playbackProgressTint)
                    .disabled(!isSelected || playbackModel.duration <= 0)
                Text(playbackModel.remainingTimeText)
                    .font(.subheadline.monospacedDigit())
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, 12)
            .frame(height: progressHeight)
            .layoutPriority(1)
            .ncAdaptiveControlSurface(shape: .ncAdaptiveIsland)
        }
    }

    private var pageSwipe: some Gesture {
        DragGesture(minimumDistance: 30)
            .onEnded { value in
                let translation = value.translation
                guard abs(translation.width) >= 50, abs(translation.width) > abs(translation.height) else { return }
                if translation.width < 0, canGoNext {
                    onNext()
                } else if translation.width > 0, canGoPrevious {
                    onPrevious()
                }
            }
    }

    private func controlButton(systemName: String, title: String, isEnabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 44))
                .fontWeight(.regular)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ncAdaptiveControlSurface(shape: .ncAdaptiveIsland)
        }
        .buttonStyle(.ncAdaptiveControl)
        .disabled(!isEnabled)
        .ncAdaptiveControlOpacity(isEnabled: isEnabled)
        .accessibilityLabel(NSLocalizedString(title, comment: ""))
    }

    private func pageButton(systemName: String, title: String, isEnabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(NSLocalizedString(title, comment: ""), systemImage: systemName)
                .font(.subheadline)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ncAdaptiveControlSurface(shape: .ncAdaptiveIsland)
        }
        .buttonStyle(.ncAdaptiveControl)
        .disabled(!isEnabled)
        .ncAdaptiveControlOpacity(isEnabled: isEnabled)
    }

}

#if DEBUG
#Preview("Adaptive Audio - Controls") {
    return NCAudioAdaptiveControlsView(
        playbackModel: NCAudioViewerModel(),
        isSelected: true,
        canGoPrevious: true,
        canGoNext: true,
        onPrevious: {},
        onNext: {}
    )
    .frame(width: 430, height: 330)
    .background(Color.ncViewerBackground(.system))
}
#endif
