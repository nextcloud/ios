// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2019 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit
import NextcloudKit
import RealmSwift

extension NCMedia: UICollectionViewDataSource {
    func collectionView(_ collectionView: UICollectionView, viewForSupplementaryElementOfKind kind: String, at indexPath: IndexPath) -> UICollectionReusableView {
        if kind == mediaSectionHeader {
            if dataSource.isEmpty() {
                guard let header = collectionView.dequeueReusableSupplementaryView(
                    ofKind: kind,
                    withReuseIdentifier: "sectionFirstHeaderEmptyData",
                    for: indexPath
                ) as? NCSectionFirstHeaderEmptyData else {
                    return NCSectionFirstHeaderEmptyData()
                }
                header.emptyImage.isHidden = false
                header.emptyDescription.isHidden = false
                header.isUserInteractionEnabled = false

                header.emptyImage.image = utility.loadImage(
                    named: "photo",
                    colors: [
                        NCBrandColor.shared.getElement(
                            account: session.account
                        )
                    ]
                )

                if searchMediaInProgress || datasourceMediaInProgress {
                    header.emptyTitle.text = NSLocalizedString(
                        "_search_in_progress_",
                        comment: ""
                    )
                } else {
                    let emptyTitle = switch filter {
                    case .favorites: "_favorite_no_files_"
                    case .onThisDay: "_media_on_this_day_empty_"
                    default: "_tutorial_photo_view_"
                    }
                    header.emptyTitle.text = NSLocalizedString(emptyTitle, comment: "")
                }

                header.emptyDescription.text = ""

                return header
            }

            guard let header = collectionView.dequeueReusableSupplementaryView(
                ofKind: kind,
                withReuseIdentifier: "sectionHeader",
                for: indexPath
            ) as? NCMediaSectionHeader else {
                return NCMediaSectionHeader()
            }
            header.isUserInteractionEnabled = false

            guard let yearMonth = dataSource.yearMonth(for: indexPath.section) else {
                header.titleLabel.text = nil
                return header
            }

            var components = DateComponents()
            components.year = yearMonth.year
            components.month = yearMonth.month
            components.day = 1

            if let date = Calendar.current.date(from: components) {
                header.titleLabel.text = date.formatted(
                    .dateTime
                        .month(.wide)
                        .year()
                )
            } else {
                header.titleLabel.text = "\(yearMonth.month)/\(yearMonth.year)"
            }

            return header
        }

        guard let footer = collectionView.dequeueReusableSupplementaryView(
            ofKind: kind,
            withReuseIdentifier: "sectionFooter",
            for: indexPath
        ) as? NCSectionFooter else {
            return NCSectionFooter()
        }

        guard indexPath.section == dataSource.numberOfSections - 1 else {
            footer.setTitleLabel("")
            return footer
        }

        let images = dataSource.compactMetadatas.filter(\.isImage).count
        let videos = dataSource.compactMetadatas.count - images

        footer.setTitleLabel(
            "\(images) "
            + NSLocalizedString("_images_", comment: "")
            + " • "
            + "\(videos) "
            + NSLocalizedString("_video_", comment: "")
        )

        return footer
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        guard !dataSource.isEmpty() else {
            return 0
        }
        return dataSource.numberOfItems(in: section)
    }

    func numberOfSections(in collectionView: UICollectionView) -> Int {
        dataSource.isEmpty() ? 1 : dataSource.numberOfSections
    }

    func collectionView(_ collectionView: UICollectionView,
                        didEndDisplaying cell: UICollectionViewCell,
                        forItemAt indexPath: IndexPath) {
        guard let cell = cell as? NCMediaCell else {
            return
        }
        // Read it now: when the task runs, the cell can already show another photo.
        let identifier = cell.identifier
        // Most cells never started a download: no task for those, a fast scroll drops hundreds of cells a second.
        guard previewDownloadsStarted.remove(identifier) != nil else {
            return
        }

        Task {
            await NCTransferCoordinator.shared.cancel(identifier: identifier)
        }
    }

    func collectionView(_ collectionView: UICollectionView,
                        willDisplay cell: UICollectionViewCell,
                        forItemAt indexPath: IndexPath) {
        // A cell that flies by does not need its preview downloaded: see `loadVisiblePreviews`.
        guard !isScrollingFast else {
            return
        }
        // The collection view prepares cells before they are on screen. One prepared while the grid
        // was flying by has only its thumbnail, and `loadVisiblePreviews` did not see it; one whose
        // preview was read before it came on screen was not there to take it.
        if let cell = cell as? NCMediaCell,
           let compactMetadata = dataSource.getCompactMetadata(indexPath: indexPath),
           cell.identifier == compactMetadata.ocId {
            let ext = global.getSizeExtension(column: numberOfColumns, viewWidth: collectionView.bounds.width)
            showPreview(in: cell, ocId: compactMetadata.ocId, etag: compactMetadata.etag, ext: ext, indexPath: indexPath)
        }
        downloadPreviewIfNeeded(indexPath: indexPath)
    }

    /// Downloads the preview of a photo when it is not on disk, and shows it in its cell.
    func downloadPreviewIfNeeded(indexPath: IndexPath) {
        guard let compactMetadata = dataSource.getCompactMetadata(indexPath: indexPath) else {
            return
        }
        let ocId = compactMetadata.ocId
        let etag = compactMetadata.etag
        let ext = NCGlobal.shared.getSizeExtension(column: self.numberOfColumns, viewWidth: self.collectionView.bounds.width)
        let userId = self.session.userId
        let urlBase = self.session.urlBase

        Task {
            // Check the disk off the main thread: it is several file system calls per cell,
            // and many cells appear at once when the number of columns changes.
            let imageExists = await Task.detached(priority: .utility) {
                NCUtilityFileSystem().fileProviderStorageImageExists(ocId, etag: etag, userId: userId, urlBase: urlBase)
            }.value

            guard !imageExists,
                  self.collectionView.visibleCells.contains(where: { ($0 as? NCMediaCell)?.identifier == ocId }) else {
                return
            }
            self.previewDownloadsStarted.insert(ocId)

            await NCTransferCoordinator.shared.start(
                identifier: ocId,
                priority: .visible
            ) {
                guard var metadata = await NCManageDatabase.shared.getMetadataFromOcIdAsync(ocId) else {
                    return
                }

                if metadata.placeholder {
                    let result = await self.networking.readFileAsync(
                        serverUrlFileName: metadata.serverUrlFileName,
                        account: metadata.account
                    )

                    guard !Task.isCancelled,
                          result.error == .success,
                          let hydratedMetadata = result.metadata else {
                        return
                    }

                    await self.database.addMetadataAsync(hydratedMetadata)
                    metadata = hydratedMetadata
                }

                let iconName = metadata.iconName
                let account = metadata.account

                let result = await NextcloudKit.shared.downloadPreviewAsync(
                    fileId: metadata.fileId,
                    etag: metadata.etag,
                    account: metadata.account
                )

                guard !Task.isCancelled,
                      result.error == .success,
                      let data = result.responseData?.data else {
                    return
                }

                let image = NCUtility().createImageFileFrom(
                    data: data,
                    metadata: metadata,
                    ext: ext)

                await MainActor.run {
                    guard let visibleIndexPath = self.collectionView.indexPathsForVisibleItems.first(where: {
                        self.dataSource.getCompactMetadata(indexPath: $0)?.ocId == ocId
                    }),
                    let cell = self.collectionView.cellForItem(at: visibleIndexPath) as? NCMediaCell, cell.identifier == ocId,
                    // After a pinch the cell shows another size: don't put back the old one.
                    ext == self.global.getSizeExtension(column: self.numberOfColumns, viewWidth: self.collectionView.bounds.width) else {
                        return
                    }

                    if let image {
                        cell.image.contentMode = .scaleAspectFill

                        UIView.transition(
                            with: cell.image,
                            duration: 0.75,
                            options: .transitionCrossDissolve
                        ) {
                            cell.image.image = image
                        }
                    } else {
                        cell.image.contentMode = .scaleAspectFit
                        cell.image.image = NCUtility().loadImage(
                            named: iconName,
                            useTypeIconFile: true,
                            account: account
                        )
                    }
                }
            }
        }
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        guard let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: "mediaCell",
            for: indexPath
        ) as? NCMediaCell else {
            fatalError("Unable to dequeue MediaCell with identifier mediaCell")
        }

        guard let compactMetadata = dataSource.getCompactMetadata(indexPath: indexPath) else {
            return cell
        }

        let ocId = compactMetadata.ocId
        let etag = compactMetadata.etag
        let ext = global.getSizeExtension(column: numberOfColumns, viewWidth: self.collectionView.bounds.width)

        let userId = session.userId
        let urlBase = session.urlBase

        let cachedImage = imageCache.getImageCache(ocId: ocId, etag: etag, ext: ext)
        // Until the preview of the right size loads, show one of another size if there is one in memory,
        // so cells are not empty right after the number of columns changes. Otherwise show the thumbnail
        // from the store: a fast scroll outruns the loading tasks, and the cell would stay empty.
        // A photo never downloaded has no thumbnail either: it shows the blurred picture of its BlurHash.
        let placeholderImage = cachedImage == nil
            ? imageCache.getImageCacheOfOtherSize(ocId: ocId, etag: etag, ext: ext)
                ?? imageCache.getThumbnail(ocId: ocId, etag: etag, userId: userId, urlBase: urlBase)
                ?? imageCache.getBlurhashImage(compactMetadata.blurhash)
            : nil
        cell.image.image = cachedImage ?? placeholderImage
        cell.date = compactMetadata.date
        cell.identifier = ocId
        cell.imageStatus.image = nil

        // The cell's own frame is still the one of its previous use: ask the layout for its new width.
        let cellWidth = collectionView.layoutAttributesForItem(at: indexPath)?.frame.width ?? cell.bounds.width
        if cellWidth > 60 {
            if compactMetadata.isVideo {
                cell.imageStatus.image = playImage
            } else if compactMetadata.isLivePhoto {
                cell.imageStatus.image = livePhotoImage
            }
        }

        let selectionColor = NCBrandColor.shared.getElement(
            account: session.account
        )

        cell.selected(isEditMode && fileSelect.contains(ocId), color: selectionColor)

        // While the grid flies by, the thumbnail is all a cell has time to show. Loading its preview starts
        // two tasks and comes back to the main thread for a cell that is gone by then, hundreds of times
        // a second in a dense grid: `loadVisiblePreviews` does it once the grid slows down.
        if cachedImage == nil, !isScrollingFast {
            loadPreview(ocId: ocId, etag: etag, ext: ext, indexPath: indexPath)
        }

        return cell
    }

    /// Reads from disk the preview of size `ext` of a photo and shows it in its cell, if still on screen.
    func loadPreview(ocId: String, etag: String, ext: String, indexPath: IndexPath) {
        let cacheKey = "\(ocId)-\(etag)-\(ext)"
        guard imageLoadingTasks[cacheKey] == nil else {
            return
        }
        let userId = session.userId
        let urlBase = session.urlBase

        imageLoadingTasks[cacheKey] = Task(priority: .utility) { [weak self, weak collectionView] in
            guard let self else {
                return
            }

            let image = await Task.detached(priority: .utility) {
                let image = self.utility.getImage(
                    ocId: ocId,
                    etag: etag,
                    ext: ext,
                    userId: userId,
                    urlBase: urlBase
                )
                // The next time the cell appears it has a picture at once.
                self.imageCache.createThumbnailIfNeeded(ocId: ocId, etag: etag, userId: userId, urlBase: urlBase)
                // Decode here, not on the main thread when the cell first draws it.
                return image?.preparingForDisplay() ?? image
            }.value

            guard !Task.isCancelled else {
                await MainActor.run {
                    self.imageLoadingTasks[cacheKey] = nil
                }
                return
            }

            await MainActor.run {
                defer {
                    self.imageLoadingTasks[cacheKey] = nil
                }

                guard let image else {
                    return
                }

                self.imageCache.addImageCache(ocId: ocId, etag: etag, image: image, ext: ext)

                guard let collectionView,
                      let currentCell = collectionView.cellForItem(
                        at: indexPath
                      ) as? NCMediaCell,
                      currentCell.identifier == ocId,
                      // After a pinch the cell shows another size: a slower, older one must not replace it.
                      ext == self.global.getSizeExtension(column: self.numberOfColumns, viewWidth: collectionView.bounds.width) else {
                    return
                }

                currentCell.image.image = image
            }
        }
    }

    /// Loads the preview of every cell on screen that still shows a thumbnail or nothing, and downloads
    /// the missing ones: what `cellForItemAt` and `willDisplay` left out while the grid was scrolling fast.
    func loadVisiblePreviews() {
        let ext = global.getSizeExtension(column: numberOfColumns, viewWidth: collectionView.bounds.width)

        for indexPath in collectionView.indexPathsForVisibleItems {
            guard let compactMetadata = dataSource.getCompactMetadata(indexPath: indexPath),
                  let cell = collectionView.cellForItem(at: indexPath) as? NCMediaCell,
                  cell.identifier == compactMetadata.ocId else {
                continue
            }
            if !showPreview(in: cell, ocId: compactMetadata.ocId, etag: compactMetadata.etag, ext: ext, indexPath: indexPath) {
                downloadPreviewIfNeeded(indexPath: indexPath)
            }
        }
    }

    /// Shows in a cell the preview of size `ext` that is in memory, or reads it from disk.
    /// - Returns: Whether the preview was in memory.
    @discardableResult
    private func showPreview(in cell: NCMediaCell, ocId: String, etag: String, ext: String, indexPath: IndexPath) -> Bool {
        guard let image = imageCache.getImageCache(ocId: ocId, etag: etag, ext: ext) else {
            loadPreview(ocId: ocId, etag: etag, ext: ext, indexPath: indexPath)
            return false
        }
        if cell.image.image !== image {
            cell.image.image = image
        }
        return true
    }
}
