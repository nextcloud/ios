// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit
import SwiftUI
import NextcloudKit

/// Model bindings shared by normal and adaptive layouts for every media type.
/// The caller owns visibility and spacing; this view never hides with the media controls.
struct NCMediaViewerThumbnailStrip: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @ObservedObject var model: NCMediaViewerModel
    var onSelectPage: ((_ index: Int) -> Void)?
    /// The adaptive lower panel: thumbnails are sunken into their island and the current one is raised.
    var usesAdaptiveRelief = false

    var body: some View {
        let isRegularWidth = horizontalSizeClass == .regular

        NCMediaViewerThumbnail(
            selectedIndex: model.selectedIndex,
            numberOfPages: model.numberOfPages,
            reloadRevision: model.thumbnailReloadRevision,
            isRegularWidth: isRegularWidth,
            usesAdaptiveRelief: usesAdaptiveRelief,
            metadataProvider: { index in
                model.metadataForThumbnail(at: index)
            },
            metadataResolver: { index in
                await model.resolveMetadataForThumbnail(at: index)
            },
            previewURLProvider: { metadata in
                await model.previewURL(for: metadata, ext: NCGlobal.shared.previewExt256)
            },
            isDeletedProvider: { index in
                model.isThumbnailDeleted(at: index)
            },
            onScrollStateChanged: { isScrolling, index in
                if isScrolling {
                    model.beginThumbnailScrubbing()
                } else {
                    Task { await model.endThumbnailScrubbing(at: index) }
                }
            },
            onSelect: { index in
                if let onSelectPage {
                    onSelectPage(index)
                    return
                }
                Task {
                    await model.displayPreviewPage(at: index)
                }
            }
        )
        .equatable()
        .frame(height: NCMediaViewerThumbnail.preferredHeight(isRegularWidth: isRegularWidth))
    }
}

// MARK: - Adaptive thumbnail island

extension View {
    /// Shared decoration for paged media and presented video; keeps the lane's height
    /// and selection gestures while matching the Previous/Next button background.
    func ncAdaptiveThumbnailIsland() -> some View {
        padding(.horizontal, NCMediaAdaptiveControlsLayout.spacing)
            .frame(maxWidth: .infinity)
            .ncAdaptiveControlSurface(shape: .ncAdaptiveIsland)
    }
}

// MARK: - Layout

private enum NCMediaViewerThumbnailLayout {
    // Sizes follow the horizontal size class, not the device, so the strip grows
    // when the scene has room (iPad, unfolded iPhone Duo) and shrinks when it does not.

    /// Real square thumbnail image size for non-selected items.
    static func thumbnailSize(isRegularWidth: Bool) -> CGFloat {
        isRegularWidth ? 45 : 30
    }

    /// Total vertical lane height for each collection view cell.
    /// The selected thumbnail uses this value as its square image size.
    static func itemContainerHeight(isRegularWidth: Bool) -> CGFloat {
        isRegularWidth ? 60 : 45
    }

    /// Preferred SwiftUI container height for the thumbnail strip.
    static func preferredHeight(isRegularWidth: Bool) -> CGFloat {
        itemContainerHeight(isRegularWidth: isRegularWidth) + 10
    }

    /// Horizontal spacing between thumbnail cells.
    static func itemSpacing(isRegularWidth: Bool) -> CGFloat {
        isRegularWidth ? 6 : 3
    }

    /// Square thumbnail image size used by the currently selected item.
    static func selectedThumbnailSize(isRegularWidth: Bool) -> CGFloat {
        itemContainerHeight(isRegularWidth: isRegularWidth)
    }

    /// Extra horizontal width assigned to the selected item.
    static let selectedExtraWidth: CGFloat = 30

    /// Corner radius used by the thumbnail image and placeholder.
    static let cornerRadius: CGFloat = 10

    /// Maximum number of decoded preview images kept in memory.
    static let thumbnailCacheLimit: Int = 80

    /// Number of thumbnails prefetched before and after the current centered item.
    static func prefetchRadius(isRegularWidth: Bool) -> Int {
        isRegularWidth ? 80 : 20
    }
}

// MARK: - Thumbnail

struct NCMediaViewerThumbnail: UIViewRepresentable, Equatable {
    let selectedIndex: Int
    let numberOfPages: Int
    let reloadRevision: Int
    let isRegularWidth: Bool
    var usesAdaptiveRelief = false
    let metadataProvider: (_ index: Int) -> NCMediaViewerItem?
    let metadataResolver: (_ index: Int) async -> NCMediaViewerItem?
    let previewURLProvider: (_ metadata: NCMediaViewerItem) async -> URL?
    let isDeletedProvider: (_ index: Int) -> Bool
    var onScrollStateChanged: (_ isScrolling: Bool, _ index: Int) -> Void = { _, _ in }
    let onSelect: (_ index: Int) -> Void

    static func preferredHeight(isRegularWidth: Bool) -> CGFloat {
        NCMediaViewerThumbnailLayout.preferredHeight(isRegularWidth: isRegularWidth)
    }

    static func == (lhs: NCMediaViewerThumbnail, rhs: NCMediaViewerThumbnail) -> Bool {
        lhs.selectedIndex == rhs.selectedIndex &&
        lhs.numberOfPages == rhs.numberOfPages &&
        lhs.reloadRevision == rhs.reloadRevision &&
        lhs.isRegularWidth == rhs.isRegularWidth
    }

    func makeUIView(context: Context) -> UICollectionView {
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        let itemSpacing = NCMediaViewerThumbnailLayout.itemSpacing(isRegularWidth: isRegularWidth)
        layout.minimumLineSpacing = itemSpacing
        layout.minimumInteritemSpacing = itemSpacing
        layout.sectionInset = .zero

        let collectionView = NCMediaViewerThumbnailCollectionView(frame: .zero, collectionViewLayout: layout)

        collectionView.backgroundColor = .clear
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.alwaysBounceHorizontal = true
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.clipsToBounds = false
        collectionView.dataSource = context.coordinator
        collectionView.delegate = context.coordinator
        collectionView.prefetchDataSource = context.coordinator

        collectionView.register(NCMediaViewerThumbnailUICollectionCell.self, forCellWithReuseIdentifier: NCMediaViewerThumbnailUICollectionCell.reuseIdentifier)

        context.coordinator.collectionView = collectionView
        context.coordinator.isRegularWidth = isRegularWidth
        context.coordinator.usesAdaptiveRelief = usesAdaptiveRelief
        collectionView.onBoundsSizeChanged = { [weak coordinator = context.coordinator] size in
            coordinator?.collectionViewBoundsDidChange(size)
        }

        return collectionView
    }

    func updateUIView(_ collectionView: UICollectionView, context: Context) {
        context.coordinator.selectedIndex = selectedIndex
        context.coordinator.numberOfPages = numberOfPages
        context.coordinator.reloadRevision = reloadRevision
        context.coordinator.metadataProvider = metadataProvider
        context.coordinator.metadataResolver = metadataResolver
        context.coordinator.previewURLProvider = previewURLProvider
        context.coordinator.isDeletedProvider = isDeletedProvider
        context.coordinator.onScrollStateChanged = onScrollStateChanged
        context.coordinator.onSelect = onSelect
        context.coordinator.syncDisplayedSelectedIndexFromInput()
        context.coordinator.updateSizeClassIfNeeded(isRegularWidth: isRegularWidth)

        context.coordinator.reloadCollectionViewIfNeeded()
        context.coordinator.scrollToSelectedIndexIfNeeded(animated: false)
        context.coordinator.performInitialDeferredCenteringIfNeeded()
        context.coordinator.prefetchAroundDisplayedSelectedIndexIfNeeded()
    }

    static func dismantleUIView(_ uiView: UICollectionView, coordinator: Coordinator) {
        coordinator.finishUserThumbnailScroll()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(
            selectedIndex: selectedIndex,
            numberOfPages: numberOfPages,
            reloadRevision: reloadRevision,
            metadataProvider: metadataProvider,
            metadataResolver: metadataResolver,
            previewURLProvider: previewURLProvider,
            isDeletedProvider: isDeletedProvider,
            onScrollStateChanged: onScrollStateChanged,
            onSelect: onSelect
        )
    }
}

// MARK: - Coordinator

extension NCMediaViewerThumbnail {
    @MainActor
    final class Coordinator: NSObject,
                             UICollectionViewDataSource,
                             UICollectionViewDelegateFlowLayout,
                             UICollectionViewDataSourcePrefetching {
        var selectedIndex: Int
        var numberOfPages: Int
        var reloadRevision: Int
        var isRegularWidth = false
        var usesAdaptiveRelief = false
        var metadataProvider: (_ index: Int) -> NCMediaViewerItem?
        var metadataResolver: (_ index: Int) async -> NCMediaViewerItem?
        var previewURLProvider: (_ metadata: NCMediaViewerItem) async -> URL?
        var isDeletedProvider: (_ index: Int) -> Bool
        var onScrollStateChanged: (_ isScrolling: Bool, _ index: Int) -> Void
        var onSelect: (_ index: Int) -> Void

        weak var collectionView: UICollectionView?

        private var lastNumberOfPages: Int?
        private var lastReloadRevision: Int?
        private var lastCenteredIndex: Int?
        private var lastCenteredBoundsSize: CGSize = .zero
        private var didPerformInitialDeferredCentering = false
        private var pendingPrefetchIndexes = Set<Int>()
        private var indexesWithoutPreview = Set<Int>()
        private var displayedSelectedIndex: Int?
        private var isUserScrollingThumbnails = false
        private var shouldEmphasizeSelectedThumbnail = true
        private var lastSentSelectedIndex: Int?
        private let selectionFeedbackGenerator = UISelectionFeedbackGenerator()
        private let imageCache = NSCache<NSString, UIImage>()

        init(
            selectedIndex: Int,
            numberOfPages: Int,
            reloadRevision: Int,
            metadataProvider: @escaping (_ index: Int) -> NCMediaViewerItem?,
            metadataResolver: @escaping (_ index: Int) async -> NCMediaViewerItem?,
            previewURLProvider: @escaping (_ metadata: NCMediaViewerItem) async -> URL?,
            isDeletedProvider: @escaping (_ index: Int) -> Bool,
            onScrollStateChanged: @escaping (_ isScrolling: Bool, _ index: Int) -> Void = { _, _ in },
            onSelect: @escaping (_ index: Int) -> Void
        ) {
            self.selectedIndex = selectedIndex
            self.numberOfPages = numberOfPages
            self.reloadRevision = reloadRevision
            self.lastReloadRevision = reloadRevision
            self.metadataProvider = metadataProvider
            self.metadataResolver = metadataResolver
            self.previewURLProvider = previewURLProvider
            self.isDeletedProvider = isDeletedProvider
            self.onScrollStateChanged = onScrollStateChanged
            self.onSelect = onSelect
            self.displayedSelectedIndex = selectedIndex
            self.lastSentSelectedIndex = selectedIndex
            super.init()

            imageCache.countLimit = NCMediaViewerThumbnailLayout.thumbnailCacheLimit
        }

        // MARK: - UICollectionViewDataSource

        func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
            numberOfPages
        }

        func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
            guard let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: NCMediaViewerThumbnailUICollectionCell.reuseIdentifier,
                for: indexPath
            ) as? NCMediaViewerThumbnailUICollectionCell else {
                return UICollectionViewCell()
            }

            configure(cell, at: indexPath.item)

            return cell
        }

        // MARK: - UICollectionViewDelegate

        func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
            let selectedIndex = indexPath.item

            shouldEmphasizeSelectedThumbnail = true
            displayedSelectedIndex = selectedIndex
            lastCenteredIndex = nil
            lastSentSelectedIndex = selectedIndex

            collectionView.collectionViewLayout.invalidateLayout()
            scrollToSelectedIndexIfNeeded(animated: false)
            prefetchThumbnailsAround(selectedIndex)
            onSelect(selectedIndex)
        }

        // MARK: - UIScrollViewDelegate

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            isUserScrollingThumbnails = true
            onScrollStateChanged(true, displayedSelectedIndex ?? selectedIndex)
            shouldEmphasizeSelectedThumbnail = false
            selectionFeedbackGenerator.prepare()

            collectionView?.collectionViewLayout.invalidateLayout()
            refreshVisibleCells()
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard isUserScrollingThumbnails else {
                return
            }

            selectCenteredThumbnailDuringScrollIfNeeded()
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            guard !decelerate else {
                return
            }

            finishUserThumbnailScroll()
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            finishUserThumbnailScroll()
        }

        // MARK: - UICollectionViewDelegateFlowLayout

        func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
            let baseWidth = NCMediaViewerThumbnailLayout.thumbnailSize(isRegularWidth: isRegularWidth)
            let extraWidth = shouldEmphasizeSelectedThumbnail && isDisplayedCurrentThumbnail(at: indexPath.item)
                ? NCMediaViewerThumbnailLayout.selectedExtraWidth
                : 0

            return CGSize(width: baseWidth + extraWidth, height: NCMediaViewerThumbnailLayout.itemContainerHeight(isRegularWidth: isRegularWidth))
        }

        // MARK: - UICollectionViewDataSourcePrefetching

        func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
            for indexPath in indexPaths {
                prefetchThumbnail(at: indexPath.item)
            }
        }

        // MARK: - Public Coordinator Updates

        func syncDisplayedSelectedIndexFromInput() {
            guard selectedIndex >= 0,
                  selectedIndex < numberOfPages else {
                return
            }

            guard !isUserScrollingThumbnails else {
                return
            }

            displayedSelectedIndex = selectedIndex
            lastSentSelectedIndex = selectedIndex
        }

        /// Applies new thumbnail sizes after the scene moves between compact and regular width.
        func updateSizeClassIfNeeded(isRegularWidth: Bool) {
            guard self.isRegularWidth != isRegularWidth else {
                return
            }

            self.isRegularWidth = isRegularWidth

            guard let collectionView else {
                return
            }

            if let layout = collectionView.collectionViewLayout as? UICollectionViewFlowLayout {
                let itemSpacing = NCMediaViewerThumbnailLayout.itemSpacing(isRegularWidth: isRegularWidth)
                layout.minimumLineSpacing = itemSpacing
                layout.minimumInteritemSpacing = itemSpacing
            }

            // Reloading reconfigures visible cells with the new sizes.
            collectionView.reloadData()
            updateContentInsetsIfNeeded()
        }

        func reloadCollectionViewIfNeeded() {
            guard let collectionView else {
                return
            }

            let didChangeReloadRevision = lastReloadRevision != reloadRevision

            if didChangeReloadRevision {
                lastReloadRevision = reloadRevision
                pendingPrefetchIndexes.removeAll()
                indexesWithoutPreview.removeAll()
                imageCache.removeAllObjects()
                refreshVisibleCells()
                prefetchAroundDisplayedSelectedIndexIfNeeded()
            }

            guard lastNumberOfPages != numberOfPages else {
                return
            }

            lastNumberOfPages = numberOfPages
            lastCenteredIndex = nil
            lastCenteredBoundsSize = .zero
            didPerformInitialDeferredCentering = false
            pendingPrefetchIndexes.removeAll()
            indexesWithoutPreview.removeAll()
            imageCache.removeAllObjects()
            collectionView.reloadData()
        }

        func performInitialDeferredCenteringIfNeeded() {
            guard !didPerformInitialDeferredCentering else {
                return
            }

            didPerformInitialDeferredCentering = true

            DispatchQueue.main.async { [weak self] in
                guard let self else {
                    return
                }

                self.lastCenteredIndex = nil
                self.lastCenteredBoundsSize = .zero
                self.scrollToSelectedIndexIfNeeded(animated: false)
                self.prefetchAroundDisplayedSelectedIndexIfNeeded()
            }
        }

        func prefetchAroundDisplayedSelectedIndexIfNeeded() {
            guard numberOfPages > 0 else {
                return
            }

            let index = displayedSelectedIndex ?? selectedIndex

            guard index >= 0,
                  index < numberOfPages else {
                return
            }

            prefetchThumbnailsAround(index)
        }

        func collectionViewBoundsDidChange(_ size: CGSize) {
            guard size.width > 0,
                  size.height > 0 else {
                return
            }

            guard !isUserScrollingThumbnails else {
                return
            }

            lastCenteredIndex = nil
            lastCenteredBoundsSize = .zero
            collectionView?.collectionViewLayout.invalidateLayout()
            scrollToSelectedIndexIfNeeded(animated: false)
        }

        func scrollToSelectedIndexIfNeeded(animated: Bool) {
            guard let collectionView,
                  numberOfPages > 0 else {
                return
            }

            guard !isUserScrollingThumbnails else {
                return
            }

            let index = displayedSelectedIndex ?? selectedIndex

            guard index >= 0,
                  index < numberOfPages else {
                return
            }

            let boundsSize = collectionView.bounds.size

            guard boundsSize.width > 0,
                  boundsSize.height > 0 else {
                lastCenteredIndex = nil
                lastCenteredBoundsSize = .zero
                return
            }

            if lastCenteredIndex == index,
               lastCenteredBoundsSize == boundsSize {
                refreshVisibleCells()
                return
            }

            collectionView.collectionViewLayout.invalidateLayout()
            collectionView.layoutIfNeeded()
            updateContentInsetsIfNeeded()

            let indexPath = IndexPath(item: index, section: 0)

            guard let attributes = collectionView.layoutAttributesForItem(at: indexPath) else {
                collectionView.scrollToItem(at: indexPath, at: .centeredHorizontally, animated: animated)

                lastCenteredIndex = index
                lastCenteredBoundsSize = boundsSize

                refreshVisibleCells()
                return
            }

            let targetOffsetX = attributes.center.x - collectionView.bounds.width / 2
            let minOffsetX = -collectionView.adjustedContentInset.left
            let maxOffsetX = max(minOffsetX, collectionView.contentSize.width - collectionView.bounds.width + collectionView.adjustedContentInset.right)

            let clampedOffsetX = min(max(targetOffsetX, minOffsetX), maxOffsetX)

            collectionView.setContentOffset(CGPoint(x: clampedOffsetX, y: 0), animated: animated)

            lastCenteredIndex = index
            lastCenteredBoundsSize = boundsSize

            refreshVisibleCells()
        }

        // MARK: - Thumbnail Scroll Selection

        private func selectCenteredThumbnailDuringScrollIfNeeded() {
            guard let centeredIndex = centeredThumbnailIndex() else {
                return
            }

            guard centeredIndex >= 0,
                  centeredIndex < numberOfPages else {
                return
            }

            guard lastSentSelectedIndex != centeredIndex else {
                return
            }

            displayedSelectedIndex = centeredIndex
            lastCenteredIndex = nil
            lastSentSelectedIndex = centeredIndex
            selectionFeedbackGenerator.selectionChanged()
            selectionFeedbackGenerator.prepare()
            UIView.animate(withDuration: 0.15, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
                self.refreshVisibleCells()
            }

            prefetchThumbnailsAround(centeredIndex)
            onSelect(centeredIndex)
        }

        func finishUserThumbnailScroll() {
            guard isUserScrollingThumbnails else {
                return
            }

            isUserScrollingThumbnails = false
            onScrollStateChanged(false, displayedSelectedIndex ?? selectedIndex)
            shouldEmphasizeSelectedThumbnail = true
            lastCenteredIndex = nil

            collectionView?.collectionViewLayout.invalidateLayout()
            scrollToSelectedIndexIfNeeded(animated: true)
        }

        private func centeredThumbnailIndex() -> Int? {
            guard let collectionView else {
                return nil
            }

            let visibleRect = CGRect(origin: collectionView.contentOffset, size: collectionView.bounds.size)

            let centerPoint = CGPoint(x: visibleRect.midX, y: visibleRect.midY)

            if let indexPath = collectionView.indexPathForItem(at: centerPoint) {
                return indexPath.item
            }

            let visibleIndexPaths = collectionView.indexPathsForVisibleItems

            guard !visibleIndexPaths.isEmpty else {
                return nil
            }

            return visibleIndexPaths
                .compactMap { indexPath -> (index: Int, distance: CGFloat)? in
                    guard let attributes = collectionView.layoutAttributesForItem(at: indexPath) else {
                        return nil
                    }

                    return (
                        index: indexPath.item,
                        distance: abs(attributes.center.x - centerPoint.x)
                    )
                }
                .min { $0.distance < $1.distance }?
                .index
        }

        // MARK: - Insets

        private func updateContentInsetsIfNeeded() {
            guard let collectionView else {
                return
            }

            let selectedItemWidth = NCMediaViewerThumbnailLayout.thumbnailSize(isRegularWidth: isRegularWidth) + NCMediaViewerThumbnailLayout.selectedExtraWidth

            let horizontalInset = max(0, (collectionView.bounds.width - selectedItemWidth) / 2)

            let contentInset = UIEdgeInsets(top: 0, left: horizontalInset, bottom: 0, right: horizontalInset)

            guard collectionView.contentInset != contentInset else {
                return
            }

            collectionView.contentInset = contentInset
            collectionView.scrollIndicatorInsets = contentInset
        }

        // MARK: - Cell Refresh

        private func refreshVisibleCells() {
            guard let collectionView else {
                return
            }

            for indexPath in collectionView.indexPathsForVisibleItems {
                guard let cell = collectionView.cellForItem(at: indexPath) as? NCMediaViewerThumbnailUICollectionCell else {
                    continue
                }

                configure(cell, at: indexPath.item)
            }
        }

        private func refreshThumbnailIfVisible(at index: Int) {
            guard let collectionView else {
                return
            }

            let indexPath = IndexPath(item: index, section: 0)

            guard collectionView.indexPathsForVisibleItems.contains(indexPath),
                  let cell = collectionView.cellForItem(at: indexPath) as? NCMediaViewerThumbnailUICollectionCell else {
                return
            }

            configure(cell, at: index)
        }

        // MARK: - Cell Configuration

        private func configure(_ cell: NCMediaViewerThumbnailUICollectionCell, at index: Int) {
            let isDeleted = isDeletedProvider(index)
            let metadata = isDeleted ? nil : metadataProvider(index)
            let ocId = metadata?.ocId
            // While the strip is dragged the items keep one width, so the offset stays stable; the centered
            // thumbnail is still drawn larger, over its neighbours, so the current one is visible before release.
            let isCurrent = (shouldEmphasizeSelectedThumbnail || isUserScrollingThumbnails) && isDisplayedCurrentThumbnail(at: index)
            let isVideo = !isDeleted && metadata?.classFile == NKTypeClassFile.video.rawValue
            let isAudio = !isDeleted && metadata?.classFile == NKTypeClassFile.audio.rawValue
            let isMetadataResolved = metadata != nil
            let image = isDeleted ? nil : image(for: ocId)
            // Also while the preview is loading or the item is not known yet: a thumbnail whose preview
            // never arrives would otherwise leave a hole in the strip.
            let shouldShowPlaceholder = isDeleted || image == nil

            // Audio uses the server preview (embedded cover art) like images and videos,
            // so a thumbnail never downloads the audio file.
            if !isDeleted, image == nil {
                loadThumbnailIfNeeded(index: index, metadata: metadata)
            }

            cell.configure(
                image: image,
                isCurrent: isCurrent,
                isRegularWidth: isRegularWidth,
                isVideo: isVideo,
                isAudio: isAudio,
                isMetadataResolved: isMetadataResolved,
                shouldShowPlaceholder: shouldShowPlaceholder,
                isDeleted: isDeleted,
                usesAdaptiveRelief: usesAdaptiveRelief,
                // Flat thumbnails have no relief to set the larger one apart, so it leaves a gap to its neighbours.
                keepsGapWhenCurrent: isUserScrollingThumbnails && !usesAdaptiveRelief
            )
        }

        private func isDisplayedCurrentThumbnail(at index: Int) -> Bool {
            if let displayedSelectedIndex {
                return displayedSelectedIndex == index
            }

            return selectedIndex == index
        }

        private func image(for ocId: String?) -> UIImage? {
            guard let ocId,
                  !ocId.isEmpty else {
                return nil
            }

            return imageCache.object(forKey: ocId as NSString)
        }

        // MARK: - Preview Loading

        private func prefetchThumbnailsAround(_ index: Int) {
            guard numberOfPages > 0 else {
                return
            }

            let radius = NCMediaViewerThumbnailLayout.prefetchRadius(isRegularWidth: isRegularWidth)
            let lowerBound = max(0, index - radius)
            let upperBound = min(numberOfPages - 1, index + radius)

            guard lowerBound <= upperBound else {
                return
            }

            let indexes = (lowerBound...upperBound)
                .sorted {
                    abs($0 - index) < abs($1 - index)
                }

            for targetIndex in indexes {
                prefetchThumbnail(at: targetIndex)
            }
        }

        private func prefetchThumbnail(at index: Int) {
            guard !isDeletedProvider(index) else {
                return
            }

            loadThumbnailIfNeeded(index: index, metadata: metadataProvider(index))
        }

        private func loadThumbnailIfNeeded(index: Int, metadata initialMetadata: NCMediaViewerItem?) {
            guard index >= 0,
                  index < numberOfPages,
                  !isDeletedProvider(index),
                  !indexesWithoutPreview.contains(index),
                  !pendingPrefetchIndexes.contains(index) else {
                return
            }

            if let ocId = initialMetadata?.ocId,
               !ocId.isEmpty,
               imageCache.object(forKey: ocId as NSString) != nil {
                refreshThumbnailIfVisible(at: index)
                return
            }

            pendingPrefetchIndexes.insert(index)

            Task { @MainActor [weak self] in
                guard let self else {
                    return
                }

                let metadata = await self.thumbnailMetadata(at: index, cached: initialMetadata)

                guard let metadata,
                      !metadata.ocId.isEmpty else {
                    self.pendingPrefetchIndexes.remove(index)
                    return
                }

                guard !self.isDeletedProvider(index) else {
                    self.pendingPrefetchIndexes.remove(index)
                    return
                }

                await self.loadThumbnailImage(at: index, metadata: metadata)
            }
        }

        private func thumbnailMetadata(at index: Int, cached: NCMediaViewerItem?) async -> NCMediaViewerItem? {
            if let cached { return cached }
            return await metadataResolver(index)
        }

        private func loadThumbnailImage(at index: Int, metadata: NCMediaViewerItem) async {
            let previewURL = await previewURLProvider(metadata)
            let image = await Self.makeImage(from: previewURL)
            pendingPrefetchIndexes.remove(index)

            if let image {
                indexesWithoutPreview.remove(index)
                guard !isDeletedProvider(index) else { return }
                imageCache.setObject(image, forKey: metadata.ocId as NSString)
            } else {
                indexesWithoutPreview.insert(index)
            }
            refreshThumbnailIfVisible(at: index)
        }

        private static func makeImage(from previewURL: URL?) async -> UIImage? {
            guard let previewURL else {
                return nil
            }

            return await Task.detached(priority: .utility) {
                UIImage(contentsOfFile: previewURL.path)
            }.value
        }
    }
}

// MARK: - Collection View

private final class NCMediaViewerThumbnailCollectionView: UICollectionView {
    var onBoundsSizeChanged: ((CGSize) -> Void)?

    private var lastBoundsSize: CGSize = .zero

    override func layoutSubviews() {
        super.layoutSubviews()

        let currentBoundsSize = bounds.size

        guard currentBoundsSize != lastBoundsSize else {
            return
        }

        lastBoundsSize = currentBoundsSize
        onBoundsSizeChanged?(currentBoundsSize)
    }
}

private final class NCMediaViewerThumbnailUICollectionCell: UICollectionViewCell {
    static let reuseIdentifier = "NCMediaViewerThumbnailUICollectionCell"

    private let imageView = UIImageView()
    private let placeholderView = UIView()
    private let placeholderIconView = UIImageView(image: UIImage(systemName: "photo"))
    private let playIconView = UIImageView(image: UIImage(systemName: "play.fill"))

    // Adaptive lower panel only: the current thumbnail casts the relief of a control from behind,
    // the others sit in a well with inner shadows, like the slider thumb on its track.
    private let raisedView = UIView()
    private let insetView = UIView()

    private var isCurrentThumbnail = false
    private var isRegularWidth = false
    private var usesAdaptiveRelief = false
    private var keepsGapWhenCurrent = false

    override init(frame: CGRect) {
        super.init(frame: frame)

        setupViews()
        // The relief resolves its dynamic colors when it is laid out.
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (cell: Self, _: UITraitCollection) in
            cell.setNeedsLayout()
        }
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func prepareForReuse() {
        super.prepareForReuse()

        isCurrentThumbnail = false
        imageView.image = nil
        placeholderIconView.image = UIImage(systemName: "photo")
        playIconView.isHidden = true
        placeholderView.isHidden = true
        layer.zPosition = 0
        isSelected = false
        isHighlighted = false
    }

    override var isSelected: Bool {
        didSet {
            super.isSelected = false
        }
    }

    override var isHighlighted: Bool {
        didSet {
            super.isHighlighted = false
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()

        let baseSize = NCMediaViewerThumbnailLayout.thumbnailSize(isRegularWidth: isRegularWidth)
        let currentSize = keepsGapWhenCurrent
            ? baseSize + NCMediaViewerThumbnailLayout.itemSpacing(isRegularWidth: isRegularWidth)
            : NCMediaViewerThumbnailLayout.selectedThumbnailSize(isRegularWidth: isRegularWidth)
        let thumbnailSize = isCurrentThumbnail ? currentSize : baseSize

        let thumbnailFrame = CGRect(
            x: (contentView.bounds.width - thumbnailSize) / 2,
            y: (contentView.bounds.height - thumbnailSize) / 2,
            width: thumbnailSize,
            height: thumbnailSize
        )

        // A sunken thumbnail sits inside its well, so the carved rim shows around any picture.
        let isSunken = usesAdaptiveRelief && !isCurrentThumbnail
        let rim = isSunken ? UIColor.ncViewerAdaptiveThumbnailRim : 0
        let pictureFrame = thumbnailFrame.insetBy(dx: rim, dy: rim)
        imageView.frame = pictureFrame
        placeholderView.frame = pictureFrame
        imageView.layer.cornerRadius = NCMediaViewerThumbnailLayout.cornerRadius - rim
        placeholderView.layer.cornerRadius = NCMediaViewerThumbnailLayout.cornerRadius - rim

        placeholderIconView.center = CGPoint(x: placeholderView.bounds.midX, y: placeholderView.bounds.midY)

        playIconView.center = CGPoint(x: thumbnailFrame.midX, y: thumbnailFrame.midY)

        raisedView.isHidden = !(usesAdaptiveRelief && isCurrentThumbnail)
        insetView.isHidden = !isSunken
        guard usesAdaptiveRelief else { return }
        raisedView.frame = thumbnailFrame
        insetView.frame = thumbnailFrame
        raisedView.ncApplyAdaptiveControlRelief(cornerRadius: NCMediaViewerThumbnailLayout.cornerRadius, scale: UIColor.ncViewerAdaptiveThumbnailRelief)
        insetView.ncApplyAdaptiveControlInset(isVisible: true, cornerRadius: NCMediaViewerThumbnailLayout.cornerRadius, depth: UIColor.ncViewerAdaptiveThumbnailInsetDepth)
    }

    func configure(image: UIImage?, isCurrent: Bool, isRegularWidth: Bool, isVideo: Bool, isAudio: Bool, isMetadataResolved: Bool, shouldShowPlaceholder: Bool, isDeleted: Bool, usesAdaptiveRelief: Bool = false, keepsGapWhenCurrent: Bool = false) {
        isCurrentThumbnail = isCurrent
        self.keepsGapWhenCurrent = keepsGapWhenCurrent
        self.usesAdaptiveRelief = usesAdaptiveRelief
        self.isRegularWidth = isRegularWidth
        imageView.image = isDeleted ? nil : image
        placeholderView.isHidden = !shouldShowPlaceholder

        let placeholderSymbol: String

        if isDeleted {
            placeholderSymbol = "trash"
        } else if !isMetadataResolved {
            placeholderSymbol = "ellipsis"
        } else if isAudio {
            placeholderSymbol = "waveform"
        } else if isVideo {
            placeholderSymbol = "play.rectangle"
        } else {
            placeholderSymbol = "photo"
        }
        let placeholderPointSize = isCurrent
            ? NCMediaViewerThumbnailLayout.selectedThumbnailSize(isRegularWidth: isRegularWidth) * 0.32
            : NCMediaViewerThumbnailLayout.thumbnailSize(isRegularWidth: isRegularWidth) * 0.38

        placeholderView.backgroundColor = UIColor.secondarySystemFill
        placeholderIconView.tintColor = .label

        let placeholderConfiguration = UIImage.SymbolConfiguration(pointSize: placeholderPointSize, weight: .medium)

        placeholderIconView.image = UIImage(systemName: placeholderSymbol, withConfiguration: placeholderConfiguration)?.withRenderingMode(.alwaysTemplate)
        placeholderIconView.bounds.size = CGSize(width: placeholderPointSize, height: placeholderPointSize)
        playIconView.image = playIconView.image?.withRenderingMode(.alwaysTemplate)
        playIconView.tintColor = .systemGray
        playIconView.isHidden = isDeleted || !isVideo || imageView.image == nil
        layer.zPosition = isCurrent ? 10 : 0

        setNeedsLayout()
        layoutIfNeeded()
    }

    private func setupViews() {
        contentView.clipsToBounds = false

        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.layer.cornerRadius = NCMediaViewerThumbnailLayout.cornerRadius
        imageView.layer.cornerCurve = .continuous

        placeholderView.backgroundColor = UIColor.white.withAlphaComponent(0.16)
        placeholderView.clipsToBounds = true
        placeholderView.layer.cornerRadius = NCMediaViewerThumbnailLayout.cornerRadius
        placeholderView.layer.cornerCurve = .continuous

        placeholderIconView.tintColor = UIColor.white.withAlphaComponent(0.75)
        placeholderIconView.contentMode = .center

        playIconView.tintColor = .white
        playIconView.contentMode = .center
        playIconView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        playIconView.layer.shadowColor = UIColor.black.cgColor
        playIconView.layer.shadowOpacity = 0.35
        playIconView.layer.shadowRadius = 4
        playIconView.layer.shadowOffset = CGSize(width: 0, height: 2)

        raisedView.isHidden = true
        insetView.isHidden = true
        insetView.isUserInteractionEnabled = false

        contentView.addSubview(raisedView)
        contentView.addSubview(insetView)
        contentView.addSubview(imageView)
        contentView.addSubview(placeholderView)
        placeholderView.addSubview(placeholderIconView)
        contentView.addSubview(playIconView)
    }
}
