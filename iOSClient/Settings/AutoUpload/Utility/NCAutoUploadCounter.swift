// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Observation
import Photos

@MainActor
@Observable
final class NCAutoUploadCounter {
    private(set) var sinceDate: Date?
    /// Capture date the upload has got to, for display. It only changes when the month does,
    /// so the label stays readable while photos and videos go through.
    private(set) var reachedDate: Date?
    private(set) var count = 0
    private(set) var failedCount = 0
    private(set) var isSuspended = false
    private(set) var suspensionError: String?
    private(set) var isLoaded = false
    /// Photos and videos of the selected library that are newer than the confirmed upload date.
    private(set) var remainingAssets: Int?
    /// Size of the selected library. Nil when uploading from a date: the date the user picked
    /// is replaced by the progress date, so the starting point is no longer known.
    private(set) var totalAssets: Int?

    init() {}

#if DEBUG
    init(previewCount: Int, previewRemainingAssets: Int? = nil, previewTotalAssets: Int? = nil) {
        self.count = previewCount
        self.remainingAssets = previewRemainingAssets
        self.totalAssets = previewTotalAssets
        self.isLoaded = true
    }
#endif

    /// Photos and videos still to upload. The app's own upload queues the whole selection at once and
    /// only moves the progress date on its next library scan, so its queue is the live figure.
    /// PhotoKit queues a few jobs at a time, so there the progress date is.
    private var assetsLeft: Int? {
        guard let remainingAssets else { return nil }
        return usesPhotoKitAutoUpload ? remainingAssets : min(remainingAssets, count + failedCount)
    }

    /// Share of the selected library already uploaded, or nil when there is nothing left or no known total.
    var assetProgress: Double? {
        guard let assetsLeft, let totalAssets, assetsLeft > 0, totalAssets >= assetsLeft else { return nil }
        return Double(totalAssets - assetsLeft) / Double(totalAssets)
    }

    /// "8,412 of 15,020" with a known total, otherwise how many photos and videos are left.
    var assetProgressMessage: String? {
        guard let assetsLeft, assetsLeft > 0 else { return nil }
        guard let totalAssets, totalAssets >= assetsLeft else {
            return String.localizedStringWithFormat(NSLocalizedString("_autoupload_assets_left_", comment: ""), assetsLeft)
        }
        // One string with both numbers, so a translation can put them in its own order.
        return String(format: NSLocalizedString("_autoupload_progress_count_", comment: ""), (totalAssets - assetsLeft).formatted(), totalAssets.formatted())
    }

    /// Rounded down, so the bar never reads 100% while photos and videos are still waiting.
    var assetProgressPercentage: String? {
        guard let assetProgress else { return nil }
        return (floor(assetProgress * 100) / 100).formatted(.percent.precision(.fractionLength(0)))
    }

    var hasItemsToUpload: Bool {
        return isLoaded && count > 0
    }

    private var itemsLeftMessage: String {
        if count == 0 {
            let key = usesPhotoKitAutoUpload ? "_auto_upload_active_" : "_auto_upload_no_new_items_to_upload_"
            return NSLocalizedString(key, comment: "")
        }

        return String.localizedStringWithFormat(NSLocalizedString("_auto_upload_files_in_queue_", comment: ""), count)
    }

    private var usesPhotoKitAutoUpload: Bool {
        guard #available(iOS 27, *),
              NCPreferences().shouldUseBackgroundUploadExtension,
              PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized,
              let account,
              allowsPhotoKitUpload,
              let capabilities = NCNetworking.shared.capabilities[account] else { return false }
        return NCBrandOptions.shared.isServerVersion(capabilities, greaterOrEqualTo: .v35)
    }

    var photosToBackUpMessage: String {
        return String.localizedStringWithFormat(NSLocalizedString("_focused_auto_upload_photos_to_back_up_", comment: ""), count)
    }

    private var failedMessage: String {
        return String.localizedStringWithFormat(NSLocalizedString("_focused_auto_upload_failed_", comment: ""), failedCount)
    }

    var itemsLeftSummary: String {
        // A suspended queue cannot make progress, so its blocking error is more useful than counters.
        if isSuspended {
            if let suspensionError {
                return String.localizedStringWithFormat(
                    NSLocalizedString("_auto_upload_suspended_error_", comment: ""),
                    suspensionError
                )
            }

            return NSLocalizedString("_auto_upload_suspended_", comment: "")
        }

        if failedCount == 0 {
            return itemsLeftMessage
        }

        if count == 0 {
            return failedMessage
        }

        return itemsLeftMessage + " · " + failedMessage
    }

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private var account: String?
    @ObservationIgnored private var autoUploadServerUrlBase: String?
    private var allowsPhotoKitUpload = true
    /// Selection and progress date of the last asset count; the library is only counted again when it changes.
    @ObservationIgnored private var assetCountKey: String?

    func start(account: String,
               urlBase: String,
               userId: String,
               autoUploadStart: Bool) {
        // A view can restart its subscription on appearance or after a settings change.
        // Remove the previous observer as well as cancelling its refresh task.
        stop()
        guard autoUploadStart else {
            stop(reset: true)
            return
        }

        // Transfers badge updates this so the update tick is the same.
        observer = NotificationCenter.default.addObserver(forName: NSNotification.Name(rawValue: NCGlobal.shared.notificationCenterTransferCountChanged),
                                                          object: nil,
                                                          queue: .main) { [weak self] _ in
            Task { @MainActor in
                await self?.refresh()
            }
        }

        task?.cancel()
        task = Task { @MainActor in
            let base = await NCManageDatabase.shared.getAccountAutoUploadServerUrlBaseAsync(account: account,
                                                                                            urlBase: urlBase,
                                                                                            userId: userId)

            guard !Task.isCancelled else {
                return
            }

            self.account = account
            self.autoUploadServerUrlBase = base
            self.allowsPhotoKitUpload = NCClientIdentity.allowsPhotoKitUpload(account: account, urlBase: urlBase)

            // PhotoKit can replace completed jobs without changing the queue count.
            // Refresh while the view is subscribed so the incremental date stays current too.
            while !Task.isCancelled {
                await refresh()
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
        }
    }

    func stop(reset: Bool = false) {
        task?.cancel()
        task = nil

        if let observer {
            NotificationCenter.default.removeObserver(observer)
            self.observer = nil
        }

        guard reset else {
            return
        }

        account = nil
        autoUploadServerUrlBase = nil
        allowsPhotoKitUpload = true
        sinceDate = nil
        reachedDate = nil
        count = 0
        failedCount = 0
        isSuspended = false
        suspensionError = nil
        isLoaded = false
        remainingAssets = nil
        totalAssets = nil
        assetCountKey = nil
    }

    private func refresh() async {
        guard let account, let autoUploadServerUrlBase else {
            return
        }

        let counts = await NCManageDatabase.shared.countAutoUploadMetadatasAsync(account: account,
                                                                                 autoUploadServerUrlBase: autoUploadServerUrlBase)

        let tblAccount = await NCManageDatabase.shared.getTableAccountAsync(predicate: NSPredicate(format: "account == %@", account))
        let currentSinceDate = tblAccount?.autoUploadSinceDate
        guard self.account == account, self.autoUploadServerUrlBase == autoUploadServerUrlBase else { return }
        await refreshAssetCounts(tblAccount)
        guard self.account == account, self.autoUploadServerUrlBase == autoUploadServerUrlBase else { return }
        let currentIsSuspended = NCPreferences().isBackgroundUploadSuspended(account: account)
        var currentSuspensionError: String?

        if currentIsSuspended {
            // The newest stopped transfer contains the server error that opened the circuit breaker.
            let predicate = NSPredicate(
                format: "account == %@ AND autoUploadServerUrlBase == %@ AND directory == false AND status == %d AND backgroundUploadJobIdentifier == %@",
                account,
                autoUploadServerUrlBase,
                NCGlobal.shared.metadataStatusUploadError,
                "pending"
            )
            let metadata = await NCManageDatabase.shared.getMetadatasAsync(
                predicate: predicate,
                sortedByKeyPath: "sessionDate",
                ascending: false,
                limit: 1
            )?.first
            let error = metadata?.sessionErrorMessage.trimmingCharacters(in: .whitespacesAndNewlines)

            if let error, !error.isEmpty {
                currentSuspensionError = error
            }
        }

        // Publish only after all reads finish, keeping the previous message visible across awaits.
        guard !Task.isCancelled, self.account == account, self.autoUploadServerUrlBase == autoUploadServerUrlBase else { return }
        if sinceDate != currentSinceDate { sinceDate = currentSinceDate }
        // The app's own upload only moves the stored date on its next library scan, while it works
        // through its queue from the oldest photo on: the newest one being sent is where it has got to.
        // It never moves back, so a retried old file or a pause between files leaves the label alone.
        // It also stays within the same month, so the label is not redrawn for every photo.
        if let candidate = usesPhotoKitAutoUpload ? currentSinceDate : counts.newestUploading ?? currentSinceDate {
            let isLater = reachedDate.map {
                candidate.timeIntervalSinceReferenceDate > $0.timeIntervalSinceReferenceDate &&
                !Calendar.current.isDate(candidate, equalTo: $0, toGranularity: .month)
            } ?? true
            if isLater { reachedDate = candidate }
        }
        if count != counts.pending { count = counts.pending }
        if failedCount != counts.failed { failedCount = counts.failed }
        if isSuspended != currentIsSuspended { isSuspended = currentIsSuspended }
        if suspensionError != currentSuspensionError { suspensionError = currentSuspensionError }
        if !isLoaded { isLoaded = true }
    }

    /// Counts the selected library again only when the progress date or the selection changed:
    /// the status refresh runs every two seconds, a photo library count should not.
    private func refreshAssetCounts(_ tblAccount: tableAccount?) async {
        // Reading assets without permission would show the system prompt from a status label.
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard let tblAccount, status == .authorized || status == .limited else { return }

        let albumIds = NCPreferences().getAutoUploadAlbumIds(account: tblAccount.account)
        let image = tblAccount.autoUploadImage
        let video = tblAccount.autoUploadVideo
        let allPhotos = tblAccount.autoUploadAllPhotos
        let sinceDate = tblAccount.autoUploadSinceDate
        let key = "\(sinceDate?.timeIntervalSinceReferenceDate ?? -1)|\(allPhotos)|\(image)|\(video)|\(albumIds.sorted())"
        guard key != assetCountKey else { return }

        let counts = await Task.detached(priority: .utility) {
            Self.countAssets(albumIds: albumIds, image: image, video: video, allPhotos: allPhotos, sinceDate: sinceDate)
        }.value

        guard !Task.isCancelled, self.account == tblAccount.account else { return }
        assetCountKey = key
        if remainingAssets != counts.remaining { remainingAssets = counts.remaining }
        if totalAssets != counts.total { totalAssets = counts.total }
    }

    /// Counts with the same selection discovery uses: chosen albums or the Camera Roll, photos and/or videos.
    nonisolated private static func countAssets(albumIds: [String], image: Bool, video: Bool, allPhotos: Bool, sinceDate: Date?) -> (remaining: Int, total: Int?) {
        var collections: [PHAssetCollection] = []
        if albumIds.isEmpty {
            if let cameraRoll = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumUserLibrary, options: nil).firstObject {
                collections = [cameraRoll]
            }
        } else {
            PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: albumIds, options: nil).enumerateObjects { collection, _, _ in
                collections.append(collection)
            }
        }

        var mediaPredicates: [NSPredicate] = []
        if image { mediaPredicates.append(NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)) }
        if video { mediaPredicates.append(NSPredicate(format: "mediaType == %d", PHAssetMediaType.video.rawValue)) }
        let media = NSCompoundPredicate(orPredicateWithSubpredicates: mediaPredicates)

        func count(_ predicate: NSPredicate) -> Int {
            let options = PHFetchOptions()
            options.predicate = predicate
            let results = collections.map { PHAsset.fetchAssets(in: $0, options: options) }
            guard results.count > 1 else { return results.first?.count ?? 0 }
            // Selected albums may overlap: count every asset once, as discovery does.
            var identifiers = Set<String>()
            for result in results {
                result.enumerateObjects { asset, _, _ in identifiers.insert(asset.localIdentifier) }
            }
            return identifiers.count
        }

        let total = count(media)
        guard let sinceDate else { return (total, allPhotos ? total : nil) }
        // The asset at the progress date is the last confirmed one, so only newer assets remain.
        let newer = NSPredicate(format: "creationDate > %@", sinceDate as NSDate)
        return (count(NSCompoundPredicate(andPredicateWithSubpredicates: [media, newer])), allPhotos ? total : nil)
    }
}
