// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2018 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit
import NextcloudKit
import FileProvider

class FileProviderData: NSObject {
    static let shared = FileProviderData()

    var domain: NSFileProviderDomain?
    var session: NCSession.Session?
    private let signalLock = NSLock()
    private var paginatedAccounts = Set<String>()

    var listFavoriteIdentifierRank: [String: NSNumber] = [:]

    // A background refresh of one folder must not consume a transfer signal for another.
    private struct Container: Hashable {
        let account: String
        let identifier: NSFileProviderItemIdentifier
    }

    struct Changes {
        var deleted = Set<NSFileProviderItemIdentifier>()
        var updated: [NSFileProviderItemIdentifier: FileProviderItem] = [:]

        mutating func record(_ item: FileProviderItem, type: TypeSignal) {
            if type == .delete {
                updated.removeValue(forKey: item.itemIdentifier)
                deleted.insert(item.itemIdentifier)
            } else {
                deleted.remove(item.itemIdentifier)
                updated[item.itemIdentifier] = item
            }
        }
    }

    private var signals: [Container: Changes] = [:]

    func takeChanges(account: String, container: NSFileProviderItemIdentifier) -> Changes {
        signalLock.withLock {
            signals.removeValue(forKey: Container(account: account, identifier: container)) ?? Changes()
        }
    }

    /// `startProvidingItem` completion handlers waiting for a download, by task identifier.
    /// More than one can wait for the same task when the system asks for the file again while it downloads.
    private var downloadPendingCompletionHandlers: [Int: [(Error?) -> Void]] = [:]
    private let downloadHandlersLock = NSLock()

    /// ocIds whose upload `uploadChangedItem` is starting right now. Two `itemChanged(at:)` calls for
    /// the same file can arrive back to back (Office saves in several steps); this set makes the
    /// "is an upload already running?" check and the switch to `uploading` happen as one step.
    private var changedItemsStarting: Set<String> = []
    private let changedItemsLock = NSLock()
    private var lastPendingUploadsRetry: Date?

    enum FileProviderError: Error {
        case downloadError
        case uploadError
    }

    enum TypeSignal: String {
        case delete
        case update
        case workingSet
    }

    // MARK: - 

    @discardableResult
    func setupAccount(domain: NSFileProviderDomain? = nil,
                      tblAccount: tableAccount? = nil,
                      providerExtension: NSFileProviderExtension) -> tableAccount? {
        let version = NSString(format: NCBrandOptions.shared.textCopyrightNextcloudiOS as NSString, fileProviderUtility().getVersionBuild()) as String
        let tblAccounts = NCManageDatabase.shared.getAllTableAccount()
        var matchAccount: tableAccount?

        NextcloudKit.configureLogger(
            logLevel: NCBrandOptions.shared.disable_log ? .disabled : NCPreferences().log,
            logDirectory: NCPreferences.sharedLogDirectory
        )

        if let domain {
            self.domain = domain
            // Match the domain identifier with one of the stored accounts
            matchAccount = tblAccounts.first(where: {
                guard let urlBase = NSURL(string: $0.urlBase), let host = urlBase.host else {
                    return false
                }
                let accountDomain = "\($0.userId) (\(host))"
                return accountDomain == domain.identifier.rawValue
            }) ?? NCManageDatabase.shared.getActiveTableAccount()
        } else {
            matchAccount = NCManageDatabase.shared.getActiveTableAccount()
        }

        guard let matchAccount else {
            return nil
        }
        self.session = NCSession.Session(account: matchAccount.account,
                                         urlBase: matchAccount.urlBase,
                                         user: matchAccount.user,
                                         userId: matchAccount.userId)

        nkLog(start: "Start File Provider session " + version + " (File Provider Extension) with account: \(matchAccount.account)")

        // NextcloudKit Session
        NextcloudKit.shared.setup(groupIdentifier: NCBrandOptions.shared.capabilitiesGroup, delegate: NCNetworking.shared)
        NextcloudKit.shared.appendSession(account: matchAccount.account,
                                          urlBase: matchAccount.urlBase,
                                          user: matchAccount.user,
                                          userId: matchAccount.userId,
                                          password: NCPreferences().getPassword(account: matchAccount.account),
                                          userAgent: userAgent,
                                          httpMaximumConnectionsPerHost: NCBrandOptions.shared.httpMaximumConnectionsPerHost,
                                          httpMaximumConnectionsPerHostInDownload: NCBrandOptions.shared.httpMaximumConnectionsPerHostInDownload,
                                          httpMaximumConnectionsPerHostInUpload: NCBrandOptions.shared.httpMaximumConnectionsPerHostInUpload,
                                          groupIdentifier: NCBrandOptions.shared.capabilitiesGroup)

        // Create the extension's background sessions now. iOS delivers the results of transfers that
        // finished while the extension was not running only once a session with their identifier exists,
        // and otherwise that would happen only at the next upload or download.
        if let nkSession = NextcloudKit.shared.nkCommonInstance.nksessions.session(forAccount: matchAccount.account) {
            _ = nkSession.sessionUploadBackgroundExt
            _ = nkSession.sessionDownloadBackgroundExt
        }

        return matchAccount
    }

    // Get capabilities -> Paginate is availible from NC server 32.0.2
    func isPaginatedAvailabile(serverUrl: String, session: NCSession.Session) async -> Bool {
        if signalLock.withLock({ paginatedAccounts.contains(session.account) }) {
            return true
        } else if serverUrl == NCUtilityFileSystem().getHomeServer(session: session),
                  let capabilities = await NextcloudKit.shared.getCapabilitiesAsync(account: session.account).capabilities,
                  NCBrandOptions.shared.isServerVersion(capabilities, greaterOrEqualTo: .v32_0_2) {
            _ = signalLock.withLock { paginatedAccounts.insert(session.account) }
            return true
        }
        return false
    }

    // MARK: -

    @discardableResult
    func signalEnumerator(ocId: String, type: TypeSignal) async -> FileProviderItem? {
        guard let metadata = await NCManageDatabase.shared.getMetadataFromOcIdAsync(ocId),
              let parentItemIdentifier = await fileProviderUtility().getParentItemIdentifierAsync(metadata: metadata) else {
            return nil
        }
        let item = FileProviderItem(metadata: metadata, parentItemIdentifier: parentItemIdentifier)

        signalLock.withLock {
            let workingSet = Container(account: metadata.account, identifier: .workingSet)
            signals[workingSet, default: Changes()].record(item, type: type)
            if type != .workingSet {
                let parent = Container(account: metadata.account, identifier: parentItemIdentifier)
                signals[parent, default: Changes()].record(item, type: type)
            }
        }
        if type == .delete || type == .update {
            do {
                if let domain = self.domain {
                    try await NSFileProviderManager(for: domain)?.signalEnumerator(for: parentItemIdentifier)
                } else {
                    try await NSFileProviderManager.default.signalEnumerator(for: parentItemIdentifier)
                }
            } catch {
                print(error)
            }
        }

        do {
            if let domain {
                try await NSFileProviderManager(for: domain)?.signalEnumerator(for: .workingSet)
            } else {
                try await NSFileProviderManager.default.signalEnumerator(for: .workingSet)
            }
        } catch {
            print(error)
        }

        return item
    }

    // MARK: - DOWNLOAD

    func downloadComplete(fileName: String,
                          serverUrl: String,
                          allHeaderFields: [AnyHashable: Any]?,
                          task: URLSessionTask,
                          error: NKError) async {
        let taskIdentifier = task.taskIdentifier
        // The file is not usable when the download failed: tell the waiting app instead of letting it open
        // an empty or old file.
        let providerError: Error? = error == .success ? nil : NSFileProviderError(.serverUnreachable)
        let metadata = await NCManageDatabase.shared.getMetadataAsync(predicate: NSPredicate(format: "serverUrl == %@ AND fileName == %@", serverUrl, fileName))

        guard let metadata else {
            await callDownloadCompletionHandlers(taskIdentifier: taskIdentifier, error: providerError)

            await signalEnumerator(ocId: "", type: .update)
            return
        }

        // A late result of an older task, after a newer download of the same file started:
        // leave the metadata to the newer download.
        if metadata.session == NCNetworking.shared.sessionDownloadBackgroundExt,
           metadata.sessionTaskIdentifier != taskIdentifier {
            await callDownloadCompletionHandlers(taskIdentifier: taskIdentifier, error: providerError)
            return
        }

        let ocId = metadata.ocId
        // Only a successful download changes the version of the local file.
        let etag = error == .success ? NextcloudKit.shared.nkCommonInstance.findHeader("oc-etag", allHeaderFields: allHeaderFields) : nil

        if error != .success {
            nkLog(error: "File Provider: download of \(fileName) failed: \(error.errorDescription)")
        }

        await NCManageDatabase.shared.setMetadataSessionAsync(ocId: ocId,
                                                              session: "",
                                                              sessionTaskIdentifier: 0,
                                                              sessionError: error == .success ? "" : error.errorDescription,
                                                              status: NCGlobal.shared.metadataStatusNormal,
                                                              etag: etag)

        if error == .success {
            if let metadata = await NCManageDatabase.shared.getMetadataFromOcIdAsync(ocId) {
                await NCManageDatabase.shared.addLocalFilesAsync(metadatas: [metadata])
            }
        }

        // After the metadata update, so `startProvidingItem` can tell that this download is over.
        await callDownloadCompletionHandlers(taskIdentifier: taskIdentifier, error: providerError)

        await signalEnumerator(ocId: ocId, type: .update)
    }

    func addDownloadCompletionHandler(_ completionHandler: @escaping (Error?) -> Void, taskIdentifier: Int) {
        downloadHandlersLock.withLock {
            downloadPendingCompletionHandlers[taskIdentifier, default: []].append(completionHandler)
        }
    }

    /// Calls, once, every completion handler waiting for the download task `taskIdentifier`.
    func callDownloadCompletionHandlers(taskIdentifier: Int, error: Error?) async {
        let handlers = downloadHandlersLock.withLock {
            downloadPendingCompletionHandlers.removeValue(forKey: taskIdentifier) ?? []
        }
        guard !handlers.isEmpty else {
            return
        }
        await MainActor.run {
            handlers.forEach { $0(error) }
        }
    }

    /// True when the extension's background download session still has a task with this identifier.
    func isExtensionDownloadTaskRunning(account: String, taskIdentifier: Int) async -> Bool {
        guard let task = await extensionDownloadTask(account: account, taskIdentifier: taskIdentifier) else {
            return false
        }
        return task.state != .completed
    }

    /// The task of the extension's background download session with this identifier, if it still exists.
    ///
    /// Relies on NextcloudKit keeping a single `sessionDownloadBackgroundExt` per process: reading it never
    /// creates a second background session with the same identifier.
    func extensionDownloadTask(account: String, taskIdentifier: Int) async -> URLSessionTask? {
        guard taskIdentifier != 0,
              let nkSession = NextcloudKit.shared.nkCommonInstance.nksessions.session(forAccount: account) else {
            return nil
        }
        let tasks = await nkSession.sessionDownloadBackgroundExt.allTasks
        return tasks.first { $0.taskIdentifier == taskIdentifier }
    }

    // MARK: - UPLOAD

    /// Uploads the latest queued save of a file that already exists on the server (see the upload queue in
    /// `fileProviderUtility`).
    ///
    /// Only one upload per file runs at a time. A save that arrives while an upload is running stays queued
    /// as `pending`: when that upload finishes, `uploadComplete` calls this method again.
    func uploadChangedItem(ocId: String) async {
        let canStart = changedItemsLock.withLock {
            changedItemsStarting.insert(ocId).inserted
        }
        guard canStart else {
            return
        }
        defer {
            changedItemsLock.withLock {
                _ = changedItemsStarting.remove(ocId)
            }
        }

        // Read the metadata again now that this call owns the file, so the status is current.
        guard let metadata = await NCManageDatabase.shared.getMetadataFromOcIdAsync(ocId),
              !metadata.directory else {
            return
        }

        var canUpload = metadata.status == NCGlobal.shared.metadataStatusNormal || metadata.status == NCGlobal.shared.metadataStatusUploadError

        // The metadata says an upload is running, but its task may be gone: if the extension was not running
        // when the upload finished, iOS hands the result to the main app, which does not process it.
        // Without this check the file would stay "uploading" and every later save would be skipped.
        if !canUpload,
           metadata.status == NCGlobal.shared.metadataStatusUploading,
           metadata.session == NCNetworking.shared.sessionUploadBackgroundExt {
            let isRunning = await isExtensionUploadTaskRunning(account: metadata.account, taskIdentifier: metadata.sessionTaskIdentifier)
            if !isRunning {
                nkLog(debug: "File Provider: upload task \(metadata.sessionTaskIdentifier) of \(metadata.fileName) no longer exists, uploading again")
                canUpload = true
            }
        }

        // An upload is already running: its completion uploads this newer save.
        // A download is writing the file: this change came from the server, nothing to upload.
        guard canUpload else {
            return
        }

        let utility = fileProviderUtility()

        // A copy left in `uploading` belongs to an upload that is over (failed or lost): queue it again,
        // unless a newer save is already pending.
        utility.requeueUpload(ocId: ocId)

        guard let uploadPath = utility.startPendingUpload(ocId: ocId) else {
            // Nothing to send. Clear a stale "uploading" state so the file does not look busy forever.
            if metadata.status != NCGlobal.shared.metadataStatusNormal {
                await NCManageDatabase.shared.setMetadataSessionAsync(
                    ocId: ocId,
                    session: "",
                    sessionTaskIdentifier: 0,
                    status: NCGlobal.shared.metadataStatusNormal)
                await signalEnumerator(ocId: ocId, type: .update)
            }
            return
        }

        let serverUrlFileName = NCUtilityFileSystem().createServerUrl(serverUrl: metadata.serverUrl, fileName: metadata.fileName)

        await NCManageDatabase.shared.setMetadataSessionAsync(
            ocId: ocId,
            session: NCNetworking.shared.sessionUploadBackgroundExt,
            sessionTaskIdentifier: 0,
            sessionError: "",
            selector: "",
            status: NCGlobal.shared.metadataStatusUploading)

        let backgroundSession = NKBackground(nkCommonInstance: NextcloudKit.shared.nkCommonInstance)
        let (task, error) = await backgroundSession.uploadAsync(serverUrlFileName: serverUrlFileName,
                                                                fileNameLocalPath: uploadPath,
                                                                dateCreationFile: nil,
                                                                dateModificationFile: nil,
                                                                overwrite: true,
                                                                account: metadata.account,
                                                                automaticResume: false,
                                                                sessionIdentifier: NCNetworking.shared.sessionUploadBackgroundExt)

        guard let task, error == .success else {
            await changedItemUploadFailed(ocId: ocId, error: error)
            return
        }

        await NCManageDatabase.shared.setMetadataSessionAsync(
            ocId: ocId,
            sessionTaskIdentifier: task.taskIdentifier,
            status: NCGlobal.shared.metadataStatusUploading)

        await register(task: task, itemIdentifier: NSFileProviderItemIdentifier(ocId))
        await signalEnumerator(ocId: ocId, type: .update)

        task.resume()
    }

    /// Puts a file that exists on the server back to a usable state after its upload failed.
    ///
    /// The metadata and the local file are kept: deleting them would make the document disappear
    /// from the Files app and lose the user's edit. The status goes back to `normal` (not
    /// `uploadError`) because the main app hides and cleans up `uploadError` items as transfers.
    /// The error stays in `sessionError` for diagnosis. The content stays in the upload queue, so the
    /// next save or `retryPendingUploads` sends it.
    private func changedItemUploadFailed(ocId: String, error: NKError) async {
        nkLog(error: "File Provider: upload of \(ocId) failed: \(error.errorDescription)")

        fileProviderUtility().requeueUpload(ocId: ocId)

        await NCManageDatabase.shared.setMetadataSessionAsync(
            ocId: ocId,
            session: "",
            sessionTaskIdentifier: 0,
            sessionError: error.errorDescription,
            status: NCGlobal.shared.metadataStatusNormal,
            errorCode: error.errorCode)

        await signalEnumerator(ocId: ocId, type: .update)
    }

    /// True when the extension's background upload session still has a task with this identifier.
    ///
    /// Relies on NextcloudKit keeping a single `sessionUploadBackgroundExt` per process: reading it never
    /// creates a second background session with the same identifier.
    private func isExtensionUploadTaskRunning(account: String, taskIdentifier: Int) async -> Bool {
        guard taskIdentifier != 0,
              let nkSession = NextcloudKit.shared.nkCommonInstance.nksessions.session(forAccount: account) else {
            return false
        }
        let tasks = await nkSession.sessionUploadBackgroundExt.allTasks
        return tasks.contains { $0.taskIdentifier == taskIdentifier && $0.state != .completed }
    }

    func register(task: URLSessionTask, itemIdentifier: NSFileProviderItemIdentifier) async {
        do {
            if let domain,
               let manager = NSFileProviderManager(for: domain) {
                try await manager.register(task, forItemWithIdentifier: itemIdentifier)
            } else {
                try await NSFileProviderManager.default.register(task, forItemWithIdentifier: itemIdentifier)
            }
        } catch {
            print(error)
        }
    }

    func uploadComplete(fileName: String,
                        serverUrl: String,
                        ocId: String?,
                        etag: String?,
                        date: Date?,
                        ownerId: String?,
                        permissions: String?,
                        task: URLSessionTask,
                        error: NKError) async {
        guard let metadata = await NCManageDatabase.shared.getMetadataAsync(predicate: NSPredicate(format: "serverUrl == %@ AND fileName == %@ AND sessionTaskIdentifier == %d", serverUrl, fileName, task.taskIdentifier)) else {
            // Only remove leftovers of files that were never on the server (fileId is empty
            // until the first upload succeeds). Files that exist on the server are kept.
            let predicate = NSPredicate(format: "fileName == %@ AND serverUrl == %@ AND fileId == ''", fileName, serverUrl)
            await NCManageDatabase.shared.deleteMetadataAsync(predicate: predicate)

            return
        }

        // A file that was already on the server and was edited (itemChanged).
        if !metadata.fileId.isEmpty {
            await changedItemUploadComplete(metadata: metadata,
                                            fileName: fileName,
                                            serverUrl: serverUrl,
                                            ocId: ocId,
                                            etag: etag,
                                            date: date,
                                            ownerId: ownerId,
                                            permissions: permissions,
                                            error: error)
            return
        }

        // A new file (importDocument).
        if let ocId, !metadata.ocIdTransfer.isEmpty {
            let utilityFileSystem = NCUtilityFileSystem()
            let atPath = utilityFileSystem.getDirectoryProviderStorageOcId(metadata.ocIdTransfer, userId: metadata.userId, urlBase: metadata.urlBase)
            let toPath = utilityFileSystem.getDirectoryProviderStorageOcId(ocId, userId: metadata.userId, urlBase: metadata.urlBase)
            utilityFileSystem.copyFile(atPath: atPath, toPath: toPath)
        }

        if error == .success, let ocId {
            await signalEnumerator(ocId: metadata.ocIdTransfer, type: .delete)

            if !metadata.ocIdTransfer.isEmpty, ocId != metadata.ocIdTransfer {
                await NCManageDatabase.shared.deleteMetadataAsync(id: metadata.ocIdTransfer)
            }

            let ocIdTransfer = metadata.ocIdTransfer

            await saveUploadedMetadata(metadata,
                                       fileName: fileName,
                                       serverUrl: serverUrl,
                                       ocId: ocId,
                                       etag: etag,
                                       date: date,
                                       ownerId: ownerId,
                                       permissions: permissions)

            await signalEnumerator(ocId: ocId, type: .update)

            // The file was edited while its first upload was running: send that edit now that it has an ocId.
            let utility = fileProviderUtility()
            utility.moveUploadQueue(from: ocIdTransfer, to: ocId)
            if utility.hasPendingUpload(ocId: ocId) {
                await uploadChangedItem(ocId: ocId)
            }

        } else {

            fileProviderUtility().removeUploadQueue(ocId: metadata.ocIdTransfer)
            await NCManageDatabase.shared.deleteMetadataAsync(id: metadata.ocIdTransfer)

            await signalEnumerator(ocId: metadata.ocIdTransfer, type: .delete)
        }
    }

    /// Completion of an upload started by `uploadChangedItem`.
    /// Never deletes the item: on failure the local file and its metadata stay as they are.
    private func changedItemUploadComplete(metadata: tableMetadata,
                                           fileName: String,
                                           serverUrl: String,
                                           ocId: String?,
                                           etag: String?,
                                           date: Date?,
                                           ownerId: String?,
                                           permissions: String?,
                                           error: NKError) async {
        let utility = fileProviderUtility()
        let itemOcId = metadata.ocId

        guard error == .success else {
            // No immediate new attempt, even if a newer save is pending: the same error (a lock, a full quota)
            // would likely repeat. The next save or `retryPendingUploads` sends it.
            await changedItemUploadFailed(ocId: itemOcId, error: error)
            return
        }

        utility.finishUpload(ocId: itemOcId)
        await saveUploadedMetadata(metadata,
                                   fileName: fileName,
                                   serverUrl: serverUrl,
                                   ocId: ocId ?? itemOcId,
                                   etag: etag,
                                   date: date,
                                   ownerId: ownerId,
                                   permissions: permissions)
        await signalEnumerator(ocId: itemOcId, type: .update)

        if utility.hasPendingUpload(ocId: itemOcId) {
            nkLog(debug: "File Provider: \(fileName) was saved again during the upload, uploading the newer version")
            await uploadChangedItem(ocId: itemOcId)
        }
    }

    // MARK: - Retry

    /// Sends the saves still waiting in the upload queue, for example after an upload failed while the user
    /// had already left the editing app. Runs at most every 5 minutes, so a file that keeps failing (a lock,
    /// a full quota) is not retried in a loop.
    func retryPendingUploads() async {
        let now = Date()
        let shouldRun = changedItemsLock.withLock {
            if let lastPendingUploadsRetry, now.timeIntervalSince(lastPendingUploadsRetry) < 5 * 60 {
                return false
            }
            lastPendingUploadsRetry = now
            return true
        }
        guard shouldRun, let account = session?.account else {
            return
        }

        for ocId in fileProviderUtility().pendingUploadOcIds() {
            // Files of another account, or new files whose first upload is still running, are left for later.
            // A save whose file is unknown here is kept too: deleting it could lose the user's edit.
            guard let metadata = await NCManageDatabase.shared.getMetadataFromOcIdAsync(ocId),
                  metadata.account == account,
                  !metadata.fileId.isEmpty else {
                continue
            }
            nkLog(debug: "File Provider: retrying the pending upload of \(metadata.fileName)")
            await uploadChangedItem(ocId: ocId)
        }
    }

    /// Writes the server's answer to a successful upload into the metadata and marks the local
    /// file as matching the server version.
    private func saveUploadedMetadata(_ metadata: tableMetadata,
                                      fileName: String,
                                      serverUrl: String,
                                      ocId: String,
                                      etag: String?,
                                      date: Date?,
                                      ownerId: String?,
                                      permissions: String?) async {
        metadata.fileName = fileName
        metadata.serverUrl = serverUrl
        metadata.uploadDate = (date as? NSDate) ?? NSDate()
        metadata.etag = etag ?? ""
        metadata.ocId = ocId

        if let fileId = fileProviderUtility().ocIdToFileId(ocId: ocId) {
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

        metadata.sceneIdentifier = nil
        metadata.session = ""
        metadata.sessionError = ""
        metadata.errorKind = ""
        metadata.sessionSelector = ""
        metadata.sessionDate = nil
        metadata.sessionTaskIdentifier = 0
        metadata.status = NCGlobal.shared.metadataStatusNormal

        await NCManageDatabase.shared.addMetadataAsync(metadata)
        await NCManageDatabase.shared.addLocalFilesAsync(metadatas: [metadata])
    }
}
