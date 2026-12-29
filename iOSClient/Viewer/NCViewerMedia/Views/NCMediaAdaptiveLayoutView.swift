// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit

/// Arranges the same media surface above the fold and independent controls below it.
/// Without an active horizontal division, the normal controls remain visible.
final class NCMediaAdaptiveLayoutView: UIView {
    private let mediaView: UIView
    private let normalControlsView: UIView
    private let makeAdaptiveControlsView: () -> UIView?
    private var adaptiveControlsView: UIView?
    private var foldSeparatorView: UIView?
    private var normalLayoutConstraints: [NSLayoutConstraint] = []

    /// Container eligibility. Image/video-cover paging disables it for unsupported media types.
    var isLayoutEnabled: Bool {
        didSet {
            guard isLayoutEnabled != oldValue else {
                return
            }
            if isLayoutEnabled {
                NSLayoutConstraint.deactivate(normalLayoutConstraints)
            }
            mediaView.translatesAutoresizingMaskIntoConstraints = isLayoutEnabled
            normalControlsView.translatesAutoresizingMaskIntoConstraints = isLayoutEnabled
            if !isLayoutEnabled {
                NSLayoutConstraint.activate(normalLayoutConstraints)
            }
            setNeedsLayout()
        }
    }

    /// On iPad, which has no fold, a large container still splits in half: media above, controls below.
    /// Set when the lower panel has content worth the space, such as the map of the pages.
    var splitsWithoutFold = false {
        didSet {
            if splitsWithoutFold != oldValue {
                setNeedsLayout()
            }
        }
    }

    /// Whether this container currently has a suitable active horizontal division.
    private(set) var isFoldedLayout = false
    /// Called after changing control visibility; owners update navigation and auto-hide behavior.
    var onLayoutModeChanged: ((Bool) -> Void)?

    init(
        mediaView: UIView,
        normalControlsView: UIView,
        isLayoutEnabled: Bool = true,
        adaptiveControlsView: @escaping () -> UIView?
    ) {
        self.mediaView = mediaView
        self.normalControlsView = normalControlsView
        self.makeAdaptiveControlsView = adaptiveControlsView
        self.isLayoutEnabled = isLayoutEnabled

        super.init(frame: .zero)

        mediaView.translatesAutoresizingMaskIntoConstraints = isLayoutEnabled
        normalControlsView.translatesAutoresizingMaskIntoConstraints = isLayoutEnabled
        addSubview(mediaView)
        addSubview(normalControlsView)

        normalLayoutConstraints = [
            mediaView.leadingAnchor.constraint(equalTo: leadingAnchor),
            mediaView.trailingAnchor.constraint(equalTo: trailingAnchor),
            mediaView.topAnchor.constraint(equalTo: topAnchor),
            mediaView.bottomAnchor.constraint(equalTo: bottomAnchor),

            normalControlsView.leadingAnchor.constraint(equalTo: leadingAnchor),
            normalControlsView.trailingAnchor.constraint(equalTo: trailingAnchor),
            normalControlsView.topAnchor.constraint(equalTo: topAnchor),
            normalControlsView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ]
        if !isLayoutEnabled {
            NSLayoutConstraint.activate(normalLayoutConstraints)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()

        var divisionFrames: [CGRect] = []
        if #available(iOS 27.1, *), isLayoutEnabled {
            // Reading here lets UIKit track changes even when the bounds stay the same.
            divisionFrames = reservedRegions(kind: .division)
                .filter(\.isActive)
                .map(\.frame)
        }

        updateLayout(divisionFrames: divisionFrames)
    }

    /// In DUO, touches in the information panel belong to its scroll view and map.
    func allowsDismissGesture(at point: CGPoint) -> Bool {
        !isFoldedLayout || mediaView.frame.contains(point)
    }

    func updateLayout(divisionFrames: [CGRect]) {
        let activeDivisionFrames = isLayoutEnabled ? divisionFrames : []
        var division = activeDivisionFrames
            .map { bounds.intersection($0) }
            .first { frame in
                !frame.isNull &&
                    frame.width >= bounds.width - 1 &&
                    frame.width > frame.height &&
                    frame.height > 0 &&
                    frame.minY > bounds.minY &&
                    frame.maxY < bounds.maxY
            }
        // An iPad has room for both halves and no fold to ask for them. A foldable iPhone opened flat
        // stays full screen: there, folding is how the user asks for the lower half.
        // Portrait stacks them. Landscape puts them side by side like a split view: the controls, where the
        // user picks, in a narrower column on the left, and the media on the right.
        // A zero-size division draws no separator.
        let hasFold = division != nil
        if !hasFold, isLayoutEnabled, splitsWithoutFold, traitCollection.userInterfaceIdiom == .pad,
           traitCollection.horizontalSizeClass == .regular, bounds.height >= 700 {
            division = bounds.width > bounds.height
                ? CGRect(x: bounds.minX + bounds.width * 0.4, y: bounds.minY, width: 0, height: bounds.height)
                : CGRect(x: bounds.minX, y: bounds.midY, width: bounds.width, height: 0)
        }

        if isLayoutEnabled {
            if division != nil, adaptiveControlsView == nil, let controlsView = makeAdaptiveControlsView() {
                controlsView.translatesAutoresizingMaskIntoConstraints = true
                controlsView.isHidden = true
                controlsView.clipsToBounds = true
                addSubview(controlsView)
                adaptiveControlsView = controlsView
            }
            normalControlsView.frame = bounds
        }

        // Keep the normal layout usable if the adaptive controls cannot be supplied.
        let foldedDivision = adaptiveControlsView != nil ? division : nil
        if let division = foldedDivision {
            if division.width == 0 {
                adaptiveControlsView?.frame = CGRect(x: bounds.minX, y: bounds.minY, width: division.minX - bounds.minX, height: bounds.height)
                mediaView.frame = CGRect(x: division.maxX, y: bounds.minY, width: bounds.maxX - division.maxX, height: bounds.height)
            } else {
                mediaView.frame = CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: division.minY - bounds.minY)
                adaptiveControlsView?.frame = CGRect(x: bounds.minX, y: division.maxY, width: bounds.width, height: bounds.maxY - division.maxY)
            }
            if hasFold, foldSeparatorView == nil {
                let separator = NCFoldSeparator.makeContentView()
                addSubview(separator)
                foldSeparatorView = separator
            }
            foldSeparatorView?.frame = CGRect(x: bounds.minX, y: division.midY - NCFoldSeparator.height / 2,
                                               width: bounds.width, height: NCFoldSeparator.height)
        } else if isLayoutEnabled {
            mediaView.frame = bounds
            adaptiveControlsView?.frame = bounds
        }

        let isFolded = foldedDivision != nil
        // Only a real fold gets the separator, also when the same view later splits without one.
        foldSeparatorView?.isHidden = !(isFolded && hasFold && ncViewerShowsFoldSeparator)
        guard isFoldedLayout != isFolded else {
            return
        }

        normalControlsView.isHidden = isFolded
        adaptiveControlsView?.isHidden = !isFolded
        isFoldedLayout = isFolded
        onLayoutModeChanged?(isFolded)
    }
}
