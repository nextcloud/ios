// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2024 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import UIKit

extension NCMedia {
    @objc func handlePinchGesture(_ gestureRecognizer: UIPinchGestureRecognizer) {
        if gestureRecognizer.state == .began {
            Task {
                await networkRemoveAll()
            }
        }

        columnsPinchTransition.handle(gestureRecognizer,
                                      in: collectionView,
                                      numberOfColumns: numberOfColumns,
                                      maxColumns: maxColumns) { [weak self] columns in
            guard let self else {
                return
            }
            self.numberOfColumns = columns
            self.buildMediaPhotoVideo(columnCount: columns)

            self.database.updatePhotoLayoutForView(account: self.session.account, key: self.global.layoutViewMedia, serverUrl: "") { layout in
                layout.columnPhoto = columns
            }

            // Reload so thumbnails match the new cell size.
            self.collectionViewReloadData()
            self.setTitleDate()
            // A release can switch columns after the gesture ended.
            if !self.isPinchGestureActive {
                self.updateImageCacheWindow(force: true)
            }
        }

        switch gestureRecognizer.state {
        case .ended, .cancelled, .failed:
            // The pinch stopped the search for new media and the thumbnails follow the cell size: restart both.
            updateImageCacheWindow(force: true)
            searchNewMedia()
        default:
            break
        }
    }
}
