// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2023 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit
import NextcloudKit
import Photos
import RealmSwift
import Alamofire
import LucidBanner
import SwiftUI

actor NCNetworkingProcess {
    static let shared = NCNetworkingProcess()

    private let utilityFileSystem = NCUtilityFileSystem()
    private let utility = NCUtility()
    private let global = NCGlobal.shared
    private let networking = NCNetworking.shared

    private var currentTask: Task<Void, Never>?

    @MainActor
    private var currentUploadTask: Task<(account: String, file: NKFile?, error: NKError), Never>?

    @MainActor
    private var currentUploadRequest: UploadRequest?

    @MainActor
    private var currentChunkUploadBackgroundContext: NCNetworking.ChunkUploadBackgroundContext?

    private var enableControllingScreenAwake = true
    private var currentAccount = ""
    private var lastScheduledAndInProgressCount: Int = 0
    private var lastVerifyZombieDate: Date = .distantPast
    private let verifyZombieInterval: TimeInterval = 12

    // Time when uploaded assets first became ready for processing.
    private var postUploadProcessingReadySince: Date?
    // Prevents overlapping Live Photo processing and camera roll deletion.
    private var isRunningPostUploadTasks = false
    // Delay during pending transfers before post-upload processing.
    private let postUploadProcessingInterval: TimeInterval = 2 * 60

    /// How many files are deleted on the server at the same time. Half of the connections the app
    /// keeps to a server, so browsing and previews go on meanwhile; more at once on one folder
    /// makes a server answer "locked".
    private let maxConcurrentDeletes = 4

    private var timer: DispatchSourceTimer?
    private let timerQueue = DispatchQueue(label: "com.nextcloud.timerProcess", qos: .utility)
    private var lastUsedInterval: TimeInterval = 3.5
    public let maxInterval: TimeInterval = 3.5
    private let minInterval: TimeInterval = 2.5
    private let offlineInterval: TimeInterval = 10
    private let seriousThermalInterval: TimeInterval = 7
    private let criticalThermalInterval: TimeInterval = 12

    /// Returns the preferred polling interval for the networking process.
    ///
    /// The interval is adjusted according to the current thermal state to reduce
    /// CPU activity, database checks, and transfer polling when the device is hot.
    /// Offline mode keeps its dedicated interval during nominal and fair states.
    ///
    /// - Parameter hasPendingTransfers: Indicates whether uploads or downloads are pending.
    /// - Returns: The interval to use before the next networking process check.
    private func preferredTimerInterval(hasPendingTransfers: Bool) -> TimeInterval {
        let baseInterval: TimeInterval

        if networking.isOffline {
            baseInterval = offlineInterval
        } else {
            baseInterval = hasPendingTransfers ? minInterval : maxInterval
        }

        switch ProcessInfo.processInfo.thermalState {
        case .critical:
            return max(baseInterval, criticalThermalInterval)

        case .serious:
            return max(baseInterval, seriousThermalInterval)

        case .fair, .nominal:
            return baseInterval

        @unknown default:
            return baseInterval
        }
    }

    private func updateTimerIntervalIfNeeded(hasPendingTransfers: Bool) async {
        let interval = preferredTimerInterval(hasPendingTransfers: hasPendingTransfers)
        guard lastUsedInterval != interval else {
            return
        }

        await startTimer(interval: interval)
    }

    private let sessionForUpload = [NextcloudKit.shared.nkCommonInstance.identifierSessionUpload,
                                    NextcloudKit.shared.nkCommonInstance.identifierSessionUploadBackground,
                                    NextcloudKit.shared.nkCommonInstance.identifierSessionUploadBackgroundWWan]

    private init() {
        NotificationCenter.default.addObserver(forName: NSNotification.Name(rawValue: NCGlobal.shared.notificationCenterPlayerIsPlaying), object: nil, queue: nil) { [weak self] _ in
            guard let self else { return }

            Task { @MainActor in
                await self.setScreenAwake(false)
            }
        }

        NotificationCenter.default.addObserver(forName: NSNotification.Name(rawValue: NCGlobal.shared.notificationCenterPlayerStoppedPlaying), object: nil, queue: nil) { [weak self] _ in
            guard let self else { return }

            Task { @MainActor in
                await self.setScreenAwake(true)
            }
        }

        NotificationCenter.default.addObserver(forName: NSNotification.Name(rawValue: NCGlobal.shared.notificationCenterNetworkingProcess), object: nil, queue: nil) { [weak self] _ in
            guard let self else { return }

            Task {
                await self.handleTimerTick()
            }
        }

        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { [weak self] _ in
            guard let self else { return }

            Task { @MainActor in
                // Record the reason and cancel before waiting on database/badge work.
                await self.cancelCurrentUpload(forBackground: true)
                await self.stopTimer()
                await self.cancelCurrentTaskOnBackground()

                let count = await self.scheduledAndInProgressCount()
                try? await UNUserNotificationCenter.current().setBadgeCount(count)
            }
        }

        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: nil) { [weak self] _ in
            guard let self else { return }

            Task {
                await self.startTimer(interval: self.maxInterval)
            }
        }
    }

    @MainActor
    private func getRootController() -> NCMainTabBarController? {
        SceneManager.shared.getController(window: UIApplication.shared.mainAppWindow)
    }

    @MainActor
    private func getController(account: String, sceneIdentifier: String?) async -> NCMainTabBarController? {
        /// find controller
        var controller: NCMainTabBarController?
        if let sceneIdentifier = sceneIdentifier,
           !sceneIdentifier.isEmpty {
            controller = SceneManager.shared.getController(sceneIdentifier: sceneIdentifier)
        }

        if controller == nil {
            for controllerCandidate in SceneManager.shared.getControllers() {
                if controllerCandidate.account == account {
                    controller = controllerCandidate
                    break
                }
            }
        }

        if controller == nil {
            controller = getRootController()
        }

        return controller
    }

    private func setScreenAwake(_ enabled: Bool) {
        enableControllingScreenAwake = enabled
    }

    func setCurrentAccount(_ account: String) {
        currentAccount = account
    }

    private func scheduledAndInProgressCount() async -> Int {
        let statuses = NCGlobal.shared.metadatasStatusInWaitingDownloadUpload + NCGlobal.shared.metadatasStatusDownloadingUploading

        return await NCManageDatabase.shared.getMetadatasStatusCountAsync(status: statuses)
    }

    func startTimer(interval: TimeInterval) async {
        let isActive = await MainActor.run {
            UIApplication.shared.applicationState == .active
        }
        guard isActive else {
            return
        }

        await stopTimer()

        lastUsedInterval = interval
        let newTimer = DispatchSource.makeTimerSource(queue: timerQueue)
        newTimer.schedule(deadline: .now() + interval, repeating: interval)

        newTimer.setEventHandler { [weak self] in
            guard let self else { return }
            Task {
                await self.handleTimerTick()
            }
        }

        timer = newTimer
        newTimer.resume()
    }

    private func stopTimer() async {
        timer?.cancel()
        timer = nil
    }

    private func cancelCurrentTaskOnBackground() {
        currentTask?.cancel()
        currentTask = nil
    }

    @MainActor
    private func cancelCurrentUpload(forBackground: Bool = false) async {
        if forBackground {
            currentChunkUploadBackgroundContext?.interruptForBackground()
        }
        currentChunkUploadBackgroundContext = nil
        self.currentUploadTask?.cancel()
        self.currentUploadRequest?.cancel()
        self.currentUploadTask = nil
        self.currentUploadRequest = nil
    }

    private func handleTimerTick() async {
        if currentTask != nil {
            print("[NKLOG] current task is running")
            return
        }

        currentTask = Task {
            defer {
                currentTask = nil
            }

            if Task.isCancelled {
                return
            }

            // A server error on the visible account must not stall other accounts' PDFs.
            await NCPDFEditSync.shared.schedule()

            guard !currentAccount.isEmpty,
                  networking.noServerErrorAccount(currentAccount)
            else {
                return
            }

            // UPDATE SCHEDULED + IN PROGRESS & BADGE
            //
            let count = await scheduledAndInProgressCount()
            if count != lastScheduledAndInProgressCount {
                lastScheduledAndInProgressCount = count
                Task { @MainActor in
                    if let controller = getRootController(),
                       let files = controller.tabBar.items?.first {
                            files.badgeValue = count == 0 ? nil : self.utility.formatBadgeCount(count)
                    }
                }

                NotificationCenter.default.post(name: NSNotification.Name(rawValue: global.notificationCenterTransferCountChanged), object: nil)
            }

            // METADATAS
            //
            var metadatas = await NCManageDatabase.shared.getMetadataProcess()

            // TRANSFERS UPLOAD SUCCESS
            //
            let countTransferUploadSuccess = await NCNetworking.shared.metadataUploadTranfersSuccess.count()
            let countWaitUpload = metadatas.filter { $0.status == self.global.metadataStatusWaitUpload }.count
            if (countWaitUpload == 0 && countTransferUploadSuccess > 0) || countTransferUploadSuccess >= NCBrandOptions.shared.numMaximumProcess {
                await NCNetworking.shared.metadataUploadTranfersSuccess.flush()
            }

            // TRANSFERS DOWNLOAD SUCCESS
            // A cached download is still "downloading" in the database, so store the finished
            // ones at every tick: waiting for a full batch would keep them shown as in progress.
            //
            if await NCNetworking.shared.metadataDownloadTranfersSuccess.count() > 0 {
                await NCNetworking.shared.metadataDownloadTranfersSuccess.flush()
            }

            // ZOMBIE
            // Check periodically while transfers are marked as in progress. Do not let a
            // stalled download keep a process slot occupied, but avoid querying all URLSession
            // task lists on every pipeline tick.
            let countProgress = metadatas.filter { global.metadatasStatusDownloadingUploading.contains($0.status) }.count
            if countProgress > 0,
               Date().timeIntervalSince(lastVerifyZombieDate) >= verifyZombieInterval {
                lastVerifyZombieDate = Date()
                await NCNetworking.shared.verifyZombie()
                metadatas = await NCManageDatabase.shared.getMetadataProcess()
            }

            // Process completed assets even while unrelated transfers remain queued.
            await runPostUploadTasksIfNeeded(hasPendingTransfers: !metadatas.isEmpty)
            guard !Task.isCancelled else { return }
            // The confirmation may have remained open while transfers completed.
            metadatas = await NCManageDatabase.shared.getMetadataProcess()

            if !metadatas.isEmpty {
                let tasks = await networking.getAllDataTask()
                let hasSyncTask = tasks.contains { $0.taskDescription == global.taskDescriptionSynchronization }
                let resultsScreenAwake = metadatas.filter { global.metadataStatusForScreenAwake.contains($0.status) }

                if enableControllingScreenAwake {
                    ScreenAwakeManager.shared.mode = resultsScreenAwake.isEmpty && !hasSyncTask ? .off : NCPreferences().screenAwakeMode
                }

                if Task.isCancelled {
                    return
                }

                // TEST EXISTS ACCOUNT
                //
                var metadatasByAccount: [String: [tableMetadata]] = [:]
                for metadata in metadatas {
                    metadatasByAccount[metadata.account, default: []].append(metadata)
                }
                var metadatasToDelete: [tableMetadata] = []
                for account in metadatasByAccount.keys {
                    if await NCManageDatabase.shared.getTableAccountAsync(account: account) == nil {
                        metadatasToDelete.append(contentsOf: metadatasByAccount[account] ?? [])
                    }
                }
                if !metadatasToDelete.isEmpty {
                    let ocIds = metadatasToDelete.map { $0.ocId }
                    await NCManageDatabase.shared.deleteMetadatasAsync(ocIds: ocIds)
                    return
                }

                await runMetadataPipelineAsync(metadatas: metadatas)

                await updateTimerIntervalIfNeeded(hasPendingTransfers: true)
            } else {
                await updateTimerIntervalIfNeeded(hasPendingTransfers: false)
            }
        }
    }

    private func runPostUploadTasksIfNeeded(hasPendingTransfers: Bool) async {
        guard !isRunningPostUploadTasks, !Task.isCancelled else { return }

        // Keep the guard across server requests and the Photos confirmation.
        isRunningPostUploadTasks = true
        defer { isRunningPostUploadTasks = false }

        guard await MainActor.run(body: { UIApplication.shared.applicationState == .active }) else {
            return
        }

        let account = currentAccount
        let livePhotoAccounts = await NCManageDatabase.shared.getLivePhotoAccounts()
        let localIdentifiers: [String]
        if NCPreferences().removePhotoCameraRoll {
            do {
                localIdentifiers = try await NCLocalDatabase.shared
                    .uploadedPhotoLibraryAssets(account: account)
                    .map(\.assetLocalIdentifier)
            } catch {
                nkLog(error: "Unable to read uploaded photo library assets for \(account): \(error)")
                localIdentifiers = []
            }
        } else {
            localIdentifiers = []
        }
        guard !livePhotoAccounts.isEmpty || !localIdentifiers.isEmpty else {
            postUploadProcessingReadySince = nil
            return
        }

        let now = Date()
        if postUploadProcessingReadySince == nil {
            postUploadProcessingReadySince = now
        }
        if hasPendingTransfers, let readySince = postUploadProcessingReadySince,
           now.timeIntervalSince(readySince) < postUploadProcessingInterval {
            return
        }
        defer { postUploadProcessingReadySince = nil }

        // Set Live Photos on the server before asking to remove local assets.
        for account in livePhotoAccounts {
            guard !Task.isCancelled, !isAppInBackground else { return }
            await NCNetworking.shared.setLivePhoto(account: account)
        }

        guard !localIdentifiers.isEmpty, NCPreferences().removePhotoCameraRoll else { return }
        guard !Task.isCancelled,
              await Self.removeUploadedAssets(localIdentifiers) else {
            return
        }

        do {
            try await NCLocalDatabase.shared.removePhotoLibraryAssets(account: account, assetLocalIdentifiers: localIdentifiers)
        } catch {
            nkLog(error: "Unable to remove deleted photo library assets for \(account): \(error)")
            return
        }
    }

    @MainActor
    private static func removeUploadedAssets(_ localIdentifiers: [String]) async -> Bool {
        // Recheck immediately before presenting, after the database and actor hops.
        guard !Task.isCancelled, UIApplication.shared.applicationState == .active else {
            return false
        }
        await withCheckedContinuation { continuation in
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.deleteAssets(
                    PHAsset.fetchAssets(withLocalIdentifiers: localIdentifiers, options: nil) as NSFastEnumeration
                )
            }, completionHandler: { _, _ in
                continuation.resume()
            })
        }
        return true
    }

    private func runMetadataPipelineAsync(metadatas: [tableMetadata]) async {
        let database = NCManageDatabase.shared
        let countDownloadTransferSuccess = await NCNetworking.shared.metadataDownloadTranfersSuccess.count()
        // Only cached uploads that are still "uploading" in the database free a slot here.
        // Subtracting the whole cache would count the finished ones twice and start too many uploads.
        let countUploadTransferSuccess = await NCNetworking.shared.metadataUploadTranfersSuccess.countAwaitingPersistence()
        let countDownloading = max(0, metadatas.filter { $0.status == self.global.metadataStatusDownloading }.count - countDownloadTransferSuccess)
        let countUploading = max(0, metadatas.filter { $0.status == self.global.metadataStatusUploading }.count - countUploadTransferSuccess)
        var availableProcess = NCBrandOptions.shared.numMaximumProcess - (countDownloading + countUploading)
        let isWiFi = self.networking.networkReachability == NKTypeReachability.reachableEthernetOrWiFi
        // Banner
        var banner: LucidBanner?
        var token: Int?
        defer {
            if let banner {
                Task { @MainActor [token] in
                    banner.dismiss(for: token)
                }
            }
        }

        // WEBDAV
        //
        let waitWebDav = metadatas.filter { self.global.metadataStatusWaitWebDav.contains($0.status) }
        if !waitWebDav.isEmpty {
            let error = await hubProcessWebDav(metadatas: Array(waitWebDav))
            guard error == .success else {
                return
            }
        }

        // OFFLINE TEST
        //
        if networking.isOffline {
            return
        }

        // TEST AVAILABLE PROCESS
        //
        guard availableProcess > 0, timer != nil else {
            return
        }

        // DOWNLOAD
        //
        let filteredDownload = metadatas
            .filter { $0.session == self.networking.sessionDownloadBackground && $0.status == NCGlobal.shared.metadataStatusWaitDownload }
            .sorted { ($0.sessionDate ?? Date.distantFuture) < ($1.sessionDate ?? Date.distantFuture) }
            .prefix(availableProcess)
        let metadatasWaitDownload = Array(filteredDownload)

        for metadata in metadatasWaitDownload {
            availableProcess -= 1
            if !isAppInBackground {
                await networking.downloadFileInBackground(metadata: metadata)
            }
        }

        // TEST AVAILABLE PROCESS
        //
        guard availableProcess > 0, timer != nil else {
            return
        }

        // UPLOAD IN ERROR (check > 5 minute ago) (NO backgroundUploadJobIdentifier)
        //
        for metadata in metadatas where
            metadata.status == global.metadataStatusUploadError &&
            metadata.errorCode != NSURLErrorUserAuthenticationRequired &&
            metadata.backgroundUploadJobIdentifier.isEmpty &&
            (metadata.sessionDate ?? .distantFuture) < Date().addingTimeInterval(-300) {

            // A "Wi-Fi only" upload must keep waiting for Wi-Fi when it is retried.
            let session = metadata.session == networking.sessionUploadBackgroundWWan
                ? networking.sessionUploadBackgroundWWan
                : networking.sessionUploadBackground
            await NCManageDatabase.shared.setMetadataSessionAsync(
                ocId: metadata.ocId,
                session: session,
                sessionError: "",
                status: global.metadataStatusWaitUpload
            )
        }

        // UPLOAD (NO backgroundUploadJobIdentifier)
        //
        let metadatasWaitUpload = Array(
            metadatas
                .filter {
                    $0.backgroundUploadJobIdentifier.isEmpty &&
                    sessionForUpload.contains($0.session) &&
                    $0.status == global.metadataStatusWaitUpload
                }
                .sorted {
                    ($0.sessionDate ?? .distantFuture) <
                    ($1.sessionDate ?? .distantFuture)
                }
                .prefix(availableProcess)
        )

        for metadata in metadatasWaitUpload {
            guard availableProcess > 0, timer != nil else { return }
            // WiFi check
            if !isWiFi && metadata.session == networking.sessionUploadBackgroundWWan {
                continue
            }
            var backgroundUploadResource: NCAutoUploadResource?
            if metadata.sessionSelector == global.selectorUploadAutoUpload {
                do {
                    backgroundUploadResource = try await NCLocalDatabase.shared.autoUploadResource(for: metadata)
                } catch {
                    // Leave the pending metadata intact; a failed lookup is not a failed extraction.
                    nkLog(error: "Unable to resolve background upload component: \(error)")
                    continue
                }
            }
            if backgroundUploadResource?.uploaded == true {
                await removeCompletedBackgroundUploadTransfer(metadata)
                continue
            }
            // extract image/video
            let extractMetadatas = await NCCameraRoll().extractCameraRoll(from: metadata, expandsLivePhoto: backgroundUploadResource == nil)
            guard timer != nil else { return }
            // no extract photo
            if extractMetadatas.isEmpty {
                await database.deleteMetadataAsync(id: metadata.ocId)
            }
            // upload file(s)
            for metadata in extractMetadatas {
                guard timer != nil,
                      !isAppInBackground else {
                    return
                }

                // IS TRANSFER SUCCESS
                //
                if await NCNetworking.shared.metadataUploadTranfersSuccess.exists(
                    serverUrlFileName: metadata.serverUrlFileName,
                    transferIdentifier: backgroundUploadResource?.transferIdentifier
                ) {
                    // Skip this completed attempt, without suppressing another forced upload to the same path.
                    continue
                }

                // AUTO-UPLOAD: CHECK PROGRESS AND FILE EXISTS
                //
                if metadata.sessionSelector == global.selectorUploadAutoUpload {
                    if let uploadAccount = await database.getTableAccountAsync(predicate: NSPredicate(format: "account == %@", metadata.account)),
                       !uploadAccount.autoUploadForceReupload {
                        let existsResult = await networking.fileExists(serverUrlFileName: metadata.serverUrlFileName, account: metadata.account)
                        if existsResult == .success {
                            if backgroundUploadResource != nil {
                                do {
                                    try await NCLocalDatabase.shared.recordAutoUploadTransfer(metadata, uploaded: true)
                                } catch {
                                    nkLog(error: "Unable to record existing background upload component: \(error)")
                                    continue
                                }
                                await removeCompletedBackgroundUploadTransfer(metadata)
                            } else {
                                await database.completeExistingAutoUploadAsync(metadata)
                            }
                            continue
                        } else if existsResult.errorCode == 404 {
                            // 404 Not Found → file does not exist
                            // Proceed
                        } else {
                            // Any other error (423 locked, 401 auth, 403 forbidden, 5xx, etc.)
                            continue
                        }
                    }
                }

                // UPLOAD E2EE
                //
                if metadata.isDirectoryE2EE,
                   let windowScene = await SceneManager.shared.getWindow(sceneIdentifier: metadata.sceneIdentifier)?.windowScene {
                    let controller = await getController(account: metadata.account, sceneIdentifier: metadata.sceneIdentifier)
                    let payload = LucidBannerPayload(blocksTouches: true,
                                                     draggable: false)
                    if banner == nil {
                        (banner, token) = await showUploadBanner(windowScene: windowScene,
                                                                 payload: payload,
                                                                 allowMinimizeOnTap: false,
                                                                 onButtonTap: {
                            Task {
                                await self.cancelCurrentUpload()
                            }
                        })
                    }

                    let backgroundContext = await MainActor.run {
                        let backgroundContext = NCNetworking.ChunkUploadBackgroundContext()
                        self.currentChunkUploadBackgroundContext = backgroundContext
                        return backgroundContext
                    }
                    await NCNetworkingE2EEUpload().upload(metadata: metadata,
                                                          controller: controller,
                                                          banner: banner,
                                                          stageBanner: .button,
                                                          tokenBanner: token,
                                                          backgroundContext: backgroundContext) { uploadRequest in
                        Task {@MainActor in
                            guard self.currentChunkUploadBackgroundContext === backgroundContext else {
                                uploadRequest.cancel()
                                return
                            }
                            self.currentUploadRequest = uploadRequest
                        }
                    } currentUploadTask: { task in
                        Task {@MainActor in
                            if self.currentChunkUploadBackgroundContext !== backgroundContext {
                                task?.cancel()
                            } else {
                                self.currentUploadTask = task
                            }
                        }
                    }
                    await MainActor.run {
                        if self.currentChunkUploadBackgroundContext === backgroundContext {
                            self.currentChunkUploadBackgroundContext = nil
                            self.currentUploadTask = nil
                            self.currentUploadRequest = nil
                        }
                    }

                // UPLOAD CHUNK
                //
                } else if metadata.chunk > 0 {
                    await uploadChunk(metadata: metadata)
                // UPLOAD IN BACKGROUND
                //
                } else {
                    await networking.uploadFileInBackground(metadata: metadata)
                }

                availableProcess -= 1
            }
        }
    }

    // MARK: - Upload in chunk mode

    @MainActor
    func uploadChunk(metadata: tableMetadata) async {
        guard !Task.isCancelled,
              UIApplication.shared.applicationState == .active,
              let windowScene = SceneManager.shared.getWindow(sceneIdentifier: metadata.sceneIdentifier)?.windowScene else {
            return
        }
        var token: Int?
        var banner: LucidBanner?

        (banner, token) = showUploadBanner(windowScene: windowScene,
                                           payload: LucidBannerPayload(stage: .button,
                                                                       vPosition: .bottom,
                                                                       verticalMargin: 50,
                                                                       blocksTouches: false,
                                                                       draggable: true),
                                           allowMinimizeOnTap: true,
                                           onButtonTap: {
            Task {
                await self.cancelCurrentUpload()
                if let banner {
                    banner.dismiss(for: token)
                }
            }
        })

        banner?.update(payload: LucidBannerPayload.Update(
            title: NSLocalizedString("_wait_file_preparation_", comment: ""),
            subtitle: NSLocalizedString("_large_upload_tip_", comment: ""),
            footnote: "( " + NSLocalizedString("_tap_to_min_max_", comment: "") + " )",
            systemImage: "gearshape.arrow.triangle.2.circlepath",
            imageAnimation: .rotate
        ))

        let backgroundContext = NCNetworking.ChunkUploadBackgroundContext()
        currentChunkUploadBackgroundContext = backgroundContext
        defer {
            // An older suspended call must not clear a newer upload's state.
            if currentChunkUploadBackgroundContext === backgroundContext {
                currentChunkUploadBackgroundContext = nil
                currentUploadTask = nil
            }
        }

        let task = Task { () -> (account: String, file: NKFile?, error: NKError) in
            let results = await NCNetworking.shared.uploadChunkFile(metadata: metadata, backgroundContext: backgroundContext) { total, counter in
                Task {
                    banner?.update(
                        payload: LucidBannerPayload.Update(progress: Double(counter) / Double(total)),
                        for: token
                    )
                }
            } uploadStart: { _ in
                Task {
                    banner?.update(payload: LucidBannerPayload.Update(
                        title: NSLocalizedString("_keep_active_for_upload_", comment: ""),
                        systemImage: "arrowshape.up.circle",
                        imageAnimation: .breathe
                    ), for: token)
                }
            } uploadProgressHandler: { _, _, progress in
                Task {
                    banner?.update(
                        payload: LucidBannerPayload.Update(progress: progress),
                        for: token
                    )
                }
            } assembling: {
                Task {
                    banner?.update(payload: LucidBannerPayload.Update(
                        title: NSLocalizedString("_finalizing_wait_", comment: ""),
                        systemImage: "gearshape.arrow.triangle.2.circlepath",
                        imageAnimation: .rotate,
                        progress: .nan,
                        stage: .placeholder
                    ), for: token)
                }
            }

            return results
        }

        currentUploadTask = task
        _ = await task.value

        if let banner {
            banner.dismiss(for: token)
        }
    }

    // MARK: - Helper

    private func hubProcessWebDav(metadatas: [tableMetadata]) async -> NKError {
        var results: [tableMetadata] = []

        // CREATE FOLDER
        //
        results = metadatas.filter { $0.status == global.metadataStatusWaitCreateFolder }.sorted { $0.serverUrl < $1.serverUrl }
        for metadata in results {
            let error = await networking.createFolder(metadata: metadata)
            guard error == .success, timer != nil else {
                return .cancelled
            }
        }

        // COPY
        //
        results = metadatas.filter { $0.status == global.metadataStatusWaitCopy }.sorted { $0.serverUrl < $1.serverUrl }
        for metadata in results {
            let error = await networking.copyFileOrFolder(metadata: metadata)
            guard error == .success, timer != nil else {
                return .cancelled
            }
        }

        // MOVE
        //
        results = metadatas.filter { $0.status == global.metadataStatusWaitMove }.sorted { $0.serverUrl < $1.serverUrl }
        for metadata in results {
            let error = await networking.moveFileOrFolder(metadata: metadata)
            guard error == .success, timer != nil else {
                return .cancelled
            }
        }

        // FAVORITE
        //
        results = metadatas.filter { $0.status == global.metadataStatusWaitFavorite }.sorted { $0.serverUrl < $1.serverUrl }
        for metadata in results {
            let error = await networking.setFavorite(metadata: metadata)
            guard error == .success, timer != nil else {
                return .cancelled
            }
        }

        // RENAME
        //
        results = metadatas.filter { $0.status == global.metadataStatusWaitRename }.sorted { $0.serverUrl < $1.serverUrl }
        for metadata in results {
            let error = await networking.renameFileOrFolder(metadata: metadata)
            guard error == .success else { return error }
        }

        // DELETE
        //
        results = metadatas.filter { $0.status == global.metadataStatusWaitDelete }.sorted { $0.serverUrl < $1.serverUrl }
        // Folders first and one at a time, a parent before what it contains: the server then answers
        // "not found" for the rest, which counts as deleted.
        for metadata in results where metadata.directory {
            let error = await networking.deleteFileOrFolder(metadata: metadata)
            guard error == .success, timer != nil else {
                return .cancelled
            }
        }
        // Files a few at a time: one after the other, hundreds of them take minutes.
        let files = results.filter { !$0.directory }
        let network = self.networking
        for start in stride(from: 0, to: files.count, by: maxConcurrentDeletes) {
            let batch = files[start..<min(start + maxConcurrentDeletes, files.count)]
            let failed = await withTaskGroup(of: NKError.self) { group in
                for metadata in batch {
                    group.addTask { await network.deleteFileOrFolder(metadata: metadata) }
                }
                var failed = false
                for await error in group where error != .success {
                    failed = true
                }
                return failed
            }
            // A file that failed is shown again; the others wait for the next pass, as before.
            guard !failed, timer != nil else {
                return .cancelled
            }
        }

        return .success
    }

    /// Releases only the shared transfer queue and its local file; GRDB completion is already confirmed.
    private func removeCompletedBackgroundUploadTransfer(_ metadata: tableMetadata) async {
        let database = NCManageDatabase.shared
        let ocId = metadata.ocId

        await database.deleteMetadataAsync(ocId: ocId)
        guard !ocId.isEmpty,
              await database.core.performRealmReadAsync({ realm in
                  realm.object(ofType: tableMetadata.self, forPrimaryKey: ocId) == nil
              }) == true else { return }
        let storagePath = utilityFileSystem.getDocumentStorage(userId: metadata.userId, urlBase: metadata.urlBase)
        guard !storagePath.isEmpty else { return }
        let transferDirectory = URL(fileURLWithPath: storagePath, isDirectory: true).appendingPathComponent(ocId, isDirectory: true)
        utilityFileSystem.removeFile(atPath: transferDirectory.path)
    }
}
