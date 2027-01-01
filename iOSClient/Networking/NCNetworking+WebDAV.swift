// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2024 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit
import NextcloudKit
import Photos
import LucidBanner

extension NCNetworking {
    // MARK: - Read file & folder

    /// Async wrapper for `readFolder(...)`, returns a tuple with account, metadataFolder, metadatas, and error.
    func readFolderAsync(serverUrl: String,
                         account: String,
                         options: NKRequestOptions = NKRequestOptions(),
                         taskHandler: @escaping (_ task: URLSessionTask) -> Void = { _ in }) async -> (account: String, metadataFolder: tableMetadata?, metadatas: [tableMetadata]?, error: NKError) {

        let showHiddenFiles = NCPreferences().getShowHiddenFiles(account: account)
        // Before asking: a file deleted while the answer travels must not be written again.
        let ticket = NCManageDatabase.listingTicket()

        let resultsReadFolder = await NextcloudKit.shared.readFileOrFolderAsync(serverUrlFileName: serverUrl, depth: "1", showHiddenFiles: showHiddenFiles, account: account, options: options) { task in
            taskHandler(task)
        }

        guard resultsReadFolder.error == .success, let files = resultsReadFolder.files else {
            return(account, nil, nil, resultsReadFolder.error)
        }
        let (metadataFolder, metadatas) = await NCManageDatabaseCreateMetadata().convertFilesToMetadatasAsync(files, serverUrlMetadataFolder: serverUrl)

        await NCManageDatabase.shared.createDirectory(metadata: metadataFolder)
        await NCManageDatabase.shared.updateMetadatasFilesAsync(metadatas, serverUrl: serverUrl, account: account, ticket: ticket)

        return (account, metadataFolder, metadatas, .success)
    }

    func readFile(serverUrlFileName: String,
                  account: String,
                  taskHandler: @escaping (_ task: URLSessionTask) -> Void = { _ in },
                  completion: @escaping (_ account: String, _ metadata: tableMetadata?, _ file: NKFile?, _ error: NKError) -> Void) {
        NextcloudKit.shared.readFileOrFolder(serverUrlFileName: serverUrlFileName, depth: "0", account: account) { task in
            taskHandler(task)
        } completion: { account, files, _, error in
            guard error == .success, files?.count == 1, let file = files?.first else {
                return completion(account, nil, nil, error)
            }
            Task {
                let metadata = await NCManageDatabaseCreateMetadata().convertFileToMetadataAsync(file)

                completion(account, metadata, file, error)
            }
        }
    }

    func readFileAsync(serverUrlFileName: String,
                       account: String,
                       taskHandler: @escaping (_ task: URLSessionTask) -> Void = { _ in }) async -> (account: String, metadata: tableMetadata?, error: NKError) {
        let results = await NextcloudKit.shared.readFileOrFolderAsync(serverUrlFileName: serverUrlFileName,
                                                                      depth: "0",
                                                                      account: account) { task in
            taskHandler(task)
        }
        guard results.error == .success, results.files?.count == 1, let file = results.files?.first else {
            return (account, nil, results.error)
        }
        let metadata = await NCManageDatabaseCreateMetadata().convertFileToMetadataAsync(file)

        return(account, metadata, results.error)
    }

    func fileExists(serverUrlFileName: String, account: String) async -> NKError {
        let requestBody = NKDataFileXML(nkCommonInstance: nkComm).getRequestBodyFileExists().data(using: .utf8)

        let results = await NextcloudKit.shared.readFileOrFolderAsync(serverUrlFileName: serverUrlFileName,
                                                                      depth: "0",
                                                                      requestBody: requestBody,
                                                                      account: account)
        return results.error
    }

    @discardableResult
    func updateMetadataPlaceholder(_ metadata: tableMetadata) async -> tableMetadata {
        if metadata.placeholder {
            let results = await NCNetworking.shared.readFileAsync(serverUrlFileName: metadata.serverUrlFileName, account: metadata.account)
            if results.error == .success, let metadata = results.metadata {
                await NCManageDatabase.shared.addMetadataAsync(metadata)
                return metadata
            }
        }
        return metadata
    }

    // MARK: - Create Filename

    /// Creates a unique file name on both local metadata and remote server side.
    /// It will try to append " 1", " 2", ... to the base name until the name is free.
    /// A safety `maxAttempts` is used to avoid infinite loops in case of persistent conflicts.
    func createFileName(fileNameBase: String, account: String, serverUrl: String) async -> String {
        let maxAttempts = 100  // safety guard
        var attempt = 0
        var resultFileName = fileNameBase

        // Helper to generate next candidate name
        func makeNextFileName(from current: String) -> String {
            let ns = current as NSString
            let name = ns.deletingPathExtension
            let ext  = ns.pathExtension

            // Look for pattern: "<name> <number>"
            if let lastSpaceRange = name.range(of: " ", options: .backwards) {
                let prefix = String(name[..<lastSpaceRange.lowerBound])
                let suffix = String(name[lastSpaceRange.upperBound...])

                if let num = Int(suffix) {
                    let newNum = num + 1
                    if ext.isEmpty {
                        return "\(prefix) \(newNum)"
                    } else {
                        return "\(prefix) \(newNum).\(ext)"
                    }
                }
            }

            // No trailing number → start with " 1"
            if ext.isEmpty {
                return "\(name) 1"
            } else {
                return "\(name) 1.\(ext)"
            }
        }

        while attempt < maxAttempts {
            attempt += 1

            // Check local metadata (avoid duplicates already queued/stored)
            if NCManageDatabase.shared.getMetadata( predicate: NSPredicate(format: "fileNameView == %@ AND serverUrl == %@ AND account == %@", resultFileName, serverUrl, account)) != nil {
                resultFileName = makeNextFileName(from: resultFileName)
                continue
            }
            // Check remote (DAV) if file/folder already exists on server
            let serverUrlFileName = utilityFileSystem.createServerUrl(serverUrl: serverUrl, fileName: resultFileName)
            let existsResult = await fileExists(serverUrlFileName: serverUrlFileName, account: account)

            if existsResult == .success {
                // Remote already has it → try next name
                resultFileName = makeNextFileName(from: resultFileName)
                continue
            } else if existsResult.errorCode == 404 {
                // 404 → free name
                return resultFileName
            } else {
                // Any other HTTP/DAV error (423, 401, 500, etc.) → better to stop here
                return resultFileName
            }
        }

        return resultFileName
    }

    // MARK: - Create folder

    func createFolder(fileName: String,
                      serverUrl: String,
                      overwrite: Bool,
                      session: NCSession.Session,
                      selector: String? = nil,
                      options: NKRequestOptions = NKRequestOptions()) async -> NKError {
        let capabilities = await NKCapabilities.shared.getCapabilities(for: session.account)
        var fileNameFolder = FileAutoRenamer.rename(fileName, isFolderPath: true, capabilities: capabilities)
        if !overwrite {
            fileNameFolder = utilityFileSystem.createFileName(fileNameFolder, serverUrl: serverUrl, account: session.account)
        }
        if fileNameFolder.isEmpty {
            return NKError(errorCode: global.errorIncorrectFileName, errorDescription: "", kind: .invalidName)
        }
        let serverUrlFileName = utilityFileSystem.createServerUrl(serverUrl: serverUrl, fileName: fileNameFolder)

        // Fast path: directory already exists → createDirectory DB + success
        let resultReadFile = await readFileAsync(serverUrlFileName: serverUrlFileName, account: session.account)
        if resultReadFile.error == .success,
            let metadata = resultReadFile.metadata {
            await NCManageDatabase.shared.createDirectory(metadata: metadata)
            return .success
        }

        // Try to create the directory
        let resultCreateFolder = await NextcloudKit.shared.createFolderAsync(serverUrlFileName: serverUrlFileName, account: session.account, options: options)

        // If creation reported success → read new files -> createDirectory DB + success
        if resultCreateFolder.error == .success {
            let resultReadFile = await readFileAsync(serverUrlFileName: serverUrlFileName, account: session.account)
            if resultReadFile.error == .success,
               let metadata = resultReadFile.metadata {
                await NCManageDatabase.shared.createDirectory(metadata: metadata)
            }
        } else {
        // set error
            await NCManageDatabase.shared.setMetadataSessionAsync(account: session.account,
                                                                  serverUrlFileName: serverUrlFileName,
                                                                  sessionError: resultCreateFolder.error.errorDescription,
                                                                  errorCode: resultCreateFolder.error.errorCode,
                                                                  errorKind: resultCreateFolder.error.kind?.rawValue ?? "")
        }

        return resultCreateFolder.error
    }

    func createFolderForAutoUpload(serverUrlFileName: String, account: String) async -> NKError {
        // Fast path: directory already exists → cleanup + success
        let existsResult = await fileExists(serverUrlFileName: serverUrlFileName, account: account)
        if existsResult == .success {
            // 207 Multi-Status → Directory already exists → cleanup related metadata
            await NCManageDatabase.shared.deleteMetadataAsync(predicate: NSPredicate(format: "account == %@ AND serverUrlFileName == %@", account, serverUrlFileName))
            return (.success)
        } else if existsResult.errorCode == 404 {
            // 404 Not Found → directory does not exist
            // Proceed
        } else {
            // Any other error (423 locked, 401 auth, 403 forbidden, 5xx, etc.)
            return(existsResult)
        }

        // Try to create the directory
        let results = await NextcloudKit.shared.createFolderAsync(serverUrlFileName: serverUrlFileName, account: account)

        // If creation reported success → cleanup
        if results.error == .success {
            await NCManageDatabase.shared.deleteMetadataAsync(predicate: NSPredicate(format: "account == %@ AND serverUrlFileName == %@", account, serverUrlFileName))
        } else {
        // set error
            await NCManageDatabase.shared.setMetadataSessionAsync(account: account,
                                                                  serverUrlFileName: serverUrlFileName,
                                                                  sessionError: results.error.errorDescription,
                                                                  errorCode: results.error.errorCode,
                                                                  errorKind: results.error.kind?.rawValue ?? "")
        }

        return results.error
    }

    func createFolder(metadata: tableMetadata) async -> NKError {
        var error: NKError = .success

        if metadata.sessionSelector == self.global.selectorUploadAutoUpload {
            error = await createFolderForAutoUpload(serverUrlFileName: metadata.serverUrlFileName, account: metadata.account)
        } else {
            error = await createFolder(fileName: metadata.fileName,
                                       serverUrl: metadata.serverUrl,
                                       overwrite: true,
                                       session: NCSession.shared.getSession(account: metadata.account),
                                       selector: metadata.sessionSelector)
        }

        if let sceneIdentifier = metadata.sceneIdentifier {
            await transferDispatcher.notifyDelegates(forScene: sceneIdentifier) { delegate in
                delegate.transferChange(networkingStatus: self.global.networkingStatusCreateFolder,
                                        account: metadata.account,
                                        fileName: metadata.fileName,
                                        serverUrl: metadata.serverUrl,
                                        selector: metadata.sessionSelector,
                                        ocId: metadata.ocId,
                                        destination: nil,
                                        error: error)
            } others: { delegate in
                delegate.transferReloadDataSource(serverUrl: metadata.serverUrl, requestData: false, status: nil)
            }
        } else {
            await transferDispatcher.notifyAllDelegates { delegate in
                delegate.transferChange(networkingStatus: self.global.networkingStatusCreateFolder,
                                        account: metadata.account,
                                        fileName: metadata.fileName,
                                        serverUrl: metadata.serverUrl,
                                        selector: metadata.sessionSelector,
                                        ocId: metadata.ocId,
                                        destination: nil,
                                        error: error)
            }
        }

        return error
    }

    // MARK: - Delete

    func deleteCache(_ metadatas: [tableMetadata],
                     progress: (@MainActor @Sendable (Double) -> Void)? = nil) async {
        guard !metadatas.isEmpty else { return }

        let database = NCManageDatabase.shared
        let selectionsByAccount = Dictionary(grouping: metadatas, by: \.account)
        let accountCount = selectionsByAccount.count
        for (index, selection) in selectionsByAccount.values.enumerated() {
            guard let first = selection.first else { continue }

            await database.cleanTablesOcIds(account: first.account, userId: first.userId, urlBase: first.urlBase)

            var filesByOcId: [String: tableMetadata] = [:]
            for metadata in selection {
                if metadata.directory {
                    let folder = metadata.serverUrlFileName
                    guard !folder.isEmpty else { continue }
                    let prefix = folder.hasSuffix("/") ? folder : folder + "/"
                    let predicate = NSPredicate(format: "account == %@ AND directory == false AND (serverUrl == %@ OR serverUrl BEGINSWITH %@)",
                                                metadata.account, folder, prefix)
                    for file in await database.getMetadatasAsync(predicate: predicate) ?? [] where !file.ocId.isEmpty {
                        filesByOcId[file.ocId] = file
                    }
                } else if !metadata.ocId.isEmpty {
                    filesByOcId[metadata.ocId] = metadata
                }
            }
            guard !filesByOcId.isEmpty else { continue }

            let videoOcIds = Set(filesByOcId.keys)
            var cachedFilesByOcId = filesByOcId
            for file in filesByOcId.values where file.isLivePhoto {
                if let companion = await database.getMetadataLivePhotoAsync(metadata: file), !companion.ocId.isEmpty {
                    cachedFilesByOcId[companion.ocId] = companion
                }
            }

            let localFileOcIds = Set(cachedFilesByOcId.keys)
            guard await database.deleteCacheRecordsAsync(localFileOcIds: localFileOcIds, videoOcIds: videoOcIds) else { continue }

            let fileNamesByOcId = cachedFilesByOcId.mapValues { metadata in
                Set([metadata.fileName, metadata.fileNameView].filter { !$0.isEmpty })
            }
            let accountProgress: (@MainActor @Sendable (Double) -> Void)?
            if let progress {
                accountProgress = { fraction in
                    progress((Double(index) + fraction) / Double(accountCount))
                }
            } else {
                accountProgress = nil
            }
            await utilityFileSystem.removeCachedFilesAsync(fileNamesByOcId: fileNamesByOcId,
                                                           userId: first.userId,
                                                           urlBase: first.urlBase,
                                                           progress: accountProgress)
        }

        let serverUrls = Set(metadatas.map(\.serverUrl))
        let serverUrl = serverUrls.count == 1 && !metadatas.contains(where: \.directory) ? serverUrls.first : nil
        await transferDispatcher.notifyAllDelegates { delegate in
            delegate.transferReloadDataSource(serverUrl: serverUrl, requestData: false, status: nil)
        }
    }

    func setStatusWaitDelete(metadatas: [tableMetadata]) async -> NKError {
        var ocIds = Set<String>()
        var serverUrls = Set<String>()

        for metadata in metadatas {
            if metadata.status == global.metadataStatusWaitCreateFolder {
                await NCManageDatabase.shared.deleteMetadataAsync(id: metadata.ocId)
                let metadatas = await NCManageDatabase.shared.getMetadatasAsync(predicate: NSPredicate(format: "account == %@ AND serverUrl BEGINSWITH %@", metadata.account, metadata.serverUrlFileName))
                for metadata in metadatas {
                    await NCManageDatabase.shared.deleteMetadataAsync(id: metadata.ocId)
                    utilityFileSystem.removeFile(atPath: utilityFileSystem.getDirectoryProviderStorageOcId(metadata.ocId, userId: metadata.userId, urlBase: metadata.urlBase))
                }
                return .success
            }

            let permission = NCMetadataPermissions.permissionsContainsString(metadata.permissions, permissions: NCMetadataPermissions.permissionCanDeleteOrUnshare)
            if !metadata.permissions.isEmpty && permission == false {
                return NKError(errorCode: global.errorNotPermission, errorDescription: "_no_permission_delete_file_")
            }

            if metadata.status != global.metadataStatusNormal {
                return NKError(errorCode: global.errorNotPermission, errorDescription: "_error_file_busy_")
            }

            ocIds.insert(metadata.ocId)
            serverUrls.insert(metadata.serverUrl)
        }

        guard !ocIds.isEmpty else { return .success }
        guard let queued = await NCManageDatabase.shared.setMetadataStatusWaitDeleteAsync(ocIds: ocIds) else {
            return NKError(errorCode: global.errorUnexpectedResponseFromDB, errorDescription: "_error_")
        }
        guard queued else {
            return NKError(errorCode: global.errorNotPermission, errorDescription: "_error_file_busy_")
        }

        let affectedServerUrls = serverUrls
        let status = global.metadataStatusWaitDelete
        await transferDispatcher.notifyAllDelegates { delegate in
            for serverUrl in affectedServerUrls {
                delegate.transferReloadDataSource(serverUrl: serverUrl, requestData: false, status: status)
            }
        }
        return .success
    }

    func deleteFileOrFolder(metadata: tableMetadata) async -> NKError {
        var results = await NextcloudKit.shared.deleteFileOrFolderAsync(serverUrlFileName: metadata.serverUrlFileName, account: metadata.account)

        if results.error == .success || results.error.errorCode == NCGlobal.shared.errorResourceNotFound || (results.error.errorCode == NCGlobal.shared.errorForbidden && metadata.isLivePhotoVideo) {
            do {
                try FileManager.default.removeItem(atPath: self.utilityFileSystem.getDirectoryProviderStorageOcId(metadata.ocId, userId: metadata.userId, urlBase: metadata.urlBase))
            } catch { }

            await NCManageDatabase.shared.deleteVideoAsync(metadata.ocId)
            if !metadata.livePhotoFile.isEmpty {
                await NCManageDatabase.shared.deleteMetadataAsync(id: metadata.livePhotoFile)
            }
            await NCManageDatabase.shared.deleteMetadataAsync(id: metadata.ocId)
            await NCManageDatabase.shared.deleteLocalFileAsync(id: metadata.ocId)

            if metadata.directory {
                let serverUrl = utilityFileSystem.createServerUrl(serverUrl: metadata.serverUrl, fileName: metadata.fileName)
                await NCManageDatabase.shared.deleteDirectoryAndSubDirectoryAsync(serverUrl: serverUrl,
                                                                                  account: metadata.account)
            }

            results.error = .success
        } else {
            await NCManageDatabase.shared.setMetadataSessionAsync(ocId: metadata.ocId,
                                                                  status: global.metadataStatusNormal)
        }

        await transferDispatcher.notifyAllDelegates { delegate in
            delegate.transferChange(networkingStatus: NCGlobal.shared.networkingStatusDelete,
                                    account: metadata.account,
                                    fileName: metadata.fileName,
                                    serverUrl: metadata.serverUrl,
                                    selector: metadata.sessionSelector,
                                    ocId: metadata.ocId,
                                    destination: nil,
                                    error: results.error)
        }

        return results.error
    }

    // MARK: - Rename

    func setStatusWaitRename(_ metadata: tableMetadata, fileNameNew: String, windowScene: UIWindowScene?) async -> NKError {
        let permission = NCMetadataPermissions.permissionsContainsString(metadata.permissions, permissions: NCMetadataPermissions.permissionCanRename)
        if !metadata.permissions.isEmpty && permission == false {
            return NKError(errorCode: global.errorNotPermission, errorDescription: "_no_permission_modify_file_")
        }

        if metadata.status != global.metadataStatusNormal && metadata.status != global.metadataStatusWaitRename {
            return NKError(errorCode: global.errorNotPermission, errorDescription: "_error_file_busy_")
        }

        if metadata.isDirectoryE2EE {
            if isOffline {
                return NKError(errorCode: global.errorOfflineNotAllowed, errorDescription: "_offline_not_allowed_")
            }

            let error = await NCNetworkingE2EERename().rename(metadata: metadata, fileNameNew: fileNameNew, windowScene: windowScene)
            if error != .success {
                return error
            }
        } else {
            let ocId = metadata.ocId
            let serverUrl = metadata.serverUrl
            await self.transferDispatcher.notifyAllDelegatesAsync { delegate in
                await NCManageDatabase.shared.renameMetadata(fileNameNew: fileNameNew, ocId: ocId, status: self.global.metadataStatusWaitRename)
                delegate.transferReloadDataSource(serverUrl: serverUrl, requestData: false, status: self.global.metadataStatusWaitRename)
            }
        }

        return .success
    }

    func renameFileOrFolder(metadata: tableMetadata) async -> NKError {
        let serverUrlFileNameSource = metadata.serverUrlFileName
        let serverUrlFileNameDestination = utilityFileSystem.createServerUrl(serverUrl: metadata.serverUrl, fileName: metadata.fileName)

        let results = await NextcloudKit.shared.moveFileOrFolderAsync(serverUrlFileNameSource: serverUrlFileNameSource, serverUrlFileNameDestination: serverUrlFileNameDestination, overwrite: false, account: metadata.account)

        if results.error == .success {
            await NCManageDatabase.shared.setMetadataServerUrlFileNameStatusNormalAsync(ocId: metadata.ocId)
        } else {
            await NCManageDatabase.shared.restoreMetadataFileNameAsync(ocId: metadata.ocId)
        }

        await transferDispatcher.notifyAllDelegates { delegate in
            delegate.transferChange(networkingStatus: NCGlobal.shared.networkingStatusRename,
                                    account: metadata.account,
                                    fileName: metadata.fileName,
                                    serverUrl: metadata.serverUrl,
                                    selector: metadata.sessionSelector,
                                    ocId: metadata.ocId,
                                    destination: nil,
                                    error: results.error)
        }

        return results.error
    }

    // MARK: - Move

    func setStatusWaitMove(_ metadata: tableMetadata, destination: String, overwrite: Bool) async -> NKError {
        let permission = NCMetadataPermissions.permissionsContainsString(metadata.permissions, permissions: NCMetadataPermissions.permissionCanRename)

        if !metadata.permissions.isEmpty && !permission {
            return NKError(errorCode: global.errorNotPermission, errorDescription: "_no_permission_modify_file_")
        }

        if metadata.status != global.metadataStatusNormal && metadata.status != global.metadataStatusWaitMove {
            return NKError(errorCode: global.errorNotPermission, errorDescription: "_error_file_busy_")
        }

        let ocId = metadata.ocId
        let serverUrl = metadata.serverUrl
        await self.transferDispatcher.notifyAllDelegatesAsync { delegate in
            await NCManageDatabase.shared.setMetadataCopyMoveAsync(ocId: ocId, destination: destination, overwrite: overwrite.description, status: self.global.metadataStatusWaitMove)
            delegate.transferReloadDataSource(serverUrl: serverUrl, requestData: false, status: self.global.metadataStatusWaitMove)
        }

        return .success
    }

    func moveFileOrFolder(metadata: tableMetadata) async -> NKError {
        let destination = metadata.destination
        let serverUrlFileNameDestination = utilityFileSystem.createServerUrl(serverUrl: destination, fileName: metadata.fileName)
        let overwrite = (metadata.storeFlag as? NSString)?.boolValue ?? false

        let results = await NextcloudKit.shared.moveFileOrFolderAsync(serverUrlFileNameSource: metadata.serverUrlFileName, serverUrlFileNameDestination: serverUrlFileNameDestination, overwrite: overwrite, account: metadata.account)

        await NCManageDatabase.shared.setMetadataSessionAsync(ocId: metadata.ocId,
                                                              status: global.metadataStatusNormal)

        if results.error == .success {
            let resultRead = await NCNetworking.shared.readFileAsync(serverUrlFileName: serverUrlFileNameDestination, account: metadata.account)
            if resultRead.error == .success, let metadata = resultRead.metadata {
                // Remove directory
                if metadata.directory {
                    let serverUrl = utilityFileSystem.createServerUrl(serverUrl: metadata.serverUrl, fileName: metadata.fileName)
                    await NCManageDatabase.shared.deleteDirectoryAndSubDirectoryAsync(serverUrl: serverUrl,
                                                                                      account: resultRead.account)
                }
                await NCManageDatabase.shared.addMetadataAsync(metadata)
            }
        }

        await transferDispatcher.notifyAllDelegates { delegate in
            delegate.transferChange(networkingStatus: self.global.networkingStatusCopyMove,
                                    account: metadata.account,
                                    fileName: metadata.fileName,
                                    serverUrl: metadata.serverUrl,
                                    selector: metadata.sessionSelector,
                                    ocId: metadata.ocId,
                                    destination: destination,
                                    error: results.error)
        }

        return results.error
    }

    // MARK: - Copy

    func setStatusWaitCopy(_ metadata: tableMetadata, destination: String, overwrite: Bool) async -> NKError {
        let permission = NCMetadataPermissions.permissionsContainsString(metadata.permissions, permissions: NCMetadataPermissions.permissionCanRename)

        if !metadata.permissions.isEmpty && !permission {
            return NKError(errorCode: global.errorNotPermission, errorDescription: "_no_permission_modify_file_")
        }

        if metadata.status != global.metadataStatusNormal && metadata.status != global.metadataStatusWaitCopy {
            return NKError(errorCode: global.errorNotPermission, errorDescription: "_error_file_busy_")
        }

        let ocId = metadata.ocId
        let serverUrl = metadata.serverUrl
        await self.transferDispatcher.notifyAllDelegatesAsync { delegate in
            await NCManageDatabase.shared.setMetadataCopyMoveAsync(ocId: ocId, destination: destination, overwrite: overwrite.description, status: self.global.metadataStatusWaitCopy)
            delegate.transferReloadDataSource(serverUrl: serverUrl, requestData: false, status: self.global.metadataStatusWaitCopy)
        }

        return .success
    }

    func copyFileOrFolder(metadata: tableMetadata) async -> NKError {
        let destination = metadata.destination
        var serverUrlFileNameDestination = utilityFileSystem.createServerUrl(serverUrl: destination, fileName: metadata.fileName)
        let overwrite = (metadata.storeFlag as? NSString)?.boolValue ?? false

        // Within same folder
        if metadata.serverUrl == destination {
            let fileNameCopy = await NCNetworking.shared.createFileName(fileNameBase: metadata.fileName, account: metadata.account, serverUrl: metadata.serverUrl)
            serverUrlFileNameDestination = utilityFileSystem.createServerUrl(serverUrl: destination, fileName: fileNameCopy)
        }

        let results = await NextcloudKit.shared.copyFileOrFolderAsync(serverUrlFileNameSource: metadata.serverUrlFileName, serverUrlFileNameDestination: serverUrlFileNameDestination, overwrite: overwrite, account: metadata.account)

        await NCManageDatabase.shared.setMetadataSessionAsync(ocId: metadata.ocId,
                                                              status: global.metadataStatusNormal)

        if results.error == .success {
            let resultsRead = await NCNetworking.shared.readFileAsync(serverUrlFileName: serverUrlFileNameDestination, account: metadata.account)
            if resultsRead.error == .success, let metadata = resultsRead.metadata {
                await NCManageDatabase.shared.addMetadataAsync(metadata)
            }
        }

        await transferDispatcher.notifyAllDelegates { delegate in
            delegate.transferChange(networkingStatus: self.global.networkingStatusCopyMove,
                                    account: metadata.account,
                                    fileName: metadata.fileName,
                                    serverUrl: metadata.serverUrl,
                                    selector: metadata.sessionSelector,
                                    ocId: metadata.ocId,
                                    destination: destination,
                                    error: results.error)
        }

        return results.error
    }

    // MARK: - Favorite

    @discardableResult
    func setStatusWaitFavorite(_ metadata: tableMetadata) async -> NKError {
        if metadata.status != global.metadataStatusNormal,
           metadata.status != global.metadataStatusWaitFavorite {
            return NKError(errorCode: global.errorNotPermission, errorDescription: "_no_permission_favorite_file_")
        }

        let ocId = metadata.ocId
        let serverUrl = metadata.serverUrl
        let favorite = metadata.favorite
        await self.transferDispatcher.notifyAllDelegatesAsync { delegate in
            await NCManageDatabase.shared.setMetadataFavoriteAsync(ocId: ocId, favorite: !favorite, saveOldFavorite: favorite.description, status: self.global.metadataStatusWaitFavorite)
            delegate.transferReloadDataSource(serverUrl: serverUrl, requestData: false, status: self.global.metadataStatusWaitFavorite)
        }

        return .success
    }

    func setFavorite(metadata: tableMetadata) async -> NKError {
        let session = NCSession.Session(account: metadata.account, urlBase: metadata.urlBase, user: metadata.user, userId: metadata.userId)
        let fileName = utilityFileSystem.getRelativeFilePath(metadata.fileName, serverUrl: metadata.serverUrl, session: session)

        let results = await NextcloudKit.shared.setFavoriteAsync(fileName: fileName, favorite: metadata.favorite, account: metadata.account)

        if results.error == .success {
            await NCManageDatabase.shared.setMetadataFavoriteAsync(ocId: metadata.ocId,
                                                                   favorite: nil,
                                                                   saveOldFavorite: nil,
                                                                   status: global.metadataStatusNormal)
        } else {
            let favorite = (metadata.storeFlag as? NSString)?.boolValue ?? false
            await NCManageDatabase.shared.setMetadataFavoriteAsync(ocId: metadata.ocId,
                                                                   favorite: favorite,
                                                                   saveOldFavorite: nil,
                                                                   status: global.metadataStatusNormal)
        }

        await transferDispatcher.notifyAllDelegates { delegate in
            delegate.transferChange(networkingStatus: self.global.networkingStatusFavorite,
                                    account: metadata.account,
                                    fileName: metadata.fileName,
                                    serverUrl: metadata.serverUrl,
                                    selector: metadata.sessionSelector,
                                    ocId: metadata.ocId,
                                    destination: nil,
                                    error: results.error)
        }

        return results.error
    }

    // MARK: - Lock Files

    func lockUnlockFile(_ metadata: tableMetadata, shouldLock: Bool) async -> NKError {
        do {
            _ = try await NextcloudKit.shared.lockUnlockFile(serverUrlFileName: metadata.serverUrlFileName, shouldLock: shouldLock, account: metadata.account)

            let results = await readFileAsync(serverUrlFileName: metadata.serverUrlFileName, account: metadata.account)

            guard results.error == .success,
                    let metadata = results.metadata else {
                return results.error
            }
            NCManageDatabase.shared.addMetadata(metadata)

            await self.transferDispatcher.notifyAllDelegates { delegate in
                delegate.transferReloadDataSource(serverUrl: metadata.serverUrl, requestData: false, status: nil)
            }
        } catch let nkError as NKError {
            return nkError
        } catch {
            print(error)
        }

        return .success
    }

    // MARK: - Direct Download

    func getVideoUrl(metadata: tableMetadata,
                     completition: @escaping (_ url: URL?, _ autoplay: Bool, _ error: NKError) -> Void) {
        if !metadata.url.isEmpty {
            if metadata.url.hasPrefix("/") {
                completition(URL(fileURLWithPath: metadata.url), true, .success)
            } else {
                completition(URL(string: metadata.url), true, .success)
            }
        } else if utilityFileSystem.fileProviderStorageExists(metadata) {
            completition(URL(fileURLWithPath: utilityFileSystem.getDirectoryProviderStorageOcId(metadata.ocId, fileName: metadata.fileNameView, userId: metadata.userId, urlBase: metadata.urlBase)), false, .success)
        } else {
            NextcloudKit.shared.getDirectDownload(fileId: metadata.fileId, account: metadata.account) { _ in
            } completion: { _, url, _, error in
                if error == .success && url != nil {
                    if let url = URL(string: url!) {
                        completition(url, false, error)
                    } else {
                        completition(nil, false, error)
                    }
                } else {
                    completition(nil, false, error)
                }
            }
        }
    }
}
