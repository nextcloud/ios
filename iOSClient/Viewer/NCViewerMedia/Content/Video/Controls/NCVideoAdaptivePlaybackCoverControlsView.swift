// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// Adaptive cover controls: graphics are independent; playback/download actions remain shared.
struct NCVideoAdaptivePlaybackCoverControlsView: View {
    let presentation: NCVideoPlaybackCoverPresentation

    var body: some View {
        if let downloadProgress = presentation.downloadProgress, presentation.isLoading, let onCancel = presentation.onCancel {
            NCVideoDownloadProgressButton(progress: downloadProgress, isAdaptive: true, onCancel: onCancel)
        } else {
            playControls
        }
    }

    private var playControls: some View {
        Button {
            guard presentation.isPlayEnabled else {
                return
            }

            presentation.onPlay()
        } label: {
            ZStack {
                if presentation.isLoading || presentation.isLaunchingPlayback {
                    ProgressView()
                        .controlSize(.large)
                        .tint(Color.ncViewerAdaptiveControlForeground)
                        .transition(.opacity)
                } else {
                    // Use the explicit palette color so the default button style does not substitute accent tint.
                    // The default style stays because .plain fades disabled content, like the loading spinner.
                    Image(systemName: "play.fill")
                        .font(.system(size: 36, weight: .regular))
                        .foregroundStyle(Color.ncViewerAdaptiveControlForeground.opacity(presentation.isPlayEnabled ? 1 : 0.35))
                        .transition(.opacity)
                }
            }
            .frame(width: 62, height: 62)
            .ncAdaptiveControlSurface(shape: Circle())
        }
        .disabled(!presentation.isPlayEnabled || presentation.isLoading || presentation.isLaunchingPlayback)
        .scaleEffect(presentation.isLaunchingPlayback ? 1.06 : 1)
        .animation(.easeInOut(duration: 0.18), value: presentation.isLoading)
        .animation(.easeInOut(duration: 0.14), value: presentation.isLaunchingPlayback)
        .accessibilityLabel(Text(NSLocalizedString("_play_", comment: "")))
    }
}
