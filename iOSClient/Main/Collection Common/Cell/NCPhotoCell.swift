// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2024 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit

class NCPhotoCell: UICollectionViewCell, UIGestureRecognizerDelegate, NCCellMainProtocol {
    @IBOutlet weak var imageItem: UIImageView!
    @IBOutlet weak var imageSelect: UIImageView!
    @IBOutlet weak var imageVisualEffect: UIVisualEffectView!

    var metadata: tableMetadata?
    var previewImg: UIImageView? {
        get { return imageItem }
        set { imageItem = newValue }
    }

    override func awakeFromNib() {
        super.awakeFromNib()

        initCell()
    }

    override func prepareForReuse() {
        super.prepareForReuse()

        initCell()
    }

    func initCell() {
        accessibilityHint = nil
        accessibilityLabel = nil
        accessibilityValue = nil

        imageItem.image = nil

        imageVisualEffect.isHidden = false
        imageVisualEffect.effect = nil
        imageVisualEffect.alpha = 0
        imageVisualEffect.isUserInteractionEnabled = false
        imageVisualEffect.backgroundColor = UIColor.white.withAlphaComponent(0.2)
    }

    override func snapshotView(afterScreenUpdates afterUpdates: Bool) -> UIView? {
        return nil
    }

    func selected(_ status: Bool, isEditMode: Bool, color: UIColor) {
        imageVisualEffect.alpha = status ? 1 : 0
        imageSelect.alpha = status ? 1 : 0
        // Building the symbol image is costly: only when it shows.
        imageSelect.image = status ? NCImageCache.shared.getImageCheckedYes(color: color) : nil
    }

    func setAccessibility(label: String, value: String) {
        accessibilityLabel = label
        accessibilityValue = value
    }
}

extension NCCollectionViewCommon {
    // MARK: - LAYOUT PHOTO
    //
    func photoCell(cell: NCPhotoCell, indexPath: IndexPath, metadata: tableMetadata) -> NCPhotoCell {
        let ext = global.getSizeExtension(column: self.numberOfColumns, viewWidth: self.collectionView.bounds.width)

        cell.metadata = metadata

        if let image = imageCache.getImageCache(ocId: metadata.ocId, etag: metadata.etag, ext: ext) {
            cell.previewImg?.image = image
            cell.previewImg?.contentMode = .scaleAspectFill
        } else {
            // Read and decode the preview off the main thread: many cells appear at once when the number
            // of columns changes. Until it loads, show a cached preview of another size if there is one,
            // or the blurred picture of the BlurHash for a photo whose preview was never downloaded.
            let fallbackImage = imageCache.getImageCacheOfOtherSize(ocId: metadata.ocId, etag: metadata.etag, ext: ext)
                ?? imageCache.getBlurhashImage(metadata.blurhash)
            cell.previewImg?.image = fallbackImage
            cell.previewImg?.contentMode = .scaleAspectFill

            let ocId = metadata.ocId
            let etag = metadata.etag
            let userId = metadata.userId
            let urlBase = metadata.urlBase
            let iconName = metadata.iconName
            let account = metadata.account

            Task { [weak self, weak cell] in
                let image = await Task.detached(priority: .userInitiated) {
                    let image = NCUtility().getImage(ocId: ocId, etag: etag, ext: ext, userId: userId, urlBase: urlBase)
                    return image?.preparingForDisplay() ?? image
                }.value

                guard let self, let cell, cell.metadata?.ocId == ocId else {
                    return
                }

                if let image {
                    self.imageCache.addImageCache(ocId: ocId, etag: etag, image: image, ext: ext)
                    cell.previewImg?.image = image
                    cell.previewImg?.contentMode = .scaleAspectFill
                } else if fallbackImage == nil {
                    cell.previewImg?.contentMode = .scaleAspectFit
                    if iconName.isEmpty {
                        cell.previewImg?.image = self.imageCache.getImageFile()
                    } else {
                        cell.previewImg?.image = self.utility.loadImage(named: iconName, useTypeIconFile: true, account: account)
                    }
                }
            }
        }

        // Edit mode
        //
        if fileSelect.contains(metadata.ocId) {
            cell.selected(true, isEditMode: isEditMode, color: NCBrandColor.shared.getElement(account: session.account))
        } else {
            cell.selected(false, isEditMode: isEditMode, color: NCBrandColor.shared.getElement(account: session.account))
        }

        return cell
    }
}
