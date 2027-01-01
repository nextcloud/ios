// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2024 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit
import NextcloudKit
import RealmSwift

extension NCMedia {
    func loadDataSource(forced: Bool = false) async {
        defer {
            datasourceMediaInProgress = false
        }
        datasourceMediaInProgress = true
        if self.dataSource.isEmpty() {
            collectionViewReloadData()
        }

        let account = self.session.account
        let dateSort = self.dateSort
        let filter = self.filter

        guard !Task.isCancelled else {
            return
        }

        guard let tblAccount = await self.database.getTableAccountAsync(
            predicate: NSPredicate(format: "account == %@", account)
        ) else {
            return
        }

        guard !Task.isCancelled,
              self.session.account == account else {
            return
        }

        let mediaPredicate = NCMedia.getMediaPredicate(
            session: self.session,
            mediaPath: tblAccount.mediaPath,
            filter: filter,
            dateSort: dateSort
        )

        guard !Task.isCancelled,
              self.session.account == account else {
            return
        }

        let compactMetadatas = await self.database.getMediaCompactMetadatasAsync(
            predicate: mediaPredicate,
            dateSort: dateSort
        )

        // A load started for another filter must not replace this one's results.
        guard !Task.isCancelled,
              self.session.account == account,
              self.dateSort == dateSort,
              self.filter == filter else {
            return
        }

        self.buildDataSourceTask?.cancel()

        // Detached: a plain Task would inherit the main actor and sort the whole library on the main thread.
        self.buildDataSourceTask = Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else {
                return
            }

            let shouldContinue = await MainActor.run {
                forced || (
                    self.isViewActived &&
                    self.session.account == account &&
                    self.view.window != nil &&
                    self.isMediaPresentationActive
                )
            }

            guard shouldContinue,
                  !Task.isCancelled else {
                return
            }

            let dataSource = NCMediaDataSource(
                compactMetadatas: compactMetadatas,
                dateSort: dateSort
            )

            guard !Task.isCancelled else {
                return
            }

            await MainActor.run {
                guard !Task.isCancelled,
                      self.dateSort == dateSort,
                      self.filter == filter,
                      self.session.account == account,
                      forced || (
                          self.isViewActived &&
                          self.view.window != nil &&
                          self.isMediaPresentationActive
                      ) else {
                    return
                }

                guard !self.dataSource.hasSameContent(as: dataSource) else {
                    return
                }

                self.dataSource = dataSource
                self.lastVisibleDateRange = nil
                self.collectionViewReloadData()
            }
        }

        await self.buildDataSourceTask?.value
    }

    @MainActor
    func collectionViewReloadData() {
        collectionView.reloadData()
    }

    // MARK: - Search media

    func searchMediaUI(_ distant: Bool = false) async {
        let shouldContinue = await MainActor.run { () -> Bool in
            guard self.isViewActived,
                  !self.isPinchGestureActive,
                  !self.isEditMode || self.allowsSearchWhileSelecting else {
                return false
            }
            // The running search can be for the previous account or filter: search again once it ends.
            guard !self.searchMediaInProgress else {
                self.searchMediaPending = true
                return false
            }
            self.searchMediaInProgress = true
            return true
        }

        guard shouldContinue else {
            return
        }

        await searchMediaUIInternal(distant)

        await MainActor.run {
            self.searchMediaInProgress = false
            if self.searchMediaPending {
                self.searchMediaPending = false
                self.searchNewMedia()
            }
        }
    }

    private func searchMediaUIInternal(_ distant: Bool) async {
        guard !Task.isCancelled else {
            return
        }

        let account = self.session.account
        let dateSort = self.dateSort
        guard let tblAccount = await self.database.getTableAccountAsync(predicate: NSPredicate(format: "account == %@", account)) else {
            return
        }

        if self.dataSource.dateSort != dateSort {
            await self.loadDataSource(forced: true)
        }
        guard !Task.isCancelled,
              self.session.account == account,
              self.dateSort == dateSort,
              self.dataSource.dateSort == dateSort else { return }

        var firstDateNew = Date.distantFuture
        var lastDateNew = Date.distantPast
        var firstVisibleCellDate: Date?
        var lastVisibleCellDate: Date?
        var visibleCells: [NCMediaCell] = []

        await MainActor.run {
            if self.dataSource.compactMetadatas.isEmpty {
                self.collectionViewReloadData()
            }
            let sortedIndexPaths = collectionView.indexPathsForVisibleItems.sorted {
                guard let attr1 = collectionView.layoutAttributesForItem(at: $0),
                      let attr2 = collectionView.layoutAttributesForItem(at: $1) else {
                    return false
                }
                return attr1.frame.minY < attr2.frame.minY
            }

            visibleCells = sortedIndexPaths.compactMap { indexPath in
                guard let cell = collectionView.cellForItem(at: indexPath) as? NCMediaCell else {
                    return nil
                }

                // Convert cell frame to collectionView coordinate space
                let cellFrameInCollection = collectionView.convert(cell.frame, from: cell.superview)

                // Check if it intersects with the visible bounds
                if cellFrameInCollection.intersects(collectionView.bounds) {
                    return cell
                } else {
                    return nil
                }
            }

            visibleCells = visibleCells.sorted {
                guard let date1 = $0.date, let date2 = $1.date else {
                    return false
                }
                return date1 > date2
            }

            firstVisibleCellDate = visibleCells.first?.date
            lastVisibleCellDate = visibleCells.last?.date

            if !visibleCells.isEmpty, !distant {
                let firstCellDate = visibleCells.first?.date
                let lastCellDate = visibleCells.last?.date

                if collectionView.contentOffset.y <= 0 {
                    firstDateNew = .distantFuture
                } else {
                    firstDateNew = Calendar.current.date(byAdding: .second, value: 1, to: firstCellDate ?? .distantFuture) ?? .distantFuture
                }

                if lastCellDate == self.dataSource.compactMetadatas.last?.date {
                    lastDateNew = .distantPast
                } else {
                    lastDateNew = Calendar.current.date(byAdding: .second, value: -1, to: lastCellDate ?? .distantPast) ?? .distantPast
                }
            }
        }

        guard !Task.isCancelled,
              self.isViewActived,
              self.session.account == account else {
            return
        }

        let hasFilter = self.filter != .all
        if self.filter.isFilteredByServer {
            // A matching file can be anywhere in the timeline, also inside periods already cached:
            // a favorite set elsewhere, or a photo taken on this day years ago. The server filters
            // them, so fetching the latest page each time is cheap.
            await searchEarlierMedia(mediaPath: tblAccount.mediaPath, account: account, dateSort: dateSort, fromLatest: true)
            if visibleCells.isEmpty {
                return
            }
        } else if dateSort == .captured, hasFilter, visibleCells.isEmpty {
            await searchEarlierMedia(mediaPath: tblAccount.mediaPath, account: account, dateSort: dateSort, fromLatest: true)
            return
        }
        let reachedBottom = lastDateNew == .distantPast
        if (dateSort == .modified && hasFilter && (distant || reachedBottom))
            || (dateSort == .captured && reachedBottom && (hasFilter || firstDateNew != .distantFuture)) {
            await searchEarlierMedia(mediaPath: tblAccount.mediaPath, account: account, dateSort: dateSort)
            // A filtered list can show its first and last item at once: still look for new and deleted media.
            guard hasFilter,
                  !Task.isCancelled,
                  self.isViewActived,
                  self.session.account == account,
                  self.dateSort == dateSort else {
                return
            }
        }

        // SEARCH NEW MEDIA
        //
        if firstDateNew == .distantFuture || lastDateNew == .distantPast {
            await self.searchNetworkNewMedia(firstDate: firstDateNew,
                                             lastDate: lastDateNew,
                                             mediaPath: tblAccount.mediaPath,
                                             account: account,
                                             dateSort: dateSort) { [weak self] in
                Task { [weak self] in
                    guard let self else {
                        return
                    }

                    await self.debouncerLoadDataSource.call {
                        guard self.isViewActived,
                              self.session.account == account else {
                            return
                        }

                        await self.loadDataSource()
                    }
                }
            }
        }

        guard !Task.isCancelled,
              self.isViewActived,
              self.session.account == account,
              self.dateSort == dateSort,
              let firstVisibleCellDate,
              let lastVisibleCellDate else {
            return
        }

        // VERIFY MEDIA
        //
        // Nextcloud cannot range-filter displayname, so same-date results are bounded by this cap.
        let verificationLimit = 1000
        await self.verifyNetworkMedia(firstDate: firstVisibleCellDate,
                                      lastDate: lastVisibleCellDate,
                                      mediaPath: tblAccount.mediaPath,
                                      account: account,
                                      dateSort: dateSort,
                                      limit: verificationLimit) { [weak self] in
            Task { [weak self] in
                guard let self else {
                    return
                }

                await self.debouncerLoadDataSource.call {
                    guard self.isViewActived,
                          self.session.account == account else {
                        return
                    }

                    await self.loadDataSource()
                }
            }
        }
    }

    /// Reads the media older than the timeline shown, or from the latest one when `fromLatest` is set.
    private func searchEarlierMedia(mediaPath: String,
                                    account: String,
                                    dateSort: NCMediaNetwork.DateSort,
                                    fromLatest: Bool = false) async {
        let filter = self.filter
        let visibleOldestDate = fromLatest ? nil : self.dataSource.compactMetadatas.last?.date
        var upperDate = Date.distantFuture
        if !fromLatest {
            if filter.isFilteredByServer {
                // The first pass reads only the latest page of matches: continue from the oldest one shown,
                // as older matches can be anywhere in the cached timeline.
                upperDate = visibleOldestDate ?? .distantFuture
            } else {
                let predicate = NCMedia.getMediaPredicate(session: self.session, mediaPath: mediaPath, filter: .all)
                let cachedMedia = await self.database.getMediaCompactMetadatasAsync(predicate: predicate, dateSort: dateSort)
                upperDate = cachedMedia.last?.date ?? .distantFuture
            }
        }
        let pageSize = await MainActor.run {
            max(self.collectionView.visibleCells.count * 3, 300)
        }
        var limit = pageSize

        while !Task.isCancelled,
              self.isViewActived,
              self.session.account == account,
              self.dateSort == dateSort,
              self.filter == filter {
            var receivedFiles: [NKFile] = []
            let ticket = NCManageDatabase.listingTicket()
            let result = await NCMediaNetwork().searchMediaPage(
                path: mediaPath,
                firstDate: upperDate,
                lastDate: .distantPast,
                account: account,
                dateSort: dateSort,
                paginate: false,
                limit: limit,
                filter: filter) { files in
                receivedFiles.append(contentsOf: files)
            }

            guard !Task.isCancelled,
                  self.isViewActived,
                  self.session.account == account,
                  self.dateSort == dateSort,
                  self.filter == filter,
                  let oldestFile = receivedFiles.last else {
                return
            }
            let oldestDate = dateSort.date(for: oldestFile)

            // Keep the boundary inclusive: several files can have the same timestamp.
            await self.updateMediaMetadatas(
                files: receivedFiles,
                ticket: ticket,
                firstDate: upperDate as NSDate,
                lastDate: oldestDate as NSDate,
                mediaPath: mediaPath,
                account: account,
                dateSort: dateSort,
                verifyDeletions: false,
                update: { })
            await self.loadDataSource()

            let foundMatchingMedia = receivedFiles.contains { file in
                guard file.hasPreview,
                      visibleOldestDate.map({ dateSort.date(for: file) < $0 }) ?? true else {
                    return false
                }
                return filter.includes(classFile: file.classFile, livePhotoFile: file.livePhotoFile, favorite: file.favorite, date: dateSort.date(for: file))
            }
            if foundMatchingMedia || result?.reachedLimit != true {
                return
            }

            if oldestDate < upperDate {
                upperDate = oldestDate
                limit = pageSize
            } else {
                // Expand a full same-date page rather than skipping files at that timestamp.
                limit += pageSize
            }
        }
    }

    /// Searches the server for new media within the given date range,
    /// syncs the returned files with the local database, and refreshes the UI.
    internal func searchNetworkNewMedia(firstDate: Date,
                                        lastDate: Date,
                                        mediaPath: String,
                                        account: String,
                                        dateSort: NCMediaNetwork.DateSort,
                                        update: @escaping () -> Void) async {
        let limit = await MainActor.run {
            max(self.collectionView.visibleCells.count * 3, 300)
        }

        var receivedFiles: [NKFile] = []
        let ticket = NCManageDatabase.listingTicket()
        let result = await NCMediaNetwork().searchMediaPage(
            path: mediaPath,
            firstDate: firstDate,
            lastDate: lastDate,
            account: account,
            dateSort: dateSort,
            paginate: false,
            limit: limit) { files in
                receivedFiles.append(contentsOf: files)
            }

        // A failed search is not an empty one, and an incomplete one can't show what was deleted.
        guard let result,
              !Task.isCancelled,
              self.session.account == account,
              self.dateSort == dateSort else {
            return
        }

        // A full page stops at its oldest file: older cached files were not searched,
        // so their absence does not mean they were deleted.
        var searchedLastDate = lastDate
        if result.reachedLimit, let oldestFile = receivedFiles.last {
            searchedLastDate = max(lastDate, dateSort.date(for: oldestFile))
        }

        await self.updateMediaMetadatas(
            files: receivedFiles,
            ticket: ticket,
            firstDate: firstDate as NSDate,
            lastDate: searchedLastDate as NSDate,
            mediaPath: mediaPath,
            account: account,
            dateSort: dateSort,
            verifyDeletions: result.complete && dateSort == .modified
        ) {
            guard !Task.isCancelled,
                  self.session.account == account else {
                return
            }

            if self.isViewActived {
                update()
            }
        }
    }

    /// Verifies the media currently visible in the collection against the server,
    /// syncs each result page with the local database, and refreshes the UI.
    internal func verifyNetworkMedia(firstDate: Date,
                                     lastDate: Date,
                                     mediaPath: String,
                                     account: String,
                                     dateSort: NCMediaNetwork.DateSort,
                                     limit: Int,
                                     update: @escaping () -> Void) async {
        // Compare the whole requested range at once: by page, a file deleted at either edge of the
        // visible range, or a range now empty on the server, would never be compared.
        var receivedFiles: [NKFile] = []
        let ticket = NCManageDatabase.listingTicket()
        let result = await NCMediaNetwork().searchMediaPage(
            path: mediaPath,
            firstDate: firstDate,
            lastDate: lastDate,
            account: account,
            dateSort: dateSort,
            paginate: true,
            limit: limit) { files in
                receivedFiles.append(contentsOf: files)
            }
        // A failed search is not an empty one, and an incomplete one can't show what was deleted.
        guard let result,
              !Task.isCancelled,
              self.session.account == account,
              self.dateSort == dateSort else {
            return
        }
        // Past the limit, files older than the last one received were not searched.
        var checkedLastDate = lastDate
        if result.reachedLimit, let oldestFile = receivedFiles.last {
            checkedLastDate = max(lastDate, dateSort.date(for: oldestFile))
        }

        await self.updateMediaMetadatas(
            files: receivedFiles,
            ticket: ticket,
            firstDate: firstDate as NSDate,
            lastDate: checkedLastDate as NSDate,
            mediaPath: mediaPath,
            account: account,
            dateSort: dateSort,
            verifyDeletions: result.complete
        ) {
            guard !Task.isCancelled,
                  self.session.account == account else {
                return
            }

            if self.isViewActived {
                update()
            }
        }
    }

    private func updateMediaMetadatas(files: [NKFile],
                                      ticket: Int,
                                      firstDate: NSDate,
                                      lastDate: NSDate,
                                      mediaPath: String,
                                      account: String,
                                      dateSort: NCMediaNetwork.DateSort,
                                      verifyDeletions: Bool,
                                      update: @escaping () -> Void) async {
        guard !Task.isCancelled,
              self.session.account == account,
              self.dateSort == dateSort else {
            return
        }
        // DB
        let mediaPredicate = NCMedia.getMediaPredicate(
            session: self.session,
            mediaPath: mediaPath,
            filter: .all)
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            NSPredicate(format: "%K >= %@ AND %K <= %@", dateSort.rawValue, lastDate, dateSort.rawValue, firstDate), mediaPredicate
        ])
        let metadatas = verifyDeletions ? await self.database.getMetadatasAsync(predicate: predicate) : []
        guard !Task.isCancelled,
              self.session.account == account else {
            return
        }
        let results = await self.database.syncPlaceholderMetadatasAsync(files: files,
                                                                        metadatas: metadatas,
                                                                        ticket: ticket)
        guard !Task.isCancelled,
              self.session.account == account else {
            return
        }
        // DELETE
        let deletedMetadatas = results.deleted

        // Confirm every deletion candidate with WebDAV before removing it from
        // the local database, regardless of whether the search is paginated.
        let maximumConcurrentChecks = max(1, NCBrandOptions.shared.httpMaximumConnectionsPerHost)
        // Only what syncPlaceholderMetadatasAsync compares, instead of the full default PROPFIND.
        let checkRequestBody = NKDataFileXML(nkCommonInstance: NextcloudKit.shared.nkCommonInstance).getRequestBodyFile(createProperties: [
            .id, .fileid, .getetag, .getlastmodified, .permissions, .favorite, .creationtime, .metadataphotosoriginaldatetime
        ]).data(using: .utf8)

        if results.inserted > 0 || results.updated > 0,
           self.isViewActived,
           self.session.account == account {
            update()
        }

        // A partial history page cannot establish that an absent file was deleted.
        guard verifyDeletions else {
            return
        }

        for batchStart in stride(from: 0, to: deletedMetadatas.count, by: maximumConcurrentChecks) {
            guard !Task.isCancelled,
                  self.session.account == account else {
                return
            }

            let batchEnd = min(batchStart + maximumConcurrentChecks, deletedMetadatas.count)
            let batch = deletedMetadatas[batchStart..<batchEnd]

            // Read the file rather than only checking that it exists: a file the search did not
            // return because its local capture date is stale then moves to its real date.
            let checksTicket = NCManageDatabase.listingTicket()
            let checks = await withTaskGroup(of: (ocId: String, file: NKFile?)?.self,
                                             returning: (ocIdsToDelete: Set<String>, existingFiles: [NKFile]).self) { group in
                for metadata in batch {
                    group.addTask {
                        guard !Task.isCancelled else {
                            return nil
                        }

                        let result = await NextcloudKit.shared.readFileOrFolderAsync(
                            serverUrlFileName: metadata.serverUrlFileName,
                            depth: "0",
                            requestBody: checkRequestBody,
                            account: metadata.account
                        )

                        guard !Task.isCancelled else {
                            return nil
                        }

                        if result.error.errorCode == 404 {
                            return (metadata.ocId, nil)
                        }
                        guard result.error == .success, let files = result.files, !files.isEmpty else {
                            return nil
                        }
                        // Another file took this path (deleted and uploaded again): the cached one is gone.
                        return (metadata.ocId, files.first { $0.ocId == metadata.ocId })
                    }
                }

                var ocIdsToDelete = Set<String>()
                var existingFiles: [NKFile] = []
                for await check in group {
                    guard !Task.isCancelled else {
                        group.cancelAll()
                        return (ocIdsToDelete, existingFiles)
                    }

                    guard let check else {
                        continue
                    }
                    if let file = check.file {
                        existingFiles.append(file)
                    } else {
                        ocIdsToDelete.insert(check.ocId)
                    }
                }
                return (ocIdsToDelete, existingFiles)
            }

            guard !Task.isCancelled,
                  self.session.account == account else {
                return
            }

            var changed = false
            if !checks.existingFiles.isEmpty {
                let results = await self.database.syncPlaceholderMetadatasAsync(files: checks.existingFiles, metadatas: [], ticket: checksTicket)
                changed = results.updated > 0
            }
            if !checks.ocIdsToDelete.isEmpty {
                await self.database.deleteMetadatasAsync(ocIds: Array(checks.ocIdsToDelete))
                changed = true
            }

            if changed,
               self.isViewActived,
               self.session.account == account {
                update()
            }
        }
    }

    // MARK: - MEDIA PREDICATE -

    nonisolated static func getMediaPredicate(session: NCSession.Session,
                                              mediaPath: String,
                                              filter: NCMediaFilter,
                                              dateSort: NCMediaNetwork.DateSort = .modified) -> NSPredicate {
        let startServerUrl = NCUtilityFileSystem().getHomeServer(session: session) + mediaPath
        let global = NCGlobal()

        let showBothPredicate = """
        account == %@ AND
        serverUrl BEGINSWITH %@ AND
        hasPreview == true AND
        (
        classFile == '\(NKTypeClassFile.image.rawValue)' OR classFile == '\(NKTypeClassFile.video.rawValue)'
        ) AND
        NOT (status IN %@)
        """

        let showOnlyPredicateImage = """
        account == %@ AND
        serverUrl BEGINSWITH %@ AND
        hasPreview == true AND
        (
        classFile == '\(NKTypeClassFile.image.rawValue)' OR (classFile == '\(NKTypeClassFile.video.rawValue)' AND livePhotoFile != '')
        ) AND
        NOT (status IN %@)
        """

        let showOnlyPredicateVideo = """
        account == %@ AND
        serverUrl BEGINSWITH %@ AND
        hasPreview == true AND
        classFile == 'video' AND
        NOT (status IN %@)
        """

        let format: String
        switch filter {
        case .all, .onThisDay:
            format = showBothPredicate
        case .photos:
            format = showOnlyPredicateImage
        case .videos:
            format = showOnlyPredicateVideo
        case .favorites:
            // Usually only a Live Photo's picture is a favorite: its video is needed for the Live badge, and never shown.
            format = showBothPredicate + " AND (favorite == true OR (classFile == '\(NKTypeClassFile.video.rawValue)' AND livePhotoFile != ''))"
        }
        let predicate = NSPredicate(format: format,
                                    session.account,
                                    startServerUrl,
                                    global.metadataStatusHideInView)
        guard filter == .onThisDay else {
            return predicate
        }
        let days = NCMediaFilter.onThisDayIntervals().map {
            NSPredicate(format: "%K >= %@ AND %K < %@",
                        dateSort.rawValue, $0.start as NSDate,
                        dateSort.rawValue, $0.end as NSDate)
        }
        return NSCompoundPredicate(andPredicateWithSubpredicates: [
            predicate, NSCompoundPredicate(orPredicateWithSubpredicates: days)
        ])
    }

}

// MARK: -

public class NCMediaDataSource: NSObject {
    public class NCCompactMetadata: NSObject {
        let blurhash: String?
        let date: Date
        let etag: String
        let imageSize: CGSize
        let isImage: Bool
        let isLivePhoto: Bool
        let isVideo: Bool
        let ocId: String

        public init(blurhash: String? = nil,
                    date: Date,
                    etag: String,
                    imageSize: CGSize,
                    isImage: Bool,
                    isLivePhoto: Bool,
                    isVideo: Bool,
                    ocId: String) {
            self.blurhash = blurhash
            self.date = date
            self.etag = etag
            self.imageSize = imageSize
            self.isImage = isImage
            self.isLivePhoto = isLivePhoto
            self.isVideo = isVideo
            self.ocId = ocId
        }
    }

    public struct NCMediaSection {
        let yearMonth: NCYearMonth
        var compactMetadatas: [NCCompactMetadata]
    }

    var imageCacheWindowItems: [NCImageCache.ImageCacheWindowItem] = []

    private let utilityFileSystem = NCUtilityFileSystem()
    private let global = NCGlobal.shared
    private(set) var compactMetadatas: [NCCompactMetadata] = []
    private(set) var sections: [NCMediaSection] = [] {
        didSet {
            version = UUID()
        }
    }
    /// Changes whenever the items change, so layouts computed for other items are not reused.
    private(set) var version = UUID()
    private(set) var dateSort: NCMediaNetwork.DateSort = .modified

    var availableYearMonths: [NCYearMonth] {
        sections.map(\.yearMonth)
    }

    override init() { super.init() }

    init(compactMetadatas: [NCCompactMetadata], dateSort: NCMediaNetwork.DateSort = .modified) {
        super.init()

        self.dateSort = dateSort
        let result = makeDataSource(from: compactMetadatas)

        self.compactMetadatas = result.compactMetadatas
        self.sections = result.sections
        self.imageCacheWindowItems = result.imageCacheWindowItems
    }

    private func makeDataSource(
        from compactMetadatas: [NCCompactMetadata]
    ) -> (
        compactMetadatas: [NCCompactMetadata],
        sections: [NCMediaSection],
        imageCacheWindowItems: [NCImageCache.ImageCacheWindowItem]
    ) {
        guard !compactMetadatas.isEmpty else {
            return ([], [], [])
        }

        var sections: [NCMediaSection] = []
        sections.reserveCapacity(24)

        var currentYearMonth: NCYearMonth?
        var currentSectionMetadatas: [NCCompactMetadata] = []

        var imageCacheWindowItems: [NCImageCache.ImageCacheWindowItem] = []

        for compactMetadata in compactMetadatas {
            imageCacheWindowItems.append(
                NCImageCache.ImageCacheWindowItem(
                    ocId: compactMetadata.ocId,
                    etag: compactMetadata.etag
                )
            )

            guard let yearMonth = NCYearMonth(date: compactMetadata.date) else {
                continue
            }

            if currentYearMonth == yearMonth {
                currentSectionMetadatas.append(compactMetadata)
            } else {
                if let currentYearMonth,
                   !currentSectionMetadatas.isEmpty {
                    sections.append(
                        NCMediaSection(
                            yearMonth: currentYearMonth,
                            compactMetadatas: currentSectionMetadatas
                        )
                    )
                }

                currentYearMonth = yearMonth
                currentSectionMetadatas = [compactMetadata]
            }
        }

        if let currentYearMonth,
           !currentSectionMetadatas.isEmpty {
            sections.append(
                NCMediaSection(
                    yearMonth: currentYearMonth,
                    compactMetadatas: currentSectionMetadatas
                )
            )
        }

        return (
            compactMetadatas,
            sections,
            imageCacheWindowItems
        )
    }

    // MARK: -

    func hasSameContent(as otherDataSource: NCMediaDataSource) -> Bool {
        guard dateSort == otherDataSource.dateSort,
              compactMetadatas.count == otherDataSource.compactMetadatas.count else {
            return false
        }

        for (currentMetadata, otherMetadata) in zip(
            compactMetadatas,
            otherDataSource.compactMetadatas
        ) {
            guard currentMetadata.ocId == otherMetadata.ocId,
                  currentMetadata.etag == otherMetadata.etag,
                  currentMetadata.date == otherMetadata.date,
                  currentMetadata.isLivePhoto == otherMetadata.isLivePhoto,
                  // The real size arrives after the search: the aspect ratio layout needs it.
                  currentMetadata.imageSize == otherMetadata.imageSize else {
                return false
            }
        }

        return true
    }

    func clearCompactMetadatas() {
        compactMetadatas.removeAll()
        sections.removeAll()
        imageCacheWindowItems.removeAll()
    }

    func isEmpty() -> Bool {
        return self.compactMetadatas.isEmpty
    }

    var numberOfSections: Int {
        sections.count
    }

    func numberOfItems(in section: Int) -> Int {
        guard sections.indices.contains(section) else {
            return 0
        }

        return sections[section].compactMetadatas.count
    }

    func yearMonth(for section: Int) -> NCYearMonth? {
        guard sections.indices.contains(section) else {
            return nil
        }

        return sections[section].yearMonth
    }

    var allOcIds: [String] {
        compactMetadatas.map(\.ocId)
    }

    func indexPath(forOcId ocId: String) -> IndexPath? {
        for (sectionIndex, section) in sections.enumerated() {
            guard let itemIndex = section.compactMetadatas.firstIndex(where: {
                $0.ocId == ocId
            }) else {
                continue
            }

            return IndexPath(
                item: itemIndex,
                section: sectionIndex
            )
        }

        return nil
    }

    func globalIndex(for indexPath: IndexPath) -> Int? {
        guard sections.indices.contains(indexPath.section) else {
            return nil
        }

        let sectionMetadatas = sections[indexPath.section].compactMetadatas

        guard sectionMetadatas.indices.contains(indexPath.item) else {
            return nil
        }

        let previousItemsCount = sections[..<indexPath.section].reduce(0) {
            $0 + $1.compactMetadatas.count
        }

        return previousItemsCount + indexPath.item
    }

    func getCompactMetadata(indexPath: IndexPath) -> NCCompactMetadata? {
        guard sections.indices.contains(indexPath.section) else {
            return nil
        }

        let metadatas = sections[indexPath.section].compactMetadatas

        guard metadatas.indices.contains(indexPath.item) else {
            return nil
        }

        return metadatas[indexPath.item]
    }

    func removeCompactMetadata(_ ocIds: [String]) {
        guard !ocIds.isEmpty else {
            return
        }

        let ocIds = Set(ocIds)

        compactMetadatas.removeAll { metadata in
            ocIds.contains(metadata.ocId)
        }
        // Kept in step with compactMetadatas: the preload window is found by the same index.
        imageCacheWindowItems.removeAll { item in
            ocIds.contains(item.ocId)
        }

        sections = sections.compactMap { section in
            var section = section

            section.compactMetadatas.removeAll { metadata in
                ocIds.contains(metadata.ocId)
            }

            return section.compactMetadatas.isEmpty ? nil : section
        }
    }

    func firstIndexPath(year: Int, month: Int) -> IndexPath? {
        let yearMonth = NCYearMonth(
            year: year,
            month: month
        )

        guard let sectionIndex = sections.firstIndex(where: {
            $0.yearMonth == yearMonth
        }) else {
            return nil
        }

        guard !sections[sectionIndex].compactMetadatas.isEmpty else {
            return nil
        }

        return IndexPath(
            item: 0,
            section: sectionIndex
        )
    }
}

public struct NCYearMonth: Hashable {
    public let year: Int
    public let month: Int

    public init(year: Int, month: Int) {
        self.year = year
        self.month = month
    }

    init?(date: Date, calendar: Calendar = .current) {
        let components = calendar.dateComponents([.year, .month], from: date)

        guard let year = components.year,
              let month = components.month else {
            return nil
        }

        self.init(year: year, month: month)
    }
}
