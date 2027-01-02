// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2017 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import UIKit
import RealmSwift
import NextcloudKit
import CoreMedia
import Photos
import CommonCrypto

protocol DateCompareable {
    var dateKey: Date { get }
}

final class NCManageDatabase: @unchecked Sendable {
    static let shared = NCManageDatabase()

    internal let core: NCManageDatabaseCore
    internal let utilityFileSystem = NCUtilityFileSystem()

    /// Never used to read or write. While one Realm instance exists the database stays open,
    /// so each operation does not open and close the file again, which takes its file lock.
    /// Touch it only on `keepAliveQueue`.
    private var keepAliveRealm: Realm?
    /// Realm hands out the same instance to every caller on a thread. A queue of its own keeps
    /// this instance away from the other operations, which would read old data through it.
    private let keepAliveQueue = DispatchQueue(label: "com.nextcloud.realmKeepAliveQueue")

    init() {
        let dirGroup = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: NCBrandOptions.shared.capabilitiesGroup)
        let bundleUrl: URL = Bundle.main.bundleURL
        let bundlePathExtension: String = bundleUrl.pathExtension
        let isAppex: Bool = bundlePathExtension == "appex"

        self.core = NCManageDatabaseCore()

        // Disable file protection for directory DB
        if let folderPathURL = dirGroup?.appendingPathComponent(NCGlobal.shared.appDatabaseNextcloud) {
            let folderPath = folderPathURL.path
            do {
                try FileManager.default.setAttributes([FileAttributeKey.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: folderPath)
            } catch {
                nkLog(tag: NCGlobal.shared.logTagDatabase, emoji: .error, message: "Realm directory setAttributes error: \(error)")
            }
        }

        // Open Realm
        if isAppex {
            self.openRealmAppex()
        }
    }

    // MARK: -

    func openRealm() {
        let dirGroup = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: NCBrandOptions.shared.capabilitiesGroup)
        let databaseFileUrl = dirGroup?.appendingPathComponent(NCGlobal.shared.appDatabaseNextcloud + "/" + databaseName)
        let configuration = Realm.Configuration(fileURL: databaseFileUrl,
                                                schemaVersion: databaseSchemaVersion,
                                                migrationBlock: { migration, oldSchemaVersion in
            self.core.migrationSchema(migration, oldSchemaVersion)
        })
        Realm.Configuration.defaultConfiguration = configuration

        do {
            let realm = try Realm(configuration: configuration)
            if let url = realm.configuration.fileURL {
                nkLog(tag: NCGlobal.shared.logTagDatabase, emoji: .start, message: "Realm is located at: \(url.path)", consoleOnly: true)
            }
            keepRealmOpen()
        } catch let error {
            nkLog(tag: NCGlobal.shared.logTagDatabase, emoji: .error, message: "Realm open failed: \(error)")
            if let realmURL = databaseFileUrl {
                let filesToDelete = [
                    realmURL,
                    realmURL.appendingPathExtension("lock"),
                    realmURL.appendingPathExtension("note"),
                    realmURL.appendingPathExtension("management")
                ]

                for file in filesToDelete {
                    do {
                        try FileManager.default.removeItem(at: file)
                    } catch { }
                }
            }

            do {
                let realm = try Realm()
                if let url = realm.configuration.fileURL {
                    nkLog(tag: NCGlobal.shared.logTagDatabase, emoji: .start, message: "Realm is located at: \(url.path)", consoleOnly: true)
                }
                keepRealmOpen()
            } catch {
                nkLog(tag: NCGlobal.shared.logTagDatabase, emoji: .error, message: "Realm error: \(error)")
            }
        }
    }

    @discardableResult
    func openRealmBackground() -> Bool {
        let dirGroup = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: NCBrandOptions.shared.capabilitiesGroup)
        let databaseFileUrl = dirGroup?.appendingPathComponent(NCGlobal.shared.appDatabaseNextcloud + "/" + databaseName)
        let configuration = Realm.Configuration(fileURL: databaseFileUrl,
                                                schemaVersion: databaseSchemaVersion,
                                                migrationBlock: { migration, oldSchemaVersion in
            self.core.migrationSchema(migration, oldSchemaVersion)
        })
        Realm.Configuration.defaultConfiguration = configuration

        do {
            let realm = try Realm(configuration: configuration)
            if let url = realm.configuration.fileURL {
                nkLog(tag: NCGlobal.shared.logTagDatabase, emoji: .start, message: "Realm is located at: \(url.path)", consoleOnly: true)
            }
            keepRealmOpen()
            return true
        } catch {
            nkLog(tag: NCGlobal.shared.logTagDatabase, emoji: .error, message: "Realm error: \(error)")
            return false
        }
    }

    private func openRealmAppex() {
        guard let dirGroup = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: NCBrandOptions.shared.capabilitiesGroup) else {
            return
        }
        let databaseFileUrl = dirGroup.appendingPathComponent(NCGlobal.shared.appDatabaseNextcloud + "/" + databaseName)
        let objectTypes = [
            NCKeyValue.self, tableMetadata.self, tableMetadataTag.self, tableLocalFile.self,
            tableDirectory.self, tableTag.self, tableAccount.self,
            tableCapabilities.self, tableE2eEncryption.self, tableE2eEncryptionLock.self,
            tableE2eMetadata12.self, tableE2eMetadata.self, tableE2eUsers.self,
            tableE2eCounter.self, tableShare.self, tableChunk.self, tableAvatar.self,
            tableDashboardWidget.self, tableDashboardWidgetButton.self,
            NCDBLayoutForView.self, TableSecurityGuardDiagnostics.self, tableLivePhoto.self
        ]

        do {
            // Migration configuration
            let migrationCfg = Realm.Configuration(fileURL: databaseFileUrl,
                                                   schemaVersion: databaseSchemaVersion,
                                                   migrationBlock: { migration, oldSchemaVersion in
                self.core.migrationSchema(migration, oldSchemaVersion)
            })
            try autoreleasepool {
                _ = try Realm(configuration: migrationCfg)
            }

            // Runtime and default configuration
            let runtimeCfg = Realm.Configuration(fileURL: databaseFileUrl, schemaVersion: databaseSchemaVersion, objectTypes: objectTypes)
            Realm.Configuration.defaultConfiguration = runtimeCfg

            let realm = try Realm(configuration: runtimeCfg)
            if let url = realm.configuration.fileURL {
                nkLog(tag: NCGlobal.shared.logTagDatabase, emoji: .start, message: "Realm is located at: \(url.path)", consoleOnly: true)
            }
            // No keepRealmOpen() here: an extension that keeps the database open while the app
            // replaces the file in compactRealm() makes the next open in the app crash.
        } catch let error {
            nkLog(tag: NCGlobal.shared.logTagDatabase, emoji: .error, message: "Realm error: \(error)")
            isSuspendingDatabaseOperation = true
        }
    }

    // MARK: -

    /// Creates the instance that keeps the database open, once per process.
    private func keepRealmOpen() {
        keepAliveQueue.sync {
            guard keepAliveRealm == nil else {
                return
            }
            do {
                let realm = try Realm(queue: keepAliveQueue)
                // No refresh and no open read transaction, so no old version of the data is retained.
                realm.autorefresh = false
                realm.invalidate()
                keepAliveRealm = realm
            } catch {
                nkLog(tag: NCGlobal.shared.logTagDatabase, emoji: .error, message: "Realm keep open error: \(error)")
            }
        }
    }

    /// Forces a Realm flush by refreshing the latest state from disk.
    /// This ensures that the current thread has the most recent version
    /// of all committed transactions.
    func flushRealmAsync() async {
        await withCheckedContinuation { continuation in
            core.realmQueue.async(qos: .utility) {
                autoreleasepool {
                    do {
                        let realm = try Realm()
                        _ = realm.refresh()
                    } catch {
                        nkLog(tag: NCGlobal.shared.logTagDatabase, emoji: .error, message: "Realm flush error: \(error)")
                    }
                    continuation.resume()
                }
            }
        }
    }

    func clearTable(_ table: Object.Type, account: String? = nil) {
        core.performRealmWrite { realm in
            var results: Results<Object>
            if let account = account {
                results = realm.objects(table).filter("account == %@", account)
            } else {
                results = realm.objects(table)
            }

            realm.delete(results)
        }
    }

    func clearTableAsync(_ table: Object.Type, account: String? = nil) async {
        await core.performRealmWriteAsync { realm in
            var results: Results<Object>
            if let account = account {
                results = realm.objects(table).filter("account == %@", account)
            } else {
                results = realm.objects(table)
            }

            realm.delete(results)
        }
    }

    // MARK: - Clear cache

    // Every Realm table belongs to exactly one of the two lists below; `NCClearCacheTablesTests` fails otherwise.
    // To choose, ask:
    // 1. Is the server the source of truth, so the data can be downloaded again? Then it is a cache table.
    // 2. Does it describe data that Clear cache removes (downloaded files, previews)? Then it must be
    //    a cache table too, or clearing would leave it describing files that are gone.
    // 3. Is it work still to do, a record of work already done, or data that exists only on this device?
    //    Then it is kept: removing it would repeat or lose that work, or lose the user's data.
    // 4. Is it expensive to rebuild, and does it realign itself with the server as the app runs?
    //    Then it is kept, together with the tables that refer to it. Clear cache frees space, and emptying
    //    Realm tables frees none until the database is compacted.

    /// Tables that Clear cache empties.
    static var cacheTables: [Object.Type] {
        [
            // Downloaded files, and previews that could not be created: their files are removed.
            // The entries of files made available offline stay, see `clearDBCache()`.
            tableLocalFile.self, tableMediaPreviewBackfill.self,
            // Server data that is cheap to download again
            tableShare.self, TableDownloadLimit.self, tableTrash.self, tableRecommendedFiles.self,
            // Uploads in progress, cancelled before the cache is cleared
            tableChunk.self,
            // Other server data
            tableActivity.self, tableActivityLatestId.self, tableActivityPreview.self, tableActivitySubjectRich.self,
            tableAvatar.self, tableComments.self, tableDashboardWidget.self, tableDashboardWidgetButton.self,
            tableExternalSites.self, TableGroupfolders.self, TableGroupfoldersGroups.self, TableTeam.self,
            // Place names from the system geocoder
            tableGPS.self
        ]
    }

    /// Tables that Clear cache keeps.
    static var keptTables: [Object.Type] {
        [
            // Needed right away to talk to the server
            tableAccount.self, tableCapabilities.self,
            // Files and folders: rebuilding them means searching the whole Media library and reading the EXIF
            // of every photo again, and they realign with the server as folders and Media are loaded.
            // Their download state is in `tableLocalFile`, and `cancelAllTask()` resets their transfer state,
            // so they stay consistent with the removed files. Folders made available offline stay so.
            tableMetadata.self, NCKeyValue.self, tableMetadataTag.self, tableDirectory.self,
            tableMediaMetadataBackfill.self, TableAlbum.self,
            // Auto Upload history: without it the whole library would be uploaded again. The GRDB tables
            // (`NCPhotoLibraryAsset`, `NCAutoUploadResource`) are kept for the same reason.
            tableAutoUploadTransfer.self,
            // Live Photos still to be linked on the server
            tableLivePhoto.self,
            // End-to-end encryption keys, locks and the counter that protects against rollback
            tableE2eEncryption.self, tableE2eEncryptionLock.self, tableE2eMetadata.self, tableE2eMetadata12.self,
            tableE2eUsers.self, tableE2eCounter.self,
            // Data that exists only on this device
            NCDBLayoutForView.self, tableVideo.self, tableTip.self, tableTag.self, TableSecurityGuardDiagnostics.self
        ]
    }

    /// Empties the tables in `cacheTables`, for Clear cache.
    func clearDBCache() async {
        for table in Self.cacheTables where table != tableLocalFile.self {
            await clearTableAsync(table)
        }
        await core.performRealmWriteAsync { realm in
            Self.clearLocalFilesCache(in: realm)
        }
    }

    /// Removes the entries of downloaded files; must be called inside a write transaction.
    /// Available offline is the user's choice, not cache: those entries stay, as offline folders do,
    /// and the next synchronization downloads their files again.
    static func clearLocalFilesCache(in realm: Realm) {
        realm.delete(realm.objects(tableLocalFile.self).filter("offline == false"))
    }

    func clearDatabase(account: String) {
        self.clearTable(tableAccount.self, account: account)
        self.clearTable(tableActivity.self, account: account)
        self.clearTable(tableActivityLatestId.self, account: account)
        self.clearTable(tableActivityPreview.self, account: account)
        self.clearTable(tableActivitySubjectRich.self, account: account)
        self.clearTable(tableAutoUploadTransfer.self, account: account)
        self.clearTable(tableAvatar.self)
        self.clearTable(tableCapabilities.self, account: account)
        self.clearTable(tableChunk.self, account: account)
        self.clearTable(tableComments.self, account: account)
        self.clearTable(tableDashboardWidget.self, account: account)
        self.clearTable(tableDashboardWidgetButton.self, account: account)
        self.clearTable(tableDirectory.self, account: account)
        self.clearTable(TableDownloadLimit.self, account: account)
        self.clearTablesE2EE(account: account)
        self.clearTable(tableExternalSites.self, account: account)
        self.clearTable(tableGPS.self, account: nil)
        self.clearTable(TableGroupfolders.self, account: account)
        self.clearTable(TableGroupfoldersGroups.self, account: account)
        self.clearTable(TableTeam.self, account: account)
        self.clearTable(NCDBLayoutForView.self, account: account)
        self.clearTable(tableLivePhoto.self, account: account)
        self.clearTable(tableLocalFile.self, account: account)
        self.clearTable(tableMediaMetadataBackfill.self, account: account)
        self.clearTable(tableMediaPreviewBackfill.self, account: account)
        self.clearTable(tableMetadata.self, account: account)
        self.clearTable(tableMetadataTag.self, account: account)
        self.clearTable(tableRecommendedFiles.self, account: account)
        self.clearTable(TableSecurityGuardDiagnostics.self, account: account)
        self.clearTable(tableShare.self, account: account)
        self.clearTable(tableTag.self, account: account)
        self.clearTable(tableTrash.self, account: account)
        self.clearTable(tableVideo.self, account: account)
        self.clearTable(NCKeyValue.self)
        self.clearTable(TableAlbum.self, account: account)
    }

    func clearTablesE2EE(account: String?) {
        self.clearTable(tableE2eEncryption.self, account: account)
        self.clearTable(tableE2eEncryptionLock.self, account: account)
        self.clearTable(tableE2eMetadata12.self, account: account)
        self.clearTable(tableE2eMetadata.self, account: account)
        self.clearTable(tableE2eUsers.self, account: account)
        self.clearTable(tableE2eCounter.self, account: account)
    }

    func cleanTablesOcIds(account: String, userId: String, urlBase: String) async {
        let metadatas = await getMetadatasAsync(predicate: NSPredicate(format: "account == %@", account))
        let directories = await getDirectoriesAsync(predicate: NSPredicate(format: "account == %@", account))
        let locals = await getTableLocalFilesAsync(predicate: NSPredicate(format: "account == %@", account))

        let metadatasOcIds = Set(metadatas.map { $0.ocId })
        let directoriesOcIds = Set(directories.map { $0.ocId })
        let localsOcIds = Set(locals.map { $0.ocId })

        let localMissingOcIds = localsOcIds.subtracting(metadatasOcIds)
        let directoriesMissingOcIds = directoriesOcIds.subtracting(metadatasOcIds)

        await withTaskGroup(of: Void.self) { group in
            for ocId in localMissingOcIds {
                group.addTask {
                    await self.deleteLocalFileAsync(id: ocId)
                    self.utilityFileSystem.removeFile(atPath: self.utilityFileSystem.getDirectoryProviderStorageOcId(ocId, userId: userId, urlBase: urlBase))
                }
            }
        }

        await withTaskGroup(of: Void.self) { group in
            for ocId in directoriesMissingOcIds {
                group.addTask {
                    await self.deleteDirectoryOcIdAsync(ocId)
                }
            }
        }
    }

    func getThreadConfined(_ object: Object) -> Any {
        return ThreadSafeReference(to: object)
    }

    func sha256Hash(_ input: String) -> String {
        let data = Data(input.utf8)
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        data.withUnsafeBytes {
            _ = CC_SHA256($0.baseAddress, CC_LONG(data.count), &digest)
        }
        return digest.map { String(format: "%02hhx", $0) }.joined()
    }

    // MARK: -
    // MARK: Func T

    func fetchPagedResults<T: Object>(ofType type: T.Type, primaryKey: String, recordsPerPage: Int, pageNumber: Int, filter: NSPredicate? = nil, sortedByKeyPath: String? = nil, sortedAscending: Bool = true) -> Results<T>? {
        let startIndex = recordsPerPage * (pageNumber - 1)

        do {
            let realm = try Realm()
            var results = realm.objects(type)

            if let filter, let sortedByKeyPath {
                results = results.filter(filter).sorted(byKeyPath: sortedByKeyPath, ascending: sortedAscending)
            }

            guard startIndex < results.count else {
                return nil
            }
            let pagedResults = results.dropFirst(startIndex).prefix(recordsPerPage)
            let pagedResultsKeys = pagedResults.compactMap { $0.value(forKey: primaryKey) as? String }

            return realm.objects(type).filter("\(primaryKey) IN %@", Array(pagedResultsKeys))
        } catch {
            print("Error opening Realm: \(error)")
            return nil
        }
    }

    // MARK: -
    // MARK: Utils

    func sortedMetadata(layoutForView: NCDBLayoutForView?, account: String, metadatas: [tableMetadata]) async -> [tableMetadata] {
        let layout: NCDBLayoutForView = layoutForView ?? NCDBLayoutForView()
        let directoryOnTop = NCPreferences().getDirectoryOnTop(account: account)
        let favoriteOnTop = NCPreferences().getFavoriteOnTop(account: account)

        let sorted = metadatas.sorted { lhs, rhs in
            if favoriteOnTop, lhs.favorite != rhs.favorite {
                return lhs.favorite && !rhs.favorite
            }

            if directoryOnTop, lhs.directory != rhs.directory {
                return lhs.directory && !rhs.directory
            }

            switch layout.sort {
            case "fileName":
                let result = lhs.fileNameView.localizedStandardCompare(rhs.fileNameView)
                return layout.ascending ? result == .orderedAscending : result == .orderedDescending
            case "date":
                let lhsDate = lhs.date as Date
                let rhsDate = rhs.date as Date
                return layout.ascending ? lhsDate < rhsDate : lhsDate > rhsDate
            case "size":
                return layout.ascending ? lhs.size < rhs.size : lhs.size > rhs.size
            default:
                return true
            }
        }

        return Array(sorted)
    }

    /// Filters metadata entries and normalizes Live Photo relationships.
    ///
    /// Behavior:
    /// - Keeps image items as the canonical representation of a Live Photo.
    /// - Removes video items that belong to a Live Photo.
    /// - Clears broken Live Photo references on image items when the paired file is missing.
    /// - Removes orphan Live Photo video items when the paired image is missing.
    ///
    /// - Parameter metadatas: Detached metadata objects to normalize.
    /// - Returns: A cleaned array without duplicated or orphaned Live Photo video entries.
    func filterAndNormalizeLivePhotos(from metadatas: [tableMetadata]) -> [tableMetadata] {
        // Build a fast lookup set containing all available file identifiers.
        let allFileIds = Set(metadatas.map(\.fileId))

        return metadatas.compactMap { metadata in
            let linkedFileId = metadata.livePhotoFile
            let hasLivePhotoLink = !linkedFileId.isEmpty
            let linkedTargetExists = allFileIds.contains(linkedFileId)

            switch metadata.classFile {

            case NKTypeClassFile.image.rawValue:
                // Keep the image as the canonical Live Photo item.
                // If the paired file is missing, clear the broken reference.
                if hasLivePhotoLink && !linkedTargetExists {
                    metadata.livePhotoFile = ""
                }
                return metadata

            case NKTypeClassFile.video.rawValue:
                // Remove every Live Photo video:
                // - if the paired image exists, it is a duplicate representation
                // - if the paired image does not exist, it is an orphan and should not be shown
                if hasLivePhotoLink {
                    return nil
                }

                // Keep normal standalone videos.
                return metadata

            default:
                return metadata
            }
        }
    }

    func filterAndNormalizeLivePhotos(from metadatas: [tableMetadata], completion: @escaping ([tableMetadata]) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let normalized = self.filterAndNormalizeLivePhotos(from: metadatas)
            completion(normalized)
        }
    }

    /// Compacts the Realm database by writing a compacted copy and replacing the original.
    /// Must be called when no Realm instances are open.
    func compactRealm() throws {
        nkLog(tag: NCGlobal.shared.logTagDatabase, emoji: .start, message: "Start Compact Realm")

        // The file is replaced below: the next open creates the instance again.
        keepAliveQueue.sync {
            keepAliveRealm = nil
        }

        guard let dirGroup = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: NCBrandOptions.shared.capabilitiesGroup) else {
            throw NSError(domain: "RealmMaintenance", code: 1, userInfo: [NSLocalizedDescriptionKey: "App Group container URL not found"])
        }
        let url = dirGroup.appendingPathComponent(NCGlobal.shared.appDatabaseNextcloud + "/" + databaseName)
        let fileManager = FileManager.default
        let compactedURL = url.deletingLastPathComponent()
            .appendingPathComponent(url.lastPathComponent + ".compact.realm")
        let backupURL = url.appendingPathExtension("bak")

        // Write a compacted copy inside an autoreleasepool to ensure file handles are closed
        try autoreleasepool {
            let configuration = Realm.Configuration(fileURL: url,
                                                    schemaVersion: databaseSchemaVersion,
                                                    migrationBlock: { migration, oldSchemaVersion in
                self.core.migrationSchema(migration, oldSchemaVersion)
            })
            Realm.Configuration.defaultConfiguration = configuration

            // Writes a compacted copy of the Realm to the given destination
            let realm = try Realm(configuration: configuration)
            try realm.writeCopy(toFile: compactedURL)
        }

        // Atomic-ish swap: old → .bak, compacted → original path
        if fileManager.fileExists(atPath: backupURL.path) {
            try? fileManager.removeItem(at: backupURL)
        }
        if fileManager.fileExists(atPath: url.path) {
            try fileManager.moveItem(at: url, to: backupURL)
        }
        try fileManager.moveItem(at: compactedURL, to: url)
        try? fileManager.removeItem(at: backupURL)
    }

    // MARK: -
    // MARK: SWIFTUI PREVIEW

#if DEBUG
    /// Demo accounts for Xcode previews. Debug only, so the demo credentials never ship in a release build.
    func createDBForPreview() async {
        // Account
        let account = "marinofaggiana https://cloudtest.nextcloud.com"
        let account2 = "mariorossi https://cloudtest.nextcloud.com"
        await addAccountAsync(account, urlBase: "https://cloudtest.nextcloud.com", user: "marinofaggiana", userId: "marinofaggiana", password: "password")
        await addAccountAsync(account2, urlBase: "https://cloudtest.nextcloud.com", user: "mariorossi", userId: "mariorossi", password: "password")
        let userProfile = NKUserProfile()
        userProfile.displayName = "Marino Faggiana"
        userProfile.address = "Hirschstrasse 26, 70192 Stuttgart, Germany"
        userProfile.phone = "+49 (711) 252 428 - 90"
        userProfile.email = "cloudtest@nextcloud.com"
        await setAccountUserProfileAsync(account: account, userProfile: userProfile)
        let userProfile2 = NKUserProfile()
        userProfile2.displayName = "Mario Rossi"
        userProfile2.email = "cloudtest@nextcloud.com"
        await setAccountUserProfileAsync(account: account2, userProfile: userProfile2)
    }
#endif
}
