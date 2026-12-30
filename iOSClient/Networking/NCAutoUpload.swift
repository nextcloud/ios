// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2021 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit
import CoreLocation
import NextcloudKit
import Photos
import OrderedCollections
import LucidBanner
import os

class NCAutoUpload: NSObject {
    static let shared = NCAutoUpload()

    private let database = NCManageDatabase.shared
    private let global = NCGlobal.shared
    private let networking = NCNetworking.shared
    private let backgroundSyncRunning = OSAllocatedUnfairLock(initialState: false)

    func initAutoUpload(controller: NCMainTabBarController? = nil) async -> Int {
        if #available(iOS 27, *),
           await NCBackgroundUploadExtensionManager.shared.ensureEnabled() {
            nkLog(tag: global.logTagBackgroundUpload, message: "Auto upload delegated to Photos extension")
            return 0
        }

        guard networking.isOnline else {
            return 0
        }

        guard let account = await database.getTableAccountAsync(predicate: NSPredicate(format: "autoUploadStart == true")) else {
            return 0
        }

        let albumIds = NCPreferences().getAutoUploadAlbumIds(account: account.account)
        let assetCollections = PHAssetCollection.allAlbums.filter {
            albumIds.contains($0.localIdentifier)
        }

        guard let assets = await getCameraRollAssets(controller: controller, assetCollections: assetCollections, tblAccount: account),
              !assets.isEmpty else {
            return 0
        }

        return await uploadAssets(
            controller: controller,
            tblAccount: account,
            assets: assets,
            filterExistingQueue: true
        )
    }

    @MainActor
    func startManualAutoUploadForAlbums(controller: NCMainTabBarController?,
                                        model: NCAutoUploadModel,
                                        assetCollections: [PHAssetCollection],
                                        account: String) async {
        let windowScene = SceneManager.shared.getWindowScene(controller: controller)
        var banner: LucidBanner?
        var token: Int?
        defer {
            if let banner {
                banner.dismiss(for: token)
            }
        }

        guard let tblAccount = await self.database.getTableAccountAsync(predicate: NSPredicate(format: "account == %@", account)) else {
            return
        }

        if #available(iOS 27, *),
           await NCBackgroundUploadExtensionManager.shared.ensureEnabled() {
            nkLog(tag: global.logTagBackgroundUpload, message: "Manual auto upload delegated to Photos extension")
            return
        }

        (banner, token) = await showBanner(windowScene: windowScene,
                                       title: "_info_",
                                       subtitle: "_creating_db_photo_progress_",
                                       systemImage: "photo.on.rectangle.angled",
                                       imageAnimation: .bounce,
                                       imageColor: .systemBlue,
                                       autoDismissAfter: 0,
                                       swipeToDismiss: false
        )

        let assets = await getCameraRollAssets(controller: controller, assetCollections: assetCollections, tblAccount: tblAccount)

        model.onViewAppear()

        guard let assets, !assets.isEmpty else {
            nkLog(debug: "Automatic upload 0 upload")
            return
        }

        let num = await uploadAssets(controller: controller, tblAccount: tblAccount, assets: assets, filterExistingQueue: false)
        model.onViewAppear()
        nkLog(debug: "Automatic upload \(num) upload")
    }

    private func uploadAssets(controller: NCMainTabBarController?,
                              tblAccount: tableAccount,
                              assets: [PHAsset],
                              filterExistingQueue: Bool) async -> Int {
        let capabilities = await NKCapabilities.shared.getCapabilities(for: tblAccount.account)
        let autoMkcol = NCBrandOptions.shared.isServerVersion(capabilities, greaterOrEqualTo: .v33)
        let session = NCSession.shared.getSession(account: tblAccount.account)
        let autoUploadServerUrlBase = await self.database.getAccountAutoUploadServerUrlBaseAsync(account: tblAccount.account, urlBase: tblAccount.urlBase, userId: tblAccount.userId)
        var metadatas: [tableMetadata] = []
        let formatCompatibility = NCPreferences().formatCompatibility
        let keychainLivePhoto = NCPreferences().livePhoto
        let fileSystem = NCUtilityFileSystem()
        let known = await self.database.fetchAutoUploadFileNamesAsync(account: tblAccount.account, autoUploadServerUrlBase: autoUploadServerUrlBase)
        let knownFiles = NCAutoUploadKnownFiles(queuedFileNames: known.queued,
                                                uploadedFileNames: known.uploaded,
                                                queuedAssets: known.queuedAssets,
                                                uploadedFileNamesByAsset: known.uploadedByAsset)

        // PhotoKit keeps its own history, with the original file names.
        let photoKitUploads: [String: Set<String>]
        do {
            photoKitUploads = try await NCLocalDatabase.shared.uploadedAutoUploadClasses(
                account: tblAccount.account,
                serverUrlBase: autoUploadServerUrlBase,
                sessionIdentifier: tblAccount.autoUploadForceReupload ? tblAccount.autoUploadSessionIdentifier : nil
            )
        } catch {
            nkLog(error: "Unable to read background upload history: \(error)")
            return 0
        }

        var lastUploadedDate: Date?
        var canAdvanceSinceDate = true

        nkLog(debug: "Automatic upload, new \(assets.count) assets found")

        for asset in assets {
            guard !Task.isCancelled,
                  let current = await database.getTableAccountAsync(predicate: NSPredicate(format: "account == %@", tblAccount.account)),
                  current.autoUploadStart,
                  current.autoUploadSessionIdentifier == tblAccount.autoUploadSessionIdentifier else { return 0 }

            let mediaType = asset.mediaType
            let isLivePhoto = asset.mediaSubtypes.contains(.photoLive) && keychainLivePhoto

            let primaryClass = mediaType == .video ? NKTypeClassFile.video.rawValue : NKTypeClassFile.image.rawValue
            let requiredClasses = isLivePhoto ? [primaryClass, NKTypeClassFile.video.rawValue] : [primaryClass]

            // Check the asset before generating its name: a name without digits takes a new
            // counter value on every call, so it never matches the history by name alone.
            if knownFiles.isAssetUploaded(asset.localIdentifier, isLivePhoto: isLivePhoto)
                || photoKitUploads[asset.localIdentifier, default: []].isSuperset(of: requiredClasses) {
                if canAdvanceSinceDate { lastUploadedDate = asset.creationDate ?? lastUploadedDate }
                continue
            }
            if knownFiles.isAssetQueued(asset.localIdentifier) {
                canAdvanceSinceDate = false
                continue
            }

            let fileName = fileSystem.createFileName(asset.originalFilename, fileDate: asset.creationDate ?? Date(), fileType: mediaType)

            let sourceFileExtension = (fileName as NSString).pathExtension.lowercased()
            let fileNameCompatible = NCCameraRoll.outputFileName(
                for: fileName,
                sourceFileExtension: sourceFileExtension,
                nativeFormat: !formatCompatibility
            )

            let pairedFileName = (fileNameCompatible as NSString).deletingPathExtension + ".mov"
            if knownFiles.isFileUploaded(fileName: fileName, fileNameCompatible: fileNameCompatible, pairedFileName: pairedFileName, isLivePhoto: isLivePhoto) {
                if canAdvanceSinceDate { lastUploadedDate = asset.creationDate ?? lastUploadedDate }
                continue
            }

            // A later success cannot move the restart date past an unfinished photo or Live Photo.
            canAdvanceSinceDate = false
            if knownFiles.isFileQueued(fileName: fileName, fileNameCompatible: fileNameCompatible, pairedFileName: pairedFileName, isLivePhoto: isLivePhoto) {
                continue
            }
            let serverUrl = tblAccount.autoUploadCreateSubfolder
                ? fileSystem.createGranularityPath(asset: asset, serverUrlBase: autoUploadServerUrlBase, granularity: tblAccount.autoUploadSubfolderGranularity)
                : autoUploadServerUrlBase
            let onWWAN = (mediaType == .image && tblAccount.autoUploadWWAnPhoto) || (mediaType == .video && tblAccount.autoUploadWWAnVideo)
            let uploadSession = onWWAN ? self.networking.sessionUploadBackgroundWWan : self.networking.sessionUploadBackground

            let metadata = await NCManageDatabaseCreateMetadata().createMetadataAsync(
                fileName: fileNameCompatible,
                ocId: UUID().uuidString,
                serverUrl: serverUrl,
                session: session,
                sceneIdentifier: controller?.sceneIdentifier)

            if isLivePhoto {
                metadata.livePhotoFile = (metadata.fileName as NSString).deletingPathExtension + ".mov"
            }

            metadata.creationDate = (asset.creationDate ?? Date()) as NSDate
            // The Media timeline sorts by capture date: start from the asset's until the server sends its own.
            metadata.datePhotosOriginal = metadata.creationDate
            // Also the modification date: Photos moves the asset's own on every edit of its metadata.
            metadata.date = metadata.creationDate
            metadata.assetLocalIdentifier = asset.localIdentifier
            metadata.autoUploadServerUrlBase = autoUploadServerUrlBase
            metadata.session = uploadSession
            metadata.sessionSelector = NCGlobal.shared.selectorUploadAutoUpload
            metadata.status = NCGlobal.shared.metadataStatusWaitUpload
            metadata.sessionDate = Date()

            metadata.classFile = {
                switch mediaType {
                case .video: return NKTypeClassFile.video.rawValue
                case .image: return NKTypeClassFile.image.rawValue
                default: return ""
                }
            }()

            metadata.iconName = {
                switch mediaType {
                case .video: return NKTypeIconFile.video.rawValue
                case .image: return NKTypeIconFile.image.rawValue
                default: return ""
                }
            }()

            metadata.typeIdentifier = {
                switch mediaType {
                case .video: return "com.apple.quicktime-movie"
                case .image: return "public.image"
                default: return ""
                }
            }()

            metadatas.append(metadata)
        }

        if let lastUploadedDate {
            await database.updateAutoUploadSinceDateIfEnabledAsync(lastUploadedDate, account: tblAccount.account, sessionIdentifier: tblAccount.autoUploadSessionIdentifier)
        }
        let metadatasToAdd: [tableMetadata]

        if filterExistingQueue {
            metadatasToAdd = await self.database.filterAutoUploadMetadatasNotAlreadyQueuedAsync(metadatas)
        } else {
            metadatasToAdd = metadatas
        }

        guard !metadatasToAdd.isEmpty else {
            return 0
        }

        let entriesToAdd: [tableMetadata]
        if autoMkcol {
            entriesToAdd = metadatasToAdd
        } else {
            let metadatasFolder = await NCManageDatabaseCreateMetadata().createMetadatasFolderAsync(
                assets: assets,
                useSubFolder: tblAccount.autoUploadCreateSubfolder,
                session: session)
            entriesToAdd = metadatasFolder + metadatasToAdd
        }

        // A stopped or restarted scan cannot insert its old work.
        await database.addAutoUploadMetadatasAsync(entriesToAdd, account: tblAccount.account, sessionIdentifier: tblAccount.autoUploadSessionIdentifier)

        return metadatasToAdd.count
    }

    // MARK: -

    func getCameraRollAssets(controller: NCMainTabBarController?,
                             assetCollections: [PHAssetCollection] = [],
                             tblAccount: tableAccount) async -> [PHAsset]? {
        let hasPermission = await withCheckedContinuation { continuation in
            NCAskAuthorization().askAuthorizationPhotoLibrary(controller: controller) { granted in
                continuation.resume(returning: granted)
            }
        }
        guard hasPermission else {
            return nil
        }
        var mediaPredicates: [NSPredicate] = []
        var datePredicates: [NSPredicate] = []
        let fetchOptions = PHFetchOptions()

        if tblAccount.autoUploadImage {
            mediaPredicates.append(NSPredicate(format: "mediaType == %i", PHAssetMediaType.image.rawValue))
        }

        if tblAccount.autoUploadVideo {
            mediaPredicates.append(NSPredicate(format: "mediaType == %i", PHAssetMediaType.video.rawValue))
        }

        if let datePredicate = tblAccount.autoUploadDatePredicate {
            datePredicates.append(datePredicate)
        }

        fetchOptions.predicate = {
            switch (mediaPredicates.isEmpty, datePredicates.isEmpty) {
            case (false, false):
                return NSCompoundPredicate(andPredicateWithSubpredicates: [
                    NSCompoundPredicate(orPredicateWithSubpredicates: mediaPredicates),
                    NSCompoundPredicate(andPredicateWithSubpredicates: datePredicates)
                ])
            case (false, true):
                return NSCompoundPredicate(orPredicateWithSubpredicates: mediaPredicates)
            case (true, false):
                return NSCompoundPredicate(andPredicateWithSubpredicates: datePredicates)
            default:
                return nil
            }
        }()
        fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]

        let collections: [PHAssetCollection] = {
            if assetCollections.isEmpty {
                let fetched = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumUserLibrary, options: nil)
                return fetched.firstObject.map { [$0] } ?? []
            } else {
                return assetCollections
            }
        }()

        guard !collections.isEmpty else {
             return nil
        }

        let allAssets = collections.flatMap { collection in
            let result = PHAsset.fetchAssets(in: collection, options: fetchOptions)
            return result.objects(at: IndexSet(0..<result.count))
        }
        // Selected albums may overlap and are not globally ordered.
        // File names are generated later, only for assets that still need uploading.
        return OrderedSet(allAssets).sorted {
            ($0.creationDate ?? .distantPast) < ($1.creationDate ?? .distantPast)
        }
    }

    // MARK: -

    // Executes the background synchronization flow for Auto Upload.
    //
    // The function:
    // - discovers new Auto Upload items,
    // - fetches pending metadata,
    // - creates missing folders when required,
    // - checks remote existence,
    // - expands seeds into concrete metadata items,
    // - queues uploads sequentially.
    //
    // The flow cooperates with Swift task cancellation triggered by BGTask expiration.
    func autoUploadBackgroundSync() async {
        guard !Task.isCancelled else { return }
        // Refresh, processing, and location tasks share this entry point.
        // Keep the running flag set across awaits without holding the lock.
        let acquired = backgroundSyncRunning.withLock { running in
            guard !running else { return false }
            running = true
            return true
        }
        guard acquired else { return }
        defer { backgroundSyncRunning.withLock { $0 = false } }

        if #available(iOS 27, *),
           await NCBackgroundUploadExtensionManager.shared.ensureEnabled() {
            return
        }

        guard !Task.isCancelled else { return }

        // Discover new items for Auto Upload.
        let numAutoUpload = await initAutoUpload()
        nkLog(tag: self.global.logTagBgSync, emoji: .start, message: "Auto upload found \(numAutoUpload) new items")

        guard !Task.isCancelled else { return }

        // Fetch pending metadata.
        let metadatas = await NCManageDatabase.shared.getMetadataProcess()
        guard !metadatas.isEmpty, !Task.isCancelled else {
            return
        }

        // Create all pending Auto Upload folders (fail-fast).
        let pendingCreateFolders = metadatas.lazy.filter {
            $0.status == self.global.metadataStatusWaitCreateFolder &&
            $0.sessionSelector == self.global.selectorUploadAutoUpload
        }

        // Resolve capabilities once per account.
        let accounts = Array(Set(pendingCreateFolders.map { $0.account }))
        var capabilitiesByAccount: [String: NKCapabilities.Capabilities] = [:]

        for account in accounts {
            guard !Task.isCancelled else { return }

            let capabilities = await NKCapabilities.shared.getCapabilities(for: account)
            capabilitiesByAccount[account] = capabilities
        }

        for metadata in pendingCreateFolders {
            guard !Task.isCancelled else { return }

            // If server supports auto MKCOL (Nextcloud >= 33), skip manual folder creation.
            if let capabilities = capabilitiesByAccount[metadata.account] {
                let autoMkcol = NCBrandOptions.shared.isServerVersion(capabilities, greaterOrEqualTo: .v33)
                if autoMkcol {
                    continue
                }
            }

            let err = await NCNetworking.shared.createFolderForAutoUpload(
                serverUrlFileName: metadata.serverUrlFileName,
                account: metadata.account
            )

            if err != .success {
                nkLog(
                    tag: self.global.logTagBgSync,
                    emoji: .error,
                    message: "Create folder '\(metadata.serverUrlFileName)' failed: \(err.logDescription) – aborting sync"
                )
                return
            }
        }

        // Compute available capacity.
        let downloading = metadatas.lazy.filter { $0.status == self.global.metadataStatusDownloading }.count
        let uploading = metadatas.lazy.filter { $0.status == self.global.metadataStatusUploading }.count
        let availableProcess = max(0, NCBrandOptions.shared.numMaximumProcess - (downloading + uploading))

        // Select Auto Upload candidates.
        let metadatasToUpload = Array(
            metadatas.lazy.filter {
                $0.status == self.global.metadataStatusWaitUpload &&
                $0.sessionSelector == self.global.selectorUploadAutoUpload &&
                $0.backgroundUploadJobIdentifier.isEmpty &&
                $0.chunk == 0
            }
            .prefix(availableProcess)
        )

        let cameraRoll = NCCameraRoll()

        for metadata in metadatasToUpload {
            guard !Task.isCancelled,
                  let uploadAccount = await database.getTableAccountAsync(predicate: NSPredicate(format: "account == %@", metadata.account)),
                  uploadAccount.autoUploadStart else { return }

            // Forced uploads intentionally replace existing server resources.
            if !uploadAccount.autoUploadForceReupload {
                let existsResult = await NCNetworking.shared.fileExists(
                    serverUrlFileName: metadata.serverUrlFileName,
                    account: metadata.account
                )

                if existsResult == .success && !metadata.isLivePhoto {
                    await database.completeExistingAutoUploadAsync(metadata)
                    continue
                } else if existsResult != .success && existsResult.errorCode != 404 {
                    continue
                }
            }

            // Expand the seed into concrete metadata entries (for example, Live Photo pairs).
            let extractedMetadatas = await cameraRoll.extractCameraRoll(from: metadata)

            guard !Task.isCancelled,
                  let current = await database.getTableAccountAsync(predicate: NSPredicate(format: "account == %@", metadata.account)),
                  current.autoUploadStart,
                  current.autoUploadSessionIdentifier == uploadAccount.autoUploadSessionIdentifier else { return }

            for extractedMetadata in extractedMetadatas {
                guard !Task.isCancelled else { return }

                if extractedMetadata.isLivePhoto && !uploadAccount.autoUploadForceReupload {
                    let resourceExists = await NCNetworking.shared.fileExists(
                        serverUrlFileName: extractedMetadata.serverUrlFileName,
                        account: extractedMetadata.account
                    )
                    if resourceExists == .success {
                        await database.completeExistingAutoUploadAsync(extractedMetadata)
                        continue
                    } else if resourceExists.errorCode != 404 {
                        continue
                    }
                }

                let err = await NCNetworking.shared.uploadFileInBackground(
                    metadata: extractedMetadata.detachedCopy()
                )

                if err == .success {
                    nkLog(
                        tag: self.global.logTagBgSync,
                        message: "In queued upload \(extractedMetadata.fileName) -> \(extractedMetadata.serverUrl)"
                    )
                } else {
                    nkLog(
                        tag: self.global.logTagBgSync,
                        emoji: .error,
                        message: "Upload failed \(extractedMetadata.fileName) -> \(extractedMetadata.serverUrl) [\(err.logDescription)]"
                    )
                }
            }
        }
    }
}
