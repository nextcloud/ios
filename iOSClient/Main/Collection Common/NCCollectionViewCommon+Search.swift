// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NextcloudKit

extension NCCollectionViewCommon {
    @MainActor
    func search() async {
        guard isSearchingMode,
              activeSearchID == nil,
              !session.account.isEmpty,
              let text = searchResultText,
              text.count >= 2 else {
            return
        }

        let searchID = UUID()
        activeSearchID = searchID
        completedSearchText = nil
        setSearchBarLoading(true)
        if dataSource.isEmpty() {
            collectionView.reloadData()
        }
        defer {
            if activeSearchID == searchID {
                activeSearchID = nil
                setSearchBarLoading(false)
                if isSearchingMode {
                    collectionView.reloadData()
                }
            }
        }

        let capabilities = await NKCapabilities.shared.getCapabilities(for: session.account)
        guard isSearchingMode, activeSearchID == searchID else { return }

        // Force layoutList
        let layoutForView = database.getLayoutForView(account: session.account, key: layoutKey, serverUrl: serverUrl)
        layoutForViewLayoutStore = layoutForView.layout
        layoutForView.layout = self.global.layoutList
        await setLayout(layoutForView: layoutForView)

        // STOP PREEMPTIVE SYNC METADATA
        await self.stopSyncMetadata()
        guard isSearchingMode, activeSearchID == searchID else { return }

        let completed: Bool
        if NCBrandOptions.shared.isServerVersion(capabilities, greaterOrEqualTo: .v20) {
            completed = await unifiedSearch(text: text, searchID: searchID)
        } else {
            completed = await searchLiteral(text: text, searchID: searchID)
        }
        if completed, isSearchingMode, activeSearchID == searchID {
            completedSearchText = text
        }
    }

    // MARK: - search Literal

    private func searchLiteral(text: String, searchID: UUID) async -> Bool {
        let showHiddenFiles = NCPreferences().getShowHiddenFiles(account: session.account)
        let urlBase = NCSession.shared.getSession(account: session.account).urlBase

        let ticket = NCManageDatabase.listingTicket()
        let results = await NextcloudKit.shared.searchLiteralAsync(
            serverUrl: urlBase,
            depth: "infinity",
            literal: text,
            showHiddenFiles: showHiddenFiles,
            account: self.session.account
        ) { task in
            Task { @MainActor in
                self.searchTask = task
            }
        }

        guard isSearchingMode, activeSearchID == searchID else { return false }
        guard results.error == .success, let files = results.files else {
            await showErrorBanner(windowScene: windowScene,
                                  error: results.error)
            return false
        }

        let (_, found) = await NCManageDatabaseCreateMetadata().convertFilesToMetadatasAsync(files)
        guard isSearchingMode, activeSearchID == searchID else { return false }
        // A file deleted while the answer travelled must not be written, or shown, again.
        let metadatas = NCManageDatabase.droppingRowsDeleted(after: ticket, from: found) { $0.ocId }
        database.addMetadatas(metadatas)
        dataSource = NCCollectionViewDataSource(
            metadatas: metadatas,
            layoutForView: self.layoutForView,
            account: self.session.account
        )
        return true
    }

    // MARK: - Unifield Search

    private func unifiedSearch(text: String, searchID: UUID) async -> Bool {
        // Store the search
        self.searchResultStore = text

        // ---> In This folder
        let metadatas = await NCManageDatabase.shared.getMetadatasAsync(predicate: NSPredicate(format: "account == %@ AND serverUrl == %@ AND fileNameView CONTAINS[c] %@", session.account, self.serverUrl, text)) ?? []
        guard isSearchingMode, activeSearchID == searchID else { return false }
        for metadatas in metadatas {
            metadatas.section = NSLocalizedString("_in_this_folder_", comment: "")
        }

        self.dataSource = NCCollectionViewDataSource(
            metadatas: metadatas,
            layoutForView: layoutForView,
            isSections: true,
            searchResults: [],
            account: session.account
        )
        self.collectionView.reloadData()

        // ---> Get providers
        let results = await NextcloudKit.shared.unifiedSearchProviders(account: session.account, handle: searchOperationHandle) { _ in
            // example filter
            // ["calendar", "files", "fulltextsearch"].contains(provider.id)
            return true
        }

        guard isSearchingMode, activeSearchID == searchID else { return false }
        if results.error != .success {
            await showErrorBanner(windowScene: windowScene,
                                  error: results.error)
        }

        guard results.error == .success,
              var providers = results.providers else {
            return false
        }

        // Added providers in DataSource
        self.dataSource.setProviders(providers)
        // "files" first position
        if let index = providers.firstIndex(where: { $0.id == NCGlobal.shared.appName }) {
            let files = providers.remove(at: index)
            providers.insert(files, at: 0)
        }

        // ---> Get metadatas for providers
        for provider in providers {
            let results = await NextcloudKit.shared.unifiedSearch(
                providerId: provider.id,
                term: text,
                limit: 5,
                cursor: 0,
                timeout: 90,
                account: session.account,
                handle: searchOperationHandle
            )

            guard isSearchingMode, activeSearchID == searchID, searchResultText == text else { return false }
            if results.error != .success {
                await showErrorBanner(windowScene: windowScene,
                                      error: results.error)
            }

            guard results.error == .success,
                  let searchResult = results.searchResult else {
                return false
            }

            let metadatas = await getSearchResultMetadatas(
                session: session,
                provider: provider,
                searchResult: searchResult
            )
            guard isSearchingMode, activeSearchID == searchID, searchResultText == text else { return false }
            if let metadatas {
                self.dataSource.addSection(metadatas: metadatas, searchResult: searchResult)
            }
        }

        return true
    }

    @MainActor
    func unifiedSearchMore(metadataForSection: NCMetadataForSection?) async {
        guard isSearchingMode,
              let metadataForSection,
              dataSource.getMetadataForSection(metadataForSection.section) === metadataForSection,
              !metadataForSection.unifiedSearchInProgress,
              let lastSearchResult = metadataForSection.lastSearchResult,
              let cursor = lastSearchResult.cursor,
              let searchResultStore else {
            return
        }

        defer {
            metadataForSection.unifiedSearchInProgress = false
            if isSearchingMode {
                if dataSource.getMetadataForSection(metadataForSection.section) === metadataForSection {
                    collectionView.reloadData()
                }
            } else {
                Task {
                    await NCNetworking.shared.transferDispatcher.notifyAllDelegates { delegate in
                        delegate.transferReloadDataSource(serverUrl: self.serverUrl, requestData: true, status: nil)
                    }
                }
            }
        }

        metadataForSection.unifiedSearchInProgress = true
        self.collectionView.reloadData()

        let results = await NextcloudKit.shared.unifiedSearch(
            providerId: lastSearchResult.id,
            term: searchResultStore,
            limit: 5,
            cursor: cursor,
            timeout: 60,
            account: session.account,
            handle: searchOperationHandle
        )

        if results.error != .success {
            await showErrorBanner(windowScene: windowScene,
                                  error: results.error)
        }

        guard isSearchingMode,
              dataSource.getMetadataForSection(metadataForSection.section) === metadataForSection,
              results.error == .success,
              let searchResult = results.searchResult,
              let provider = dataSource.getProvider(id: searchResult.id) else {
            return
        }

        let metadatas = await getSearchResultMetadatas(
            session: session,
            provider: provider,
            searchResult: searchResult
        )
        guard let metadatas,
              isSearchingMode,
              dataSource.getMetadataForSection(metadataForSection.section) === metadataForSection else {
            return
        }

        // The Files provider can return a cursor even after it runs out of entries.
        let isExhausted = provider.id == "files" && (searchResult.entries.isEmpty || searchResult.cursor == cursor)
        metadataForSection.lastSearchResult = isExhausted ? nil : searchResult
        if !metadatas.isEmpty {
            dataSource.appendMetadatasToSection(metadatas, metadataForSection: metadataForSection)
        }
    }

    // MARK: - Helper

    func getSearchResultMetadatas(session: NCSession.Session,
                                  provider: NKSearchProvider,
                                  searchResult: NKSearchResult) async -> [tableMetadata]? {
        var metadatas: [tableMetadata] = []

        switch provider.id {
        case "files":
            for entry in searchResult.entries {
                if let fileId = utilityFileSystem.extractFileIdFromFPath(from: entry.resourceURL),
                   let metadata = database.getMetadataFromFileId(fileId, account: session.account) {
                    metadata.section = provider.name
                    metadatas.append(metadata)
                } else {
                    if let filePath = entry.filePath {
                        if let metadata = await loadMetadata(session: session,
                                                             provider: provider,
                                                             filePath: filePath) {
                            metadatas.append(metadata)
                        }
                    } else {
                        print(#function, "[ERROR]: File search entry has no path: \(entry)")
                    }
                }
            }
            return(metadatas)

        case "fulltextsearch":
            for entry in searchResult.entries {
                let url = URLComponents(string: entry.resourceURL)
                guard let dir = url?.queryItems?["dir"]?.value, let filename = url?.queryItems?["scrollto"]?.value else {
                    return(nil)
                }
                if let metadata = await NCManageDatabase.shared.getMetadataAsync(
                    predicate: NSPredicate(format: "account == %@ && path == %@ && fileName == %@", session.account, NKDav.userPath(userId: session.user) + dir, filename)) {
                    metadatas.append(metadata)
                } else {
                    if let metadata = await loadMetadata(session: session,
                                                         provider: provider,
                                                         filePath: dir + filename) {
                        metadatas.append(metadata)
                    }
                }

            }
            return(metadatas)

        default:
            for entry in searchResult.entries {
                if let fileId = entry.fileId,
                   let metadata = database.getMetadataFromFileId(String(fileId), account: session.account) {
                    metadata.section = provider.name
                    metadatas.append(metadata)
                    continue
                }

                if let filePath = entry.filePath,
                   let metadata = await loadMetadata(session: session,
                                                     provider: provider,
                                                     filePath: filePath) {
                    metadatas.append(metadata)
                    continue
                }

                let metadata = await NCManageDatabaseCreateMetadata().createMetadataAsync(
                    fileName: entry.title,
                    ocId: NSUUID().uuidString,
                    serverUrl: session.urlBase,
                    url: entry.resourceURL,
                    isUrl: true,
                    name: searchResult.id,
                    subline: entry.subline,
                    iconUrl: entry.thumbnailURL,
                    session: session,
                    sceneIdentifier: nil
                )
                metadata.hasPreview = false
                metadata.section = provider.name
                metadatas.append(metadata)
            }

            return(metadatas)
        }
    }

    private func loadMetadata(session: NCSession.Session,
                              provider: NKSearchProvider,
                              filePath: String) async -> tableMetadata? {
        let cleanPath = filePath.hasPrefix("/") ? String(filePath.dropFirst()) : filePath
        let urlPath = NKDav.homeURLString(urlBase: session.urlBase,
                                          userId: session.user) + cleanPath
        let results = await NCNetworking.shared.readFileAsync(serverUrlFileName: urlPath,
                                                              account: session.account
        )
        guard let metadata = results.metadata else {
            return nil
        }
        metadata.section = provider.name

        NCManageDatabase.shared.addMetadata(metadata)
        return metadata
    }
}
