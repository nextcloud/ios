// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import UIKit

extension NCMedia: UIScrollViewDelegate {
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        updateScrollSpeed(scrollView)
        updateVisibleDateRange()

        if !dataSource.compactMetadatas.isEmpty {
            setNeedsStatusBarAppearanceUpdate()
        }
    }

    func scrollViewDidEndDragging(
        _ scrollView: UIScrollView,
        willDecelerate decelerate: Bool
    ) {
        if !decelerate {
            updateImageCacheWindow()
            searchNewMedia()
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        updateImageCacheWindow()
        searchNewMedia()
    }

    /// Measures how fast the grid moves and sets `isScrollingFast`.
    ///
    /// It covers every way of scrolling with one rule: a finger, the scroll indicator dragged along the
    /// library, the jump to the top. When the grid slows down, or 0.1 seconds after it last moved fast,
    /// the cells on screen load the previews they skipped.
    private func updateScrollSpeed(_ scrollView: UIScrollView) {
        let now = CACurrentMediaTime()
        let offset = scrollView.contentOffset.y
        let last = lastScrollSample
        lastScrollSample = (offset, now)

        let wasScrollingFast = isScrollingFast
        if let last, now > last.time, now - last.time < 0.25 {
            isScrollingFast = abs(offset - last.offset) / (now - last.time) > scrollView.bounds.height * 2
        } else {
            // The first move after a pause: no speed to measure yet.
            isScrollingFast = false
        }

        loadVisiblePreviewsWorkItem?.cancel()
        loadVisiblePreviewsWorkItem = nil

        if isScrollingFast {
            let workItem = DispatchWorkItem { [weak self] in
                self?.isScrollingFast = false
                self?.loadVisiblePreviews()
            }
            loadVisiblePreviewsWorkItem = workItem
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: workItem)
        } else if wasScrollingFast {
            loadVisiblePreviews()
        }
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        updateImageCacheWindow(force: true)
    }
}
