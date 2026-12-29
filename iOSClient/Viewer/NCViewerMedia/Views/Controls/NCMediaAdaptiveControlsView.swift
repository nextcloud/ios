// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import UIKit
import MapKit
import NextcloudKit

// MARK: - Lower panel composition

/// Common lower panel: buttons, replaceable media controls and a persistent thumbnail strip.
/// Keep thumbnail visibility outside the media-specific content and information panel.
struct NCMediaAdaptiveControlsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @ObservedObject var model: NCMediaViewerModel
    @ObservedObject var state: NCMediaAdaptiveControlsState
    let makeActionsView: () -> UIView

    var body: some View {
        let contentStyle = ncViewerBackgroundStyle(for: model.selectedMetadata, isChromeHidden: model.isChromeHidden)
        let backgroundStyle = ncViewerAdaptivePanelBackgroundStyle(contentStyle: contentStyle)
        VStack(spacing: NCMediaAdaptiveControlsLayout.spacing) {
            NCMediaAdaptiveActionsHost(
                makeActionsView: makeActionsView,
                // The map replaces the inline information of an image: offer it as a sheet.
                showsInformation: !state.mapPins.isEmpty && !isSelectedPageDeleted && model.selectedMetadata?.classFile == NKTypeClassFile.image.rawValue,
                showsFullScreen: !state.mapPins.isEmpty && model.selectedMetadata?.classFile == NKTypeClassFile.image.rawValue,
                showsAudioOptions: !isSelectedPageDeleted && model.selectedMetadata?.classFile == NKTypeClassFile.audio.rawValue,
                playbackOptions: model.playbackOptions,
                fileName: model.selectedMetadata.map { $0.fileNameView.isEmpty ? $0.fileName : $0.fileNameView } ?? "",
                tint: model.selectedMetadata.map { model.playbackProgressTint($0.account) } ?? .accentColor
            )
                .frame(height: NCMediaAdaptiveActionsView.preferredHeight)
                .layoutPriority(1)

            mediaControls
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ncAdaptiveControlReliefClipped()
                .contentShape(Rectangle())
                .simultaneousGesture(pageSwipe, including: isPageSwipeEnabled ? .all : .subviews)

            if showsPaging {
                NCMediaViewerThumbnailStrip(model: model, usesAdaptiveRelief: true)
                    .frame(maxWidth: .infinity)
                    .frame(height: NCMediaViewerThumbnail.preferredHeight(isRegularWidth: horizontalSizeClass == .regular))
                    .ncAdaptiveThumbnailIsland()
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
            }
        }
        .padding(NCMediaAdaptiveControlsLayout.spacing)
        .padding(.bottom, NCMediaAdaptiveControlsLayout.thumbnailBottomInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.ncViewerBackground(backgroundStyle), in: .ncAdaptivePanel)
        .foregroundStyle(Color.ncViewerAdaptiveControlForeground)
        .fontWeight(.bold)
        .tint(Color.ncViewerAdaptiveControlForeground)
        // The panel has its own color, but its appearance follows the content: when the media is on black
        // (hidden chrome, a video loading after auto-advance) the panel is dark too, as during video playback.
        .environment(\.colorScheme, ncViewerAdaptiveControlsColorScheme(for: contentStyle, inherited: colorScheme))
        // The adaptive footer reaches the lower region's bottom; keep top/side safe areas for actions.
        .ignoresSafeArea(.container, edges: .bottom)
    }

    private var showsPaging: Bool {
        NCMediaAdaptiveControlsLayout.showsPaging(numberOfPages: model.numberOfPages)
    }

    // Audio handles swipes locally outside its slider; keep this common gesture away from seeking.
    // Other media preserve information scrolling/map gestures and the action/thumbnail rows.
    private var isPageSwipeEnabled: Bool {
        state.isFoldedLayout && state.detailView == nil && model.numberOfPages > 1 && model.selectedMetadata?.classFile != NKTypeClassFile.audio.rawValue && model.selectedMetadata?.classFile != NKTypeClassFile.image.rawValue
    }

    private var pageSwipe: some Gesture {
        DragGesture(minimumDistance: 30)
            .onEnded { value in
                let translation = value.translation
                guard isPageSwipeEnabled,
                      model.pageTransition.isIdle,
                      abs(translation.width) >= 50,
                      abs(translation.width) > abs(translation.height) else { return }

                selectAdjacentPage(offset: translation.width < 0 ? 1 : -1)
            }
    }

    // Add media-specific lower controls here; the buttons and thumbnails stay shared.
    @ViewBuilder
    private var mediaControls: some View {
        if isSelectedPageDeleted {
            GeometryReader { geometry in
                let navigationHeight = NCMediaAdaptiveControlsLayout.navigationHeight(availableHeight: geometry.size.height)
                VStack(spacing: NCMediaAdaptiveControlsLayout.spacing) {
                    Spacer(minLength: 0)
                    if showsPaging {
                        NCMediaAdaptivePagingFooterView(model: model, navigationHeight: navigationHeight, onSelectPage: { index in
                            selectAdjacentPage(offset: index - model.selectedIndex)
                        })
                        .pageNavigation
                        .frame(height: navigationHeight)
                    }
                }
            }
        } else if let metadata = model.selectedMetadata, metadata.classFile == NKTypeClassFile.image.rawValue {
            NCImageAdaptiveControlsView(
                metadata: metadata,
                exif: state.imageInformation?.ocId == metadata.ocId ? state.imageInformation?.exif : nil,
                detailView: state.detailView?.metadata.ocId == metadata.ocId ? state.detailView : nil,
                canGoPrevious: model.selectedIndex > 0,
                canGoNext: model.selectedIndex < model.numberOfPages - 1,
                showsPageNavigation: showsPaging,
                onPrevious: { selectAdjacentPage(offset: -1) },
                onNext: { selectAdjacentPage(offset: 1) },
                mapPins: state.mapPins,
                mapInitialPosition: state.mapInitialPosition,
                onSelectPin: { ocIds, position in
                    // The model may have reordered or dropped pages, so look the page up by its id.
                    if let index = (0..<model.numberOfPages).first(where: { ocIds.contains(model.ocId(at: $0) ?? "") }) {
                        selectAdjacentPage(offset: index - model.selectedIndex)
                    } else {
                        // A pin of the map that is not one of the pages: its photos become the pages.
                        state.onSelectOtherPins?(ocIds, position)
                    }
                }
            )
        } else if let metadata = model.selectedMetadata, metadata.classFile == NKTypeClassFile.audio.rawValue {
            NCAudioAdaptiveControlsView(
                playbackProgressTint: model.playbackProgressTint(metadata.account),
                playbackModel: NCAudioViewerPlaybackRegistry.shared.model(for: metadata.ocId),
                isSelected: isSelectedAudioReady,
                canGoPrevious: model.selectedIndex > 0,
                canGoNext: model.selectedIndex < model.numberOfPages - 1,
                showsPageNavigation: showsPaging,
                onPrevious: { selectAdjacentPage(offset: -1) },
                onNext: { selectAdjacentPage(offset: 1) }
            )
        } else if let metadata = model.selectedMetadata, metadata.classFile == NKTypeClassFile.video.rawValue {
            GeometryReader { geometry in
                let navigationHeight = NCMediaAdaptiveControlsLayout.navigationHeight(availableHeight: geometry.size.height)
                VStack(spacing: NCMediaAdaptiveControlsLayout.spacing) {
                    Group {
                        if let controls = state.videoCoverControls(for: metadata.ocId) {
                            NCVideoAdaptivePlaybackCoverControlsView(presentation: controls)
                        } else {
                            Spacer(minLength: 0)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if showsPaging {
                        NCMediaAdaptivePagingFooterView(model: model, navigationHeight: navigationHeight, onSelectPage: { index in
                            selectAdjacentPage(offset: index - model.selectedIndex)
                        })
                        .pageNavigation
                        .frame(height: navigationHeight)
                    }
                }
            }
        } else {
            Spacer(minLength: 0)
        }
    }

    private var isSelectedPageDeleted: Bool {
        guard let page = model.selectedPageModel(), case .deleted = page.state else { return false }
        return true
    }

    private var isSelectedAudioReady: Bool {
        guard model.activePageIndex == model.selectedIndex,
              let page = model.selectedPageModel(), case .audio = page.state else { return false }
        return true
    }

    private func selectAdjacentPage(offset: Int) {
        guard state.isFoldedLayout, model.numberOfPages > 1, model.pageTransition.isIdle else { return }
        let sourceIndex = model.selectedIndex
        let index = sourceIndex + offset
        guard index >= 0, index < model.numberOfPages else { return }
        Task {
            guard state.isFoldedLayout, model.pageTransition.isIdle, model.selectedIndex == sourceIndex else { return }
            await model.displayPreviewPage(at: index)
        }
    }
}

// MARK: - Shared presentation state

/// Video cover registrations store media data and actions rather than rendered control views.
/// Ownership prevents neighboring or reused pages from removing the selected cover actions.
@MainActor
final class NCMediaAdaptiveControlsState: ObservableObject {
    @Published var detailView: NCMediaViewerDetailView?
    @Published var isFoldedLayout = false
    /// Retain only the visible image's EXIF; the model owns original downloads in the buffer.
    @Published var imageInformation: (ocId: String, exif: NCExifData)?
    /// Where photos were taken: the pages (a place) or more than the pages (every photo of the photo map).
    /// Set by callers that already know it; folded images then show a map instead of the information card.
    var mapPins: [(ocId: String, coordinate: CLLocationCoordinate2D)] = []
    /// Where the map opens, at which zoom; without it the map frames all its pins.
    var mapInitialPosition: (center: MKMapPoint, scale: Double)?
    /// Set when the map shows more photos than the pages: called for a pin whose photos are not pages.
    var onSelectOtherPins: ((_ ocIds: [String], _ position: (center: MKMapPoint, scale: Double)) -> Void)?
    /// iPad only: the user asked for the media full screen, so the viewer does not split for the map.
    @Published var isMapHidden = false
    private struct VideoCoverRegistration {
        let owner: UUID
        let controls: NCVideoPlaybackCoverPresentation
    }

    @Published private var videoCoverRegistrations: [String: VideoCoverRegistration] = [:]

    func videoCoverControls(for ocId: String) -> NCVideoPlaybackCoverPresentation? {
        videoCoverRegistrations[ocId]?.controls
    }

    func setVideoCoverControls(_ controls: NCVideoPlaybackCoverPresentation, for ocId: String, owner: UUID) {
        videoCoverRegistrations[ocId] = VideoCoverRegistration(owner: owner, controls: controls)
    }

    func removeVideoCoverControls(for ocId: String, owner: UUID) {
        guard videoCoverRegistrations[ocId]?.owner == owner else {
            return
        }
        videoCoverRegistrations.removeValue(forKey: ocId)
    }
}

// Paging cells have separate hosting controllers, so the context is injected into each page.
struct NCMediaAdaptiveCoverContext: Sendable {
    let state: NCMediaAdaptiveControlsState
    let ocId: String
}

private struct NCMediaAdaptiveCoverContextKey: EnvironmentKey {
    static let defaultValue: NCMediaAdaptiveCoverContext? = nil
}

extension EnvironmentValues {
    var mediaAdaptiveCoverContext: NCMediaAdaptiveCoverContext? {
        get { self[NCMediaAdaptiveCoverContextKey.self] }
        set { self[NCMediaAdaptiveCoverContextKey.self] = newValue }
    }
}

/// Standalone controls and a filename island, without a traditional navigation bar.
final class NCMediaAdaptiveActionsView: UIStackView {
    static var preferredHeight: CGFloat { NCMediaAdaptiveControlsLayout.actionsHeight }
    private let repeatButton = UIButton(type: .system)
    private let autoAdvanceButton = UIButton(type: .system)
    private let fileNameIsland = UIView()
    private let fileNameLabel = UILabel()
    private weak var playbackOptions: NCMediaPlaybackOptions?

    init(closeAction: UIAction, moreButton: UIButton, infoAction: UIAction? = nil, fullScreenAction: UIAction? = nil) {
        super.init(frame: .zero)
        axis = .horizontal
        alignment = .center
        distribution = .fill
        spacing = NCMediaAdaptiveControlsLayout.spacing
        layoutMargins = .zero
        isLayoutMarginsRelativeArrangement = true

        let closeButton = UIButton(type: .system)
        closeButton.setImage(UIImage(systemName: "xmark"), for: .normal)
        closeButton.accessibilityLabel = NSLocalizedString("_close_", comment: "")
        closeButton.addAction(closeAction, for: .touchUpInside)
        addArrangedSubview(closeButton)

        fileNameIsland.backgroundColor = .ncViewerAdaptiveControlBackground
        fileNameIsland.layer.cornerRadius = UIColor.ncViewerAdaptiveButtonCornerRadius
        fileNameLabel.font = .preferredFont(forTextStyle: .headline)
        fileNameLabel.textColor = .ncViewerAdaptiveControlForeground
        fileNameLabel.textAlignment = .natural
        fileNameLabel.numberOfLines = 2
        fileNameLabel.lineBreakMode = .byTruncatingTail
        fileNameLabel.adjustsFontForContentSizeCategory = true
        fileNameLabel.translatesAutoresizingMaskIntoConstraints = false
        fileNameIsland.addSubview(fileNameLabel)
        addArrangedSubview(fileNameIsland)
        NSLayoutConstraint.activate([
            fileNameIsland.heightAnchor.constraint(equalToConstant: Self.preferredHeight),
            fileNameLabel.leadingAnchor.constraint(equalTo: fileNameIsland.leadingAnchor, constant: 12),
            fileNameLabel.trailingAnchor.constraint(equalTo: fileNameIsland.trailingAnchor, constant: -12),
            fileNameLabel.topAnchor.constraint(equalTo: fileNameIsland.topAnchor),
            fileNameLabel.bottomAnchor.constraint(equalTo: fileNameIsland.bottomAnchor)
        ])

        if let infoAction {
            let infoButton = UIButton(type: .system)
            infoButton.setImage(UIImage(systemName: "info.circle"), for: .normal)
            infoButton.accessibilityLabel = NSLocalizedString("_info_", comment: "")
            infoButton.addAction(infoAction, for: .touchUpInside)
            addArrangedSubview(infoButton)
            informationButton = infoButton
        }
        if let fullScreenAction {
            let button = UIButton(type: .system)
            button.setImage(UIImage(systemName: "arrow.up.left.and.arrow.down.right"), for: .normal)
            button.accessibilityLabel = NSLocalizedString("_full_screen_", comment: "")
            button.addAction(fullScreenAction, for: .touchUpInside)
            button.isHidden = true
            addArrangedSubview(button)
            fullScreenButton = button
        }
        repeatButton.accessibilityLabel = NSLocalizedString("_repeat_current_media_", comment: "")
        repeatButton.addAction(UIAction { [weak self] _ in self?.playbackOptions?.toggleRepeat() }, for: .touchUpInside)
        repeatButton.isHidden = true
        addArrangedSubview(repeatButton)

        autoAdvanceButton.accessibilityLabel = NSLocalizedString("_play_next_media_automatically_", comment: "")
        autoAdvanceButton.addAction(UIAction { [weak self] _ in self?.playbackOptions?.toggleAutoAdvance() }, for: .touchUpInside)
        autoAdvanceButton.isHidden = true
        addArrangedSubview(autoAdvanceButton)

        moreButton.setImage(UIImage(systemName: "ellipsis"), for: .normal)
        addArrangedSubview(moreButton)
        for button in arrangedSubviews.compactMap({ $0 as? UIButton }) {
            var configuration = button.configuration ?? .plain()
            configuration.image = button.image(for: .normal)
            configuration.baseForegroundColor = .ncViewerAdaptiveControlForeground
            configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(weight: .bold)
            configuration.background.backgroundColor = .ncViewerAdaptiveControlBackground
            configuration.background.cornerRadius = UIColor.ncViewerAdaptiveButtonCornerRadius
            button.configuration = configuration
            button.ncApplyAdaptiveControlPressFeedback()
            NSLayoutConstraint.activate([
                button.heightAnchor.constraint(equalToConstant: Self.preferredHeight),
                button.widthAnchor.constraint(equalToConstant: Self.preferredHeight)
            ])
        }
    }

    /// Video places player-specific options before the filename and playback options after it.
    func insertVideoActions(playbackOptions: UIView, playerOptions: UIView) {
        insertArrangedSubview(playerOptions, at: 1)
        insertArrangedSubview(playbackOptions, at: arrangedSubviews.count - 1)
    }

    func setFileName(_ name: String) {
        if fileNameLabel.text != name { fileNameLabel.text = name }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // CALayer needs resolved colors and the final bounds; refresh the relief when appearance/layout changes.
        for control in arrangedSubviews where control === fileNameIsland || control is UIButton {
            control.ncApplyAdaptiveControlRelief()
        }
    }

    /// Keeps audio playback options after the filename without rebuilding the shared action row.
    /// The icon of an enabled option takes `tint`; the inherited `tintColor` is not used, as SwiftUI sets it on a hosted view.
    func configureAudioOptions(_ options: NCMediaPlaybackOptions?, tint: UIColor) {
        playbackOptions = options
        repeatButton.isHidden = options == nil
        autoAdvanceButton.isHidden = options == nil
        // An enabled option stays pressed in (see `ncApplyAdaptiveControlRelief`) and its icon takes the tint.
        let buttons = [
            (repeatButton, "repeat.1", options?.isRepeatEnabled == true),
            (autoAdvanceButton, "forward.end", options?.isAutoAdvanceEnabled == true)
        ]
        for (button, symbol, isEnabled) in buttons {
            let image = UIImage(systemName: symbol)
            button.configuration?.image = isEnabled ? image?.withTintColor(tint, renderingMode: .alwaysOriginal) : image
            button.isSelected = isEnabled
        }
    }

    private(set) var informationButton: UIButton?
    /// Leaves the split layout. Only an iPad needs it: a foldable iPhone is opened flat instead.
    private(set) var fullScreenButton: UIButton?

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private struct NCMediaAdaptiveActionsHost: UIViewRepresentable {
    let makeActionsView: () -> UIView
    let showsInformation: Bool
    let showsFullScreen: Bool
    let showsAudioOptions: Bool
    @ObservedObject var playbackOptions: NCMediaPlaybackOptions
    let fileName: String
    /// Colors the icon of an enabled option, like the played part of the progress bar.
    let tint: Color

    func makeUIView(context: Context) -> UIView {
        makeActionsView()
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        // Keep UIKit action colors in sync with the lower panel's SwiftUI appearance.
        uiView.overrideUserInterfaceStyle = context.environment.colorScheme == .dark ? .dark : .light
        // UIStackView removes the hidden image-only button from its layout and accessibility.
        guard let actions = uiView as? NCMediaAdaptiveActionsView else { return }
        actions.informationButton?.isHidden = !showsInformation
        actions.fullScreenButton?.isHidden = !(showsFullScreen && uiView.traitCollection.userInterfaceIdiom == .pad)
        actions.configureAudioOptions(showsAudioOptions ? playbackOptions : nil, tint: UIColor(tint))
        actions.setFileName(fileName)
    }
}

// MARK: - Stable paging bridge

/// Bridges SwiftUI controls into the shared container without replacing the paging host on folding.
/// Layout edits belong in the lower composition above; keep these hosts stable to preserve page state.
struct NCMediaAdaptiveLayoutHost: UIViewControllerRepresentable {
    let mediaView: NCMediaViewerPagingView
    let model: NCMediaViewerModel
    /// Observed so that hiding or showing the map lays the container out again.
    @ObservedObject var state: NCMediaAdaptiveControlsState
    let makeActionsView: () -> UIView
    let supportsAdaptiveLayout: Bool
    let onLayoutModeChanged: (Bool) -> Void

    private var adaptiveControlsView: NCMediaAdaptiveControlsView {
        NCMediaAdaptiveControlsView(model: model, state: state, makeActionsView: makeActionsView)
    }

    func makeUIViewController(context: Context) -> NCMediaAdaptiveLayoutController {
        NCMediaAdaptiveLayoutController(
            mediaView: mediaView,
            normalControlsView: NCImageControlsView(model: model),
            adaptiveControlsView: adaptiveControlsView,
            onLayoutModeChanged: onLayoutModeChanged
        )
    }

    func updateUIViewController(_ controller: NCMediaAdaptiveLayoutController, context: Context) {
        controller.mediaController.rootView = mediaView
        controller.normalControlsController.rootView = NCImageControlsView(model: model)
        controller.adaptiveControlsView = adaptiveControlsView
        controller.onLayoutModeChanged = onLayoutModeChanged
        controller.loadViewIfNeeded()
        controller.layoutView.isLayoutEnabled = supportsAdaptiveLayout
        // Only an image shows the map: any other page would split for a nearly empty lower half.
        controller.layoutView.splitsWithoutFold = !state.mapPins.isEmpty && !state.isMapHidden
            && model.selectedMetadata?.classFile == NKTypeClassFile.image.rawValue
    }
}

@MainActor
final class NCMediaAdaptiveLayoutController: UIViewController {
    let mediaController: UIHostingController<NCMediaViewerPagingView>
    let normalControlsController: UIHostingController<NCImageControlsView>
    private(set) var adaptiveControlsController: UIHostingController<NCMediaAdaptiveControlsView>?
    var adaptiveControlsView: NCMediaAdaptiveControlsView {
        didSet {
            adaptiveControlsController?.rootView = adaptiveControlsView
        }
    }
    var onLayoutModeChanged: (Bool) -> Void

    private var hasAttachedAdaptiveControls = false
    private lazy var normalControlsContainer = NCMediaNormalControlsContainerView(contentView: normalControlsController.view, model: normalControlsController.rootView.model)

    private(set) lazy var layoutView = NCMediaAdaptiveLayoutView(
        mediaView: mediaController.view,
        normalControlsView: normalControlsContainer,
        adaptiveControlsView: { [weak self] in
            guard let self else {
                return nil
            }
            let controller = UIHostingController(rootView: self.adaptiveControlsView)
            // The panel has rounded top corners: what shows behind them is the viewer background, not a white host.
            controller.view.backgroundColor = .clear
            self.addChild(controller)
            self.adaptiveControlsController = controller
            return controller.view
        }
    )

    init(
        mediaView: NCMediaViewerPagingView,
        normalControlsView: NCImageControlsView,
        adaptiveControlsView: NCMediaAdaptiveControlsView,
        onLayoutModeChanged: @escaping (Bool) -> Void
    ) {
        mediaController = UIHostingController(rootView: mediaView)
        normalControlsController = UIHostingController(rootView: normalControlsView)
        self.adaptiveControlsView = adaptiveControlsView
        self.onLayoutModeChanged = onLayoutModeChanged
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        // Match the normal pager's ignoresSafeArea: cover the area behind the transparent navbar.
        mediaController.safeAreaRegions = []
        addChild(mediaController)
        addChild(normalControlsController)
        mediaController.view.backgroundColor = .clear
        mediaController.view.clipsToBounds = true
        normalControlsController.view.backgroundColor = .clear
        view = layoutView
        mediaController.didMove(toParent: self)
        normalControlsController.didMove(toParent: self)
        layoutView.onLayoutModeChanged = { [weak self] isFolded in
            // Notify the outer SwiftUI host after UIKit has completed its layout pass.
            Task { @MainActor [weak self] in
                guard let self, self.layoutView.isFoldedLayout == isFolded else {
                    return
                }
                self.onLayoutModeChanged(isFolded)
            }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if let controller = adaptiveControlsController, controller.view.superview != nil,
           !hasAttachedAdaptiveControls {
            controller.didMove(toParent: self)
            hasAttachedAdaptiveControls = true
        }
    }
}

// Let gestures reach the image outside the thumbnail strip of the separate host.
private final class NCMediaNormalControlsContainerView: UIView {
    private let model: NCMediaViewerModel

    init(contentView: UIView, model: NCMediaViewerModel) {
        self.model = model
        super.init(frame: .zero)
        contentView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(contentView)
        NSLayoutConstraint.activate([
            contentView.leadingAnchor.constraint(equalTo: leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: trailingAnchor),
            contentView.topAnchor.constraint(equalTo: topAnchor),
            contentView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !model.isChromeHidden, model.numberOfPages > 1,
              point.y >= bounds.height - NCMediaViewerThumbnail.preferredHeight(isRegularWidth: traitCollection.horizontalSizeClass == .regular) - 40,
              point.y <= bounds.height - 40 else {
            return nil
        }
        return super.hitTest(point, with: event)
    }
}

// MARK: - Complete adaptive panel previews

#if DEBUG
#Preview("Image - Light") {
    NCMediaAdaptiveControlsView.previewPanel(classFile: NKTypeClassFile.image.rawValue).preferredColorScheme(.light)
}

#Preview("Image - Dark") {
    NCMediaAdaptiveControlsView.previewPanel(classFile: NKTypeClassFile.image.rawValue).preferredColorScheme(.dark)
}

#Preview("Audio - Light") {
    NCMediaAdaptiveControlsView.previewPanel(classFile: NKTypeClassFile.audio.rawValue).preferredColorScheme(.light)
}

#Preview("Audio - Dark") {
    NCMediaAdaptiveControlsView.previewPanel(classFile: NKTypeClassFile.audio.rawValue).preferredColorScheme(.dark)
}

#Preview("Video Cover - Light") {
    NCMediaAdaptiveControlsView.previewPanel(classFile: NKTypeClassFile.video.rawValue).preferredColorScheme(.light)
}

#Preview("Video Cover - Dark") {
    NCMediaAdaptiveControlsView.previewPanel(classFile: NKTypeClassFile.video.rawValue).preferredColorScheme(.dark)
}

#Preview("Video Cover - Loading") {
    NCMediaAdaptiveControlsView.previewPanel(classFile: NKTypeClassFile.video.rawValue, isLoading: true).preferredColorScheme(.dark)
}

#Preview("Deleted Image - Adaptive Controls") {
    NCMediaAdaptiveControlsView.previewPanel(classFile: NKTypeClassFile.image.rawValue, isDeleted: true).preferredColorScheme(.light)
}

#Preview("Video - AVPlayer Controls", traits: .fixedLayout(width: 600, height: 400)) {
    NCMediaAdaptiveControlsView.previewVideoControls(mode: .pictureInPicture)
}

#Preview("Video - VLC Controls", traits: .fixedLayout(width: 600, height: 400)) {
    NCMediaAdaptiveControlsView.previewVideoControls(mode: .vlcTracks)
}

private extension NCMediaAdaptiveControlsView {
    static func previewVideoControls(mode: NCVideoControlsTopActionsMode) -> UIView {
        let model = NCMediaViewerPreviewLoader.makeModel(classFile: NKTypeClassFile.video.rawValue)
        let controls = NCVideoAdaptiveControlsView(state: NCVideoControlsState())
        controls.configureAdaptiveActions(closeAction: UIAction { _ in }, moreButton: UIButton(type: .system))
        controls.setTopActionsMode(mode)
        controls.configurePaging(model: model, onSelectPage: { _ in })
        controls.setFileName("Waterfall.mp4")
        controls.updatePlayPauseButton(isPlaying: true)
        controls.updateProgress(progress: 0.42, elapsedText: "1:24", remainingText: "−2:31")
        controls.backgroundColor = .black
        controls.isUserInteractionEnabled = false
        controls.frame = CGRect(x: 0, y: 0, width: 600, height: 400)
        return controls
    }

    static func previewPanel(classFile: String, isLoading: Bool = false, isDeleted: Bool = false) -> some View {
        let model = NCMediaViewerPreviewLoader.makeModel(classFile: classFile)
        if isDeleted { model.selectedPageModel()?.state = .deleted }
        let state = NCMediaAdaptiveControlsState()
        state.isFoldedLayout = true
        if let metadata = model.selectedMetadata {
            if classFile == NKTypeClassFile.image.rawValue {
                var exif = NCExifData()
                exif.make = "Nikon"
                exif.model = "D800E"
                exif.iso = 200
                exif.lensLength = 16
                exif.apertureValue = 10
                state.imageInformation = (ocId: metadata.ocId, exif: exif)
            } else if classFile == NKTypeClassFile.video.rawValue {
                let presentation = NCVideoPlaybackCoverPresentation(
                    isPlayEnabled: !isLoading, isLoading: isLoading, isLaunchingPlayback: false,
                    downloadProgress: isLoading ? 0.42 : nil,
                    onCancel: isLoading ? {} : nil, onPlay: {}
                )
                state.setVideoCoverControls(presentation, for: metadata.ocId, owner: UUID())
            }
        }
        let actions = NCMediaAdaptiveActionsView(
            closeAction: UIAction { _ in }, moreButton: UIButton(type: .system),
            infoAction: classFile == NKTypeClassFile.image.rawValue ? UIAction { _ in } : nil
        )
        return NCMediaAdaptiveControlsView(model: model, state: state, makeActionsView: { actions })
            .frame(width: 430, height: 400)
            // Canvas is for graphics: no preference writes, page selection or playback.
            .allowsHitTesting(false)
    }
}
#endif
