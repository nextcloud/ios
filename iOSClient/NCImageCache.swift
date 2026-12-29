// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2021 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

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

    // MARK: - Media thumbnails

    private let thumbnailStoresLock = NSLock()
    private var thumbnailStores: [String: NCMediaThumbnailStore] = [:]
    private var thumbnailFillTask: Task<Void, Never>?
    /// The account and number of photos of the last list given to `fillThumbnails`.
    private var thumbnailFillKey: String?
    /// The photos `fillThumbnails` has looked at since the app started.
    private var thumbnailFillSeen = Set<String>()
    /// Short side in pixels of the thumbnails in the store. Like the 128 px preview, a thumbnail fills
    /// a square cell: its long side is at most twice that.
    private let thumbnailShortSide = 64

    /// Where the thumbnail stores are: one directory per account, in the caches of the app.
    private var thumbnailStoresDirectory: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent("MediaThumbnails", isDirectory: true)
    }

    /// The store of the smallest thumbnails of an account's photos, opened the first time it is asked for.
    ///
    /// This is the only place that ties a store to an account: `NCMediaThumbnailStore` itself only knows a directory.
    private func thumbnailStore(userId: String, urlBase: String) -> NCMediaThumbnailStore? {
        let key = userId + " " + urlBase

        return thumbnailStoresLock.withLock {
            if let store = thumbnailStores[key] {
                return store
            }
            guard let host = URL(string: urlBase)?.host,
                  let directory = thumbnailStoresDirectory?.appendingPathComponent(NCUtilityFileSystem().getPathDomain(userId: userId, host: host), isDirectory: true) else {
                return nil
            }
            let store = NCMediaThumbnailStore(directory: directory)
            thumbnailStores[key] = store

            return store
        }
    }

    /// The thumbnail a Media cell shows at once while the preview of its size loads. Fast enough for the main thread.
    func getThumbnail(ocId: String, etag: String, userId: String, urlBase: String) -> UIImage? {
        guard let data = thumbnailStore(userId: userId, urlBase: urlBase)?.thumbnail(id: ocId, version: etag) else {
            return nil
        }
        return UIImage(data: data)
    }

    /// Makes the thumbnail of a photo from its 256 px preview and stores it, unless it is there already.
    /// Call it off the main thread.
    func createThumbnailIfNeeded(ocId: String, etag: String, userId: String, urlBase: String) {
        guard let store = thumbnailStore(userId: userId, urlBase: urlBase) else {
            return
        }
        createThumbnailIfNeeded(ocId: ocId, etag: etag, store: store, previewsDirectory: NCUtilityFileSystem().getDocumentStorage(userId: userId, urlBase: urlBase))
    }

    /// `previewsDirectory` is the directory of the account that holds one directory of previews per photo.
    /// The path of the 256 px preview is built here, without `getDirectoryProviderStorageImageOcId`:
    /// that one creates the directory of the photo, and `fillThumbnails` asks for every photo of the library.
    private func createThumbnailIfNeeded(ocId: String, etag: String, store: NCMediaThumbnailStore, previewsDirectory: String) {
        guard !store.contains(id: ocId, version: etag),
              let data = thumbnailData(path: previewsDirectory + "/" + ocId + "/" + etag + NCGlobal.shared.previewExt256) else {
            return
        }
        store.store(data, id: ocId, version: etag)
    }

    /// The JPEG data of the thumbnail of the image file at `path`, or nil when there is no such image.
    ///
    /// ImageIO scales the image down while it decodes it. That costs far less than decoding it whole,
    /// drawing it smaller and reading the result back, and `fillThumbnails` does this for a whole library.
    private func thumbnailData(path: String) -> Data? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              min(width, height) > 0 else {
            return nil
        }
        let longSide = min(thumbnailShortSide * 2, thumbnailShortSide * max(width, height) / min(width, height))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longSide
        ]
        let data = NSMutableData()

        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, thumbnail, [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary)

        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// Makes, in the background, the thumbnail of every photo of `items` whose preview is on disk already.
    ///
    /// Without it only the photos that were on screen once would have a thumbnail, and the first fast scroll
    /// over the rest of the library would show empty cells. Calling it again with the same list does nothing.
    func fillThumbnails(items: [ImageCacheWindowItem], userId: String, urlBase: String) {
        let key = "\(userId) \(urlBase) \(items.count)"

        thumbnailStoresLock.withLock {
            guard key != thumbnailFillKey else {
                return
            }
            thumbnailFillKey = key
            thumbnailFillTask?.cancel()
            thumbnailFillTask = Task.detached(priority: .background) { [weak self] in
                guard let store = self?.thumbnailStore(userId: userId, urlBase: urlBase) else {
                    return
                }
                let previewsDirectory = NCUtilityFileSystem().getDocumentStorage(userId: userId, urlBase: urlBase)

                for item in items {
                    guard !Task.isCancelled, let self else {
                        return
                    }
                    // A photo is looked at once: the list grows a page at a time, and most of a big library
                    // has no preview on disk yet. Its thumbnail is made by the cell when the preview arrives.
                    guard self.thumbnailStoresLock.withLock({ self.thumbnailFillSeen.insert(item.ocId + item.etag).inserted }) else {
                        continue
                    }
                    autoreleasepool {
                        self.createThumbnailIfNeeded(ocId: item.ocId, etag: item.etag, store: store, previewsDirectory: previewsDirectory)
                    }
                }
            }
        }
    }

    /// Removes the thumbnails of every account from the disk. They are made again from the previews.
    func removeAllThumbnails() {
        thumbnailStoresLock.withLock {
            thumbnailFillTask?.cancel()
            thumbnailFillTask = nil
            thumbnailFillKey = nil
            thumbnailFillSeen.removeAll()
            thumbnailStores.removeAll()
            if let thumbnailStoresDirectory {
                try? FileManager.default.removeItem(at: thumbnailStoresDirectory)
            }
        }
    }

    /// Bytes the thumbnails of every account take on disk.
    var thumbnailsSizeOnDisk: Int64 {
        guard let thumbnailStoresDirectory,
              let enumerator = FileManager.default.enumerator(at: thumbnailStoresDirectory, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) else {
            return 0
        }
        return enumerator.reduce(0) { $0 + Int64((try? ($1 as? URL)?.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0) }
    }

    // MARK: - BlurHash

    /// The pictures decoded from BlurHash strings, by string: a few screens of a dense grid.
    private let blurhashImages: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 2000
        return cache
    }()

    /// The blurred picture a cell of photos shows for a photo that has no preview on the device yet.
    /// Decoded once from the BlurHash of the server and kept in memory. Fast enough for the main thread.
    func getBlurhashImage(_ blurhash: String?) -> UIImage? {
        guard let blurhash, !blurhash.isEmpty else {
            return nil
        }
        if let image = blurhashImages.object(forKey: blurhash as NSString) {
            return image
        }
        // 24 pixels a side are plenty: the picture has no detail, and the cell stretches it.
        guard let cgImage = NCBlurHash.decode(blurhash, width: 24, height: 24) else {
            return nil
        }
        let image = UIImage(cgImage: cgImage)
        blurhashImages.setObject(image, forKey: blurhash as NSString)
        return image
    }

    // MARK: -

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
        fillThumbnails(items: imageCacheWindowItems, userId: session.userId, urlBase: session.urlBase)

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
                    let image = NCUtility().getImage(ocId: item.ocId, etag: item.etag, ext: ext, userId: userId, urlBase: urlBase)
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
