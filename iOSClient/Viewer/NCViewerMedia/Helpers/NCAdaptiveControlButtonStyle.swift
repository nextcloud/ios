// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// Press feedback for a button drawn with `ncAdaptiveControlSurface(shape:)`: while it is held it loses
/// its relief, as a key that is pushed flush with the panel.
struct NCAdaptiveControlButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .environment(\.ncAdaptiveControlIsPressed, configuration.isPressed)
    }
}

extension ButtonStyle where Self == NCAdaptiveControlButtonStyle {
    static var ncAdaptiveControl: NCAdaptiveControlButtonStyle { NCAdaptiveControlButtonStyle() }
}
