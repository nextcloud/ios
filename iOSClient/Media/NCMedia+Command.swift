// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2024 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import UIKit
import NextcloudKit
import SwiftUI

extension NCMedia {
    func setEditMode(_ editMode: Bool) {
        if dataSource.compactMetadatas.isEmpty {
            isEditMode = false
        } else {
            isEditMode = editMode
        }

        fileSelect.removeAll()
        tabBarSelect.selectCount = fileSelect.count

        if let visibleCells = collectionView?.indexPathsForVisibleItems.compactMap({ collectionView?.cellForItem(at: $0) }) {
            for case let cell as NCMediaCell in visibleCells {
                cell.selected(false, color: NCBrandColor.shared.getElement(account: session.account))
            }
        }

        collectionViewReloadData()

        Task {
            await (self.navigationController as? NCMainNavigationController)?.setNavigationLeftItems()
            await (self.navigationController as? NCMainNavigationController)?.setNavigationRightItems()
        }
    }

    /// Tells VoiceOver, on the date button, which dates are on screen.
    func updateVisibleDateRange() {
        let visibleIndexPaths = collectionView.indexPathsForVisibleItems

        guard let firstIndexPath = visibleIndexPaths.min(),
              let lastIndexPath = visibleIndexPaths.max(),
              let firstMetadata = dataSource.getCompactMetadata(indexPath: firstIndexPath),
              let lastMetadata = dataSource.getCompactMetadata(indexPath: lastIndexPath) else {
            if dataSource.isEmpty() {
                lastVisibleDateRange = nil
                buttonDateBarItem.accessibilityValue = nil
            }

            return
        }

        if lastVisibleDateRange?.first == firstIndexPath,
           lastVisibleDateRange?.last == lastIndexPath {
            return
        }

        lastVisibleDateRange = (
            first: firstIndexPath,
            last: lastIndexPath
        )

        let firstDate = firstMetadata.date
        let lastDate = lastMetadata.date
        let calendar = Calendar.current

        let firstYear = calendar.component(.year, from: firstDate)
        let lastYear = calendar.component(.year, from: lastDate)

        let title: String

        if calendar.isDate(firstDate, inSameDayAs: lastDate) {
            title = firstDate.formatted(
                .dateTime
                    .day()
                    .month(.abbreviated)
                    .year()
            )
        } else if firstYear == lastYear {
            let firstDateTitle = firstDate.formatted(
                .dateTime
                    .day()
                    .month(.abbreviated)
            )

            let lastDateTitle = lastDate.formatted(
                .dateTime
                    .day()
                    .month(.abbreviated)
                    .year()
            )

            title = "\(firstDateTitle) – \(lastDateTitle)"
        } else {
            let firstDateTitle = firstDate.formatted(
                .dateTime
                    .day()
                    .month(.abbreviated)
                    .year()
            )

            let lastDateTitle = lastDate.formatted(
                .dateTime
                    .day()
                    .month(.abbreviated)
                    .year()
            )

            title = "\(firstDateTitle) – \(lastDateTitle)"
        }

        buttonDateBarItem.accessibilityValue = title

    }

    @objc func presentMediaDatePicker() {
        let viewController = NCMediaDatePickerViewController(
            availableYearMonths: dataSource.availableYearMonths,
            selectedYearMonth: currentVisibleYearMonth()
        )

        viewController.onDateSelected = { [weak self] yearMonth in
            self?.scrollToMedia(year: yearMonth.year, month: yearMonth.month)
        }

        if let sheet = viewController.sheetPresentationController {
            sheet.detents = [
                .custom(identifier: .init("mediaDatePicker")) { _ in
                    200
                }
            ]
            sheet.prefersGrabberVisible = true
            sheet.prefersScrollingExpandsWhenScrolledToEdge = false
        }

        present(viewController, animated: true)
    }

    private func currentVisibleYearMonth() -> NCYearMonth? {
        let firstIndexPath = collectionView.indexPathsForVisibleItems.min {
            if $0.section == $1.section {
                return $0.item < $1.item
            }

            return $0.section < $1.section
        }

        guard let firstIndexPath,
              let metadata = dataSource.getCompactMetadata(indexPath: firstIndexPath) else {
            return nil
        }

        return NCYearMonth(date: metadata.date)
    }

    private func scrollToMedia(year: Int, month: Int) {
        guard let indexPath = dataSource.firstIndexPath(year: year, month: month) else {
            return
        }

        collectionView.layoutIfNeeded()

        let sectionIndexPath = IndexPath(item: 0, section: indexPath.section)

        if let attributes = collectionView.collectionViewLayout.layoutAttributesForSupplementaryView(
            ofKind: mediaSectionHeader,
            at: sectionIndexPath
        ) {
            let spacingBelowNavigationBar: CGFloat = 16

            let targetOffsetY = max(
                -collectionView.adjustedContentInset.top,
                attributes.frame.minY
                    - collectionView.adjustedContentInset.top
                    - spacingBelowNavigationBar
            )

            collectionView.setContentOffset(
                CGPoint(x: collectionView.contentOffset.x, y: targetOffsetY),
                animated: false
            )
        } else if let attributes = collectionView.collectionViewLayout.layoutAttributesForItem(at: indexPath) {
            // Fallback
            let targetOffsetY = attributes.frame.minY - collectionView.adjustedContentInset.top

            collectionView.setContentOffset(
                CGPoint(x: collectionView.contentOffset.x, y: targetOffsetY),
                animated: false
            )
        }

        collectionView.layoutIfNeeded()

        updateImageCacheWindow(force: true)
    }

    @MainActor
    func updateLeftBarButtonItems(activity: Bool? = nil) {
        let isActivityVisible = activity ?? searchActivityIndicator.isAnimating
        var items: [UIBarButtonItem] = [buttonDateBarItem]

        if isActivityVisible {
            searchActivityIndicator.startAnimating()
            items.append(searchActivityBarButtonItem)
        } else {
            searchActivityIndicator.stopAnimating()
        }

        navigationItem.leftBarButtonItems = items
        (navigationController as? NCMainNavigationController)?.configureSidebarButton()
    }
}

extension NCMedia: NCMediaSelectTabBarDelegate {
    func move() {
        Task {
            let ocIds = self.fileSelect.map { $0 }
            let metadatas = await database.getMetadatasFromOcIdsAsync(ocIds)

            setEditMode(false)

            NCSelectOpen.shared.openView(items: metadatas, controller: self.controller)
        }
    }

    func share() {
        Task {
            let ocIds = self.fileSelect.map { $0 }
            let metadatas = await database.getMetadatasFromOcIdsAsync(ocIds)

            setEditMode(false)
            await NCCreate().createActivityViewController(
                selectedMetadata: metadatas,
                controller: self.controller,
                presentViewController: self,
                sender: nil)
        }
    }

    func delete() {
        let ocIds = self.fileSelect.map { $0 }
        var alertStyle = UIAlertController.Style.actionSheet

        if UIDevice.current.userInterfaceIdiom == .pad {
            alertStyle = .alert
        }

        if !ocIds.isEmpty {
            let alertController = UIAlertController(title: nil, message: nil, preferredStyle: alertStyle)

            alertController.addAction(UIAlertAction(title: NSLocalizedString("_delete_selected_photos_", comment: ""), style: .destructive) { (_: UIAlertAction) in
                self.isEditMode = false
                Task {
                    await (self.navigationController as? NCMediaNavigationController)?.setNavigationRightItems()

                    await self.deleteImages(with: ocIds)
                }
            })

            alertController.addAction(UIAlertAction(title: NSLocalizedString("_cancel_", comment: ""), style: .cancel) { (_: UIAlertAction) in })

            present(alertController, animated: true, completion: { })
        }
    }

    /// Deletes photos the way Files does: they are queued, so they leave the grid at once, show in
    /// Transfers and are deleted a few at a time.
    func deleteImages(with ocIds: [String]) async {
        let metadatas = await self.database.getMetadatasAsync(predicate: NSPredicate(format: "ocId IN %@", ocIds))
        // A photo without a row has nothing left to delete: it only leaves the grid.
        var removed = Set(ocIds).subtracting(metadatas.map(\.ocId))

        // An encrypted folder has its own delete, which the queue does not do.
        for metadata in metadatas where metadata.isDirectoryE2EE {
            let error = await NCNetworkingE2EEDelete().delete(metadata: metadata)
            if error == .success || error.errorCode == self.global.errorResourceNotFound {
                removed.insert(metadata.ocId)
            }
        }

        // Queueing reloads the grid without these photos, see `transferReloadDataSource`.
        let queued = metadatas.filter { !$0.isDirectoryE2EE }
        if !queued.isEmpty {
            let error = await self.networking.setStatusWaitDelete(metadatas: queued)
            if error != .success {
                await showErrorBanner(windowScene: self.windowScene, error: error)
            }
        }

        if !removed.isEmpty {
            self.dataSource.removeCompactMetadata(Array(removed))
            self.collectionViewReloadData()
        }
    }
}
