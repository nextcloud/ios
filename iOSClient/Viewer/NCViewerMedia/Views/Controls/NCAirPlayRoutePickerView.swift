// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import AVKit
import SwiftUI

/// The system AirPlay button, shared by the audio and video controls.
struct NCAirPlayRoutePickerView: UIViewRepresentable {
    /// Lists video-capable receivers first. Audio playback passes `false`.
    var prioritizesVideoDevices = true

    func makeUIView(context: Context) -> AVRoutePickerView {
        let routePickerView = AVRoutePickerView()
        routePickerView.backgroundColor = .clear
        routePickerView.tintColor = .label
        routePickerView.activeTintColor = .label
        routePickerView.prioritizesVideoDevices = prioritizesVideoDevices
        return routePickerView
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) { }
}
