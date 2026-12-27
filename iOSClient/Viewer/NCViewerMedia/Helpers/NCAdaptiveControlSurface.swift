// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

// The values of the relief, the press feedback and the selected state are in NCMediaViewerAppearance.swift.

/// A modifier rather than a function, because the relief follows the pressed state of the environment.
struct NCAdaptiveControlSurface<Surface: InsettableShape>: ViewModifier {
    let shape: Surface
    /// An enabled option: it stays pressed into the panel, with inner shadows mirrored from the relief.
    var isSelected = false
    @Environment(\.ncAdaptiveControlIsPressed) private var isPressed

    func body(content: Content) -> some View {
        let relief = isSelected ? UIColor.ncViewerAdaptiveControlSelectedRelief : isPressed ? UIColor.ncViewerAdaptiveControlPressedRelief : 1
        let inset = UIColor.ncViewerAdaptiveControlInsetDepth
        let shift = isPressed || isSelected ? UIColor.ncViewerAdaptiveControlPressedShift : 0
        // The inner shadows are always there and only fade in: switching the fill style when the control
        // is selected drew a wrong first frame, and an inner shadow without blur fills the whole shape.
        let insetFill = Color.ncViewerAdaptiveControlBackground
            .shadow(.inner(color: .ncViewerAdaptiveControlShadow, radius: inset, x: inset, y: inset))
            .shadow(.inner(color: .ncViewerAdaptiveControlHighlight, radius: inset, x: -inset, y: -inset))
        let radius = UIColor.ncViewerAdaptiveControlReliefRadius * relief
        let offset = UIColor.ncViewerAdaptiveControlReliefOffset * relief
        let highlightRadius = UIColor.ncViewerAdaptiveControlHighlightRadius * relief
        let highlightOffset = UIColor.ncViewerAdaptiveControlHighlightOffset * relief
        // The content is clipped before the background is added, so the shadows stay outside the clip.
        content.offset(x: shift, y: shift)
            .clipShape(shape)
            .background(
                shape.fill(Color.ncViewerAdaptiveControlBackground)
                    .shadow(color: .ncViewerAdaptiveControlShadow.opacity(relief), radius: radius, x: offset, y: offset)
                    .shadow(color: .ncViewerAdaptiveControlHighlight.opacity(relief), radius: highlightRadius, x: -highlightOffset, y: -highlightOffset)
                    .overlay(shape.fill(insetFill).opacity(isSelected ? 1 : 0))
            )
            .animation(.easeOut(duration: UIColor.ncViewerAdaptiveControlPressDuration), value: isPressed)
            .animation(.easeOut(duration: UIColor.ncViewerAdaptiveControlPressDuration), value: isSelected)
    }
}

extension EnvironmentValues {
    /// Set by `NCAdaptiveControlButtonStyle` while its button is held, read by the surface of its label.
    @Entry var ncAdaptiveControlIsPressed = false
}
