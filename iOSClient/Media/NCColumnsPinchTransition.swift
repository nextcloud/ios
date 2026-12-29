// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit

/// Pinch to change the number of columns of a photo grid, like the Photos app.
///
/// The grid has a few fixed column counts (by default 1, 2, 3, 5, 8, up to `maxColumns`). Every cell
/// on screen reads and decodes a preview, so the densest level is a trade against smooth scrolling:
/// the owner passes its own levels when its cells are cheap enough for more (Media shows the small
/// 128 px previews and goes up to 12).
/// While the fingers move, the grid is zoomed like a picture around the point between them.
/// The grid on screen is always the denser one of the two column counts the pinch is between,
/// zoomed in, so it always fills the screen and shows every photo:
/// - zooming in, the current grid grows until its cells are as big as with fewer columns,
///   then it is redrawn with fewer columns;
/// - zooming out, the grid is redrawn at once with more columns, zoomed in to the current
///   cell size, and shrinks to its real size as the fingers close.
/// At every change the old picture fades out on top, still following the fingers.
/// On release the grid settles on the nearer column count, or the one a quick flick points to.
///
/// Shared by `NCMedia` and `NCCollectionViewCommon`: each owns one instance, forwards its
/// pinch gesture to `handle(_:in:numberOfColumns:maxColumns:changeColumns:)` and applies
/// the new column count in `changeColumns` (store it, save it, reload the cells).
@MainActor
final class NCColumnsPinchTransition {
    /// Column counts the grid moves between, filtered by `maxColumns`.
    private let columnLevels: [Int]
    /// How far the fingers must close before zooming out starts, so a still pinch does not flicker.
    private let zoomOutThreshold: CGFloat = 0.97

    /// Picture of the grid before the last column change, fading out while it keeps following the fingers.
    private var fadingSnapshot: UIView?
    /// How much bigger the cells were in `fadingSnapshot` than they are now.
    private var fadingSnapshotWidthRatio: CGFloat = 1
    private var lastLocation: CGPoint = .zero
    /// The last column change of this pinch added columns: the grid on screen is the denser one
    /// the fingers asked for, so releasing must keep it, not go back to fewer columns.
    private var lastChangeAddedColumns = false

    /// - Parameter columnLevels: The column counts to move between, fewest first.
    init(columnLevels: [Int] = [1, 2, 3, 5, 8]) {
        self.columnLevels = columnLevels
    }

    func handle(_ gestureRecognizer: UIPinchGestureRecognizer,
                in collectionView: UICollectionView,
                numberOfColumns: Int,
                maxColumns: Int,
                changeColumns: (Int) -> Void) {
        switch gestureRecognizer.state {
        case .began:
            gestureRecognizer.scale = 1
            lastChangeAddedColumns = false

        case .changed:
            update(gestureRecognizer, in: collectionView, numberOfColumns: numberOfColumns, maxColumns: maxColumns, changeColumns: changeColumns)

        case .ended:
            end(gestureRecognizer, in: collectionView, numberOfColumns: numberOfColumns, maxColumns: maxColumns, changeColumns: changeColumns)

        case .cancelled, .failed:
            // An interrupted pinch (a call, another gesture) is not a choice: keep the grid on screen.
            settle(collectionView, around: lastLocation)

        default:
            break
        }
    }

    // MARK: - Private

    private func update(_ gestureRecognizer: UIPinchGestureRecognizer,
                        in collectionView: UICollectionView,
                        numberOfColumns: Int,
                        maxColumns: Int,
                        changeColumns: (Int) -> Void) {
        guard let location = location(of: gestureRecognizer, in: collectionView) else {
            return
        }
        // Scale of the cells on screen compared to their real size in the grid on screen.
        var scale = gestureRecognizer.scale

        if scale > 1 {
            if let target = fewerColumns(than: numberOfColumns, maxColumns: maxColumns) {
                // Cells are as big as with `target` columns: redraw with it and keep zooming from there.
                let widthRatio = CGFloat(numberOfColumns) / CGFloat(target)
                if scale >= widthRatio {
                    switchColumns(to: target, widthRatio: widthRatio, in: collectionView, location: location, changeColumns: changeColumns)
                    scale /= widthRatio
                    gestureRecognizer.scale = scale
                    lastChangeAddedColumns = false
                }
            } else {
                // Already at the fewest columns: the grid does not zoom.
                scale = 1
                gestureRecognizer.scale = 1
            }
        } else if scale < zoomOutThreshold {
            if let target = moreColumns(than: numberOfColumns, maxColumns: maxColumns) {
                // Show the denser grid at once, zoomed in to the current cell size, so it fills the screen.
                let widthRatio = CGFloat(numberOfColumns) / CGFloat(target)
                switchColumns(to: target, widthRatio: widthRatio, in: collectionView, location: location, changeColumns: changeColumns)
                scale /= widthRatio
                gestureRecognizer.scale = scale
                lastChangeAddedColumns = true
            } else {
                // Already at the most columns: the grid does not zoom.
                scale = 1
                gestureRecognizer.scale = 1
            }
        } else if scale < 1 {
            // Not yet past the threshold: shrinking would show empty edges, so wait at the real size.
            scale = 1
        }

        zoom(collectionView, scale: scale, around: location)
    }

    private func end(_ gestureRecognizer: UIPinchGestureRecognizer,
                     in collectionView: UICollectionView,
                     numberOfColumns: Int,
                     maxColumns: Int,
                     changeColumns: (Int) -> Void) {
        let scale = gestureRecognizer.scale
        let velocity = gestureRecognizer.velocity
        let location = location(of: gestureRecognizer, in: collectionView) ?? lastLocation

        // Between the grid on screen and the one with fewer columns: go to the nearer one, or where a flick points.
        // After zooming out the denser grid is shown zoomed in; releasing keeps it and lets it settle,
        // as going back to fewer columns would redraw the grid after the fingers are gone.
        if scale > 1, !lastChangeAddedColumns, let target = fewerColumns(than: numberOfColumns, maxColumns: maxColumns) {
            let widthRatio = CGFloat(numberOfColumns) / CGFloat(target)
            let progress = (scale - 1) / (widthRatio - 1)
            let goToFewerColumns = velocity > 0.5 || (velocity > -0.5 && progress > 0.5)

            if goToFewerColumns {
                // One movement, as in Photos: redraw with `target` columns now, shown at the size the cells
                // have under the fingers, and let it grow to its real size while the old picture fades out.
                // Redrawing at the end of the animation instead showed a second jump after it.
                switchColumns(to: target, widthRatio: widthRatio, in: collectionView, location: location, changeColumns: changeColumns)
                zoom(collectionView, scale: scale / widthRatio, around: location)
            }
        }

        settle(collectionView, around: location)
    }

    /// Animates the grid, and the fading picture with it, back to their real size.
    private func settle(_ collectionView: UICollectionView, around location: CGPoint) {
        let snapshot = fadingSnapshot
        let center = collectionView.center
        let gridTransform = transform(scale: 1, around: location, center: center)
        let snapshotTransform = transform(scale: fadingSnapshotWidthRatio, around: location, center: center)

        UIView.animate(withDuration: 0.3, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            collectionView.transform = gridTransform
            snapshot?.transform = snapshotTransform
        }
    }

    /// The levels a grid can show when at most `maxColumns` fit its width. A narrow grid stops at
    /// `maxColumns` itself, so it still reaches its densest overview between two levels.
    func availableLevels(maxColumns: Int) -> [Int] {
        let maxColumns = min(maxColumns, columnLevels.last ?? maxColumns)
        var levels = columnLevels.filter { $0 <= maxColumns }
        if let last = levels.last, maxColumns > last {
            levels.append(maxColumns)
        }
        return levels
    }

    private func fewerColumns(than numberOfColumns: Int, maxColumns: Int) -> Int? {
        availableLevels(maxColumns: maxColumns).last { $0 < numberOfColumns }
    }

    private func moreColumns(than numberOfColumns: Int, maxColumns: Int) -> Int? {
        availableLevels(maxColumns: maxColumns).first { $0 > numberOfColumns }
    }

    /// The point between the fingers, in the coordinates of the collection view's superview,
    /// which the zoom transform does not affect.
    private func location(of gestureRecognizer: UIPinchGestureRecognizer, in collectionView: UICollectionView) -> CGPoint? {
        guard let superview = collectionView.superview else {
            return nil
        }
        return gestureRecognizer.location(in: superview)
    }

    /// Zooms the grid like a picture, keeping `location` fixed on screen,
    /// and the fading picture of the previous column count with it.
    private func zoom(_ collectionView: UICollectionView, scale: CGFloat, around location: CGPoint) {
        lastLocation = location
        collectionView.transform = transform(scale: scale, around: location, center: collectionView.center)
        fadingSnapshot?.transform = transform(scale: scale * fadingSnapshotWidthRatio, around: location, center: collectionView.center)
    }

    /// A scale of a view centered at `center` that keeps `location` fixed on screen.
    private func transform(scale: CGFloat, around location: CGPoint, center: CGPoint) -> CGAffineTransform {
        CGAffineTransform(
            translationX: (location.x - center.x) * (1 - scale),
            y: (location.y - center.y) * (1 - scale)
        ).scaledBy(x: scale, y: scale)
    }

    /// Redraws the grid with `target` columns under a cross-fade from how it looks now,
    /// keeping the photo under the fingers under the fingers.
    private func switchColumns(to target: Int, widthRatio: CGFloat, in collectionView: UICollectionView, location: CGPoint, changeColumns: (Int) -> Void) {
        guard let superview = collectionView.superview else {
            return
        }

        fadingSnapshot?.removeFromSuperview()
        fadingSnapshot = nil

        if let snapshot = collectionView.snapshotView(afterScreenUpdates: false) {
            snapshot.bounds = CGRect(origin: .zero, size: collectionView.bounds.size)
            snapshot.center = collectionView.center
            snapshot.transform = collectionView.transform
            snapshot.isUserInteractionEnabled = false
            superview.insertSubview(snapshot, aboveSubview: collectionView)
            fadingSnapshot = snapshot
            fadingSnapshotWidthRatio = widthRatio

            UIView.animate(withDuration: 0.4, delay: 0, options: [.allowUserInteraction, .curveEaseInOut]) {
                snapshot.alpha = 0
            } completion: { [weak self] _ in
                snapshot.removeFromSuperview()
                if self?.fadingSnapshot === snapshot {
                    self?.fadingSnapshot = nil
                }
            }
        }

        // The photo under the fingers and where the fingers are on it, before the change.
        let contentPoint = collectionView.convert(location, from: superview)
        let anchorIndexPath = collectionView.indexPathForItem(at: contentPoint) ?? nearestVisibleItem(in: collectionView, to: contentPoint)
        var anchorUnitY: CGFloat = 0.5
        if let anchorIndexPath,
           let frame = collectionView.layoutAttributesForItem(at: anchorIndexPath)?.frame,
           frame.height > 0 {
            anchorUnitY = min(max((contentPoint.y - frame.minY) / frame.height, 0), 1)
        }

        changeColumns(target)

        // Compute the new layout without laying out cells yet: cells are created once,
        // at the final scroll position, not first at the old one and then again.
        let layout = collectionView.collectionViewLayout
        collectionView.transform = .identity
        layout.invalidateLayout()
        layout.prepare()

        if let anchorIndexPath,
           let frame = layout.layoutAttributesForItem(at: anchorIndexPath)?.frame {
            let minimumOffsetY = -collectionView.adjustedContentInset.top
            let maximumOffsetY = max(
                minimumOffsetY,
                layout.collectionViewContentSize.height - collectionView.bounds.height + collectionView.adjustedContentInset.bottom
            )
            let offsetY = frame.minY + anchorUnitY * frame.height - (location.y - collectionView.frame.minY)
            collectionView.contentOffset = CGPoint(x: collectionView.contentOffset.x, y: min(max(offsetY, minimumOffsetY), maximumOffsetY))
        }
        collectionView.layoutIfNeeded()
    }

    private func nearestVisibleItem(in collectionView: UICollectionView, to point: CGPoint) -> IndexPath? {
        func distance(_ indexPath: IndexPath) -> CGFloat {
            guard let frame = collectionView.layoutAttributesForItem(at: indexPath)?.frame else {
                return .greatestFiniteMagnitude
            }
            return hypot(frame.midX - point.x, frame.midY - point.y)
        }

        return collectionView.indexPathsForVisibleItems.min { distance($0) < distance($1) }
    }
}
