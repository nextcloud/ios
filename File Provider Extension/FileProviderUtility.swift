// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2018 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit
import NextcloudKit
import FileProvider

class fileProviderUtility: NSObject {
    let fileManager = FileManager()

    func getDocumentStorageURL(for domain: NSFileProviderDomain?, userId: String, urlBase: String) -> URL? {
        guard let urlBase = NSURL(string: urlBase),
              let host = urlBase.host else {
            return nil
        }
        // Build the expected relative path used for the domain
        let relativePath = NCUtilityFileSystem().getPathDomain(userId: userId, host: host)

        // If a valid domain and manager exist, try to get its official documentStorageURL
        if let domain,
           let manager = NSFileProviderManager(for: domain) {
            let managerURL = manager.documentStorageURL

            // If the last path component matches, return the manager's path directly
            if managerURL.lastPathComponent == relativePath {
                return managerURL
            }

            // If it doesn't match (e.g. single-domain fallback), return manually constructed path
            return NSFileProviderManager.default.documentStorageURL.appendingPathComponent(relativePath)
        }

        return NSFileProviderManager.default.documentStorageURL.appendingPathComponent(relativePath)
    }

    func getAccountFromItemIdentifier(_ itemIdentifier: NSFileProviderItemIdentifier) -> String? {
        let ocId = itemIdentifier.rawValue
        return NCManageDatabase.shared.getMetadataFromOcId(ocId)?.account
    }

    func getTableMetadataFromItemIdentifier(_ itemIdentifier: NSFileProviderItemIdentifier) -> tableMetadata? {
        let ocId = itemIdentifier.rawValue
        return NCManageDatabase.shared.getMetadataFromOcId(ocId)
    }

    func getTableMetadataFromItemIdentifierAsync(_ itemIdentifier: NSFileProviderItemIdentifier) async -> tableMetadata? {
        let ocId = itemIdentifier.rawValue
        return await NCManageDatabase.shared.getMetadataFromOcIdAsync(ocId)
    }

    func getItemIdentifier(metadata: tableMetadata) -> NSFileProviderItemIdentifier {
        return NSFileProviderItemIdentifier(metadata.ocId)
    }

    func getParentItemIdentifier(metadata: tableMetadata) -> NSFileProviderItemIdentifier? {
        let homeServerUrl = NCUtilityFileSystem().getHomeServer(urlBase: metadata.urlBase, userId: metadata.userId)
        if let directory = NCManageDatabase.shared.getTableDirectory(predicate: NSPredicate(format: "account == %@ AND serverUrl == %@", metadata.account, metadata.serverUrl)) {
            if directory.serverUrl == homeServerUrl {
                return NSFileProviderItemIdentifier(NSFileProviderItemIdentifier.rootContainer.rawValue)
            } else {
                // get the metadata.ocId of parent Directory
                if let metadata = NCManageDatabase.shared.getMetadataFromOcId(directory.ocId) {
                    let identifier = getItemIdentifier(metadata: metadata)
                    return identifier
                }
            }
        }
        return nil
    }

    func getParentItemIdentifierAsync(metadata: tableMetadata) async -> NSFileProviderItemIdentifier? {
        let homeServerUrl = NCUtilityFileSystem().getHomeServer(urlBase: metadata.urlBase, userId: metadata.userId)
        if let directory = await NCManageDatabase.shared.getTableDirectoryAsync(predicate: NSPredicate(format: "account == %@ AND serverUrl == %@", metadata.account, metadata.serverUrl)) {
            if directory.serverUrl == homeServerUrl {
                return NSFileProviderItemIdentifier(NSFileProviderItemIdentifier.rootContainer.rawValue)
            } else {
                // get the metadata.ocId of parent Directory
                if let metadata = await NCManageDatabase.shared.getMetadataFromOcIdAsync(directory.ocId) {
                    let identifier = getItemIdentifier(metadata: metadata)
                    return identifier
                }
            }
        }
        return nil
    }

    func getParentItemIdentifierAsync(session: NCSession.Session, directory: tableDirectory?) async -> NSFileProviderItemIdentifier? {
        let homeServerUrl = NCUtilityFileSystem().getHomeServer(urlBase: session.urlBase, userId: session.userId)
        guard let directory else {
            return nil
        }
        if directory.serverUrl == homeServerUrl {
            return NSFileProviderItemIdentifier(NSFileProviderItemIdentifier.rootContainer.rawValue)
        } else {
            // get the metadata.ocId of parent Directory
            if let metadata = await NCManageDatabase.shared.getMetadataFromOcIdAsync(directory.ocId) {
                let identifier = getItemIdentifier(metadata: metadata)
                return identifier
            }
        }
        return nil
    }

    func getTableDirectoryFromParentItemIdentifier(_ parentItemIdentifier: NSFileProviderItemIdentifier, account: String, homeServerUrl: String) -> tableDirectory? {
        var predicate: NSPredicate
        if parentItemIdentifier == .rootContainer {
            predicate = NSPredicate(format: "account == %@ AND serverUrl == %@", account, homeServerUrl)
        } else {
            guard let metadata = getTableMetadataFromItemIdentifier(parentItemIdentifier) else { return nil }
            predicate = NSPredicate(format: "ocId == %@", metadata.ocId)
        }
        guard let directory = NCManageDatabase.shared.getTableDirectory(predicate: predicate) else { return nil }
        return directory
    }

    func getTableDirectoryFromParentItemIdentifierAsync(_ parentItemIdentifier: NSFileProviderItemIdentifier, account: String, homeServerUrl: String) async -> tableDirectory? {
        var predicate: NSPredicate
        if parentItemIdentifier == .rootContainer {
            predicate = NSPredicate(format: "account == %@ AND serverUrl == %@", account, homeServerUrl)
        } else {
            guard let metadata = await getTableMetadataFromItemIdentifierAsync(parentItemIdentifier) else {
                return nil
            }
            predicate = NSPredicate(format: "ocId == %@", metadata.ocId)
        }
        guard let directory = await NCManageDatabase.shared.getTableDirectoryAsync(predicate: predicate) else {
            return nil
        }

        return directory
    }

    func createFileName(_ fileName: String, serverUrl: String, account: String) -> String {
        var resultFileName = fileName
        var exitLoop = false

        while exitLoop == false {
            if NCManageDatabase.shared.getMetadata(predicate: NSPredicate(format: "fileNameView ==[c] %@ AND serverUrl == %@ AND account == %@", resultFileName, serverUrl, account)) != nil {
                var name = NSString(string: resultFileName).deletingPathExtension
                let ext = NSString(string: resultFileName).pathExtension
                let characters = Array(name)

                if characters.count < 2 {
                    if ext.isEmpty {
                        resultFileName = name + " " + "1"
                    } else {
                        resultFileName = name + " " + "1" + "." + ext
                    }
                } else {
                    let space = characters[characters.count - 2]
                    let numChar = characters[characters.count - 1]
                    var num = Int(String(numChar))
                    if space == " " && num != nil {
                        name = String(name.dropLast())
                        num = num! + 1
                        if ext.isEmpty {
                            resultFileName = name + "\(num!)"
                        } else {
                            resultFileName = name + "\(num!)" + "." + ext
                        }
                    } else {
                        if ext.isEmpty {
                            resultFileName = name + " " + "1"
                        } else {
                            resultFileName = name + " " + "1" + "." + ext
                        }
                    }
                }
            } else {
                exitLoop = true
            }
        }

        return resultFileName
    }

    func getVersionBuild() -> String {
        if let dictionary = Bundle.main.infoDictionary,
           let version = dictionary["CFBundleShortVersionString"],
           let build = dictionary["CFBundleVersion"] {
            return "\(version).\(build)"
        }
        return ""
    }

    func getVersionMaintenance() -> String {
        if let dictionary = Bundle.main.infoDictionary,
           let version = dictionary["CFBundleShortVersionString"] {
            return "\(version)"
        }
        return ""
    }

    // MARK: - Upload queue

    /// Folder in the shared App Group with the edited files that still have to reach the server.
    ///
    /// Each file has a folder named after its ocId with up to two copies:
    /// - `pending`: the latest save that was not sent yet. It is written in `itemChanged(at:)` before that
    ///   method returns, so the edit survives even if the system suspends the extension right after.
    /// - `uploading`: the copy the background upload is sending. The system reads it long after the upload
    ///   starts, so it must not change; new saves go to `pending` instead.
    ///
    /// A folder that still exists means the file has changes the server does not have. The folder is
    /// outside the document storage, so the Files app never sees it, and syncing never touches it.
    private func uploadQueueDirectory() -> URL? {
        guard let groupURL = fileManager.containerURL(forSecurityApplicationGroupIdentifier: NCBrandOptions.shared.capabilitiesGroup) else {
            return nil
        }
        return groupURL.appendingPathComponent("File Provider Uploads", isDirectory: true)
    }

    private func uploadDirectory(ocId: String) -> URL? {
        uploadQueueDirectory()?.appendingPathComponent(ocId, isDirectory: true)
    }

    private func pendingUploadURL(ocId: String) -> URL? {
        uploadDirectory(ocId: ocId)?.appendingPathComponent("pending", isDirectory: false)
    }

    private func uploadingURL(ocId: String) -> URL? {
        uploadDirectory(ocId: ocId)?.appendingPathComponent("uploading", isDirectory: false)
    }

    /// Copies the file at `localPath` to the `pending` copy of `ocId`, replacing an older one.
    /// On APFS the copy is a clone, so it is fast enough to run before `itemChanged(at:)` returns.
    @discardableResult
    func savePendingUpload(ocId: String, localPath: String) -> Bool {
        guard let directory = uploadDirectory(ocId: ocId),
              let pendingURL = pendingUploadURL(ocId: ocId) else {
            return false
        }
        let temporaryURL = directory.appendingPathComponent("pending.tmp", isDirectory: false)

        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            try? fileManager.removeItem(at: temporaryURL)
            try fileManager.copyItem(at: URL(fileURLWithPath: localPath), to: temporaryURL)
            try? fileManager.removeItem(at: pendingURL)
            try fileManager.moveItem(at: temporaryURL, to: pendingURL)
            return true
        } catch {
            nkLog(error: "File Provider: cannot save the pending upload of \(ocId): \(error)")
            try? fileManager.removeItem(at: temporaryURL)
            return false
        }
    }

    func hasPendingUpload(ocId: String) -> Bool {
        guard let pendingURL = pendingUploadURL(ocId: ocId) else {
            return false
        }
        return fileManager.fileExists(atPath: pendingURL.path)
    }

    /// Turns the `pending` copy into the `uploading` copy and returns its path, or nil if nothing is pending.
    func startPendingUpload(ocId: String) -> String? {
        guard let pendingURL = pendingUploadURL(ocId: ocId),
              let uploadingURL = uploadingURL(ocId: ocId),
              fileManager.fileExists(atPath: pendingURL.path) else {
            return nil
        }
        do {
            try? fileManager.removeItem(at: uploadingURL)
            try fileManager.moveItem(at: pendingURL, to: uploadingURL)
            return uploadingURL.path
        } catch {
            nkLog(error: "File Provider: cannot start the pending upload of \(ocId): \(error)")
            return nil
        }
    }

    /// The upload reached the server: drops the `uploading` copy, and the folder when nothing is pending.
    func finishUpload(ocId: String) {
        guard let directory = uploadDirectory(ocId: ocId),
              let uploadingURL = uploadingURL(ocId: ocId) else {
            return
        }
        try? fileManager.removeItem(at: uploadingURL)
        if !hasPendingUpload(ocId: ocId) {
            try? fileManager.removeItem(at: directory)
        }
    }

    /// The upload failed: keeps its content as `pending` for a later attempt, unless a newer save is already pending.
    func requeueUpload(ocId: String) {
        guard let pendingURL = pendingUploadURL(ocId: ocId),
              let uploadingURL = uploadingURL(ocId: ocId),
              fileManager.fileExists(atPath: uploadingURL.path) else {
            return
        }
        if fileManager.fileExists(atPath: pendingURL.path) {
            try? fileManager.removeItem(at: uploadingURL)
        } else {
            try? fileManager.moveItem(at: uploadingURL, to: pendingURL)
        }
    }

    /// Moves the queue of a new file to its server ocId, once its first upload gave it one.
    func moveUploadQueue(from oldOcId: String, to newOcId: String) {
        guard oldOcId != newOcId,
              let oldDirectory = uploadDirectory(ocId: oldOcId),
              let newDirectory = uploadDirectory(ocId: newOcId),
              fileManager.fileExists(atPath: oldDirectory.path) else {
            return
        }
        try? fileManager.removeItem(at: newDirectory)
        try? fileManager.moveItem(at: oldDirectory, to: newDirectory)
    }

    func removeUploadQueue(ocId: String) {
        guard let directory = uploadDirectory(ocId: ocId) else {
            return
        }
        try? fileManager.removeItem(at: directory)
    }

    /// The ocIds of the files that have a save waiting to be uploaded.
    func pendingUploadOcIds() -> [String] {
        guard let queueDirectory = uploadQueueDirectory(),
              let ocIds = try? fileManager.contentsOfDirectory(atPath: queueDirectory.path) else {
            return []
        }
        return ocIds.filter { hasPendingUpload(ocId: $0) }
    }

    func ocIdToFileId(ocId: String?) -> String? {
        guard let ocId = ocId else { return nil }
        let items = ocId.components(separatedBy: "oc")

        if items.count < 2 { return nil }
        guard let intFileId = Int(items[0]) else { return nil }
        return String(intFileId)
    }
}
