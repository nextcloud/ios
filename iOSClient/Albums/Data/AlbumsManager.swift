// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Dhanesh
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Combine
import UIKit
import NextcloudKit

// Subject access is locked; refresh state is isolated to the main actor.
final class AlbumsManager: @unchecked Sendable {
    static let shared = AlbumsManager()
    private let lock = NSLock()
    private var albumsSubjects: [String: CurrentValueSubject<LoadableState<[NKPhotoAlbum]>, Never>] = [:]

    @MainActor private var photoSyncTasks: [String: Task<Void, Never>] = [:]
    @MainActor private var photoRequests: [String: (id: UUID, task: Task<Void, Error>)] = [:]
    @MainActor private var albumRequests: [String: UUID] = [:]
    /// Listing activity is separate from cached results so refreshes can keep their content visible.
    @MainActor let loadingAccounts = CurrentValueSubject<Set<String>, Never>([])
    // Successful server renames awaiting an authoritative album-list response.
    @MainActor private var pendingRenames: [String: [String: String]] = [:]
    /// The photo picked as each folder's cover, saved across launches: picking it lists the whole
    /// folder, seconds for thousands of photos. Keyed by folder, with the etag it was picked for.
    @MainActor private var folderCoverIds: [String: [String]] = NCPreferences().photoFolderCovers
    /// Each album and place as the server listed it since launch, with its photo count and last photo.
    /// An edit drops the album, so its photos are read again the next time it opens.
    @MainActor private var listedAlbums: [String: NKPhotoAlbum] = [:]
    /// The last listing of each folder of the Folders view, shown at once when it opens again.
    @MainActor private var photoFolders: [String: (folders: [NKPhotoFolderItem], photos: [AlbumPhoto])] = [:]
    /// By account, the tags, places and folders emptied on this device while the deletions wait in the queue.
    @MainActor private var emptied: [String: Set<String>] = [:]

    private init() {
        // Others may add photos while the app sits in the background: read albums again after it.
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                AlbumsManager.shared.listedAlbums.removeAll()
            }
        }
    }

    func albumsPublisher(for account: String) -> AnyPublisher<LoadableState<[NKPhotoAlbum]>, Never> {
        albumsSubject(for: account).eraseToAnyPublisher()
    }

    func syncAlbums(for account: String) {
        Task { @MainActor in
            _ = try? await refreshAlbums(for: account)
        }
    }

    /// Reads the account's albums from the server; throws when the list fails, unlike `syncAlbums`.
    @MainActor
    func refreshAlbums(for account: String) async throws -> [NKPhotoAlbum] {
        let subject = albumsSubject(for: account)
        let database = NCManageDatabase.shared
        // An empty cache is not a result yet: show the loading state, and an error if the list fails.
        subject.send(Self.cachedState(database.getAlbums(account: account)) ?? .loading)

        let request = UUID()
        albumRequests[account] = request
        loadingAccounts.send(loadingAccounts.value.union([account]))
        photoSyncTasks[account]?.cancel()
        defer {
            if albumRequests[account] == request {
                albumRequests[account] = nil
                loadingAccounts.send(loadingAccounts.value.subtracting([account]))
            }
        }

        do {
            let ownAlbums: [NKPhotoAlbum] = try await withCheckedThrowingContinuation { continuation in
                NextcloudKit.shared.fetchAllAlbums(for: account) { continuation.resume(with: $0) }
            }
            // A failed shared list keeps the cached shared albums and does not hide the user's own.
            let listedSharedAlbums: [NKPhotoAlbum]? = await withCheckedContinuation { continuation in
                NextcloudKit.shared.fetchAllAlbums(for: account, collection: .sharedAlbums) {
                    continuation.resume(returning: try? $0.get())
                }
            }
            let albums = ownAlbums + (listedSharedAlbums ?? database.getAlbums(account: account)?.filter(\.isShared) ?? [])
            guard albumRequests[account] == request else { throw CancellationError() }
            guard database.getTableAccount(predicate: NSPredicate(format: "account == %@", account)) != nil else {
                subject.send(.idle)
                throw CancellationError()
            }

            // Apply server-confirmed renames before reconciling the list to keep cached photos.
            for (previousHref, name) in pendingRenames[account] ?? [:] {
                if let renamed = albums.first(where: { $0.account == account && $0.name == name }) {
                    database.updateAlbum(renamed, previousHref: previousHref)
                    pendingRenames[account]?[previousHref] = nil
                }
            }
            // Only albums that changed need their photos listed again: one request each, plus one per new photo.
            let currentIds = database.albumIdsWithCurrentPhotos(albums)
            database.replaceAlbums(albums, account: account)
            // Saved shared albums kept after a failed request were not listed by the server.
            for album in ownAlbums + (listedSharedAlbums ?? []) {
                listedAlbums[album.id] = album
            }
            subject.send(.success(database.getAlbums(account: account) ?? albums))
            photoSyncTasks[account] = Task { @MainActor in
                for album in albums where !currentIds.contains(album.id) {
                    guard !Task.isCancelled else { return }
                    _ = try? await self.refreshAlbumPhotos(album)
                }
            }
            return albums
        } catch {
            // An obsolete response must not change the state of a newer refresh.
            guard albumRequests[account] == request, !(error is CancellationError) else { throw CancellationError() }
            let error = (error as? NKError) ?? NKError(error: error)
            subject.send(Self.cachedState(database.getAlbums(account: account)) ?? .failure(error))
            throw error
        }
    }

    /// The places the Photos app groups the account's photos into, saved so they can be shown offline.
    @MainActor
    func refreshPlaces(for account: String) async throws -> [NKPhotoAlbum] {
        let places: [NKPhotoAlbum] = try await withCheckedThrowingContinuation { continuation in
            NextcloudKit.shared.fetchAllAlbums(for: account, collection: .places) { continuation.resume(with: $0) }
        }
        NCManageDatabase.shared.replaceAlbums(places, account: account, places: true)
        for place in places {
            listedAlbums[place.id] = place
        }
        return places
    }

    @MainActor
    func renameAlbum(_ album: NKPhotoAlbum, to name: String) async throws -> NKPhotoAlbum {
        let _: String = try await withCheckedThrowingContinuation { continuation in
            NextcloudKit.shared.renameAlbum(account: album.account, from: album.name, to: name) {
                continuation.resume(with: $0)
            }
        }
        invalidatePhotoRequest(for: album)
        pendingRenames[album.account, default: [:]][album.href] = name
        // The server has renamed it: a list that cannot be read now must not undo that here.
        let albums = try? await refreshAlbums(for: album.account)
        if let renamed = albums?.first(where: { $0.account == album.account && $0.name == name }) {
            return renamed
        }
        // Move the cached album to its new name now, so its screen keeps finding its photos.
        let renamed = self.album(album, renamedTo: name)
        NCManageDatabase.shared.updateAlbum(renamed, previousHref: album.href)
        return renamed
    }

    /// The album under its new name, until the server's list confirms it.
    private func album(_ album: NKPhotoAlbum, renamedTo name: String) -> NKPhotoAlbum {
        let hasTrailingSlash = album.href.hasSuffix("/")
        let path = hasTrailingSlash ? String(album.href.dropLast()) : album.href
        let parent = path.lastIndex(of: "/").map { String(path[...$0]) } ?? ""
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove("/")
        let encodedName = name.addingPercentEncoding(withAllowedCharacters: allowed) ?? name
        return NKPhotoAlbum(account: album.account, href: parent + encodedName + (hasTrailingSlash ? "/" : ""),
                            lastPhotoId: album.lastPhotoId, itemCount: album.itemCount, location: album.location,
                            dateRange: album.dateRange, collaboratorList: album.collaboratorList)
    }

    /// Saves who the album is shared with and returns the album as the server now has it,
    /// including the token the server creates for a new public link.
    @MainActor
    func updateCollaborators(_ collaborators: [NKPhotoAlbumCollaborator], of album: NKPhotoAlbum) async throws -> NKPhotoAlbum {
        try await NextcloudKit.shared.updateAlbumCollaboratorsAsync(albumName: album.name, collaborators: collaborators, account: album.account)
        // The server has saved them: if its list cannot be read now, the next change must still start
        // from this list, or it would drop the people just added.
        var albums = try? await refreshAlbums(for: album.account)
        // A new public link gets its token from the server, and only this list returns it. Without it the
        // link can't be copied, and the next change would send it tokenless, replacing it with a new one.
        if albums == nil, collaborators.contains(where: { $0.kind == .link && $0.id.isEmpty }) {
            albums = try? await refreshAlbums(for: album.account)
        }
        if let updated = albums?.first(where: { $0.href == album.href }) {
            return updated
        }
        // Still unknown: show the new link as not there yet rather than keep it tokenless.
        return NKPhotoAlbum(account: album.account, href: album.href, lastPhotoId: album.lastPhotoId,
                            itemCount: album.itemCount, location: album.location, dateRange: album.dateRange,
                            collaboratorList: collaborators.filter { $0.kind != .link || !$0.id.isEmpty })
    }

    /// The detail screen and background synchronization share the same persistence path.
    @MainActor
    func refreshAlbumPhotos(_ album: NKPhotoAlbum) async throws -> [AlbumPhoto] {
        if let existing = photoRequests[album.id] {
            try await existing.task.value
            return try cachedPhotos(for: album)
        }
        let request = UUID()
        let task = Task { @MainActor in
            try await self.fetchAndSaveAlbumPhotos(album)
        }
        photoRequests[album.id] = (request, task)
        defer {
            if photoRequests[album.id]?.id == request { photoRequests[album.id] = nil }
        }
        try await task.value
        return try cachedPhotos(for: album)
    }

    @MainActor
    private func fetchAndSaveAlbumPhotos(_ album: NKPhotoAlbum) async throws {
        let metadatas = try await fetchAlbumMetadatas(album)
        try Task.checkCancellation()
        NCManageDatabase.shared.replaceAlbumPhotos(metadatas, album: album)
    }

    /// The album's photos as the account's own files, added to the cache when missing.
    @MainActor
    private func fetchAlbumMetadatas(_ album: NKPhotoAlbum) async throws -> [tableMetadata] {
        let listed: [NKFile] = try await withCheckedThrowingContinuation { continuation in
            NextcloudKit.shared.fetchAlbumPhotos(for: album.name, account: album.account, collection: album.collection) { result in
                continuation.resume(with: result)
            }
        }
        try Task.checkCancellation()
        var seenFileIds: Set<String> = []
        let files = listed.filter {
            $0.account == album.account && !$0.directory && !$0.fileId.isEmpty && seenFileIds.insert($0.fileId).inserted
        }
        let cached = await NCManageDatabase.shared.getMetadatasAsync(
            predicate: NSPredicate(format: "account == %@ AND fileId IN %@", album.account, Array(seenFileIds))
        )
        var metadatasByFileId = Dictionary(cached.map { ($0.fileId, $0) }, uniquingKeysWith: { first, _ in first })
        let missing = files.filter { metadatasByFileId[$0.fileId] == nil }
        let instanceId = album.isShared && !missing.isEmpty ? await instanceId(for: album.account) : nil

        // Album entries carry no path: each missing photo costs a request, so send several at once.
        // Realm objects are not Sendable: the tasks return only the ocId of the metadata they saved.
        // A photo that cannot be read now is left out, not the whole album: it is tried again next time.
        let fetchedOcIds = await withTaskGroup(of: String?.self) { group in
            var pending = missing.makeIterator()
            var ocIds: [String] = []
            for _ in 0..<max(1, NCBrandOptions.shared.httpMaximumConnectionsPerHost) {
                guard let file = pending.next() else { break }
                group.addTask { try? await self.metadata(for: file, in: album, instanceId: instanceId).ocId }
            }
            while let ocId = await group.next() {
                if let ocId {
                    ocIds.append(ocId)
                }
                if !Task.isCancelled, let file = pending.next() {
                    group.addTask { try? await self.metadata(for: file, in: album, instanceId: instanceId).ocId }
                }
            }
            return ocIds
        }
        if !fetchedOcIds.isEmpty {
            let fetched = await NCManageDatabase.shared.getMetadatasAsync(
                predicate: NSPredicate(format: "ocId IN %@", fetchedOcIds)
            )
            for metadata in fetched {
                metadatasByFileId[metadata.fileId] = metadata
            }
        }
        try Task.checkCancellation()
        return files.compactMap { metadatasByFileId[$0.fileId] }
    }

    /// An album's or a place's last photo, the one the Photos app shows as its cover,
    /// read on its own instead of listing every photo the album holds.
    func lastPhoto(of album: NKPhotoAlbum) async -> tableMetadata? {
        guard let lastPhotoId = album.lastPhotoId, !lastPhotoId.isEmpty, lastPhotoId != "-1" else { return nil }
        return await cachedMetadata(fileId: lastPhotoId, account: album.account)
    }

    // MARK: - Adding photos

    /// Copies the photos into the album, showing an error for each one that fails.
    /// Returns whether at least one was added; the album's cached photos are then out of date.
    @MainActor
    func addPhotos(_ ocIds: [String], to album: NKPhotoAlbum, windowScene: UIWindowScene?) async -> Bool {
        // Send several copies at once, as many as the server accepts in parallel.
        let added = await withTaskGroup(of: Bool.self) { group in
            var pending = ocIds.makeIterator()
            var added = false
            for _ in 0..<max(1, NCBrandOptions.shared.httpMaximumConnectionsPerHost) {
                guard let ocId = pending.next() else { break }
                group.addTask { await self.addPhoto(ocId, to: album, windowScene: windowScene) }
            }
            while let result = await group.next() {
                added = added || result
                if let ocId = pending.next() {
                    group.addTask { await self.addPhoto(ocId, to: album, windowScene: windowScene) }
                }
            }
            return added
        }
        if added {
            invalidatePhotoRequest(for: album)
        }
        return added
    }

    private func addPhoto(_ ocId: String, to album: NKPhotoAlbum, windowScene: UIWindowScene?) async -> Bool {
        guard let metadata = await NCManageDatabase.shared.getMetadataFromOcIdAsync(ocId) else {
            await showErrorBanner(windowScene: windowScene, text: "_media_not_available_")
            return false
        }
        let result: Result<String, NKError> = await withCheckedContinuation { continuation in
            NextcloudKit.shared.copyPhotoToAlbum(account: album.account,
                                                 sourcePath: metadata.serverUrlFileName,
                                                 albumName: album.name,
                                                 fileName: metadata.fileName,
                                                 collection: album.collection) {
                continuation.resume(returning: $0)
            }
        }
        switch result {
        case .success:
            return true
        case .failure(let error):
            await showErrorBanner(windowScene: windowScene, error: error)
            return false
        }
    }

    /// Why a name cannot be used for an album, or nil when it can.
    static func albumNameError(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return NSLocalizedString("_albums_list_album_name_validation_nonempty_", comment: "")
        } else if trimmed.count < 3 {
            return NSLocalizedString("_albums_list_album_name_validation_min_length_", comment: "")
        } else if trimmed.count > 30 {
            return NSLocalizedString("_albums_list_album_name_validation_max_length_", comment: "")
        } else if trimmed.contains("/") || trimmed.contains("\\") {
            return NSLocalizedString("_albums_list_album_name_validation_specials_", comment: "")
        }
        return nil
    }

    // MARK: - Tags

    /// The tags assigned to at least one of the account's images, as the Photos app lists them.
    @MainActor
    func fetchImageTags(for account: String) async throws -> [NKTag] {
        let result = await NextcloudKit.shared.getImageTags(account: account)
        guard result.error == .success, let tags = result.tags else { throw result.error }
        return tags
    }

    /// The account's photos and videos with a tag, added to the cache so the viewer can open them.
    @MainActor
    func fetchTagPhotos(_ tag: NKTag, account: String) async throws -> [AlbumPhoto] {
        let result = await NextcloudKit.shared.getFiles(taggedWith: tag.id, account: account)
        guard result.error == .success, let files = result.files else { throw result.error }
        // The server answers files of every type with the tag.
        let media = files.filter {
            $0.classFile == NKTypeClassFile.image.rawValue || $0.classFile == NKTypeClassFile.video.rawValue
        }
        var metadatas: [tableMetadata] = []
        for file in media {
            metadatas.append(await NCManageDatabaseCreateMetadata().convertFileToMetadataAsync(file))
        }
        await NCManageDatabase.shared.addMetadatasAsync(metadatas)
        return metadatas.map { AlbumPhoto(metadata: $0) }
    }

    /// The photo the server picks as a tag's cover, from the cache or else from the server.
    func tagCover(_ tag: NKTag, account: String) async -> tableMetadata? {
        guard let fileId = tag.referenceFileId,
              let metadata = await cachedMetadata(fileId: fileId, account: account),
              // A photo deleted here is no cover, also while the server still names it.
              metadata.status != NCGlobal.shared.metadataStatusWaitDelete else { return nil }
        return metadata
    }

    // MARK: - Emptied on this device

    /// Remembers that the last photo of a tag, a place or a folder was deleted here. A deletion is queued,
    /// so that it also works offline: until it is done, the server still lists what was emptied.
    @MainActor
    func markEmptied(_ key: String, account: String) {
        emptied[account, default: []].insert(key)
    }

    /// What the lists leave out although the server names it. Forgotten once no deletion of the account
    /// waits in the queue, when the server's answer is right again.
    @MainActor
    func emptiedKeys(account: String) async -> Set<String> {
        guard let keys = emptied[account], !keys.isEmpty else { return [] }
        let queued = await NCManageDatabase.shared.getMetadatasAsync(
            predicate: NSPredicate(format: "account == %@ AND status == %d", account, NCGlobal.shared.metadataStatusWaitDelete)
        )
        guard !queued.isEmpty else {
            emptied[account] = nil
            return []
        }
        return keys
    }

    // MARK: - Folders

    /// A folder as the Folders view of the Photos app shows it: its subfolders that hold photos
    /// or videos, sorted by name, and its photos and videos, added to the cache so the viewer can open them.
    /// `shared` lists what other users shared instead of the account's own files, as Shared with you does.
    @MainActor
    func fetchPhotoFolder(_ path: String, shared: Bool, account: String) async throws -> (folders: [NKPhotoFolderItem], photos: [AlbumPhoto]) {
        let result = await NextcloudKit.shared.getPhotoFolder(path: path, shared: shared, account: account)
        guard result.error == .success, let items = result.items else { throw result.error }
        let folders = items.filter(\.isFolder)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let media = items.filter { !$0.isFolder }
        let mediaIds = Set(media.map(\.fileId))
        let key = photoFolderKey(path, shared: shared, account: account)
        guard !mediaIds.isEmpty else {
            photoFolders[key] = (folders, [])
            return (folders, [])
        }

        let session = NCSession.shared.getSession(account: account)
        let serverUrl = NCUtilityFileSystem().getHomeServer(session: session) + (path == "/" ? "" : path)

        // Photos already saved in this folder with the same etag have not changed: then the folder
        // need not be listed again, which for thousands of photos takes seconds.
        let saved = await NCManageDatabase.shared.getMetadatasAsync(
            predicate: NSPredicate(format: "account == %@ AND serverUrl == %@ AND fileId IN %@", account, serverUrl, Array(mediaIds))
        )
        let savedById = Dictionary(saved.map { ($0.fileId, $0) }, uniquingKeysWith: { first, _ in first })
        let unchanged = media.compactMap { item -> tableMetadata? in
            guard let etag = item.etag, let metadata = savedById[item.fileId],
                  Self.sameEtag(metadata.etag, etag) else { return nil }
            return metadata
        }
        if unchanged.count == media.count {
            let photos = unchanged.map { AlbumPhoto(metadata: $0) }
            photoFolders[key] = (folders, photos)
            return (folders, photos)
        }

        // The Photos endpoint names the photos; one listing of the folder describes them all.
        let listing = await NextcloudKit.shared.readFileOrFolderAsync(serverUrlFileName: serverUrl, depth: "1", account: account)
        guard listing.error == .success, let files = listing.files else { throw listing.error }
        var metadatas: [tableMetadata] = []
        for file in files where mediaIds.contains(file.fileId) {
            metadatas.append(await NCManageDatabaseCreateMetadata().convertFileToMetadataAsync(file))
        }
        await NCManageDatabase.shared.addMetadatasAsync(metadatas)
        let photos = metadatas.map { AlbumPhoto(metadata: $0) }
        photoFolders[key] = (folders, photos)
        return (folders, photos)
    }

    /// The folder as it was last read in this session or, the first time, the photos and videos
    /// saved in it, to show while it is read again.
    @MainActor
    func cachedPhotoFolder(_ path: String, shared: Bool, account: String) async -> (folders: [NKPhotoFolderItem], photos: [AlbumPhoto])? {
        if let cached = photoFolders[photoFolderKey(path, shared: shared, account: account)] {
            return cached
        }
        let session = NCSession.shared.getSession(account: account)
        let serverUrl = NCUtilityFileSystem().getHomeServer(session: session) + (path == "/" ? "" : path)
        let saved = await NCManageDatabase.shared.getMetadatasAsync(
            predicate: NSPredicate(format: "account == %@ AND serverUrl == %@ AND classFile IN %@",
                                   account, serverUrl, [NKTypeClassFile.image.rawValue, NKTypeClassFile.video.rawValue])
        )
        // The folder holds both the account's own files and what others shared: show only this view's.
        let photos = saved.filter { ($0.ownerId.isEmpty || $0.ownerId == session.userId) != shared }
        return photos.isEmpty ? nil : ([], photos.map { AlbumPhoto(metadata: $0) })
    }

    private func photoFolderKey(_ path: String, shared: Bool, account: String) -> String {
        "\(account)-\(shared)-\(path)"
    }

    /// Etags compared without the quotes some responses keep around them.
    private static func sameEtag(_ lhs: String, _ rhs: String) -> Bool {
        let quotes = CharacterSet(charactersIn: "\"")
        return lhs.trimmingCharacters(in: quotes) == rhs.trimmingCharacters(in: quotes)
    }

    /// A folder's cover: its first photo, or else the first photo of its first subfolder, as the web does.
    /// The pick is kept until the folder's etag changes.
    @MainActor
    func folderCover(_ folder: NKPhotoFolderItem, shared: Bool, account: String) async -> tableMetadata? {
        let key = folderCoverKey(folder, shared: shared, account: account)
        let folderKey = photoFolderKey(folder.path, shared: shared, account: account)
        if let saved = folderCoverIds[folderKey], saved.count == 2, saved[0] == key {
            return await cachedMetadata(fileId: saved[1], account: account)
        }
        let result = await NextcloudKit.shared.getPhotoFolder(path: folder.path, shared: shared, account: account)
        guard result.error == .success, let items = result.items else { return nil }
        var photo = items.first { !$0.isFolder }
        if photo == nil, let subfolder = items.first(where: \.isFolder) {
            photo = await NextcloudKit.shared.getPhotoFolder(path: subfolder.path, shared: shared, account: account).items?.first { !$0.isFolder }
        }
        guard let photo else { return nil }
        // One entry per folder: a new etag replaces the old pick.
        folderCoverIds[folderKey] = [key, photo.fileId]
        NCPreferences().photoFolderCovers = folderCoverIds
        return await cachedMetadata(fileId: photo.fileId, account: account)
    }

    /// Identifies a folder's cover: a change inside the folder changes its etag, and so the cover.
    func folderCoverKey(_ folder: NKPhotoFolderItem, shared: Bool, account: String) -> String {
        "folderCover-\(account)-\(shared)-\(folder.path)-\(folder.etag ?? folder.fileId)"
    }

    /// The file with this id, from the cache or else from the server.
    private func cachedMetadata(fileId: String, account: String) async -> tableMetadata? {
        if let cached = await NCManageDatabase.shared.getMetadataAsync(
            predicate: NSPredicate(format: "account == %@ AND fileId == %@", account, fileId)
        ) {
            return cached
        }
        let result = await NextcloudKit.shared.getFileFromFileIdAsync(fileId: fileId, account: account)
        guard result.error == .success, let file = result.file else { return nil }
        let metadata = await NCManageDatabaseCreateMetadata().convertFileToMetadataAsync(file)
        guard !metadata.ocId.isEmpty else { return nil }
        await NCManageDatabase.shared.addMetadataAsync(metadata)
        return metadata
    }

    /// The account's own file behind an album entry, added to the cache.
    /// Album DAV paths must never replace the original file's path in tableMetadata.
    private func metadata(for file: NKFile, in album: NKPhotoAlbum, instanceId: String?) async throws -> tableMetadata {
        let result = await NextcloudKit.shared.getFileFromFileIdAsync(fileId: file.fileId, account: album.account)
        guard result.error == .success else { throw result.error }
        let original: NKFile
        if let found = result.file, found.account == album.account, found.fileId == file.fileId {
            original = found
        } else if album.isShared, let instanceId {
            // Another user's photo is not among the account's files: it can only be read
            // through the album, whose DAV entries carry no ocId.
            var albumFile = file
            albumFile.ocId = NCUtility().paddedFileId(file.fileId) + instanceId
            original = albumFile
        } else {
            throw NKError.invalidData
        }
        let metadata = await NCManageDatabaseCreateMetadata().convertFileToMetadataAsync(original)
        guard !metadata.ocId.isEmpty else { throw NKError.invalidData }
        await NCManageDatabase.shared.addMetadataAsync(metadata)
        return metadata
    }

    /// The server's ocId suffix, from a cached file of the account or from its home folder.
    private func instanceId(for account: String) async -> String? {
        let utility = NCUtility()
        if let cached = await NCManageDatabase.shared.getMetadataAsync(predicate: NSPredicate(format: "account == %@ AND ocId CONTAINS %@", account, "oc")),
           let instanceId = utility.splitOcId(cached.ocId).instanceId {
            return instanceId
        }
        let session = NCSession.shared.getSession(account: account)
        let home = NCUtilityFileSystem().getHomeServer(session: session)
        let result = await NextcloudKit.shared.readFileOrFolderAsync(serverUrlFileName: home, depth: "0", account: account)
        return result.files?.first.flatMap { utility.splitOcId($0.ocId).instanceId }
    }

    @MainActor
    private func cachedPhotos(for album: NKPhotoAlbum) throws -> [AlbumPhoto] {
        guard let cached = NCManageDatabase.shared.getAlbumPhotos(album: album) else {
            throw NKError.invalidData
        }
        return cached.map { AlbumPhoto(metadata: $0) }
    }

    @MainActor
    func invalidatePhotoRequest(for album: NKPhotoAlbum) {
        // Called after a successful edit: a list response started before that edit
        // must not restore a deleted album or its old name/count.
        albumRequests[album.account] = nil
        loadingAccounts.send(loadingAccounts.value.subtracting([album.account]))
        photoRequests[album.id]?.task.cancel()
        photoRequests[album.id] = nil
        listedAlbums[album.id] = nil
    }

    /// The album as the server last listed it since launch, or nil if it was not listed or was edited since.
    @MainActor
    func listedAlbum(id: String) -> NKPhotoAlbum? {
        listedAlbums[id]
    }

    /// Cached albums to show, or nil when none are cached.
    private static func cachedState(_ albums: [NKPhotoAlbum]?) -> LoadableState<[NKPhotoAlbum]>? {
        guard let albums, !albums.isEmpty else { return nil }
        return .success(albums)
    }

    private func albumsSubject(for account: String) -> CurrentValueSubject<LoadableState<[NKPhotoAlbum]>, Never> {
        lock.lock()
        defer { lock.unlock() }

        if let albumsSubject = albumsSubjects[account] {
            return albumsSubject
        }

        let cached = NCManageDatabase.shared.getAlbums(account: account)
        let initialState: LoadableState<[NKPhotoAlbum]> = Self.cachedState(cached) ?? .idle
        let albumsSubject = CurrentValueSubject<LoadableState<[NKPhotoAlbum]>, Never>(initialState)
        albumsSubjects[account] = albumsSubject
        return albumsSubject
    }
}
