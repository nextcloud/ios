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

    // MARK: - Upload snapshot

    /// Folder in the shared App Group that holds the copy of an edited file while it uploads.
    ///
    /// The background upload reads its file long after `itemChanged(at:)` returns. Office and other
    /// editors keep writing to the original file in that time, so the upload works on a private
    /// copy instead. The folder is outside the document storage, so the Files app never sees it.
    private func uploadSnapshotDirectory(ocId: String) -> URL? {
        guard let groupURL = fileManager.containerURL(forSecurityApplicationGroupIdentifier: NCBrandOptions.shared.capabilitiesGroup) else {
            return nil
        }
        return groupURL
            .appendingPathComponent("File Provider Uploads", isDirectory: true)
            .appendingPathComponent(ocId, isDirectory: true)
    }

    /// Copies the file at `localPath` into the upload snapshot folder of `ocId` and returns the copy's path.
    /// The copy keeps the original's modification date, which `hasChangedSinceSnapshot` relies on.
    func createUploadSnapshot(ocId: String, fileName: String, localPath: String) -> String? {
        guard let directory = uploadSnapshotDirectory(ocId: ocId) else {
            return nil
        }
        let snapshotURL = directory.appendingPathComponent(fileName, isDirectory: false)

        do {
            try? fileManager.removeItem(at: directory)
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            try fileManager.copyItem(atPath: localPath, toPath: snapshotURL.path)
            if let modificationDate = try fileManager.attributesOfItem(atPath: localPath)[.modificationDate] {
                try fileManager.setAttributes([.modificationDate: modificationDate], ofItemAtPath: snapshotURL.path)
            }
            return snapshotURL.path
        } catch {
            nkLog(error: "File Provider: cannot create upload snapshot for \(ocId): \(error)")
            try? fileManager.removeItem(at: directory)
            return nil
        }
    }

    /// Returns true when the file at `localPath` differs (size or modification date) from the
    /// snapshot that was uploaded, meaning the user saved again while the upload was running.
    func hasChangedSinceSnapshot(ocId: String, fileName: String, localPath: String) -> Bool {
        guard let directory = uploadSnapshotDirectory(ocId: ocId),
              let localAttributes = try? fileManager.attributesOfItem(atPath: localPath) else {
            return false
        }
        let snapshotPath = directory.appendingPathComponent(fileName, isDirectory: false).path
        guard let snapshotAttributes = try? fileManager.attributesOfItem(atPath: snapshotPath) else {
            return false
        }
        let localDate = localAttributes[.modificationDate] as? Date
        let snapshotDate = snapshotAttributes[.modificationDate] as? Date
        let localSize = localAttributes[.size] as? Int64
        let snapshotSize = snapshotAttributes[.size] as? Int64

        return localDate != snapshotDate || localSize != snapshotSize
    }

    func removeUploadSnapshot(ocId: String) {
        guard let directory = uploadSnapshotDirectory(ocId: ocId) else {
            return
        }
        try? fileManager.removeItem(at: directory)
    }

    func ocIdToFileId(ocId: String?) -> String? {
        guard let ocId = ocId else { return nil }
        let items = ocId.components(separatedBy: "oc")

        if items.count < 2 { return nil }
        guard let intFileId = Int(items[0]) else { return nil }
        return String(intFileId)
    }
}
