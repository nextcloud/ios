// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Photos
import NextcloudKit

@available(iOS 27, *)
final class NCBackgroundUploadExtensionManager {
    static let shared = NCBackgroundUploadExtensionManager()

    static let maximumBackgroundUploadAttempts = 3

    /// Only resources with a known size within the limit are delegated to PhotoKit.
    /// The host app measures unknown resources after extraction before choosing chunked upload.
    static func requiresHostUpload(resourceSize: Int?) -> Bool {
        guard let resourceSize, resourceSize >= 0 else { return true }
        return resourceSize > NCGlobal.shared.chunkSize
    }

    private let database = NCManageDatabase.shared
    private let global = NCGlobal.shared

    /// Creates the shared host-app manager used to control the PhotoKit extension state.
    /// Callers access this instance through `shared` so enable and disable decisions stay centralized.
    private init() {}

    private enum Eligibility {
        case eligible
        /// The Auto Upload account presents a client certificate, which PhotoKit upload jobs can't.
        case clientCertificate(account: String)
        case ineligible
    }

    /// Checks whether account state, device authorization and server version allow delegation, without changing the PhotoKit extension state.
    private func eligibility() async -> Eligibility {
        guard let account = await database.getTableAccountAsync(predicate: NSPredicate(format: "autoUploadStart == true")) else {
            return .ineligible
        }

        guard NCClientIdentity.allowsPhotoKitUpload(account: account.account, urlBase: account.urlBase) else {
            nkLog(tag: global.logTagBackgroundUpload, message: "Background upload extension unavailable for account \(account.account): it uses a client certificate")
            return .clientCertificate(account: account.account)
        }

        guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized else {
            return .ineligible
        }

        let capabilities = await NKCapabilities.shared.getCapabilities(for: account.account)

        guard NCBrandOptions.shared.isServerVersion(capabilities, greaterOrEqualTo: .v35) else {
            nkLog(tag: global.logTagBackgroundUpload, message: "Background upload extension unavailable for account \(account.account): server version is lower than 35")
            return .ineligible
        }

        return .eligible
    }

    /// Enables the PhotoKit upload extension when eligible and refreshes its network options if active.
    /// Returns the resulting PhotoKit enabled state, or `false` when eligibility or configuration fails.
    func ensureEnabled() async -> Bool {
        guard NCPreferences().shouldUseBackgroundUploadExtension else {
            _ = await disableIfIdle()
            return false
        }

        switch await eligibility() {
        case .eligible:
            break
        case .clientCertificate(let account):
            await stopForClientCertificate(account: account)
            return false
        case .ineligible:
            return false
        }

        let library = PHPhotoLibrary.shared()
        let options = PHAssetResourceUploadJobOptions()
        // Per-request settings still enforce Wi-Fi-only uploads where configured by the account.
        options.preventsExpensiveNetworkAccess = false

        do {
            if library.uploadJobExtensionEnabled {
                try library.setUploadJobExtensionOptions(options)
            } else {
                try library.enableUploadJobExtension(with: options)
            }

            nkLog(tag: global.logTagBackgroundUpload, message: "Background upload extension enabled: \(library.uploadJobExtensionEnabled)")
            logUploadJobSnapshot()
            await reconcileMissingUploadJobs()
            return library.uploadJobExtensionEnabled
        } catch {
            nkLog(tag: global.logTagBackgroundUpload, message: "Background upload extension enable failed: \(error)")
            return false
        }
    }

    /// Hands the uploads of an Auto Upload account that got a client certificate back to the app, as PhotoKit jobs can't present it.
    private func stopForClientCertificate(account: String) async {
        guard PHPhotoLibrary.authorizationStatus(for: .readWrite) != .notDetermined else { return }

        let predicate = NSPredicate(format: "account == %@ AND sessionSelector == %@ AND backgroundUploadJobIdentifier != ''", account, global.selectorUploadAutoUpload)
        let metadatas: [tableMetadata] = await database.getMetadatasAsync(predicate: predicate)

        guard PHPhotoLibrary.shared().uploadJobExtensionEnabled || !metadatas.isEmpty || hasOutstandingUploadJobs() else {
            return
        }

        logUploadMessage("Moving the uploads of \(account) back to the app, as PhotoKit can't present its client certificate")

        await database.requestBackgroundAutoUploadCancellationAsync(account: account)
        await cancelUploads(account: account)
        await discardCancelledTransfers(account: account)
        _ = await disable(force: true)
        // PhotoKit's failures before the certificate was imported no longer apply.
        NCPreferences().setBackgroundUploadSuspended(false, account: account)
    }

    /// Reads PhotoKit's actionable jobs without changing their state or requesting another upload.
    /// Pending jobs are outstanding work, not evidence that data is currently being transferred.
    private func logUploadJobSnapshot() {
        let actions: [(PHAssetResourceUploadJob.Action, String)] = [
            (.process, "process"),
            (.retry, "retry"),
            (.acknowledge, "acknowledge")
        ]
        var jobIdentifiers = Set<String>()

        for (action, actionName) in actions {
            let jobs = PHAssetResourceUploadJob.fetchJobs(action: action, options: nil)
            nkLog(tag: global.logTagBackgroundUpload, message: "PhotoKit queue snapshot, action: \(actionName), count: \(jobs.count)")

            for index in 0..<jobs.count {
                let job = jobs.object(at: index)
                jobIdentifiers.insert(job.localIdentifier)
                let state = Self.stateName(job.state)
                let error = job.error.map { $0 as NSError }
                nkLog(
                    tag: global.logTagBackgroundUpload,
                    message: "PhotoKit queue job, action: \(actionName), job: \(job.localIdentifier), " +
                        "state: \(state) (\(job.state.rawValue)), type: \(job.type.rawValue), " +
                        "error domain: \(error?.domain ?? "<nil>"), code: \(error?.code ?? 0)"
                )
            }
        }

        nkLog(tag: global.logTagBackgroundUpload, message: "PhotoKit queue snapshot, unique jobs: \(jobIdentifiers.count)")
    }

    /// Makes stale transfers recoverable when PhotoKit no longer exposes their job.
    /// Verify the destination before completing the transfer or scheduling a bounded retry.
    func reconcileMissingUploadJobs() async {
        guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized else { return }

        // Ignore recently registered jobs while PhotoKit publishes its queue changes.
        let cutoff = Date().addingTimeInterval(-300)
        let predicate = NSPredicate(
            format: """
            status == %d AND sessionSelector == %@ AND \
            backgroundUploadJobIdentifier != '' AND backgroundUploadJobIdentifier != %@ AND \
            backgroundUploadCancellationRequested == false AND (sessionDate == nil OR sessionDate < %@)
            """,
            global.metadataStatusUploading,
            global.selectorUploadAutoUpload,
            "pending",
            cutoff as NSDate
        )
        let metadatas: [tableMetadata] = await database.getMetadatasAsync(predicate: predicate)
        guard !metadatas.isEmpty else { return }

        let identifiers = Self.visibleUploadJobIdentifiers()
        for metadata in metadatas where !identifiers.contains(metadata.backgroundUploadJobIdentifier) {
            // Recheck after the database await and any previous writes; queues can change.
            guard !Self.visibleUploadJobIdentifiers().contains(metadata.backgroundUploadJobIdentifier) else { continue }
            guard let account = await database.getTableAccountAsync(
                predicate: NSPredicate(format: "account == %@ AND autoUploadStart == true", metadata.account)
            ), NextcloudKit.shared.nkCommonInstance.nksessions.session(forAccount: metadata.account) != nil else { continue }

            let result = await NextcloudKit.shared.readFileOrFolderAsync(
                serverUrlFileName: metadata.serverUrlFileName,
                depth: "0",
                account: metadata.account
            )
            guard !Self.visibleUploadJobIdentifiers().contains(metadata.backgroundUploadJobIdentifier),
                  let current = await database.getMetadataAsync(predicate: NSPredicate(format: "ocId == %@", metadata.ocId)),
                  current.backgroundUploadJobIdentifier == metadata.backgroundUploadJobIdentifier,
                  current.status == global.metadataStatusUploading,
                  !current.backgroundUploadCancellationRequested else { continue }

            var serverMetadata: tableMetadata?
            if result.error == .success, result.files?.count == 1, let file = result.files?.first {
                let remote = await NCManageDatabaseCreateMetadata().convertFileToMetadataAsync(file)
                guard !remote.directory, !remote.ocId.isEmpty else { continue }
                do {
                    guard try await recordConfirmedUpload(current, fileId: remote.fileId, sessionIdentifier: account.autoUploadSessionIdentifier) else { continue }
                } catch {
                    logUploadMessage("Unable to persist recovered upload for \(current.fileName): \(error)")
                    continue
                }
                serverMetadata = remote
            } else if result.error.errorCode != 404 {
                logUploadMessage("Missing job verification deferred for \(current.fileName), error: \(result.error.errorCode)")
                continue
            }

            let changed = await database.reconcileMissingBackgroundUploadJobAsync(
                ocId: current.ocId,
                jobIdentifier: current.backgroundUploadJobIdentifier,
                cutoff: cutoff,
                sessionIdentifier: account.autoUploadSessionIdentifier,
                serverMetadata: serverMetadata,
                maximumAttempts: Self.maximumBackgroundUploadAttempts
            )
            if changed {
                if serverMetadata != nil {
                    NCPreferences().resetBackgroundUploadConsecutiveFailures(account: current.account)
                }
                logUploadMessage("Reconciled missing background upload job for \(current.fileName), server file found: \(serverMetadata != nil), job: \(current.backgroundUploadJobIdentifier)")
            }
        }
    }

    func recordUploadSuccess(metadata: tableMetadata, job: PHAssetResourceUploadJob) async -> Bool {
        let nkComm = NextcloudKit.shared.nkCommonInstance
        let preferences = NCPreferences()
        let headers = job.responseHeaderFields ?? [:]

        guard let ocId = headers["oc-fileid"], !ocId.isEmpty else {
            // A successful response without Nextcloud metadata is a server-level compatibility error.
            preferences.setBackgroundUploadSuspended(true, account: metadata.account)

            logUploadMessage("Successful job without oc-fileid: \(job.localIdentifier)")

            return false
        }

        do {
            let sessionIdentifier = database.getTableAccount(account: metadata.account)?.autoUploadSessionIdentifier
            guard try await NCLocalDatabase.shared.recordAutoUploadTransfer(metadata, sessionIdentifier: sessionIdentifier, uploaded: true) else { return false }
        } catch {
            // Keep the terminal PhotoKit job available until its success is durably recorded.
            logUploadMessage("Unable to persist background upload completion: \(error)")
            return false
        }

        // Any confirmed upload breaks the sequence of consecutive asset failures.
        preferences.resetBackgroundUploadConsecutiveFailures(account: metadata.account)

        let etag = nkComm.normalizedETag(
            headers["oc-etag"] ?? headers["etag"]
        )

        let date = headers["date"]?.parsedDate(
            using: "EEE, dd MMM y HH:mm:ss zzz"
        )

        let ownerId = headers["x-nc-ownerid"]
        let permissions = headers["x-nc-permissions"]

        metadata.uploadDate = (date as? NSDate) ?? NSDate()
        metadata.etag = etag ?? ""
        metadata.ocId = ocId

        if let fileId = NCUtility().ocIdToFileId(ocId: ocId) {
            metadata.fileId = fileId
        }

        if let ownerId, !ownerId.isEmpty {
           metadata.ownerId = ownerId
           if let ownerDisplayName = await NCManageDatabase.shared.getOwnerDisplayName(account: metadata.account, ownerId: ownerId) {
               metadata.ownerDisplayName = ownerDisplayName
           }
       }

       if let permissions, !permissions.isEmpty {
           metadata.permissions = permissions
       }

        await database.replaceMetadataAsync(ocId: metadata.ocIdTransfer, metadata: metadata)
        await recordLivePhotoComponent(metadata, fileId: metadata.fileId)

        do {
            try await NCLocalDatabase.shared.recordPhotoLibraryAssetUpload(
                account: metadata.account,
                assetLocalIdentifier: metadata.assetLocalIdentifier,
                classFile: metadata.classFile,
                isLivePhoto: metadata.isLivePhoto,
                creationDate: metadata.creationDate as Date
            )
        } catch {
            // The server upload remains successful even if its local PhotoKit state cannot be recorded.
            logUploadMessage("Unable to record uploaded photo library asset \(metadata.assetLocalIdentifier): \(error)")
        }

        logUploadMessage("Completed background upload for \(metadata.fileName), job: \(job.localIdentifier), ocId: \(ocId)")

        return true
    }

    /// Records a file the server already holds as uploaded: background upload history,
    /// Photos upload state and, for a Live Photo component, the pair to link.
    /// Returns `false`, or throws, when the history cannot be updated.
    func recordConfirmedUpload(_ metadata: tableMetadata, fileId: String, sessionIdentifier: String) async throws -> Bool {
        guard try await NCLocalDatabase.shared.recordAutoUploadTransfer(metadata, sessionIdentifier: sessionIdentifier, uploaded: true) else { return false }
        try await NCLocalDatabase.shared.recordPhotoLibraryAssetUpload(
            account: metadata.account,
            assetLocalIdentifier: metadata.assetLocalIdentifier,
            classFile: metadata.classFile,
            isLivePhoto: metadata.isLivePhoto,
            creationDate: metadata.creationDate as Date
        )
        await recordLivePhotoComponent(metadata, fileId: fileId)
        return true
    }

    /// Stores one uploaded Live Photo component, so the pair is linked once both are on the server.
    private func recordLivePhotoComponent(_ metadata: tableMetadata, fileId: String) async {
        guard metadata.isLivePhoto,
              let capabilities = await database.getCapabilities(account: metadata.account),
              capabilities.isLivePhotoServerAvailable else { return }

        await database.setLivePhotoVideo(
            account: metadata.account,
            serverUrlFileName: metadata.serverUrlFileName,
            fileId: fileId,
            classFile: metadata.classFile
        )
    }

    private func logUploadMessage(_ message: String) {
        nkLog(tag: global.logTagBackgroundUpload, message: message)
    }

    /// Requests cancellation and drops transfer metadata when Auto Upload is OFF.
    /// Completed files remain on the server and are recovered by the next folder refresh.
    func cancelUploads(account: String) async {
        defer { NextcloudKit.flushLogger() }
        let library = PHPhotoLibrary.shared()
        let actions: [PHAssetResourceUploadJob.Action] = [.process, .retry, .acknowledge]
        let stoppingAutoUpload = database.getTableAccount(account: account)?.autoUploadStart != true
        var handled = Set<String>()
        for action in actions {
            let jobs = PHAssetResourceUploadJob.fetchJobs(action: action, options: nil)
            for index in 0..<jobs.count {
                let job = jobs.object(at: index)
                guard handled.insert(job.localIdentifier).inserted else { continue }
                guard let metadata = await database.getMetadataAsync(backgroundUploadJobIdentifier: job.localIdentifier) else {
                    // OFF owns the whole PhotoKit queue. A single-transfer cancellation must
                    // leave jobs being registered by the active extension alone.
                    guard stoppingAutoUpload else { continue }
                    do {
                        var changed = false
                        try library.performChangesAndWait {
                            guard let request = PHAssetResourceUploadJobChangeRequest(for: job) else { return }
                            if job.state == .registered || job.state == .pending {
                                request.cancel()
                            } else {
                                request.acknowledge()
                            }
                            changed = true
                        }
                        if !changed { handled.remove(job.localIdentifier) }
                    } catch {
                        handled.remove(job.localIdentifier)
                        logUploadMessage("Unable to clean up orphan background upload job \(job.localIdentifier): \(error)")
                    }
                    continue
                }
                guard metadata.account == account, metadata.backgroundUploadCancellationRequested else { continue }

                let confirmed = !(job.responseHeaderFields?["oc-fileid"] ?? "").isEmpty
                var recorded = false
                if !stoppingAutoUpload {
                    if confirmed {
                        guard await recordUploadSuccess(metadata: metadata, job: job) else { continue }
                        recorded = true
                    } else if job.state == .succeeded {
                        // Preserve the existing result handling when cancelling a single transfer.
                        continue
                    }
                }
                if recorded {
                    metadata.status = global.metadataStatusNormal
                    metadata.session = ""
                    metadata.sessionTaskIdentifier = 0
                    metadata.sessionDate = nil
                    metadata.sessionError = ""
                    metadata.errorCode = 0
                    metadata.errorKind = ""
                    metadata.chunk = 0
                    metadata.sceneIdentifier = nil
                    metadata.backgroundUploadRetryCount = 0
                    metadata.backgroundUploadNextRetryDate = nil
                    await database.replaceMetadataAsync(ocId: metadata.ocIdTransfer, metadata: metadata)
                }

                do {
                    var changed = false
                    try library.performChangesAndWait {
                        guard let request = PHAssetResourceUploadJobChangeRequest(for: job) else { return }
                        if job.state == .registered || job.state == .pending {
                            request.cancel()
                        } else {
                            request.acknowledge()
                        }
                        changed = true
                    }
                    guard changed else {
                        handled.remove(job.localIdentifier)
                        continue
                    }
                    if recorded || metadata.status == global.metadataStatusNormal {
                        metadata.backgroundUploadJobIdentifier = ""
                        metadata.backgroundUploadCancellationRequested = false
                        await database.replaceMetadataAsync(ocId: metadata.ocIdTransfer, metadata: metadata)
                    } else {
                        await database.deleteMetadataAsync(id: metadata.ocId)
                    }
                    logUploadMessage("Stopped background upload job: \(job.localIdentifier)")
                } catch {
                    // A job may have finished during cancellation; process its terminal result below.
                    handled.remove(job.localIdentifier)
                    logUploadMessage("Unable to stop background upload job \(job.localIdentifier): \(error)")
                }
            }
        }
        if stoppingAutoUpload {
            await discardCancelledTransfers(account: account)
        }
        _ = await disableIfIdle(force: stoppingAutoUpload)
    }

    /// Discards the local transfers even if cancellation raced with completion or failed.
    /// PhotoKit job removal is best effort; folder refresh recovers completed server files.
    private func discardCancelledTransfers(account: String) async {
        let cancelled: [tableMetadata] = await database.getMetadatasAsync(predicate: NSPredicate(
            format: "account == %@ AND sessionSelector == %@ AND backgroundUploadCancellationRequested == true AND backgroundUploadJobIdentifier != ''",
            account, global.selectorUploadAutoUpload
        ))
        for metadata in cancelled {
            if metadata.status == global.metadataStatusNormal {
                metadata.backgroundUploadJobIdentifier = ""
                metadata.backgroundUploadCancellationRequested = false
                await database.replaceMetadataAsync(ocId: metadata.ocId, metadata: metadata)
            } else {
                await database.deleteMetadataAsync(predicate: NSPredicate(
                    format: "ocId == %@ AND backgroundUploadJobIdentifier == %@ AND backgroundUploadCancellationRequested == true AND status != %d",
                    metadata.ocId, metadata.backgroundUploadJobIdentifier, global.metadataStatusNormal
                ))
            }
        }
    }

    /// Includes queued jobs and terminal results still waiting for acknowledgement.
    func hasOutstandingUploadJobs() -> Bool {
        !Self.visibleUploadJobIdentifiers().isEmpty
    }

    /// Identifiers of every job PhotoKit still exposes: waiting, retryable or awaiting acknowledgement.
    /// A failed job can appear in more than one action, so the set counts it once.
    static func visibleUploadJobIdentifiers() -> Set<String> {
        var identifiers = Set<String>()

        for action in [PHAssetResourceUploadJob.Action.process, .retry, .acknowledge] {
            let jobs = PHAssetResourceUploadJob.fetchJobs(action: action, options: nil)

            for index in 0..<jobs.count {
                identifiers.insert(jobs.object(at: index).localIdentifier)
            }
        }

        return identifiers
    }

    /// Readable name of a job state for the logs.
    static func stateName(_ state: PHAssetResourceUploadJob.State) -> String {
        switch state {
        case .registered:
            return "registered"
        case .pending:
            return "pending"
        case .failed:
            return "failed"
        case .succeeded:
            return "succeeded"
        case .cancelled:
            return "cancelled"
        @unknown default:
            return "unknown"
        }
    }

    /// Disables the PhotoKit extension after the feature or Auto Upload is turned off, or the account got a client certificate.
    /// An explicit stop forces disabling after cancellation, even if PhotoKit still exposes jobs.
    func disableIfIdle(force: Bool = false) async -> Bool {
        // Foreground cleanup must not trigger the initial Photos permission prompt.
        guard PHPhotoLibrary.authorizationStatus(for: .readWrite) != .notDetermined else {
            return false
        }

        let featureEnabled = NCPreferences().shouldUseBackgroundUploadExtension
        let account = await database.getTableAccountAsync(predicate: NSPredicate(format: "autoUploadStart == true"))
        let hasEligibleAccount = account.map { NCClientIdentity.allowsPhotoKitUpload(account: $0.account, urlBase: $0.urlBase) } ?? false

        guard !featureEnabled || !hasEligibleAccount else {
            return false
        }

        return await disable(force: force)
    }

    /// Disables the PhotoKit extension once no Auto Upload job is left, or right away when forced.
    private func disable(force: Bool) async -> Bool {
        if !force {
            let predicate = NSPredicate(format: "sessionSelector == %@ AND backgroundUploadJobIdentifier != ''", global.selectorUploadAutoUpload)
            let metadatas: [tableMetadata] = await database.getMetadatasAsync(predicate: predicate)

            guard metadatas.isEmpty, !hasOutstandingUploadJobs() else {
                nkLog(tag: global.logTagBackgroundUpload, message: "Background upload extension disable deferred: metadata or PhotoKit jobs still active")
                return false
            }
        }

        let library = PHPhotoLibrary.shared()

        guard library.uploadJobExtensionEnabled else {
            return true
        }

        do {
            try library.disableUploadJobExtension()
            nkLog(tag: global.logTagBackgroundUpload, message: "Background upload extension disabled")
            return !library.uploadJobExtensionEnabled
        } catch {
            nkLog(tag: global.logTagBackgroundUpload, message: "Background upload extension disable failed: \(error)")
            return false
        }
    }
}
