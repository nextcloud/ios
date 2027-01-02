// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2018 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit
import FileProvider
import RealmSwift
import NextcloudKit

class FileProviderEnumerator: NSObject, NSFileProviderEnumerator {
    var enumeratedItemIdentifier: NSFileProviderItemIdentifier
    var serverUrl: String?
    var anchor: UInt64 = 0
    var readCapabilities: Bool = false

    // X-NC-PAGINATE
#if DEBUG
    var paginateCount: Int = 50
#else
    var paginateCount: Int = 200
#endif
    // X-NC-PAGINATE

    var paginateToken: String?
    var paginatedTotal: Int = 0

    struct PageInfo {
        let page: Int
        let items: Int
    }
    var paginateItems: [PageInfo] = []
    // The ocIds of every page of the current listing, to remove what is no longer on the server after the last page
    var listedOcIds: Set<String> = []

    init(enumeratedItemIdentifier: NSFileProviderItemIdentifier) {
        self.enumeratedItemIdentifier = enumeratedItemIdentifier
        super.init()

        guard let session = FileProviderData.shared.session else {
            return
        }

        self.serverUrl = resolveServerUrl(session: session)
    }

    private func resolveServerUrl(session: NCSession.Session) -> String? {
        if enumeratedItemIdentifier == .rootContainer {
            return NCUtilityFileSystem().getHomeServer(session: session)
        }
        guard let metadata = fileProviderUtility().getTableMetadataFromItemIdentifier(enumeratedItemIdentifier),
              let directorySource = NCManageDatabase.shared.getTableDirectory(predicate: NSPredicate(format: "account == %@ AND serverUrl == %@", metadata.account, metadata.serverUrl)) else {
            return nil
        }
        return NCUtilityFileSystem().createServerUrl(serverUrl: directorySource.serverUrl, fileName: metadata.fileName)
    }

    func invalidate() { }

    func enumerateItems(for observer: NSFileProviderEnumerationObserver, startingAt page: NSFileProviderPage) {
        Task {
            var items: [NSFileProviderItemProtocol] = []
            guard let session = FileProviderData.shared.session else {
                return
            }

            // WorkingSet
            if enumeratedItemIdentifier == .workingSet {
                var itemIdentifierMetadata: [NSFileProviderItemIdentifier: tableMetadata] = [:]

                // Tags
                if let tags = await NCManageDatabase.shared.getTagsAsync(predicate: NSPredicate(format: "account == %@", session.account)) {
                    for tag in tags {
                        guard let metadata = await NCManageDatabase.shared.getMetadataFromOcIdAsync(tag.ocId) else {
                            continue
                        }
                        itemIdentifierMetadata[fileProviderUtility().getItemIdentifier(metadata: metadata)] = metadata
                    }
                }

                // Favorite
                FileProviderData.shared.listFavoriteIdentifierRank = await NCManageDatabase.shared.getTableMetadatasDirectoryFavoriteIdentifierRankAsync(account: session.account)
                for (identifier, _) in FileProviderData.shared.listFavoriteIdentifierRank {
                    guard let metadata = await NCManageDatabase.shared.getMetadataFromOcIdAsync(identifier) else {
                        continue
                    }
                    itemIdentifierMetadata[fileProviderUtility().getItemIdentifier(metadata: metadata)] = metadata
                }

                // Create items
                for (_, metadata) in itemIdentifierMetadata {
                    if let parentItemIdentifier = await fileProviderUtility().getParentItemIdentifierAsync(metadata: metadata) {
                        let item = FileProviderItem(metadata: metadata, parentItemIdentifier: parentItemIdentifier)
                        items.append(item)
                    }
                }
                observer.didEnumerate(items)
                observer.finishEnumerating(upTo: nil)

            } else {
                // The folder may not have been in the database yet when the enumerator was created.
                // Never report an unknown folder as an empty one: Files would show it without any content.
                guard let serverUrl = serverUrl ?? resolveServerUrl(session: session) else {
                    observer.finishEnumeratingWithError(NSFileProviderError(.noSuchItem))
                    return
                }
                self.serverUrl = serverUrl
                var pageNumber = 0
                if let stringPage = String(data: page.rawValue, encoding: .utf8),
                   let intPage = Int(stringPage) {
                    pageNumber = intPage
                }

                guard let (items, ncPaginated) = await fetchItemsForPage(session: session,
                                                                         serverUrl: serverUrl,
                                                                         pageNumber: pageNumber) else {
                    observer.finishEnumeratingWithError(NSFileProviderError(.noSuchItem))
                    return
                }
                observer.didEnumerate(items)

                if !items.isEmpty,
                   ncPaginated {
                    pageNumber += 1
                    observer.finishEnumerating(upTo: NSFileProviderPage(Data("\(pageNumber)".utf8)))
                } else {
                    observer.finishEnumerating(upTo: nil)
                }
            }
        }
    }

    func enumerateChanges(for observer: NSFileProviderChangeObserver, from anchor: NSFileProviderSyncAnchor) {
        var itemsDelete: [NSFileProviderItemIdentifier] = []
        var itemsUpdate: [FileProviderItem] = []

        // Report the deleted items
        if self.enumeratedItemIdentifier == .workingSet {
            for (itemIdentifier, _) in FileProviderData.shared.fileProviderSignalDeleteWorkingSetItemIdentifier {
                itemsDelete.append(itemIdentifier)
            }
            FileProviderData.shared.fileProviderSignalDeleteWorkingSetItemIdentifier.removeAll()
        } else {
            for (itemIdentifier, _) in FileProviderData.shared.fileProviderSignalDeleteContainerItemIdentifier {
                itemsDelete.append(itemIdentifier)
            }
            FileProviderData.shared.fileProviderSignalDeleteContainerItemIdentifier.removeAll()
        }

        // Report the updated items
        if self.enumeratedItemIdentifier == .workingSet {
            for (_, item) in FileProviderData.shared.fileProviderSignalUpdateWorkingSetItem {
                itemsUpdate.append(item)
            }
            FileProviderData.shared.fileProviderSignalUpdateWorkingSetItem.removeAll()
        } else {
            for (_, item) in FileProviderData.shared.fileProviderSignalUpdateContainerItem {
                itemsUpdate.append(item)
            }
            FileProviderData.shared.fileProviderSignalUpdateContainerItem.removeAll()
        }

        observer.didDeleteItems(withIdentifiers: itemsDelete)
        observer.didUpdate(itemsUpdate)

        let data = Data("\(self.anchor)".utf8)
        observer.finishEnumeratingChanges(upTo: NSFileProviderSyncAnchor(data), moreComing: false)
    }

    func currentSyncAnchor(completionHandler: @escaping (NSFileProviderSyncAnchor?) -> Void) {
        let data = Data("\(self.anchor)".utf8)
        completionHandler(NSFileProviderSyncAnchor(data))
    }

    /// Returns one page of the folder, or `nil` if the folder itself is not in the database.
    func fetchItemsForPage(session: NCSession.Session, serverUrl: String, pageNumber: Int) async -> (items: [NSFileProviderItem], ncPaginate: Bool)? {
        let fileProviderUtility = fileProviderUtility()
        let createMetadata = NCManageDatabaseCreateMetadata()

        // NO E2EE OR NO VIDEO PART OF LIVE PHOTO
        func isVisible(_ metadata: tableMetadata) -> Bool {
            !metadata.e2eEncrypted && (metadata.classFile != NKTypeClassFile.video.rawValue || metadata.livePhotoFile.isEmpty)
        }

        func getItemsFrom(metadatas: [tableMetadata]) async -> [NSFileProviderItem]? {
            var items: [NSFileProviderItem] = []

            // Get parentItemIdentifier
            guard let directory = await NCManageDatabase.shared.getTableDirectoryAsync(predicate: NSPredicate(format: "account == %@ AND serverUrl == %@", session.account, serverUrl)),
                  let parentItemIdentifier = await fileProviderUtility.getParentItemIdentifierAsync(
                    session: session,
                    directory: directory
                  ) else {
                return nil
            }

            // make items
            for metadata in metadatas where isVisible(metadata) {
                autoreleasepool {
                    let item = FileProviderItem(metadata: metadata, parentItemIdentifier: parentItemIdentifier)
                    items.append(item)
                }
            }
            return items
        }

        // Request pagination
        //
        let showHiddenFiles = NCPreferences().getShowHiddenFiles(account: session.account)
        var paginateOffset = 0
        if pageNumber > 0 {
           paginateOffset = getOffset(for: pageNumber)
        } else {
            // A listing restarting at page 0 must not reuse the cached result or the page counts of an earlier one.
            paginateToken = nil
            paginatedTotal = 0
            paginateItems.removeAll()
            listedOcIds.removeAll()
        }
        let optionsPaginate = await FileProviderData.shared.isPaginatedAvailabile(serverUrl: serverUrl, session: session)
        let options = NKRequestOptions(paginate: optionsPaginate,
                                       paginateToken: self.paginateToken,
                                       paginateOffset: paginateOffset,
                                       paginateCount: paginateCount)

        // Read folder metadata
        //
        let resultsRead = await NextcloudKit.shared.readFileOrFolderAsync(
            serverUrlFileName: serverUrl,
            depth: "1",
            showHiddenFiles: showHiddenFiles,
            account: session.account,
            options: options
        )

        print("PAGINATE OFFSET: \(paginateOffset) COUNT: \(resultsRead.files?.count ?? 0) PAGE NUMBER: \(pageNumber) TOTAL: \(self.paginatedTotal) SERVERURL: \(serverUrl)")

        // Header for paginate
        //
        var ncPaginate: Bool = false
        if let headers = resultsRead.responseData?.response?.allHeaderFields as? [String: String] {
            let normalizedHeaders = Dictionary(uniqueKeysWithValues: headers.map { ($0.key.lowercased(), $0.value) })
            ncPaginate = Bool(normalizedHeaders["x-nc-paginate"] ?? "false") ?? false
            // Pages served from the server's cache may omit the token; it stays valid for the whole listing.
            self.paginateToken = normalizedHeaders["x-nc-paginate-token"] ?? self.paginateToken
            if let totalString = normalizedHeaders["x-nc-paginate-total"],
               let total = Int(totalString) {
                self.paginatedTotal = total
            }
        }

        if resultsRead.error == .success, let files = resultsRead.files {
            let (metadataFolder, metadatas) = await createMetadata.convertFilesToMetadatasAsync(files, serverUrlMetadataFolder: pageNumber == 0 ? serverUrl : nil)
            self.paginateItems.append(PageInfo(page: pageNumber, items: metadatas.count))

            if metadatas.isEmpty || self.totalItems() >= self.paginatedTotal {
                ncPaginate = false
            }

            let folder = pageNumber == 0 ? metadataFolder : nil
            let children = metadatas.filter { isVisible($0) }
            self.listedOcIds.formUnion(children.map(\.ocId))
            if let folder {
                self.listedOcIds.insert(folder.ocId)
            }
            await NCManageDatabase.shared.writeFolderListingAsync(folder: folder,
                                                                  children: children,
                                                                  account: session.account,
                                                                  serverUrl: serverUrl,
                                                                  listedOcIds: ncPaginate ? nil : self.listedOcIds)

            guard let items = await getItemsFrom(metadatas: children) else {
                return nil
            }
            return (items, ncPaginate)
        } else {
            let predicate = NSPredicate(
                format: """
                account == %@ AND
                serverUrl == %@ AND
                status == %d AND
                (
                    classFile != 'video' OR
                    (classFile == 'video' AND livePhotoFile == '')
                )
                """,
                session.account,
                serverUrl,
                NCGlobal.shared.metadataStatusNormal
            )

            guard let metadatas = await NCManageDatabase.shared.getResultsMetadatasAsync(predicate: predicate) else {
                return ([], false)
            }
            guard let items = await getItemsFrom(metadatas: Array(metadatas)) else {
                return nil
            }
            return (items, false)
        }
    }

    func getOffset(for page: Int) -> Int {
        let items = paginateItems
                .filter { $0.page < page }
                .map { $0.items }
                .reduce(0, +)
        // + 1 for the next
        return items == 0 ? 0 : items + 1
    }

    func totalItems() -> Int {
        let total = paginateItems.map { $0.items }.reduce(0, +)
        // + 1 for the first "root directory"
        return total == 0 ? 0 : total + 1
    }
}
