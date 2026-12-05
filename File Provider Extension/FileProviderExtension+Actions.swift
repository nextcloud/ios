// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2018 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit
import FileProvider
import NextcloudKit

extension FileProviderExtension {
    override func createDirectory(withName directoryName: String, inParentItemIdentifier parentItemIdentifier: NSFileProviderItemIdentifier, completionHandler: @escaping (NSFileProviderItem?, Error?) -> Void) {
        Task {
            let utilityFileSystem = NCUtilityFileSystem()
            guard let session = FileProviderData.shared.session,
                  let tableDirectory = await fileProviderUtility().getTableDirectoryFromParentItemIdentifierAsync(parentItemIdentifier, account: session.account, homeServerUrl: utilityFileSystem.getHomeServer(session: session)) else {
                return completionHandler(nil, NSFileProviderError(.noSuchItem))
            }
            let account = session.account
            let fileNameFolder = fileProviderUtility().createFileName(directoryName, serverUrl: tableDirectory.serverUrl, account: account)
            let serverUrlFileName = utilityFileSystem.createServerUrl(serverUrl: tableDirectory.serverUrl, fileName: fileNameFolder)
            let showHiddenFiles = NCPreferences().getShowHiddenFiles(account: account)

            let resultsCreateFolder = await NextcloudKit.shared.createFolderAsync(serverUrlFileName: serverUrlFileName, account: account)

            if resultsCreateFolder.error == .success {
                let resultsReadFile = await NextcloudKit.shared.readFileOrFolderAsync(serverUrlFileName: serverUrlFileName, depth: "0", showHiddenFiles: showHiddenFiles, account: account)

                if resultsReadFile.error == .success, let file = resultsReadFile.files?.first {
                    let metadata = await NCManageDatabaseCreateMetadata().convertFileToMetadataAsync(file)
                    await NCManageDatabase.shared.createDirectory(metadata: metadata)

                    NCUtilityFileSystem().getDirectoryProviderStorageOcId(metadata.ocId, fileName: metadata.fileName, userId: metadata.userId, urlBase: metadata.urlBase)

                    let item = FileProviderItem(metadata: metadata, parentItemIdentifier: parentItemIdentifier)

                    completionHandler(item, nil)
                    return

                } else {

                    completionHandler(nil, NSFileProviderError(.serverUnreachable))
                    return

                }
            } else {

                completionHandler(nil, NSFileProviderError(.filenameCollision))
                return

            }
        }
    }

    override func deleteItem(withIdentifier itemIdentifier: NSFileProviderItemIdentifier, completionHandler: @escaping (Error?) -> Void) {
        Task {
            guard let metadata = await fileProviderUtility().getTableMetadataFromItemIdentifierAsync(itemIdentifier) else {
                completionHandler(NSFileProviderError(.noSuchItem))
                return
            }
            let utilityFileSystem = NCUtilityFileSystem()
            let ocId = metadata.ocId
            let serverUrlFileName = utilityFileSystem.createServerUrl(serverUrl: metadata.serverUrl, fileName: metadata.fileName)
            let isDirectory = metadata.directory
            let serverUrl = metadata.serverUrl
            let fileName = metadata.fileName
            let account = metadata.account

            let resultsDelete = await NextcloudKit.shared.deleteFileOrFolderAsync(serverUrlFileName: serverUrlFileName, account: account)

            if resultsDelete.error == .success {
                let fileNamePath = utilityFileSystem.getDirectoryProviderStorageOcId(itemIdentifier.rawValue, userId: metadata.userId, urlBase: metadata.urlBase)

                do {
                    try fileProviderUtility().fileManager.removeItem(atPath: fileNamePath)
                } catch let error {
                    print("error: \(error)")
                }

                if isDirectory {
                    let dirForDelete = utilityFileSystem.createServerUrl(serverUrl: serverUrl, fileName: fileName)
                    await NCManageDatabase.shared.deleteDirectoryAndSubDirectoryAsync(serverUrl: dirForDelete, account: account)
                }

                await NCManageDatabase.shared.deleteMetadataAsync(id: ocId)
                await NCManageDatabase.shared.deleteLocalFileAsync(id: ocId)

                completionHandler(nil)
                return

            } else {

                completionHandler(NSFileProviderError(.serverUnreachable))
                return
            }
        }
    }

    override func reparentItem(withIdentifier itemIdentifier: NSFileProviderItemIdentifier, toParentItemWithIdentifier parentItemIdentifier: NSFileProviderItemIdentifier, newName: String?, completionHandler: @escaping (NSFileProviderItem?, Error?) -> Void) {
        Task {
            let utility = fileProviderUtility()
            guard let source = await utility.getTableMetadataFromItemIdentifierAsync(itemIdentifier) else {
                return completionHandler(nil, NSFileProviderError(.noSuchItem))
            }
            guard NCMetadataPermissions.canReparentItem(source, isRoot: itemIdentifier == .rootContainer) else {
                return completionHandler(nil, CocoaError(.fileWriteNoPermission))
            }

            let fileSystem = NCUtilityFileSystem()
            let homeURL = fileSystem.getHomeServer(urlBase: source.urlBase, userId: source.userId)
            guard let parent = await utility.getTableDirectoryFromParentItemIdentifierAsync(parentItemIdentifier, account: source.account, homeServerUrl: homeURL),
                  parent.account == source.account else {
                return completionHandler(nil, NSFileProviderError(.noSuchItem))
            }
            if parentItemIdentifier != .rootContainer {
                guard let destination = await utility.getTableMetadataFromItemIdentifierAsync(parentItemIdentifier),
                      destination.account == source.account else {
                    return completionHandler(nil, NSFileProviderError(.noSuchItem))
                }
                guard NCMetadataPermissions.canMoveIntoDirectory(destination) else {
                    return completionHandler(nil, CocoaError(.fileWriteNoPermission))
                }
            }

            let name = newName ?? source.fileName
            guard !name.isEmpty, name != ".", name != "..", !name.contains("/") else {
                return completionHandler(nil, CocoaError(.fileWriteInvalidFileName))
            }
            let sourceURL = fileSystem.createServerUrl(serverUrl: source.serverUrl, fileName: source.fileName)
            let destinationURL = fileSystem.createServerUrl(serverUrl: parent.serverUrl, fileName: name)
            if sourceURL == destinationURL {
                return completionHandler(FileProviderItem(metadata: source, parentItemIdentifier: parentItemIdentifier), nil)
            }
            if source.directory && (parent.serverUrl == sourceURL || parent.serverUrl.hasPrefix(sourceURL + "/")) {
                return completionHandler(nil, CocoaError(.fileWriteInvalidFileName))
            }

            let database = NCManageDatabase.shared
            if source.directory, await database.hasActiveTransfers(in: source) != false {
                return completionHandler(nil, NSFileProviderError(.cannotSynchronize))
            }
            do {
                _ = try NCManageDatabase.fileMoveCacheURLs(for: source, newName: name)
            } catch {
                return completionHandler(nil, error)
            }
            let move = await NextcloudKit.shared.moveFileOrFolderAsync(serverUrlFileNameSource: sourceURL, serverUrlFileNameDestination: destinationURL, overwrite: false, account: source.account)
            guard await didCompleteMove(of: source, from: sourceURL, to: destinationURL, error: move.error) else {
                switch move.error.errorCode {
                case NCGlobal.shared.errorPreconditionFailed:
                    let predicate = NSPredicate(format: "account == %@ AND serverUrl == %@ AND fileName == %@ AND ocId != %@", source.account, parent.serverUrl, name, source.ocId)
                    if let existing = await database.getMetadataAsync(predicate: predicate) {
                        let conflictingItem = FileProviderItem(metadata: existing, parentItemIdentifier: parentItemIdentifier)
                        return completionHandler(nil, NSError.fileProviderErrorForCollision(with: conflictingItem))
                    }
                    return completionHandler(nil, NSFileProviderError(.filenameCollision))
                case NCGlobal.shared.errorResourceNotFound:
                    return completionHandler(nil, NSFileProviderError(.noSuchItem))
                case NCGlobal.shared.errorForbidden:
                    return completionHandler(nil, CocoaError(.fileWriteNoPermission))
                default:
                    return completionHandler(nil, move.error)
                }
            }

            if source.directory {
                await database.moveDirectoryAsync(metadata: source, toParentURL: parent.serverUrl, newName: name)
            } else {
                do {
                    try await database.moveFileAsync(metadata: source, toParentURL: parent.serverUrl, newName: name)
                } catch {
                    // The server has moved the file. Notify both open containers when the local update fails.
                    let manager = domain.flatMap { NSFileProviderManager(for: $0) } ?? .default
                    if let oldParent = await utility.getParentItemIdentifierAsync(metadata: source), oldParent != parentItemIdentifier {
                        try? await manager.signalEnumerator(for: oldParent)
                    }
                    try? await manager.signalEnumerator(for: parentItemIdentifier)
                    return completionHandler(nil, error)
                }
            }
            guard let moved = await database.getMetadataFromOcIdAsync(source.ocId),
                  moved.serverUrlFileName == destinationURL else {
                return completionHandler(nil, NSFileProviderError(.noSuchItem))
            }
            completionHandler(FileProviderItem(metadata: moved, parentItemIdentifier: parentItemIdentifier), nil)
        }
    }

    private func didCompleteMove(of source: tableMetadata, from sourceURL: String, to destinationURL: String, error: NKError) async -> Bool {
        if error == .success { return true }

        // A retry can report a missing source or an occupied destination after the first MOVE succeeded.
        let missing = NCGlobal.shared.errorResourceNotFound
        guard !source.directory, !source.ocId.isEmpty,
              error.errorCode == missing || error.errorCode == NCGlobal.shared.errorPreconditionFailed else { return false }
        let destination = await NextcloudKit.shared.readFileOrFolderAsync(serverUrlFileName: destinationURL, depth: "0", account: source.account)
        guard destination.error == .success, let file = destination.files?.first,
              file.account == source.account, file.ocId == source.ocId, !file.directory,
              NCUtilityFileSystem().createServerUrl(serverUrl: file.serverUrl, fileName: file.fileName) == destinationURL else { return false }

        if error.errorCode == missing { return true }
        let original = await NextcloudKit.shared.readFileOrFolderAsync(serverUrlFileName: sourceURL, depth: "0", account: source.account)
        return original.account == source.account && original.error.errorCode == missing
    }

    override func renameItem(withIdentifier itemIdentifier: NSFileProviderItemIdentifier, toName itemName: String, completionHandler: @escaping (NSFileProviderItem?, Error?) -> Void) {
        Task {
            guard let metadata = await fileProviderUtility().getTableMetadataFromItemIdentifierAsync(itemIdentifier) else {
                completionHandler(nil, NSFileProviderError(.noSuchItem))
                return
            }
            let utilityFileSystem = NCUtilityFileSystem()
            let fileNameFrom = metadata.fileNameView
            let fileNamePathFrom = utilityFileSystem.createServerUrl(serverUrl: metadata.serverUrl, fileName: fileNameFrom)
            let fileNamePathTo = utilityFileSystem.createServerUrl(serverUrl: metadata.serverUrl, fileName: itemName)
            let ocId = metadata.ocId

            let resultsMove = await NextcloudKit.shared.moveFileOrFolderAsync(serverUrlFileNameSource: fileNamePathFrom, serverUrlFileNameDestination: fileNamePathTo, overwrite: false, account: metadata.account)

            if resultsMove.error == .success {
                await NCManageDatabase.shared.renameMetadata(fileNameNew: itemName, ocId: ocId)
                await NCManageDatabase.shared.setMetadataServerUrlFileNameStatusNormalAsync(ocId: ocId)

                guard let metadata = await NCManageDatabase.shared.getMetadataFromOcIdAsync(ocId),
                      let parentItemIdentifier = await fileProviderUtility().getParentItemIdentifierAsync(metadata: metadata) else {
                    completionHandler(nil, NSFileProviderError(.noSuchItem))
                    return
                }

                let item = FileProviderItem(metadata: metadata, parentItemIdentifier: parentItemIdentifier)

                completionHandler(item, nil)
                return

            } else if resultsMove.error.errorCode == NCGlobal.shared.errorBadRequest {

                completionHandler(nil, NSFileProviderError(.noSuchItem, userInfo: [NSLocalizedDescriptionKey: resultsMove.error.localizedGenericMessage, NSLocalizedFailureReasonErrorKey: ""]))
                return

            } else {

                completionHandler(nil, NSFileProviderError(.serverUnreachable))
                return

            }
        }
    }

    override func setFavoriteRank(_ favoriteRank: NSNumber?, forItemIdentifier itemIdentifier: NSFileProviderItemIdentifier, completionHandler: @escaping (NSFileProviderItem?, Error?) -> Void) {
        Task {
            guard let metadata = await fileProviderUtility().getTableMetadataFromItemIdentifierAsync(itemIdentifier) else {
                completionHandler(nil, NSFileProviderError(.noSuchItem))
                return
            }
            var favorite = false
            let ocId = metadata.ocId

            if favoriteRank == nil {
                FileProviderData.shared.listFavoriteIdentifierRank.removeValue(forKey: itemIdentifier.rawValue)
            } else {
                if FileProviderData.shared.listFavoriteIdentifierRank[itemIdentifier.rawValue] == nil {
                    FileProviderData.shared.listFavoriteIdentifierRank[itemIdentifier.rawValue] = favoriteRank
                }
                favorite = true
            }

            if (favorite == true && !metadata.favorite) || (!favorite && metadata.favorite) {
                let fileNamePath = NCUtilityFileSystem().getRelativeFilePath(metadata.fileName, serverUrl: metadata.serverUrl, urlBase: metadata.urlBase, userId: metadata.userId)
                let resultsFavorite = await  NextcloudKit.shared.setFavoriteAsync(fileName: fileNamePath, favorite: favorite, account: metadata.account)

                if resultsFavorite.error == .success {
                    guard let metadata = await NCManageDatabase.shared.getMetadataFromOcIdAsync(ocId) else {
                        completionHandler(nil, NSFileProviderError(.noSuchItem))
                        return
                    }

                    // Change DB
                    metadata.favorite = favorite
                    await NCManageDatabase.shared.addMetadataAsync(metadata)

                    let item = await FileProviderData.shared.signalEnumerator(ocId: metadata.ocId, type: .workingSet)

                    completionHandler(item, nil)
                    return

                } else {
                    guard let metadata = await NCManageDatabase.shared.getMetadataFromOcIdAsync(ocId) else {
                        completionHandler(nil, NSFileProviderError(.noSuchItem))
                        return
                    }

                    // Errore, remove from listFavoriteIdentifierRank
                    FileProviderData.shared.listFavoriteIdentifierRank.removeValue(forKey: itemIdentifier.rawValue)

                    let item = await FileProviderData.shared.signalEnumerator(ocId: metadata.ocId, type: .workingSet)

                    completionHandler(item, NSFileProviderError(.serverUnreachable))
                    return
                }
            }
        }
    }

    override func setTagData(_ tagData: Data?, forItemIdentifier itemIdentifier: NSFileProviderItemIdentifier, completionHandler: @escaping (NSFileProviderItem?, Error?) -> Void) {
        Task {
            guard let metadataForTag = await fileProviderUtility().getTableMetadataFromItemIdentifierAsync(itemIdentifier) else {
                completionHandler(nil, NSFileProviderError(.noSuchItem))
                return
            }
            let ocId = metadataForTag.ocId
            let account = metadataForTag.account

            await NCManageDatabase.shared.addTagAsync(ocId, tagIOS: tagData, account: account)

            let item = await FileProviderData.shared.signalEnumerator(ocId: ocId, type: .workingSet)

            completionHandler(item, nil)
        }
    }

    override func setLastUsedDate(_ lastUsedDate: Date?, forItemIdentifier itemIdentifier: NSFileProviderItemIdentifier, completionHandler: @escaping (NSFileProviderItem?, Error?) -> Void) {

        Task {
            guard let metadata = await fileProviderUtility().getTableMetadataFromItemIdentifierAsync(itemIdentifier),
                  let parentItemIdentifier = await fileProviderUtility().getParentItemIdentifierAsync(metadata: metadata) else {
                completionHandler(nil, NSFileProviderError(.noSuchItem))
                return
            }

            let item = FileProviderItem(metadata: metadata, parentItemIdentifier: parentItemIdentifier)

            completionHandler(item, nil)
        }
    }
}
