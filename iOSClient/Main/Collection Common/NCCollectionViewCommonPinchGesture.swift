// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2024 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import UIKit

extension NCCollectionViewCommon {
    @objc func handlePinchGesture(_ gestureRecognizer: UIPinchGestureRecognizer) {
        guard isLayoutPhoto else { return }

        columnsPinchTransition.handle(gestureRecognizer,
                                      in: collectionView,
                                      numberOfColumns: numberOfColumns,
                                      maxColumns: maxColumns) { [weak self] columns in
            guard let self else {
                return
            }
            self.numberOfColumns = columns

            self.database.updatePhotoLayoutForView(account: self.session.account, key: self.global.layoutViewFiles, serverUrl: self.serverUrl) { layout in
                layout.columnPhoto = columns
            }

            // Reload so thumbnails match the new cell size.
            self.collectionView.reloadData()
        }
    }
}
