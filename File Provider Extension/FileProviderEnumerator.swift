// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2018 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit
import FileProvider
import RealmSwift
import NextcloudKit

class FileProviderEnumerator: NSObject, NSFileProviderEnumerator {
    private let enumeratedItemIdentifier: NSFileProviderItemIdentifier
    private let domain: NSFileProviderDomain?
    private let session: NCSession.Session?
    private let lock = NSLock()
    private var request: Task<Void, Never>?
    private var invalidated = false
    private var generation = UUID()
    private var anchor = NSFileProviderSyncAnchor(Data(UUID().uuidString.utf8))
    private var snapshot: NCFileProviderCache.Snapshot?
    private var serverUrl: String?

#if DEBUG
    private let paginateCount = 50
#else
    private let paginateCount = 200
#endif

    init(enumeratedItemIdentifier: NSFileProviderItemIdentifier, domain: NSFileProviderDomain?, session: NCSession.Session?) {
        self.enumeratedItemIdentifier = enumeratedItemIdentifier
        self.domain = domain
        self.session = session
        super.init()
    }

    func invalidate() {
        let pending = lock.withLock {
            invalidated = true
            defer { request = nil }
            return request
        }
        pending?.cancel()
    }

    func enumerateItems(for observer: NSFileProviderEnumerationObserver, startingAt page: NSFileProviderPage) {
        let id = UUID()
        let old = lock.withLock {
            let old = request
            generation = id
            request = Task {
                await self.enumerate(for: observer, generation: id)
            }
            return old
        }
        old?.cancel()
    }

    private func enumerate(for observer: NSFileProviderEnumerationObserver, generation: UUID) async {
        guard let session, !cancelled else {
            observer.finishEnumeratingWithError(NSFileProviderError(.notAuthenticated))
            return
        }
        if enumeratedItemIdentifier == .workingSet {
            var items: [NSFileProviderItemProtocol] = []
            var itemIdentifierMetadata: [NSFileProviderItemIdentifier: tableMetadata] = [:]

            // Tags
            if let tags = await NCManageDatabase.shared.getTagsAsync(predicate: NSPredicate(format: "account == %@", session.account)) {
                for tag in tags {
                    guard let metadata = await NCManageDatabase.shared.getMetadataFromOcIdAsync(tag.ocId), metadata.account == session.account else {
                        continue
                    }
                    itemIdentifierMetadata[fileProviderUtility().getItemIdentifier(metadata: metadata)] = metadata
                }
            }

            // Favorite
            FileProviderData.shared.listFavoriteIdentifierRank = await NCManageDatabase.shared.getTableMetadatasDirectoryFavoriteIdentifierRankAsync(account: session.account)
            for (identifier, _) in FileProviderData.shared.listFavoriteIdentifierRank {
                guard let metadata = await NCManageDatabase.shared.getMetadataFromOcIdAsync(identifier), metadata.account == session.account else {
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

            return
        }

        let cache = NCFileProviderCache(session: session, showHidden: NCPreferences().getShowHiddenFiles(account: session.account))
        let identifier = enumeratedItemIdentifier
        // Use the same read version for item resolution, the initial display and the
        // later conflict check. Never keep a Realm write open during the DAV request.
        guard let baseline = await NCManageDatabase.shared.core.performRealmReadAsync({ $0.freeze() }), !cancelled else {
            observer.finishEnumeratingWithError(NSFileProviderError(.serverUnreachable))
            return
        }
        let url: String
        if identifier == .rootContainer {
            url = cache.home
        } else if let item = cache.metadata(for: identifier.rawValue, in: baseline), item.directory {
            url = NCUtilityFileSystem().createServerUrl(serverUrl: item.serverUrl, fileName: item.fileName)
        } else {
            observer.finishEnumeratingWithError(NSFileProviderError(.noSuchItem))
            return
        }
        let cached = cache.children(at: url, in: baseline)
        let previous = NCFileProviderCache.snapshot(cached)
        let warm = !cached.isEmpty
        if warm {
            // Complete the request before even asking for capabilities. Files will receive
            // subsequent updates via its change observer, never a second completion.
            deliver(cached, at: url, to: observer)
        }

        guard !identifier.rawValue.hasPrefix(NCFileProviderCache.pathPrefix),
              let listing = await fetch(session: session, url: url), !cancelled,
              await save(listing, cache: cache, baseline: baseline, generation: generation),
              let current = await read(cache, at: url), !cancelled else {
            if !warm { observer.finishEnumeratingWithError(NSFileProviderError(.serverUnreachable)) }
            return
        }

        if !warm {
            deliver(current, at: url, to: observer)
        } else if previous != NCFileProviderCache.snapshot(current) {
            do {
                if let domain {
                    try await NSFileProviderManager(for: domain)?.signalEnumerator(for: identifier)
                } else {
                    try await NSFileProviderManager.default.signalEnumerator(for: identifier)
                }
            } catch {
                // The next enumeration will still read the committed listing.
                nkLog(debug: "File Provider: could not signal the refreshed folder")
            }
        }
    }

    private var cancelled: Bool {
        Task.isCancelled || lock.withLock { invalidated }
    }

    private func read(_ cache: NCFileProviderCache, at url: String) async -> [tableMetadata]? {
        await NCManageDatabase.shared.core.performRealmReadAsync { realm in
            cache.children(at: url, in: realm.freeze())
        }
    }

    private func deliver(_ rows: [tableMetadata], at url: String, to observer: NSFileProviderEnumerationObserver) {
        let versions = NCFileProviderCache.snapshot(rows)
        lock.withLock {
            snapshot = versions
            serverUrl = url
        }
        // Keep only one batch of detached items alive at a time in the extension.
        for start in stride(from: 0, to: rows.count, by: paginateCount) {
            let batch = rows[start..<min(start + paginateCount, rows.count)]
            autoreleasepool {
                observer.didEnumerate(batch.map { FileProviderItem(metadata: $0, parentItemIdentifier: enumeratedItemIdentifier) })
            }
        }
        observer.finishEnumerating(upTo: nil)
    }

    func enumerateChanges(for observer: NSFileProviderChangeObserver, from anchor: NSFileProviderSyncAnchor) {
        guard let session else {
            observer.finishEnumeratingWithError(NSFileProviderError(.notAuthenticated))
            return
        }
        let identifier = enumeratedItemIdentifier
        let (previous, url, currentAnchor) = lock.withLock { (snapshot, serverUrl, self.anchor) }
        guard identifier == .workingSet || (anchor == currentAnchor && previous != nil) else {
            // A new enumerator has no snapshot for an earlier extension process.
            observer.finishEnumeratingWithError(NSFileProviderError(.syncAnchorExpired))
            return
        }

        Task {
            var changes = FileProviderData.Changes()
            var next = previous
            if let url, let previous {
                let cache = NCFileProviderCache(session: session, showHidden: NCPreferences().getShowHiddenFiles(account: session.account))
                guard let rows = await read(cache, at: url), !cancelled else {
                    observer.finishEnumeratingWithError(NSFileProviderError(.serverUnreachable))
                    return
                }
                changes = FileProviderData.shared.takeChanges(account: session.account, container: identifier)
                let versions = NCFileProviderCache.snapshot(rows)
                for id in previous.keys where versions[id] == nil {
                    changes.deleted.insert(NSFileProviderItemIdentifier(id))
                }
                for row in rows where previous[row.ocId] != versions[row.ocId] {
                    let item = FileProviderItem(metadata: row, parentItemIdentifier: identifier)
                    changes.updated[item.itemIdentifier] = item
                }
                next = versions
            } else {
                changes = FileProviderData.shared.takeChanges(account: session.account, container: identifier)
            }
            let newAnchor = NSFileProviderSyncAnchor(Data(UUID().uuidString.utf8))
            lock.withLock {
                snapshot = next
                self.anchor = newAnchor
            }
            observer.didDeleteItems(withIdentifiers: Array(changes.deleted))
            observer.didUpdate(changes.updated.filter { !changes.deleted.contains($0.key) }.map(\.value))
            observer.finishEnumeratingChanges(upTo: newAnchor, moreComing: false)
        }
    }

    func currentSyncAnchor(completionHandler: @escaping (NSFileProviderSyncAnchor?) -> Void) {
        completionHandler(lock.withLock { anchor })
    }

    private func save(_ listing: NCFileProviderListing, cache: NCFileProviderCache, baseline: Realm, generation: UUID) async -> Bool {
        let account = cache.session.account
        return await NCManageDatabase.shared.core.performRealmWriteWithResultAsync { realm in
            guard self.lock.withLock({ !self.invalidated && self.generation == generation }),
                  realm.objects(tableAccount.self).filter("account == %@", account).first != nil else { return false }
            return cache.apply(listing, baseline: baseline, in: realm)
        } ?? false
    }

    private func fetch(session: NCSession.Session, url: String) async -> NCFileProviderListing? {
        guard !cancelled else { return nil }
        let paginate = await FileProviderData.shared.isPaginatedAvailabile(serverUrl: url, session: session)
        var listing = NCFileProviderListing(account: session.account, url: url)
        while !listing.complete {
            guard !cancelled else { return nil }
            let options = NKRequestOptions(paginate: paginate, paginateToken: listing.token,
                                           paginateOffset: listing.offset, paginateCount: paginateCount)
            // Filtering before counting would shift the DAV offset for every hidden item.
            let result = await NextcloudKit.shared.readFileOrFolderAsync(
                serverUrlFileName: url, depth: "1", showHiddenFiles: true, account: session.account, options: options)
            guard !cancelled, result.error == .success, let files = result.files,
                  let response = result.responseData?.response else { return nil }
            let (folder, children) = await NCManageDatabaseCreateMetadata().convertFilesToMetadatasAsync(files, serverUrlMetadataFolder: url)
            guard listing.append(folder: folder, children: children,
                                 paginated: response.value(forHTTPHeaderField: "X-NC-Paginate")?.lowercased() == "true",
                                 token: response.value(forHTTPHeaderField: "X-NC-Paginate-Token"),
                                 total: response.value(forHTTPHeaderField: "X-NC-Paginate-Total")) else { return nil }
        }
        return listing
    }
}
