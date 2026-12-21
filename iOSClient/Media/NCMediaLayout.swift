// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2024 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

//  Created by Marino Faggiana on 26/02/24.
//  Based on CHTCollectionViewWaterfallLayout by Nelson Tai

import UIKit

public let mediaSectionHeader = "mediaSectionHeader"
public let mediaSectionFooter = "mediaSectionFooter"

protocol NCMediaLayoutDelegate: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, layout: UICollectionViewLayout, sizeForItemAtIndexPath indexPath: IndexPath, columnCount: Int, typeLayout: String) -> CGSize
    func collectionView(_ collectionView: UICollectionView, layout: UICollectionViewLayout, heightForHeaderInSection section: Int) -> Float
    func collectionView(_ collectionView: UICollectionView, layout: UICollectionViewLayout, heightForFooterInSection section: Int) -> Float
    func collectionView(_ collectionView: UICollectionView, layout: UICollectionViewLayout, insetForSection section: Int) -> UIEdgeInsets
    func collectionView(_ collectionView: UICollectionView, layout: UICollectionViewLayout, insetForHeaderInSection section: Int) -> UIEdgeInsets
    func collectionView(_ collectionView: UICollectionView, layout: UICollectionViewLayout, insetForFooterInSection section: Int) -> UIEdgeInsets
    func collectionView(_ collectionView: UICollectionView, layout: UICollectionViewLayout, minimumInteritemSpacingForSection section: Int) -> Float
    func getLayout() -> String?
    func getColumnCount() -> Int
    /// Identifies the current items: while it does not change, layouts already computed for a column count are reused.
    /// `nil` turns the reuse off.
    func getLayoutDataVersion() -> String?
}

extension NCMediaLayoutDelegate {
    func getLayoutDataVersion() -> String? {
        nil
    }
}

public class NCMediaLayout: UICollectionViewLayout {

    // MARK: - Private constants
    /// How many items to be union into a single rectangle
    private let unionSize = 20

    // MARK: - Public Properties
    public private(set) var columnCount: Int = 1
    public var minimumColumnSpacing: Float = 1.0 {
        didSet {
            invalidateIfNotEqual(oldValue, newValue: minimumColumnSpacing)
        }
    }
    public override var collectionViewContentSize: CGSize {
        guard let collectionView else {
            return .zero
        }

        return CGSize(
            width: collectionView.bounds.width,
            height: CGFloat(columnHeights.max() ?? 0)
        )
    }
    public var frameWidth: Float = 0
    public var itemWidth: Float = 0
    public var overlaysSectionHeader = false {
        didSet {
            invalidateIfNotEqual(oldValue, newValue: overlaysSectionHeader)
        }
    }

    // MARK: - Private Properties
    private weak var delegate: NCMediaLayoutDelegate? {
        return collectionView?.delegate as? NCMediaLayoutDelegate
    }
    private var columnHeights = [Float]()
    /// Frames of the items by section. Only frames are computed for all items, which is cheap:
    /// attributes objects are made on demand, for the items on screen.
    private var sectionItemFrames = [[CGRect]]()
    private var itemAttributesCache = [IndexPath: UICollectionViewLayoutAttributes]()
    /// Every element in layout order: header, items and footer of each section. `kind` is nil for items.
    private var allElements = [(kind: String?, indexPath: IndexPath, frame: CGRect)]()
    private var headersAttribute = [Int: UICollectionViewLayoutAttributes]()
    private var footersAttribute = [Int: UICollectionViewLayoutAttributes]()
    private var unionRects = [CGRect]()
    /// Set by any invalidation; `prepare()` skips recomputing when it is not set and nothing it depends on changed,
    /// as UIKit may call it more than once for one invalidation (for example after a manual `prepare()`).
    private var needsPrepare = true
    private var preparedSignature = ""

    /// Layouts already computed for the current items, by signature, so going back to a column count
    /// during a pinch costs nothing.
    private struct PreparedLayout {
        let columnCount: Int
        let columnHeights: [Float]
        let sectionItemFrames: [[CGRect]]
        let allElements: [(kind: String?, indexPath: IndexPath, frame: CGRect)]
        let headersAttribute: [Int: UICollectionViewLayoutAttributes]
        let footersAttribute: [Int: UICollectionViewLayoutAttributes]
        let unionRects: [CGRect]
    }
    private var preparedLayouts = [String: PreparedLayout]()
    /// Each layout holds a frame per item: keep only the few a pinch goes back and forth between.
    private var preparedLayoutOrder = [String]()
    private let maximumPreparedLayouts = 3
    private var preparedLayoutsDataVersion: String?
    /// Kept only for the current width: a rotation or a window resize would otherwise add a full copy each time.
    private var preparedLayoutsWidth: CGFloat = 0

    // MARK: - UICollectionViewLayout Methods
    public override func prepare() {
        super.prepare()

        guard let numberOfSections = collectionView?.numberOfSections,
              let collectionView = collectionView,
              let delegate = delegate else { return }

        let resolvedColumnCount = max(1, delegate.getColumnCount())
        let typeLayout = delegate.getLayout() ?? NCGlobal.shared.mediaLayoutRatio
        let itemCounts = (0..<numberOfSections).map { collectionView.numberOfItems(inSection: $0) }
        let signature = "\(resolvedColumnCount)|\(collectionView.bounds.width)|\(typeLayout)|\(itemCounts)"

        guard needsPrepare || signature != preparedSignature else {
            return
        }
        needsPrepare = false
        preparedSignature = signature

        // A new width gives every item a new height, so the same offset would show other photos and the
        // grid would cross-fade into them (sidebar expanding beside it, rotation): keep the first visible one in place.
        let widthChangeAnchor = preparedLayoutsWidth != 0 && preparedLayoutsWidth != collectionView.bounds.width
            ? layoutAttributesForElements(in: collectionView.bounds)?
                .filter { $0.representedElementCategory == .cell }
                .min { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }
                .map { (indexPath: $0.indexPath, distance: $0.frame.minY - collectionView.bounds.minY) }
            : nil
        defer {
            if let widthChangeAnchor, let frame = layoutAttributesForItem(at: widthChangeAnchor.indexPath)?.frame {
                let inset = collectionView.adjustedContentInset
                let maxY = max(-inset.top, collectionViewContentSize.height - collectionView.bounds.height + inset.bottom)
                let offsetY = min(max(frame.minY - widthChangeAnchor.distance, -inset.top), maxY)
                if abs(collectionView.contentOffset.y - offsetY) > 0.5 {
                    collectionView.contentOffset.y = offsetY
                }
            }
        }

        let dataVersion = delegate.getLayoutDataVersion()
        if dataVersion != preparedLayoutsDataVersion || collectionView.bounds.width != preparedLayoutsWidth {
            preparedLayouts.removeAll()
            preparedLayoutOrder.removeAll()
            preparedLayoutsDataVersion = dataVersion
            preparedLayoutsWidth = collectionView.bounds.width
        }
        if dataVersion != nil, let prepared = preparedLayouts[signature] {
            preparedLayoutOrder.removeAll { $0 == signature }
            preparedLayoutOrder.append(signature)
            restore(prepared)
            return
        }

        if columnCount != resolvedColumnCount {
            columnCount = resolvedColumnCount
        }

        let isLeftToRight = UIView.userInterfaceLayoutDirection(for: collectionView.semanticContentAttribute) == .leftToRight

        // Initialize variables
        headersAttribute.removeAll(keepingCapacity: false)
        footersAttribute.removeAll(keepingCapacity: false)
        unionRects.removeAll(keepingCapacity: false)
        columnHeights.removeAll(keepingCapacity: false)
        allElements.removeAll(keepingCapacity: true)
        allElements.reserveCapacity(itemCounts.reduce(0, +) + 2 * numberOfSections)
        sectionItemFrames.removeAll(keepingCapacity: false)
        itemAttributesCache.removeAll(keepingCapacity: true)

        for _ in 0..<columnCount {
            self.columnHeights.append(0)
        }

        // Create attributes
        var top: Float = 0
        var attributes: UICollectionViewLayoutAttributes

        for section in 0..<numberOfSections {
            /*
            * 1. Get section-specific metrics (minimumInteritemSpacing, sectionInset)
            */
            let minimumInteritemSpacing: Float = delegate.collectionView(collectionView, layout: self, minimumInteritemSpacingForSection: section)
            let sectionInset: UIEdgeInsets = delegate.collectionView(collectionView, layout: self, insetForSection: section)
            frameWidth = Float(collectionView.bounds.width - sectionInset.left - sectionInset.right)
            itemWidth = ((frameWidth - Float(columnCount - 1) * Float(minimumColumnSpacing)) / Float(columnCount))

            /*
            * 2. Section header
            */
            let headerHeight = delegate.collectionView(
                collectionView,
                layout: self,
                heightForHeaderInSection: section
            )

            let headerInset = delegate.collectionView(
                collectionView,
                layout: self,
                insetForHeaderInSection: section
            )

            if headerHeight > 0 {
                if !overlaysSectionHeader {
                    top += Float(headerInset.top)
                }

                attributes = UICollectionViewLayoutAttributes(
                    forSupplementaryViewOfKind: mediaSectionHeader,
                    with: IndexPath(item: 0, section: section)
                )

                attributes.frame = CGRect(
                    x: headerInset.left,
                    y: CGFloat(top + (overlaysSectionHeader ? Float(headerInset.top) : 0)),
                    width: collectionView.bounds.width - headerInset.left - headerInset.right,
                    height: CGFloat(headerHeight)
                )

                if overlaysSectionHeader {
                    attributes.zIndex = 1_000
                } else {
                    top = Float(attributes.frame.maxY) + Float(headerInset.bottom)
                }

                headersAttribute[section] = attributes
                allElements.append((mediaSectionHeader, attributes.indexPath, attributes.frame))
            }

            if !overlaysSectionHeader {
                top += Float(sectionInset.top)
            }

            for idx in 0..<columnCount {
                columnHeights[idx] = top
            }

            /*
            * 3. Section items
            */
            let itemCount = itemCounts[section]
            var itemFrames = [CGRect]()
            itemFrames.reserveCapacity(itemCount)

            // Item will be put into shortest column.
            for idx in 0..<itemCount {
                let indexPath = IndexPath(item: idx, section: section)
                let columnIndex = shortestColumnIndex()
                let xOffset: Float

                if isLeftToRight {
                    xOffset = Float(sectionInset.left) + Float(itemWidth + minimumColumnSpacing) * Float(columnIndex)
                } else {
                    xOffset = Float(collectionView.bounds.width)
                        - Float(sectionInset.right)
                        - Float(itemWidth + minimumColumnSpacing) * Float(columnIndex + 1)
                }

                let yOffset = columnHeights[columnIndex]
                let itemSize = delegate.collectionView(collectionView, layout: self, sizeForItemAtIndexPath: indexPath, columnCount: self.columnCount, typeLayout: typeLayout)
                var itemHeight: Float = 0.0
                if itemSize.height > 0 && itemSize.width > 0 {
                    itemHeight = Float(itemSize.height) * itemWidth / Float(itemSize.width)
                }

                let frame = CGRect(x: CGFloat(xOffset), y: CGFloat(yOffset), width: CGFloat(itemWidth), height: CGFloat(itemHeight))
                itemFrames.append(frame)
                allElements.append((nil, indexPath, frame))
                columnHeights[columnIndex] = Float(frame.maxY) + minimumInteritemSpacing
            }

            sectionItemFrames.append(itemFrames)

            /*
            * 4. Section footer
            */
            let columnIndex = longestColumnIndex()
            top = columnHeights[columnIndex]

            if itemCount > 0 {
                top -= minimumInteritemSpacing
            }

            top += Float(sectionInset.bottom)
            let footerInset = delegate.collectionView(
                collectionView,
                layout: self,
                insetForFooterInSection: section
            )

            top += Float(footerInset.top)

            let footerHeight = delegate.collectionView(
                collectionView,
                layout: self,
                heightForFooterInSection: section
            )

            if footerHeight > 0 {
                attributes = UICollectionViewLayoutAttributes(forSupplementaryViewOfKind: mediaSectionFooter, with: NSIndexPath(item: 0, section: section) as IndexPath)
                attributes.frame = CGRect(x: footerInset.left, y: CGFloat(top), width: collectionView.bounds.width - (footerInset.left + footerInset.right), height: CGFloat(footerHeight))

                footersAttribute[section] = attributes
                allElements.append((mediaSectionFooter, attributes.indexPath, attributes.frame))

                top = Float(attributes.frame.maxY) + Float(footerInset.bottom)
            }

            for idx in 0..<columnCount {
                columnHeights[idx] = top
            }
        }

        // Build union rects
        unionRects.removeAll(keepingCapacity: true)

        var startIndex = 0

        while startIndex < allElements.count {
            let endIndex = min(
                startIndex + unionSize,
                allElements.count
            )

            var unionRect = allElements[startIndex].frame

            for index in (startIndex + 1)..<endIndex {
                unionRect = unionRect.union(allElements[index].frame)
            }

            unionRects.append(unionRect)
            startIndex = endIndex
        }

        if dataVersion != nil {
            preparedLayoutOrder.removeAll { $0 == signature }
            preparedLayoutOrder.append(signature)
            if preparedLayoutOrder.count > maximumPreparedLayouts {
                preparedLayouts[preparedLayoutOrder.removeFirst()] = nil
            }
            preparedLayouts[signature] = PreparedLayout(
                columnCount: columnCount,
                columnHeights: columnHeights,
                sectionItemFrames: sectionItemFrames,
                allElements: allElements,
                headersAttribute: headersAttribute,
                footersAttribute: footersAttribute,
                unionRects: unionRects
            )
        }
    }

    private func restore(_ prepared: PreparedLayout) {
        columnCount = prepared.columnCount
        columnHeights = prepared.columnHeights
        sectionItemFrames = prepared.sectionItemFrames
        allElements = prepared.allElements
        headersAttribute = prepared.headersAttribute
        footersAttribute = prepared.footersAttribute
        unionRects = prepared.unionRects
        itemAttributesCache.removeAll(keepingCapacity: true)
    }

    public override func invalidateLayout(with context: UICollectionViewLayoutInvalidationContext) {
        super.invalidateLayout(with: context)
        needsPrepare = true
    }

    public override func layoutAttributesForItem(at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        guard sectionItemFrames.indices.contains(indexPath.section),
              sectionItemFrames[indexPath.section].indices.contains(indexPath.item) else {
            return nil
        }

        return itemAttributes(at: indexPath, frame: sectionItemFrames[indexPath.section][indexPath.item])
    }

    private func itemAttributes(at indexPath: IndexPath, frame: CGRect) -> UICollectionViewLayoutAttributes {
        if let attributes = itemAttributesCache[indexPath] {
            return attributes
        }

        let attributes = UICollectionViewLayoutAttributes(forCellWith: indexPath)
        attributes.frame = frame
        itemAttributesCache[indexPath] = attributes
        return attributes
    }

    public override func layoutAttributesForSupplementaryView(ofKind elementKind: String, at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        var attribute: UICollectionViewLayoutAttributes?

        if elementKind == mediaSectionHeader {
            attribute = headersAttribute[indexPath.section]
        } else if elementKind == mediaSectionFooter {
            attribute = footersAttribute[indexPath.section]
        }

        return attribute
    }

    public override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        var begin: Int = 0
        var end: Int = unionRects.count
        var attrs = [UICollectionViewLayoutAttributes]()

        for i in 0..<unionRects.count {
            if rect.intersects(unionRects[i]) {
                begin = i * unionSize
                break
            }
        }
        for i in (0..<unionRects.count).reversed() {
            if rect.intersects(unionRects[i]) {
                end = min((i + 1) * unionSize, allElements.count)
                break
            }
        }
        for i in begin..<end {
            let element = allElements[i]
            guard rect.intersects(element.frame) else {
                continue
            }

            switch element.kind {
            case nil:
                attrs.append(itemAttributes(at: element.indexPath, frame: element.frame))
            case mediaSectionHeader:
                if let attr = headersAttribute[element.indexPath.section] {
                    attrs.append(attr)
                }
            default:
                if let attr = footersAttribute[element.indexPath.section] {
                    attrs.append(attr)
                }
            }
        }

        return Array(attrs)
    }

    public override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
        let oldBounds = collectionView?.bounds
        if newBounds.width != oldBounds?.width {
            return true
        }

        return false
    }
}

// MARK: - Private Methods
extension NCMediaLayout {
    func shortestColumnIndex() -> Int {
        var index: Int = 0
        var shortestHeight = MAXFLOAT

        for (idx, height) in columnHeights.enumerated() {
            if height < shortestHeight {
                shortestHeight = height
                index = idx
            }
        }

        return index
    }

    func longestColumnIndex() -> Int {
        var index: Int = 0
        var longestHeight: Float = 0
        for (idx, height) in columnHeights.enumerated() {
            if height > longestHeight {
                longestHeight = height
                index = idx
            }
        }
        return index
    }

    func invalidateIfNotEqual<T: Equatable>(_ oldValue: T, newValue: T) {
        if oldValue != newValue {
            invalidateLayout()
        }
    }
}
