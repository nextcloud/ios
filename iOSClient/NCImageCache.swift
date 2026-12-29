// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2021 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import UIKit

final class NCImageCache: @unchecked Sendable {
    static let shared = NCImageCache()

    private let utility = NCUtility()
    private let cache = NSCache<NSString, UIImage>()
    /// Images kept at most. The small previews take little memory and fill a screen by the hundreds
    /// (about 310 cells at 12 columns on a phone), so the count leaves room for a few screens of them;
    /// bigger previews reach `maximumCachedBytes` long before.
    private let maximumCachedImages = 1020
    /// Memory the cached images may take, whatever their size: a quarter of a gigabyte,
    /// or less on devices with little memory.
    private let maximumCachedBytes = Int(min(ProcessInfo.processInfo.physicalMemory / 16, 256 * 1024 * 1024))

    private lazy var mediaWindowCache = MediaWindowCache(
        maximumCachedImages: maximumCachedImages,
        imageCache: self
    )

    struct ImageCacheWindowItem: Sendable {
        let ocId: String
        let etag: String
    }
    private func imageCacheKey(ocId: String, etag: String, ext: String) -> String {
        "\(ocId)-\(etag)-\(ext)"
    }

    private init() {
        cache.countLimit = maximumCachedImages
        cache.totalCostLimit = maximumCachedBytes

        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.removeAll()
        }

        NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.removeAll()
        }
    }

    private func cacheKey(ocId: String, etag: String, ext: String) -> NSString {
        imageCacheKey(ocId: ocId, etag: etag, ext: ext) as NSString
    }

    func addImageCache(ocId: String, etag: String, image: UIImage, ext: String) {
        cache.setObject(image, forKey: cacheKey(ocId: ocId, etag: etag, ext: ext), cost: memoryCost(of: image))
    }

    func addImageCache(image: UIImage, key: String) {
        cache.setObject(image, forKey: key as NSString, cost: memoryCost(of: image))
    }

    func getImageCache(ocId: String, etag: String, ext: String) -> UIImage? {
        cache.object(forKey: cacheKey(ocId: ocId, etag: etag, ext: ext))
    }

    /// A cached preview of another size, to show while the one of size `ext` loads,
    /// for example right after the number of columns changes. Bigger sizes come first, as they stay sharp.
    func getImageCacheOfOtherSize(ocId: String, etag: String, ext: String) -> UIImage? {
        let sizes = NCGlobal.shared.previewExtAll
        guard let index = sizes.firstIndex(of: ext) else {
            return nil
        }
        let otherSizes = sizes[(index + 1)...] + sizes[..<index].reversed()

        for otherExt in otherSizes {
            if let image = getImageCache(ocId: ocId, etag: etag, ext: otherExt) {
                return image
            }
        }
        return nil
    }

    /// Bytes the decoded image takes in memory.
    private func memoryCost(of image: UIImage) -> Int {
        if let cgImage = image.cgImage {
            return cgImage.bytesPerRow * cgImage.height
        }
        return Int(image.size.width * image.scale * image.size.height * image.scale * 4)
    }

    func getImageCache(key: String) -> UIImage? {
        return cache.object(forKey: key as NSString)
    }

    func removeAll() {
        cache.removeAllObjects()

        Task {
            await mediaWindowCache.removeAll()
        }
    }

    // MARK: -

    func updateImageCacheWindow(
        imageCacheWindowItems: [ImageCacheWindowItem],
        centerIndex: Int,
        numberOfColumns: Int,
        viewWidth: CGFloat,
        session: NCSession.Session,
        force: Bool = false
    ) {
        Task {
            await mediaWindowCache.update(
                imageCacheWindowItems: imageCacheWindowItems,
                centerIndex: centerIndex,
                numberOfColumns: numberOfColumns,
                viewWidth: viewWidth,
                session: session,
                force: force
            )
        }
    }

    // MARK: -

    func getImageFile(colors: [UIColor] = [NCBrandColor.shared.iconImageColor2]) -> UIImage {
        utility.loadImage(named: "doc", colors: colors)
    }

    func getImageShared(colors: [UIColor] = NCBrandColor.shared.iconImageMultiColors) -> UIImage {
        utility.loadImage(named: "person.fill.badge.plus", colors: colors)
    }

    func getImageCanShare(colors: [UIColor] = NCBrandColor.shared.iconImageMultiColors) -> UIImage {
        utility.loadImage(named: "person.fill.badge.plus", colors: colors)
    }

    func getImageShareByLink(colors: [UIColor] = [NCBrandColor.shared.iconImageColor]) -> UIImage {
        utility.loadImage(named: "link", colors: colors)
    }

    func getImageFavorite(colors: [UIColor] = [NCBrandColor.shared.yellowFavorite]) -> UIImage {
        utility.loadImage(named: "star.fill", colors: colors)
    }

    func getImageOfflineFlag(colors: [UIColor] = [.systemGreen]) -> UIImage {
        utility.loadImage(named: "arrow.down.circle.fill", colors: colors)
    }

    func getImageLocal(colors: [UIColor] = [.systemGreen]) -> UIImage {
        utility.loadImage(named: "checkmark.circle.fill", colors: colors)
    }

    func getImageCheckedYes(color: UIColor) -> UIImage? {
        let config = UIImage.SymbolConfiguration(paletteColors: [.white, color])
        return UIImage(systemName: "checkmark.circle.fill", withConfiguration: config)
    }

    func getImageCheckedNo(color: UIColor) -> UIImage? {
        let weightConfig = UIImage.SymbolConfiguration(weight: .light)
        let colorConfig = UIImage.SymbolConfiguration(paletteColors: [color])
        let config = weightConfig.applying(colorConfig)
        return UIImage(systemName: "circle", withConfiguration: config)
    }

    func getImageButtonMore(colors: [UIColor] = [NCBrandColor.shared.iconImageColor]) -> UIImage {
        utility.loadImage(named: "ellipsis", colors: colors)
    }

    func getImageButtonStop(colors: [UIColor] = [NCBrandColor.shared.iconImageColor]) -> UIImage {
        utility.loadImage(named: "stop.circle", colors: colors)
    }

    func getImageButtonMoreLock(colors: [UIColor] = [NCBrandColor.shared.iconImageColor]) -> UIImage {
        utility.loadImage(named: "lock.fill", colors: colors)
    }

    func getFolder(account: String) -> UIImage {
        UIImage(named: "folder")!.image(color: NCBrandColor.shared.getElement(account: account))
    }

    func getFolderEncrypted(account: String) -> UIImage {
        UIImage(named: "folderEncrypted")!.image(color: NCBrandColor.shared.getElement(account: account))
    }

    func getFolderSharedWithMe(account: String) -> UIImage {
        UIImage(named: "folder_shared_with_me")!.image(color: NCBrandColor.shared.getElement(account: account))
    }

    func getFolderPublic(account: String) -> UIImage {
        UIImage(named: "folder_public")!.image(color: NCBrandColor.shared.getElement(account: account))
    }

    func getFolderGroup(account: String) -> UIImage {
        UIImage(named: "folder_group")!.image(color: NCBrandColor.shared.getElement(account: account))
    }

    func getFolderExternal(account: String) -> UIImage {
        UIImage(named: "folder_external")!.image(color: NCBrandColor.shared.getElement(account: account))
    }

    func getFolderAutomaticUpload(account: String) -> UIImage {
        UIImage(named: "folderAutomaticUpload")!.image(color: NCBrandColor.shared.getElement(account: account))
    }
}

private actor MediaWindowCache {
    private let maximumCachedImages: Int
    private unowned let imageCache: NCImageCache

    private var lastCacheCenterIndex: Int?
    private var lastCacheExtension: String?
    private var cacheWindowTask: Task<Void, Never>?

    /// Images preloaded around the one in the middle of the screen, for previews of size `ext`.
    /// The whole cache for the small previews, as many of them are on screen at once; half of it
    /// for the bigger ones, which are fewer on screen and cost much more to read and decode.
    private func cacheWindowSize(ext: String) -> Int {
        let isSmall = NCGlobal.shared.previewSmallSizes.contains { $0.ext == ext }
        return isSmall ? maximumCachedImages : maximumCachedImages / 2
    }

    init(
        maximumCachedImages: Int,
        imageCache: NCImageCache
    ) {
        self.maximumCachedImages = maximumCachedImages
        self.imageCache = imageCache
    }

    func removeAll() {
        cacheWindowTask?.cancel()
        cacheWindowTask = nil
        lastCacheCenterIndex = nil
        lastCacheExtension = nil
    }

    func update(
        imageCacheWindowItems: [NCImageCache.ImageCacheWindowItem],
        centerIndex: Int,
        numberOfColumns: Int,
        viewWidth: CGFloat,
        session: NCSession.Session,
        force: Bool
    ) {
        guard imageCacheWindowItems.indices.contains(centerIndex) else {
            return
        }

        let ext = NCGlobal.shared.getSizeExtension(column: numberOfColumns, viewWidth: viewWidth)

        if !force,
           lastCacheExtension == ext,
           let lastCacheCenterIndex,
           abs(centerIndex - lastCacheCenterIndex) < cacheWindowSize(ext: ext) / 6 {
            return
        }

        lastCacheCenterIndex = centerIndex
        lastCacheExtension = ext

        cacheWindowTask?.cancel()

        cacheWindowTask = Task { [weak self] in
            guard let self else {
                return
            }

            await self.load(imageCacheWindowItems: imageCacheWindowItems, centerIndex: centerIndex, ext: ext, session: session)
        }
    }

    private func load(imageCacheWindowItems: [NCImageCache.ImageCacheWindowItem], centerIndex: Int, ext: String, session: NCSession.Session) async {
        guard imageCacheWindowItems.indices.contains(centerIndex) else {
            return
        }
        let cacheWindowRadius = cacheWindowSize(ext: ext) / 2
        let lowerBound = max(0, centerIndex - cacheWindowRadius)
        let upperBound = min(imageCacheWindowItems.count, centerIndex + cacheWindowRadius + 1)
        // From the center outwards: after a jump, the items on screen load first.
        let indices = (lowerBound..<upperBound).sorted { abs($0 - centerIndex) < abs($1 - centerIndex) }
        let userId = session.userId
        let urlBase = session.urlBase

        for index in indices {
            guard !Task.isCancelled else {
                return
            }
            let item = imageCacheWindowItems[index]
            if imageCache.getImageCache(ocId: item.ocId, etag: item.etag, ext: ext) != nil {
                continue
            }
            // A preview not on disk yet is tried again next time: the cell may have downloaded it since.
            let image = await Task.detached(priority: .utility) {
                autoreleasepool {
                    // Decode here, not on the main thread when the cell first draws it.
                    let utility = NCUtility()
                    let image = utility.getImage(ocId: item.ocId, etag: item.etag, ext: ext, userId: userId, urlBase: urlBase)
                    // A cell that scrolls in after this image left the memory cache has a picture at once.
                    utility.createImagePlaceholderIfNeeded(ocId: item.ocId, etag: item.etag, userId: userId, urlBase: urlBase)
                    return image?.preparingForDisplay() ?? image
                }
            }.value
            guard !Task.isCancelled else {
                return
            }
            if let image {
                imageCache.addImageCache(ocId: item.ocId, etag: item.etag, image: image, ext: ext)
            }
        }
    }
}
