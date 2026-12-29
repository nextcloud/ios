// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

// The values of the relief, the press feedback and the selected state are in NCMediaViewerAppearance.swift.

/// The system slider cannot draw a sunken track or a raised thumb, so the adaptive progress rows use this one.
/// It takes the arguments of `Slider`, the played part follows `tint`, and VoiceOver gets a real `Slider`.
struct NCAdaptiveControlSlider: View {
    @Binding var value: Double
    var bounds: ClosedRange<Double> = 0...1
    var onEditingChanged: (Bool) -> Void = { _ in }

    @State private var isDragging = false

    init(value: Binding<Double>, in bounds: ClosedRange<Double> = 0...1, onEditingChanged: @escaping (Bool) -> Void = { _ in }) {
        _value = value
        self.bounds = bounds
        self.onEditingChanged = onEditingChanged
    }

    var body: some View {
        let thumb = UIColor.ncViewerAdaptiveSliderThumbSize
        let trackHeight = UIColor.ncViewerAdaptiveSliderTrackHeight
        let span = bounds.upperBound - bounds.lowerBound
        let fraction = span > 0 ? min(max((value - bounds.lowerBound) / span, 0), 1) : 0
        GeometryReader { geometry in
            let travel = max(geometry.size.width - thumb, 1)
            ZStack(alignment: .leading) {
                // Inner shadows mirror the relief of the controls, so the track looks carved into the island.
                Capsule()
                    .fill(
                        Color.ncViewerAdaptiveControlBackground
                            .shadow(.inner(color: .ncViewerAdaptiveControlShadow, radius: 2, x: 2, y: 2))
                            .shadow(.inner(color: .ncViewerAdaptiveControlHighlight, radius: 2, x: -2, y: -2))
                    )
                    .frame(height: trackHeight)
                Color(uiColor: .ncViewerAdaptiveSliderThumb)
                    .frame(width: thumb, height: thumb)
                    .ncAdaptiveControlSurface(shape: Circle())
                    .offset(x: travel * fraction)
                // The played part is drawn over the relief of the thumb, whose highlight would wash it out,
                // and the face of the thumb is drawn again over its end.
                Capsule()
                    .fill(.tint)
                    .frame(width: thumb / 2 + travel * fraction, height: trackHeight)
                Circle()
                    .fill(Color(uiColor: .ncViewerAdaptiveSliderThumb))
                    .frame(width: thumb, height: thumb)
                    .offset(x: travel * fraction)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        if !isDragging {
                            isDragging = true
                            onEditingChanged(true)
                        }
                        value = bounds.lowerBound + min(max((drag.location.x - thumb / 2) / travel, 0), 1) * span
                    }
                    .onEnded { _ in
                        isDragging = false
                        onEditingChanged(false)
                    }
            )
        }
        .frame(height: thumb)
        .accessibilityRepresentation {
            Slider(value: $value, in: bounds, onEditingChanged: onEditingChanged)
        }
    }
}
