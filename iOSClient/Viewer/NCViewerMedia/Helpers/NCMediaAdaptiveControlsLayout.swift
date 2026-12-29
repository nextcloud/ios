// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit

/// Shared lower-panel geometry. Colors belong to NCMediaViewerAppearance;
/// fold detection and upper/lower frames belong to NCMediaAdaptiveLayoutView.
/// These rules keep Previous/Next and the thumbnail lane aligned across media.
@MainActor
enum NCMediaAdaptiveControlsLayout {
    /// Gap between controls and outer margin; wide enough for the relief of the controls.
    static let spacing: CGFloat = 14
    /// Shared height for Close/Info/More and Previous/Next across all adaptive media.
    static let actionsHeight: CGFloat = 60
    /// Extra clearance above the Home indicator, in addition to the outer margin (`spacing`).
    static let thumbnailBottomInset: CGFloat = 25

    /// Previous/Next and the thumbnail lane are only shown when there is another file to go to.
    static func showsPaging(numberOfPages: Int) -> Bool {
        numberOfPages > 1
    }

    /// Matches the top action buttons, leaving a gap above the navigation row.
    /// The row shrinks in very small regions rather than exceeding available space.
    static func navigationHeight(availableHeight: CGFloat) -> CGFloat {
        min(max(0, availableHeight - spacing), actionsHeight)
    }

    /// Excludes outer margins, actions, thumbnails and the two inter-section gaps.
    static func middleHeight(panelHeight: CGFloat, isRegularWidth: Bool) -> CGFloat {
        max(0, panelHeight - actionsHeight - NCMediaViewerThumbnail.preferredHeight(isRegularWidth: isRegularWidth) - spacing * 4 - thumbnailBottomInset)
    }

    /// Footer has outer vertical margins and a gap between navigation and thumbnails.
    static func footerHeight(navigationHeight: CGFloat, isRegularWidth: Bool) -> CGFloat {
        navigationHeight + NCMediaViewerThumbnail.preferredHeight(isRegularWidth: isRegularWidth) + spacing * 3 + thumbnailBottomInset
    }
}
