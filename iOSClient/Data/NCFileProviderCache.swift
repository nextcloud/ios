// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Benjamin Eberhardt
// SPDX-License-Identifier: GPL-3.0-or-later

import CryptoKit
import Foundation
import NextcloudKit
import RealmSwift

/// The Files view of one account's cache. Use a frozen Realm for listings passed between queues.
struct NCFileProviderCache {
    let session: NCSession.Session
    let showHidden: Bool

    var home: String { NCUtilityFileSystem().getHomeServer(session: session) }

    /// File Provider can keep several domains open at once. Only the default location
    /// without a domain identifier follows the active account in the main app.
    static func resolveSession(for domainIdentifier: String?, in realm: Realm) -> NCSession.Session? {
        let accounts = realm.objects(tableAccount.self)
        let match = accounts.first { account in
            guard let domainIdentifier else { return account.active }
            guard let host = NSURL(string: account.urlBase)?.host else { return false }
            return domainIdentifier == "\(account.userId) (\(host))"
        }
        guard let match else { return nil }
        return NCSession.Session(account: match.account, urlBase: match.urlBase, user: match.user, userId: match.userId)
    }

    private func visible(_ metadata: tableMetadata) -> Bool {
        metadata.account == session.account && !metadata.e2eEncrypted &&
            metadata.fileName != NextcloudKit.shared.nkCommonInstance.rootFileName &&
            (showHidden || (!metadata.hidden && !metadata.fileName.hasPrefix("."))) &&
            !(metadata.isVideo && !metadata.livePhotoFile.isEmpty)
    }

    /// Missing ancestors are for navigation only. Never persist these identifiers or pass them to DAV.
    static let pathPrefix = "offline-path-"

    private func pathIdentifier(_ url: String) -> String {
        let digest = SHA256.hash(data: Data((session.account + "\0" + url).utf8))
        return Self.pathPrefix + digest.map { String(format: "%02x", $0) }.joined()
    }

    private func offlinePaths(in realm: Realm) -> Set<String> {
        let account = session.account
        let home = self.home
        var paths = Set<String>()
        var visited = Set<String>()
        func include(_ path: String) {
            guard path.hasPrefix(home + "/"), visited.insert(path).inserted else { return }
            let components = path.dropFirst(home.count + 1).split(separator: "/", omittingEmptySubsequences: false)
            guard components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && (showHidden || !$0.hasPrefix(".")) }) else { return }
            var url = home
            for name in components {
                url += "/" + String(name)
                paths.insert(url)
            }
        }

        for local in realm.objects(tableLocalFile.self).filter("account == %@ AND offline == true", account) {
            if let file = realm.object(ofType: tableMetadata.self, forPrimaryKey: local.ocId),
               file.status != NCGlobal.shared.metadataStatusWaitDelete, visible(file) {
                include(file.serverUrl)
            }
        }
        for directory in realm.objects(tableDirectory.self).filter("account == %@ AND offline == true", account) {
            include(directory.serverUrl)
        }
        guard !paths.isEmpty else { return paths }
        // Do not recreate an excluded subtree through the path of a descendant.
        let excluded = realm.objects(tableMetadata.self).filter("account == %@ AND directory == true AND (e2eEncrypted == true OR hidden == true)", account)
        for folder in excluded where folder.e2eEncrypted || !showHidden {
            let url = NCUtilityFileSystem().createServerUrl(serverUrl: folder.serverUrl, fileName: folder.fileName)
            paths = paths.filter { $0 != url && !$0.hasPrefix(url + "/") }
        }
        return paths
    }

    private func folder(at url: String, in realm: Realm) -> tableMetadata? {
        guard url.hasPrefix(home + "/"), let slash = url.lastIndex(of: "/") else { return nil }
        let parent = String(url[..<slash])
        let name = String(url[url.index(after: slash)...])
        if let row = realm.objects(tableMetadata.self)
            .filter("account == %@ AND serverUrl == %@ AND fileName == %@", session.account, parent, name).first {
            return row.directory && visible(row) ? row.detachedCopy() : nil
        }
        let folder = NCManageDatabaseCreateMetadata().createMetadataDirectory(
            fileName: name, ocId: pathIdentifier(url), serverUrl: parent, session: session)
        folder.fileName = name
        folder.fileNameView = name
        folder.serverUrlFileName = url
        folder.placeholder = true
        return folder
    }

    func metadata(for identifier: String, in realm: Realm) -> tableMetadata? {
        if identifier.hasPrefix(Self.pathPrefix) {
            guard let path = offlinePaths(in: realm).first(where: { pathIdentifier($0) == identifier }),
                  let item = folder(at: path, in: realm), item.ocId == identifier else { return nil }
            return item
        }
        guard let item = realm.object(ofType: tableMetadata.self, forPrimaryKey: identifier), visible(item),
              item.serverUrl == home || item.serverUrl.hasPrefix(home + "/") else { return nil }
        return item.detachedCopy()
    }

    /// The caller handles the root container, which has a system-defined identifier.
    func parent(of item: tableMetadata, in realm: Realm) -> String? {
        guard item.account == session.account else { return nil }
        if let directory = realm.objects(tableDirectory.self)
            .filter("account == %@ AND serverUrl == %@", session.account, item.serverUrl).first,
           let row = realm.object(ofType: tableMetadata.self, forPrimaryKey: directory.ocId),
           row.directory, visible(row), row.serverUrlFileName == item.serverUrl {
            return row.ocId
        }
        guard let parent = folder(at: item.serverUrl, in: realm) else { return nil }
        if parent.ocId.hasPrefix(Self.pathPrefix) && !offlinePaths(in: realm).contains(item.serverUrl) { return nil }
        return parent.ocId
    }

    func children(at url: String, in realm: Realm) -> [tableMetadata] {
        guard url == home || url.hasPrefix(home + "/") else { return [] }
        let rows = realm.objects(tableMetadata.self).filter("account == %@ AND serverUrl == %@", session.account, url)
        var children: [tableMetadata] = []
        var names = Set<String>()
        for row in rows {
            names.insert(row.fileName)
            guard visible(row), row.status != NCGlobal.shared.metadataStatusWaitDelete else { continue }
            children.append(row)
        }

        // A pin belongs to the leaf. Its parents need neither an offline flag nor a tableDirectory row.
        let prefix = url + "/"
        for path in offlinePaths(in: realm) where path.hasPrefix(prefix) {
            let name = String(path.dropFirst(prefix.count))
            guard !name.contains("/"), !names.contains(name), let child = folder(at: path, in: realm) else { continue }
            children.append(child)
        }
        return children
    }
}

extension NCFileProviderCache {
    /// Fields used to notify Files of changes to a visible item.
    struct Version: Equatable, Sendable {
        let name: String
        let etag: String
        let date: Date?
        let size: Int64
        let status: Int
        let transfer: String
        let edited: Bool
        let locked: Bool

        init(_ row: tableMetadata) {
            name = row.fileNameView
            etag = row.etag
            date = row.placeholder ? nil : row.date as Date
            size = row.size
            status = row.status
            transfer = row.session
            edited = row.edited
            locked = row.lock
        }
    }

    typealias Snapshot = [String: Version]

    static func snapshot(_ items: [tableMetadata]) -> Snapshot {
        Dictionary(uniqueKeysWithValues: items.map { ($0.ocId, Version($0)) })
    }

    /// Compare by ID against the frozen Realm from before the request. The visible
    /// listing omits hidden rows and cannot include items moving in from other folders.
    /// Look up only the IDs involved in this refresh, even for large accounts.
    func apply(_ listing: NCFileProviderListing, baseline: Realm, in realm: Realm) -> Bool {
        guard baseline.isFrozen, listing.complete, listing.account == session.account, let folder = listing.folder else { return false }
        let url = listing.url
        let home = self.home

        func unchanged(_ current: tableMetadata) -> Bool {
            guard current.account == session.account, current.status == NCGlobal.shared.metadataStatusNormal,
                  !current.edited, current.session.isEmpty,
                  let before = baseline.object(ofType: tableMetadata.self, forPrimaryKey: current.ocId) else { return false }
            return before.account == current.account && before.serverUrl == current.serverUrl &&
                before.serverUrlFileName == current.serverUrlFileName && before.fileName == current.fileName &&
                before.directory == current.directory && before.favorite == current.favorite &&
                before.hidden == current.hidden && before.e2eEncrypted == current.e2eEncrypted &&
                before.livePhotoFile == current.livePhotoFile && Version(before) == Version(current)
        }

        func canWrite(_ incoming: tableMetadata) -> Bool {
            guard let current = realm.object(ofType: tableMetadata.self, forPrimaryKey: incoming.ocId) else {
                // A concurrent deletion must not be undone by this response.
                return baseline.object(ofType: tableMetadata.self, forPrimaryKey: incoming.ocId) == nil
            }
            // A different DAV parent is a remote move only if the local parent has not changed.
            return (current.serverUrl == home || current.serverUrl.hasPrefix(home + "/")) && unchanged(current)
        }

        guard url == home || url.hasPrefix(home + "/") else { return false }
        // A parent refresh may have updated this folder's ETag during the request.
        // Only require an unchanged folder record if we actually have to write it.
        let needsDirectory = realm.object(ofType: tableDirectory.self, forPrimaryKey: folder.ocId) == nil
        guard !needsDirectory || canWrite(folder) else { return false }
        if url != home {
            guard let current = realm.object(ofType: tableMetadata.self, forPrimaryKey: folder.ocId),
                  current.serverUrl == folder.serverUrl, current.fileName == folder.fileName,
                  current.directory, visible(current), current.status == NCGlobal.shared.metadataStatusNormal,
                  !current.edited, current.session.isEmpty else { return false }
        } else if let current = realm.object(ofType: tableMetadata.self, forPrimaryKey: folder.ocId) {
            guard current.account == session.account, current.serverUrl == home, current.fileName == folder.fileName else { return false }
        }
        let rows = realm.objects(tableMetadata.self).filter("account == %@ AND serverUrl == %@", session.account, url)
        var protectedNames = Set<String>()
        var obsolete: [tableMetadata] = []
        let incoming = Set(listing.children.map(\.ocId))

        for row in rows where row.ocId != folder.ocId {
            if !unchanged(row) {
                protectedNames.insert(row.fileName)
            } else if visible(row) && !incoming.contains(row.ocId) {
                obsolete.append(row)
            }
        }
        realm.delete(obsolete)
        // Browsing a child must not undo changes made to its entry by a concurrent parent refresh.
        if needsDirectory {
            NCManageDatabase.writeDirectory(metadata: folder.detachedCopy(), withEtag: true, in: realm)
        }
        for item in listing.children {
            guard !protectedNames.contains(item.fileName), canWrite(item) else { continue }
            if !visible(item) {
                // Preserve the main app's metadata for excluded files. If a folder just became
                // encrypted or hidden, keep its exclusion in the cache on subsequent reads.
                if let existing = realm.object(ofType: tableMetadata.self, forPrimaryKey: item.ocId) {
                    existing.e2eEncrypted = item.e2eEncrypted
                    existing.hidden = item.hidden || item.fileName.hasPrefix(".")
                    existing.livePhotoFile = item.livePhotoFile
                }
                continue
            }
            if item.directory {
                NCManageDatabase.writeDirectory(metadata: item.detachedCopy(), withEtag: true, in: realm)
            } else {
                realm.add(item.detachedCopy(), update: .all)
            }
        }
        return true
    }
}
