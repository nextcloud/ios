// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import UIKit
import NextcloudKit

// Appearance entry point for shared viewer backgrounds and adaptive control colors.
// Change the policy here rather than adding layout-specific colors in consuming views.
// See README.md, "Changing colors and appearance", for the consumer map and checks.

// MARK: - Viewer Background Style

/// A background choice, separate from layout geometry and the visibility of navigation.
enum NCViewerBackgroundStyle {
    case system
    case black
    case white
    case custom(UIColor)
}

// MARK: - UIColor Viewer Background

extension UIColor {
    static func ncViewerBackground(_ style: NCViewerBackgroundStyle = .system) -> UIColor {
        switch style {
        case .system:
            return .systemBackground
        case .black:
            return .black
        case .white:
            return .white
        case .custom(let color):
            return color
        }
    }
}

// MARK: - Color Viewer Background

extension Color {
    static func ncViewerBackground(_ style: NCViewerBackgroundStyle = .system) -> Color {
        Color(uiColor: .ncViewerBackground(style))
    }
}

// MARK: - Color Viewer Progress Tint

extension Color {
    /// Loading indicators stay visible on black; other backgrounds use the app accent.
    static func ncViewerProgressTint(_ style: NCViewerBackgroundStyle = .system) -> Color {
        switch style {
        case .black:
            return .white

        case .system,
             .white,
             .custom:
            return .accentColor
        }
    }
}

// MARK: - Viewer Background Resolution

/// Default viewer background. `.system` follows the inherited light/dark appearance.
func ncViewerBackgroundStyle(for metadata: NCMediaViewerItem?) -> NCViewerBackgroundStyle {
    .system
}

// MARK: - Viewer Chrome-Aware Background Resolution

/// Shared by normal and folded content: hiding chrome makes the background black.
/// Folding only hides the traditional navigation bar; it does not change this policy
/// or `isChromeHidden`. The adaptive panel inherits this policy by default.
func ncViewerBackgroundStyle(for metadata: NCMediaViewerItem?, isChromeHidden: Bool) -> NCViewerBackgroundStyle {
    if isChromeHidden {
        return .black
    }

    return ncViewerBackgroundStyle(for: metadata)
}

// MARK: - Video Playback Background

/// Presented video playback uses black across both folded regions, independently
/// of appearance, chrome visibility and the paged preview's panel customization.
/// Unfolded playback retains the existing chrome-aware background policy.
func ncViewerVideoPlaybackBackgroundStyle(for metadata: NCMediaViewerItem?, isChromeHidden: Bool, isFoldedLayout: Bool) -> NCViewerBackgroundStyle {
    isFoldedLayout ? .black : ncViewerBackgroundStyle(for: metadata, isChromeHidden: isChromeHidden)
}

// MARK: - Adaptive Panel Background

/// Background of the lower paged-media panel only. The upper content and normal
/// layout do not use this entry. The panel has the color of its controls: their relief
/// comes from two shadows, which need a surface that is neither white nor black.
/// Return `contentStyle` to follow the standard viewer again.
/// Fullscreen AVPlayer/VLC retain their existing playback background.
func ncViewerAdaptivePanelBackgroundStyle(contentStyle: NCViewerBackgroundStyle) -> NCViewerBackgroundStyle {
    .custom(.ncViewerAdaptiveControlBackground)
}

/// Whether the line on the fold is drawn between the media and the lower panel.
/// It is off: the panel has its own color and rounded corners, which already mark the edge.
let ncViewerShowsFoldSeparator = false

// MARK: - Adaptive Control Appearance

/// Applied by the common adaptive lower panel so its SwiftUI and UIKit controls
/// contrast with the resolved background. System/custom backgrounds inherit appearance;
/// callers choosing a custom color must ensure it contrasts with the inherited palette.
func ncViewerAdaptiveControlsColorScheme(for style: NCViewerBackgroundStyle, inherited: ColorScheme) -> ColorScheme {
    switch style {
    case .black:
        return .dark
    case .white:
        return .light
    case .system, .custom:
        return inherited
    }
}

extension UIColor {
    // Adaptive controls only: edit these entries for the panel and island/button fill, labels and relief.
    // Keep the colors dynamic: resolving them here would freeze light/dark appearance.
    static var ncViewerAdaptiveControlBackground: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(red: 0.16, green: 0.17, blue: 0.19, alpha: 1) : UIColor(red: 0.90, green: 0.91, blue: 0.93, alpha: 1)
        }
    }
    static var ncViewerAdaptiveControlForeground: UIColor { .label }
    /// Raised relief: every control has the color of the panel, a highlight towards the top
    /// leading corner and a shadow towards the bottom trailing one. UIKit and SwiftUI use
    /// the same two dynamic colors and the same geometry.
    static var ncViewerAdaptiveControlHighlight: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor.white.withAlphaComponent(0.22) : UIColor.white.withAlphaComponent(0.95)
        }
    }
    static var ncViewerAdaptiveControlShadow: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor.black.withAlphaComponent(0.6) : UIColor(red: 0.62, green: 0.66, blue: 0.74, alpha: 0.65)
        }
    }
    /// Blur of the shadow and how far it is moved from the control: the offset gives the height
    /// of the control, the radius how soft its edge is.
    static var ncViewerAdaptiveControlReliefRadius: CGFloat { 5 }
    static var ncViewerAdaptiveControlReliefOffset: CGFloat { 6 }
    /// The same for the highlight, which stays closer to the control than the shadow so it does not spread.
    static var ncViewerAdaptiveControlHighlightRadius: CGFloat { 2 }
    static var ncViewerAdaptiveControlHighlightOffset: CGFloat { 2 }
    /// How far the relief reaches outside a control; containers that clip leave this much room.
    static var ncViewerAdaptiveControlReliefExtent: CGFloat { ncViewerAdaptiveControlReliefRadius + ncViewerAdaptiveControlReliefOffset }
    /// Top corners of the lower panel, next to the fold.
    static var ncViewerAdaptivePanelCornerRadius: CGFloat { 16 }
    /// Corners of a square button (Close, More, playback options) and of the file name.
    static var ncViewerAdaptiveButtonCornerRadius: CGFloat { 12 }
    /// Corners of an island: playback buttons, progress, Previous/Next, details and thumbnails.
    static var ncViewerAdaptiveIslandCornerRadius: CGFloat { 16 }
    /// Fill of the slider thumb: the control color in light appearance, a lighter graphite in dark
    /// appearance, where the relief alone does not set it apart from its island.
    static var ncViewerAdaptiveSliderThumb: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(red: 0.21, green: 0.22, blue: 0.25, alpha: 1) : .ncViewerAdaptiveControlBackground.resolvedColor(with: traits)
        }
    }
    /// Progress slider: diameter of its raised thumb and height of its sunken track.
    static var ncViewerAdaptiveSliderThumbSize: CGFloat { 26 }
    static var ncViewerAdaptiveSliderTrackHeight: CGFloat { 8 }
    /// Opacity of a control that cannot be used now, relief included.
    static var ncViewerAdaptiveControlDisabledOpacity: CGFloat { 0.45 }
    /// How much of its relief a button keeps while it is pressed (0 is flush with the panel, 1 does not move).
    static var ncViewerAdaptiveControlPressedRelief: CGFloat { 0.35 }
    /// Share of the relief an enabled option keeps: 0 is flush with the panel.
    static var ncViewerAdaptiveControlSelectedRelief: CGFloat { 0 }
    /// Blur and offset of the inner shadows that make an enabled option look pressed into the panel.
    static var ncViewerAdaptiveControlInsetDepth: CGFloat { 3 }
    /// How far the icon or text of a control moves towards its shadow while it is pressed in.
    static var ncViewerAdaptiveControlPressedShift: CGFloat { 1.5 }
    /// Thumbnail lane: share of the control relief the current thumbnail casts; the others sit in a
    /// well, with a rim of this width around the picture and inner shadows of this depth on the rim.
    static var ncViewerAdaptiveThumbnailRelief: CGFloat { 0.5 }
    static var ncViewerAdaptiveThumbnailRim: CGFloat { 3 }
    static var ncViewerAdaptiveThumbnailInsetDepth: CGFloat { 2 }
    /// How long a control takes to go down and to come back up.
    static var ncViewerAdaptiveControlPressDuration: TimeInterval { 0.12 }
}

extension Color {
    // SwiftUI forwards to the UIKit palette: do not define a second set of colors here.
    static var ncViewerAdaptiveControlBackground: Color { Color(uiColor: .ncViewerAdaptiveControlBackground) }
    static var ncViewerAdaptiveControlForeground: Color { Color(uiColor: .ncViewerAdaptiveControlForeground) }
    static var ncViewerAdaptiveControlHighlight: Color { Color(uiColor: .ncViewerAdaptiveControlHighlight) }
    static var ncViewerAdaptiveControlShadow: Color { Color(uiColor: .ncViewerAdaptiveControlShadow) }
}

extension SwiftUI.Shape where Self == RoundedRectangle {
    static var ncAdaptiveButton: RoundedRectangle { RoundedRectangle(cornerRadius: UIColor.ncViewerAdaptiveButtonCornerRadius) }
    static var ncAdaptiveIsland: RoundedRectangle { RoundedRectangle(cornerRadius: UIColor.ncViewerAdaptiveIslandCornerRadius) }
}

extension SwiftUI.Shape where Self == UnevenRoundedRectangle {
    static var ncAdaptivePanel: UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: UIColor.ncViewerAdaptivePanelCornerRadius, topTrailingRadius: UIColor.ncViewerAdaptivePanelCornerRadius)
    }
}

extension View {
    /// Shared adaptive fill and relief. Pass `.ncAdaptiveButton` or `.ncAdaptiveIsland` unless the control is round.
    func ncAdaptiveControlSurface<Surface: InsettableShape>(shape: Surface, isSelected: Bool = false) -> some View {
        modifier(NCAdaptiveControlSurface(shape: shape, isSelected: isSelected))
    }

    /// Clips like `clipped()`, but leaves room for the relief of the controls next to the given edges.
    func ncAdaptiveControlReliefClipped(_ edges: Edge.Set = .all) -> some View {
        padding(edges, UIColor.ncViewerAdaptiveControlReliefExtent)
            .clipped()
            .padding(edges, -UIColor.ncViewerAdaptiveControlReliefExtent)
    }

    /// Fades a control that cannot be used now; disabling it stays with the caller.
    func ncAdaptiveControlOpacity(isEnabled: Bool) -> some View {
        opacity(isEnabled ? 1 : UIColor.ncViewerAdaptiveControlDisabledOpacity)
    }
}

extension UIButton {
    /// The press feedback of `NCAdaptiveControlButtonStyle` for a UIKit button with a configuration.
    func ncApplyAdaptiveControlPressFeedback() {
        configurationUpdateHandler = { button in
            // The highlight is cast by a plain sublayer, which follows the transaction rather than the view animation.
            CATransaction.begin()
            CATransaction.setAnimationDuration(UIColor.ncViewerAdaptiveControlPressDuration)
            UIView.animate(withDuration: UIColor.ncViewerAdaptiveControlPressDuration, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                button.ncApplyAdaptiveControlRelief()
                // The icon sinks with its key.
                let shift = button.isHighlighted || button.isSelected ? UIColor.ncViewerAdaptiveControlPressedShift : 0
                button.imageView?.transform = CGAffineTransform(translationX: shift, y: shift)
            }
            CATransaction.commit()
        }
    }
}

extension UIView {
    /// The relief of `ncAdaptiveControlSurface(shape:)` for a UIKit control with its own fill.
    /// A layer has a single shadow, so the highlight is cast by a sublayer. Call it from
    /// `layoutSubviews`: it follows the bounds and resolves the dynamic colors.
    /// `scale` reduces the relief of a small control, such as a thumbnail.
    func ncApplyAdaptiveControlRelief(cornerRadius: CGFloat = UIColor.ncViewerAdaptiveButtonCornerRadius, scale: CGFloat = 1) {
        let name = "ncAdaptiveControlHighlight"
        let highlight: CALayer
        if let existing = layer.sublayers?.first(where: { $0.name == name }) {
            highlight = existing
        } else {
            highlight = CALayer()
            highlight.name = name
            layer.insertSublayer(highlight, at: 0)
        }
        // The sublayer sits above the view's own fill, so it repeats it to cover the inside of its shadow.
        highlight.frame = bounds
        highlight.cornerRadius = cornerRadius
        highlight.backgroundColor = UIColor.ncViewerAdaptiveControlBackground.resolvedColor(with: traitCollection).cgColor
        let path = UIBezierPath(roundedRect: bounds, cornerRadius: cornerRadius).cgPath
        // A pressed button loses its relief, like the SwiftUI surface.
        // A selected button (an enabled option) stays pressed in.
        let button = self as? UIButton
        let relief = button?.isSelected == true ? UIColor.ncViewerAdaptiveControlSelectedRelief : button?.isHighlighted == true ? UIColor.ncViewerAdaptiveControlPressedRelief : scale
        let casts: [(CALayer, UIColor, CGFloat, CGFloat)] = [
            (layer, .ncViewerAdaptiveControlShadow, UIColor.ncViewerAdaptiveControlReliefRadius, UIColor.ncViewerAdaptiveControlReliefOffset),
            (highlight, .ncViewerAdaptiveControlHighlight, UIColor.ncViewerAdaptiveControlHighlightRadius, -UIColor.ncViewerAdaptiveControlHighlightOffset)
        ]
        for (target, color, radius, offset) in casts {
            target.shadowPath = path
            target.shadowColor = color.resolvedColor(with: traitCollection).cgColor
            target.shadowOpacity = Float(relief)
            target.shadowRadius = radius * relief
            target.shadowOffset = CGSize(width: offset * relief, height: offset * relief)
        }
        ncApplyAdaptiveControlInset(isVisible: button?.isSelected == true, cornerRadius: cornerRadius)
    }

    /// Inner shadows, mirrored from the relief, for a control that stays pressed in. A layer has no
    /// inner shadow: each one is cast inwards by a frame around the control and clipped to its shape.
    func ncApplyAdaptiveControlInset(isVisible: Bool, cornerRadius: CGFloat, depth: CGFloat = UIColor.ncViewerAdaptiveControlInsetDepth) {
        let name = "ncAdaptiveControlInset"
        let inset: CALayer
        if let existing = layer.sublayers?.first(where: { $0.name == name }) {
            inset = existing
        } else if isVisible {
            inset = CALayer()
            inset.name = name
            inset.masksToBounds = true
            inset.addSublayer(CAShapeLayer())
            inset.addSublayer(CAShapeLayer())
        } else {
            return
        }
        // Above the background a button configuration adds, below the icon.
        if let icon = (self as? UIButton)?.imageView?.layer, icon.superlayer === layer {
            layer.insertSublayer(inset, below: icon)
        } else {
            layer.addSublayer(inset)
        }
        inset.frame = bounds
        inset.cornerRadius = cornerRadius
        inset.opacity = isVisible ? 1 : 0
        let frame = UIBezierPath(rect: bounds.insetBy(dx: -depth * 4, dy: -depth * 4))
        frame.append(UIBezierPath(roundedRect: bounds, cornerRadius: cornerRadius))
        let colors: [(UIColor, CGFloat)] = [(.ncViewerAdaptiveControlShadow, depth), (.ncViewerAdaptiveControlHighlight, -depth)]
        for (sublayer, (color, offset)) in zip(inset.sublayers ?? [], colors) {
            guard let shape = sublayer as? CAShapeLayer else { continue }
            shape.frame = inset.bounds
            shape.path = frame.cgPath
            shape.fillRule = .evenOdd
            // The frame has the color of the panel, or its edge would show as a dark line around the control.
            shape.fillColor = UIColor.ncViewerAdaptiveControlBackground.resolvedColor(with: traitCollection).cgColor
            shape.shadowColor = color.resolvedColor(with: traitCollection).cgColor
            shape.shadowOpacity = 1
            shape.shadowRadius = depth
            shape.shadowOffset = CGSize(width: offset, height: offset)
        }
    }
}

private struct NCMediaViewerFoldedLayoutKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Geometry/interaction state for folded content, not an appearance override.
    var mediaViewerIsFoldedLayout: Bool {
        get { self[NCMediaViewerFoldedLayoutKey.self] }
        set { self[NCMediaViewerFoldedLayoutKey.self] = newValue }
    }
}
