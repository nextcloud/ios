// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2018 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit
import UniformTypeIdentifiers
import FileProvider
import NextcloudKit
import Alamofire
import RealmSwift

final class FileProviderExtension: NSFileProviderExtension {
    // A different extension instance can enumerate another account between any two callbacks.
    var providerSession: NCSession.Session? {
        let identifier = domain?.identifier.rawValue
        return NCManageDatabase.shared.core.performRealmRead { realm in
            NCFileProviderCache.resolveSession(for: identifier, in: realm)
        }
    }

    override func enumerator(for containerItemIdentifier: NSFileProviderItemIdentifier) throws -> NSFileProviderEnumerator {
        // Skip authentication checks for the working set container
        if containerItemIdentifier != .workingSet {
            let versionApp = fileProviderUtility().getVersionMaintenance()

            // Verify / Open REALM
            guard let url = NCManageDatabase.shared.databaseURL,
                  let version = try? schemaVersionAtURL(url),
                  version == databaseSchemaVersion else {
                throw NSError(domain: NSFileProviderErrorDomain, code: NSFileProviderError.notAuthenticated.rawValue, userInfo: ["code": NSNumber(value: NCGlobal.shared.errorVersionMismatch)])
            }
            NCManageDatabase.shared.openRealm()

            // Verify version
            if let groupDefaults = UserDefaults(suiteName: NCBrandOptions.shared.capabilitiesGroup) {
                let lastVersion = groupDefaults.string(forKey: NCGlobal.shared.udLastVersion)
                if lastVersion != versionApp {
                    throw NSError(domain: NSFileProviderErrorDomain, code: NSFileProviderError.notAuthenticated.rawValue, userInfo: ["code": NSNumber(value: NCGlobal.shared.errorVersionMismatch)])
                }
            }

            // Check if passcode protection is enabled and required
            if NCPreferences().passcode != nil, NCPreferences().requestPasscodeAtStart {
                throw NSError(domain: NSFileProviderErrorDomain, code: NSFileProviderError.notAuthenticated.rawValue, userInfo: ["code": NSNumber(value: NCGlobal.shared.errorUnauthorizedFilesPasscode)])
            }

            // Check if Files app access is disabled by branding options
            if NCPreferences().disableFilesApp || NCBrandOptions.shared.disable_openin_file {
                throw NSError(domain: NSFileProviderErrorDomain, code: NSFileProviderError.notAuthenticated.rawValue, userInfo: ["code": NSNumber(value: NCGlobal.shared.errorDisableFilesApp)])
            }
        }

        guard let session = providerSession else { throw NSFileProviderError(.notAuthenticated) }
        if containerItemIdentifier != .workingSet {
            FileProviderData.shared.setupAccount(domain: domain, session: session)
            // The extension runs only while an app uses it. Retry saves for this account.
            Task {
                await FileProviderData.shared.retryPendingUploads(account: session.account)
            }
        }

        // Return the enumerator for the requested container
        return FileProviderEnumerator(enumeratedItemIdentifier: containerItemIdentifier, domain: domain, session: session)
    }

    // MARK: - Item

    override func item(for identifier: NSFileProviderItemIdentifier) throws -> NSFileProviderItem {
        guard let session = providerSession else { throw NSFileProviderError(.notAuthenticated) }
        return try item(for: identifier, session: session)
    }

    private func item(for identifier: NSFileProviderItemIdentifier, session: NCSession.Session) throws -> NSFileProviderItem {
        if identifier == .rootContainer {
            let metadata = NCManageDatabaseCreateMetadata().createMetadataDirectory(
                fileName: NextcloudKit.shared.nkCommonInstance.rootFileName,
                ocId: NSFileProviderItemIdentifier.rootContainer.rawValue,
                serverUrl: NCUtilityFileSystem().getHomeServer(session: session),
                session: session)

            return FileProviderItem(metadata: metadata, parentItemIdentifier: NSFileProviderItemIdentifier(NSFileProviderItemIdentifier.rootContainer.rawValue))
        }
        let cache = NCFileProviderCache(session: session, showHidden: NCPreferences().getShowHiddenFiles(account: session.account))
        let item: FileProviderItem? = NCManageDatabase.shared.core.performRealmRead { realm in
            guard let metadata = cache.metadata(for: identifier.rawValue, in: realm) else { return nil }
            if metadata.serverUrl == cache.home {
                return FileProviderItem(metadata: metadata, parentItemIdentifier: .rootContainer)
            }
            guard let parent = cache.parent(of: metadata, in: realm) else { return nil }
            return FileProviderItem(metadata: metadata, parentItemIdentifier: NSFileProviderItemIdentifier(parent))
        }
        guard let item else { throw NSFileProviderError(.noSuchItem) }
        return item
    }

    override func urlForItem(withPersistentIdentifier identifier: NSFileProviderItemIdentifier) -> URL? {
        guard let session = providerSession,
              let item = try? item(for: identifier, session: session),
              let rootURL = fileProviderUtility().getDocumentStorageURL(for: domain, userId: session.userId, urlBase: session.urlBase) else {
            return nil
        }

        var url = rootURL.appendingPathComponent(identifier.rawValue, isDirectory: true)

        // (fix copy/paste directory -> isDirectory = false)
        url = url.appendingPathComponent(item.filename, isDirectory: false)
        return url
    }

    override func persistentIdentifierForItem(at url: URL) -> NSFileProviderItemIdentifier? {
        let pathComponents = url.pathComponents
        // exploit the fact that the path structure has been defined as
        // <base storage directory>/<item identifier>/<item file name> above
        assert(pathComponents.count > 2)

        let itemIdentifier = NSFileProviderItemIdentifier(pathComponents[pathComponents.count - 2])
        return itemIdentifier
    }

    override func providePlaceholder(at url: URL, completionHandler: @escaping (Error?) -> Void) {
        guard let identifier = persistentIdentifierForItem(at: url) else {
            return completionHandler(NSFileProviderError(.noSuchItem))
        }

        do {
            let fileProviderItem = try item(for: identifier)
            let placeholderURL = NSFileProviderManager.placeholderURL(for: url)
            try NSFileProviderManager.writePlaceholder(at: placeholderURL, withMetadata: fileProviderItem)

            completionHandler(nil)
        } catch {
            completionHandler(error)
        }
    }

    override func startProvidingItem(at url: URL, completionHandler: @escaping ((_ error: Error?) -> Void)) {
        let pathComponents = url.pathComponents
        let itemIdentifier = NSFileProviderItemIdentifier(pathComponents[pathComponents.count - 2])

        if itemIdentifier.rawValue.hasPrefix(NCFileProviderCache.pathPrefix) {
            do {
                _ = try item(for: itemIdentifier)
                completionHandler(nil)
            } catch {
                completionHandler(error)
            }
            return
        }

        Task {
            let fileProviderData = FileProviderData.shared
            let utilityFileSystem = NCUtilityFileSystem()
            guard let session = self.providerSession,
                  let metadata = await NCManageDatabase.shared.getMetadataFromOcIdAndocIdTransferAsync(itemIdentifier.rawValue),
                  metadata.account == session.account else {
                completionHandler(NSFileProviderError(.noSuchItem))
                return
            }

            if metadata.directory {
                completionHandler(nil)
                return
            }

            if metadata.session == NCNetworking.shared.sessionDownloadBackgroundExt {
                let taskIdentifier = metadata.sessionTaskIdentifier
                if await fileProviderData.isExtensionDownloadTaskRunning(account: metadata.account, taskIdentifier: taskIdentifier) {
                    // The file is already downloading: answer when that download finishes.
                    fileProviderData.addDownloadCompletionHandler(completionHandler, taskIdentifier: taskIdentifier)

                    // The download may have finished between the check and now; then nobody would call the handler.
                    let current = await NCManageDatabase.shared.getMetadataFromOcIdAsync(metadata.ocId)
                    if current?.session != NCNetworking.shared.sessionDownloadBackgroundExt || current?.sessionTaskIdentifier != taskIdentifier {
                        await fileProviderData.callDownloadCompletionHandlers(taskIdentifier: taskIdentifier, error: nil)
                    }
                    return
                }

                // The metadata says "downloading" but the task is gone, for example because the download finished
                // while the extension was not running. Without this the file would never be downloaded again.
                nkLog(debug: "File Provider: download task \(taskIdentifier) of \(metadata.fileName) no longer exists, downloading again")
                await NCManageDatabase.shared.setMetadataSessionAsync(
                    ocId: metadata.ocId,
                    session: "",
                    sessionTaskIdentifier: 0,
                    sessionError: "",
                    status: NCGlobal.shared.metadataStatusNormal)
            } else if !metadata.session.isEmpty {
                // Another transfer, such as an upload of the user's edit: the local file is the newest content.
                completionHandler(nil)
                return
            }

            let serverUrlFileName = utilityFileSystem.createServerUrl(serverUrl: metadata.serverUrl, fileName: metadata.fileName)
            let fileNameLocalPath = utilityFileSystem.getDirectoryProviderStorageOcId(metadata.ocId, fileName: metadata.fileName, userId: metadata.userId, urlBase: metadata.urlBase)
            let ocId = metadata.ocId

            // Exists
            if let tableLocalFile = await NCManageDatabase.shared.getTableLocalFileAsync(predicate: NSPredicate(format: "ocId == %@", metadata.ocId)),
               utilityFileSystem.fileProviderStorageExists(metadata),
               tableLocalFile.etag == metadata.etag {
                completionHandler(nil)
                return
            }

            await fileProviderData.signalEnumerator(ocId: ocId, type: .update)

            let backgroundSession = NKBackground(nkCommonInstance: NextcloudKit.shared.nkCommonInstance)
            let (task, error) = backgroundSession.download(serverUrlFileName: serverUrlFileName,
                                                           fileNameLocalPath: fileNameLocalPath,
                                                           account: metadata.account,
                                                           automaticResume: false,
                                                           sessionIdentifier: NCNetworking.shared.sessionDownloadBackgroundExt)

            guard let task, error == .success else {
                nkLog(error: "File Provider: cannot start the download of \(metadata.fileName): \(error.errorDescription)")
                completionHandler(NSFileProviderError(.serverUnreachable))
                return
            }

            // Record the extension's own session, so the main app does not treat this as one of its downloads
            // and `stopProvidingItem` knows where to find the task.
            await NCManageDatabase.shared.setMetadataSessionAsync(
                ocId: ocId,
                session: NCNetworking.shared.sessionDownloadBackgroundExt,
                sessionTaskIdentifier: task.taskIdentifier,
                sessionError: "",
                selector: "",
                status: NCGlobal.shared.metadataStatusDownloading)

            await fileProviderData.register(task: task, itemIdentifier: itemIdentifier, account: metadata.account)
            await fileProviderData.signalEnumerator(ocId: ocId, type: .update)

            fileProviderData.addDownloadCompletionHandler(completionHandler, taskIdentifier: task.taskIdentifier)

            task.resume()
        }
    }

    override func itemChanged(at url: URL) {
        let pathComponents = url.pathComponents
        assert(pathComponents.count > 2)
        let itemIdentifier = NSFileProviderItemIdentifier(pathComponents[pathComponents.count - 2])

        // Keep a copy of this save before returning. The system does not wait for the Task below, and may
        // suspend the extension as soon as this method returns (for example when the user leaves Word).
        // The copy stays queued until it reaches the server.
        fileProviderUtility().savePendingUpload(ocId: itemIdentifier.rawValue, localPath: url.path)

        Task {
            guard let metadata = await NCManageDatabase.shared.getMetadataFromOcIdAndocIdTransferAsync(itemIdentifier.rawValue) else {
                return
            }
            // The file got its server ocId after this URL was handed out.
            fileProviderUtility().moveUploadQueue(from: itemIdentifier.rawValue, to: metadata.ocId)
            await FileProviderData.shared.uploadChangedItem(ocId: metadata.ocId)
        }
    }

    override func stopProvidingItem(at url: URL) {
        let pathComponents = url.pathComponents
        assert(pathComponents.count > 2)
        let itemIdentifier = NSFileProviderItemIdentifier(pathComponents[pathComponents.count - 2])

        Task {
            guard let metadata = await NCManageDatabase.shared.getMetadataFromOcIdAndocIdTransferAsync(itemIdentifier.rawValue),
                  metadata.session == NCNetworking.shared.sessionDownloadBackgroundExt else {
                return
            }

            // Cancelling ends in `downloadComplete`, which resets the metadata and answers any waiting handler.
            await FileProviderData.shared.extensionDownloadTask(account: metadata.account, taskIdentifier: metadata.sessionTaskIdentifier)?.cancel()
        }
    }

    override func importDocument(at fileURL: URL, toParentItemIdentifier parentItemIdentifier: NSFileProviderItemIdentifier, completionHandler: @escaping (NSFileProviderItem?, Error?) -> Void) {
        Task {
            autoreleasepool {
                Task {
                    let utilityFileSystem = NCUtilityFileSystem()
                    guard let session = self.providerSession,
                        let tableDirectory = await fileProviderUtility().getTableDirectoryFromParentItemIdentifierAsync(
                        parentItemIdentifier,
                        account: session.account,
                        homeServerUrl: utilityFileSystem.getHomeServer(session: session)
                    ) else {
                        completionHandler(nil, NSFileProviderError(.noSuchItem))
                        return
                    }

                    var size: Int64 = 0
                    var errorCoordinator: NSError?
                    _ = fileURL.startAccessingSecurityScopedResource()

                    do {
                        let attributes = try fileProviderUtility().fileManager.attributesOfItem(atPath: fileURL.path)
                        size = attributes[.size] as? Int64 ?? 0
                        if attributes[.type] as? FileAttributeType == .typeDirectory {
                            completionHandler(nil, NSFileProviderError(.noSuchItem))
                            return
                        }
                    } catch {
                        completionHandler(nil, NSFileProviderError(.noSuchItem))
                        return
                    }

                    let fileName = fileProviderUtility().createFileName(fileURL.lastPathComponent,
                                                                        serverUrl: tableDirectory.serverUrl,
                                                                        account: session.account)
                    let ocIdTransfer = UUID().uuidString.lowercased()

                    NSFileCoordinator().coordinate(
                        readingItemAt: fileURL,
                        options: .withoutChanges,
                        error: &errorCoordinator) { url in
                            NCUtilityFileSystem().copyFile(
                                atPath: url.path,
                                toPath: utilityFileSystem.getDirectoryProviderStorageOcId(
                                    ocIdTransfer,
                                    fileName: fileName,
                                    userId: session.userId,
                                    urlBase: session.urlBase))
                    }

                    fileURL.stopAccessingSecurityScopedResource()

                    let metadata = await NCManageDatabaseCreateMetadata().createMetadataAsync(
                        fileName: fileName,
                        ocId: ocIdTransfer,
                        serverUrl: tableDirectory.serverUrl,
                        session: session,
                        sceneIdentifier: nil)

                    metadata.session = NCNetworking.shared.sessionUploadBackgroundExt
                    metadata.size = size
                    metadata.status = NCGlobal.shared.metadataStatusUploading

                    await NCManageDatabase.shared.addMetadataAsync(metadata)
                    let serverUrlFileName = utilityFileSystem.createServerUrl(serverUrl: tableDirectory.serverUrl, fileName: fileName)
                    let fileNameLocalPath = utilityFileSystem.getDirectoryProviderStorageOcId(ocIdTransfer,
                                                                                              fileName: fileName,
                                                                                              userId: session.userId,
                                                                                              urlBase: session.urlBase)
                    let nkBackground = NKBackground(nkCommonInstance: NextcloudKit.shared.nkCommonInstance)

                    let (task, error) = await nkBackground.uploadAsync(serverUrlFileName: serverUrlFileName,
                                                                      fileNameLocalPath: fileNameLocalPath,
                                                                      dateCreationFile: nil,
                                                                      dateModificationFile: nil,
                                                                      overwrite: true,
                                                                      account: metadata.account,
                                                                       automaticResume: false,
                                                                      sessionIdentifier: metadata.session)

                    if let task, error == .success {
                        await NCManageDatabase.shared.setMetadataSessionAsync(
                            ocId: metadata.ocId,
                            sessionTaskIdentifier: task.taskIdentifier,
                            status: NCGlobal.shared.metadataStatusUploading)

                        do {
                            if let domain = self.domain,
                               let manager = NSFileProviderManager(for: domain) {
                                try await manager.register(task, forItemWithIdentifier: NSFileProviderItemIdentifier(ocIdTransfer))
                            } else {
                                try await NSFileProviderManager.default.register(task, forItemWithIdentifier: NSFileProviderItemIdentifier(ocIdTransfer))
                            }
                        } catch {
                            print(error)
                        }

                        await FileProviderData.shared.signalEnumerator(ocId: metadata.ocId, type: .update)

                        task.resume()

                        let item = FileProviderItem(metadata: metadata, parentItemIdentifier: parentItemIdentifier)
                        completionHandler(item, nil)
                    } else {
                        completionHandler(nil, NSFileProviderError(.noSuchItem))
                    }
                }
            }
        }
    }
}
