// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2020 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NextcloudKit
import PhotosUI

final class NCUtilityFileSystem: NSObject, @unchecked Sendable {
    let fileManager = FileManager()
    private let fileIO = DispatchQueue(label: "FileManager.Delete", qos: .utility)

    var directoryGroup: String {
        return fileManager.containerURL(forSecurityApplicationGroupIdentifier: NCBrandOptions.shared.capabilitiesGroup)?.path ?? ""
    }
    var directoryDocuments: String {
        return NSSearchPathForDirectoriesInDomains(.documentDirectory, .userDomainMask, true).first ?? ""
    }
    var directoryCertificates: String {
        guard let directoryGroup = fileManager.containerURL(forSecurityApplicationGroupIdentifier: NCBrandOptions.shared.capabilitiesGroup) else { return "" }
        let path = directoryGroup.appendingPathComponent(NCGlobal.shared.appCertificates).path
        if !fileManager.fileExists(atPath: path) {
            do {
                try fileManager.createDirectory(atPath: path, withIntermediateDirectories: true)
            } catch { print("Error: \(error)") }
        }
        return path
    }
    var directoryUserData: String {
        guard let directoryGroup = fileManager.containerURL(forSecurityApplicationGroupIdentifier: NCBrandOptions.shared.capabilitiesGroup) else { return "" }
        let path = directoryGroup.appendingPathComponent(NCGlobal.shared.appUserData).path
        if !fileManager.fileExists(atPath: path) {
            do {
                try fileManager.createDirectory(atPath: path, withIntermediateDirectories: true)
            } catch { print("Error: \(error)") }
        }
        return path
    }
    var directoryScan: String {
        guard let directoryGroup = fileManager.containerURL(forSecurityApplicationGroupIdentifier: NCBrandOptions.shared.capabilitiesGroup) else { return "" }
        let path = directoryGroup.appendingPathComponent(NCGlobal.shared.appScan).path
        if !fileManager.fileExists(atPath: path) {
            do {
                try fileManager.createDirectory(atPath: path, withIntermediateDirectories: true)
            } catch { print("Error: \(error)") }
        }
        return path
    }

    // MARK: -

    func getPathDomain(userId: String, host: String) -> String {
        let path = "\(userId)-\(host)"
            .replacingOccurrences(of: " ", with: "-")
            .replacingOccurrences(of: ".", with: "-")
            .replacingOccurrences(of: "@", with: "-")
            .lowercased()
        return path
    }

    func getDirectoryProviderStorage() -> String {
        guard let directoryGroup = fileManager.containerURL(forSecurityApplicationGroupIdentifier: NCBrandOptions.shared.capabilitiesGroup) else {
            return ""
        }
        let path = directoryGroup.appendingPathComponent(NCGlobal.shared.directoryProviderStorage).path
        if !fileManager.fileExists(atPath: path) {
            do {
                try fileManager.createDirectory(atPath: path, withIntermediateDirectories: true)
            } catch {
                print(error)
            }
        }
        return path
    }

    /// Returns a stable document storage path as String, based on the shared App Group and domain info.
    /// Useful for storing per-domain data (DB, cache, etc.) accessible from both app and File Provider extension.
    func getDocumentStorage(userId: String, urlBase: String) -> String {
        guard let groupURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: NCBrandOptions.shared.capabilitiesGroup),
              let urlBase = NSURL(string: urlBase),
              let host = urlBase.host else {
            return ""
        }
        let relativePath = NCUtilityFileSystem().getPathDomain(userId: userId, host: host)
        let path = groupURL
                .appendingPathComponent(NCGlobal.shared.directoryProviderStorage, isDirectory: true)
                .appendingPathComponent(relativePath, isDirectory: true)
                .path

        // Create directory if needed
        if !FileManager.default.fileExists(atPath: path) {
            do {
                try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
            } catch {
                print(error)
                return ""
            }
        }

        return path
    }

    func getDirectoryProviderStorageOcId(_ ocId: String, userId: String, urlBase: String) -> String {
        let path = getDocumentStorage(userId: userId, urlBase: urlBase) + "/" + ocId
        if !fileManager.fileExists(atPath: path) {
            do {
                try fileManager.createDirectory(atPath: path, withIntermediateDirectories: true)
            } catch { print("Error: \(error)") }
        }
        return path
    }

    @discardableResult
    @objc func getDirectoryProviderStorageOcId(_ ocId: String, fileName: String, userId: String, urlBase: String) -> String {
        let path = getDirectoryProviderStorageOcId(ocId, userId: userId, urlBase: urlBase) + "/" + fileName
        if !fileManager.fileExists(atPath: path) {
            fileManager.createFile(atPath: path, contents: nil)
        }
        return path
    }

    @discardableResult
    func cleanDirectoryProviderStorageOcId(_ ocId: String, userId: String, urlBase: String) -> String {
        let path = getDocumentStorage(userId: userId, urlBase: urlBase) + "/" + ocId

        do {
            if FileManager.default.fileExists(atPath: path) {
                try fileManager.removeItem(atPath: path)
                try fileManager.createDirectory(atPath: path, withIntermediateDirectories: true)
            }
        } catch {
            print("Error: \(error)")
        }

        return path
    }

    func getDirectoryProviderStorageImageOcId(_ ocId: String, etag: String, ext: String, userId: String, urlBase: String) -> String {
        return getDirectoryProviderStorageOcId(ocId, userId: userId, urlBase: urlBase) + "/" + etag + ext
    }

    func getHomeServer(session: NCSession.Session) -> String {
        return getHomeServer(urlBase: session.urlBase, userId: session.userId)
    }

    func getHomeServer(urlBase: String, userId: String) -> String {
        return NKDav.homeURLStringNoSlash(urlBase: urlBase, userId: userId)
    }

    func getPath(path: String, user: String, fileName: String? = nil) -> String {
        let prefix = NKDav.userPathNoSlash(userId: user)

        var result = path.hasPrefix(prefix)
            ? String(path.dropFirst(prefix.count))
            : path

        if let fileName {
            result += fileName
        }

        return result
    }

    func createServerUrl(serverUrl: String, fileName: String) -> String {
        if fileName.isEmpty {
            return serverUrl
        } else if serverUrl.last == "/" {
            return serverUrl + fileName
        } else {
            return serverUrl + "/" + fileName
        }
    }

    /// Constructs the relative path of a file by removing the home server URL prefix.
    ///
    /// - Parameters:
    ///   - fileName: The name of the file
    ///   - serverUrl: The full server URL where the file is located.
    ///   - session: The user NCSession.
    /// - Returns: The relative path from the user's home directory (e.g., `"someFolder/Image.png"`).
    ///
    /// Example:
    /// ```swift
    /// // Input: fileName = "Image.png"
    /// //        serverUrl = "https://instance.com/remote.php/dav/files/user1/someFolder"
    /// // Output: "someFolder/Image.png"
    /// let path = getRelativeFilePath("Image.png", serverUrl: serverUrl, session: session)
    /// ```
    func getRelativeFilePath(_ fileName: String, serverUrl: String, session: NCSession.Session) -> String {
        let home = getHomeServer(session: session)
        var fileNamePath = serverUrl.replacingOccurrences(of: home, with: "") + "/" + fileName
        if fileNamePath.first == "/" {
            fileNamePath.removeFirst()
        }
        return fileNamePath
    }

    /// Constructs the relative path of a file by removing the home server URL prefix.
    ///
    /// - Parameters:
    ///   - fileName: The name of the file
    ///   - serverUrl: The full server URL where the file is located.
    ///   - urlBase: The base URL of the server instance.
    ///   - userId: The user identifier.
    /// - Returns: The relative path from the user's home directory (e.g., `"someFolder/Image.png"`).
    ///
    /// Example:
    /// ```swift
    /// // Input: fileName = "Image.png"
    /// //        serverUrl = "https://instance.com/remote.php/dav/files/user1/someFolder"
    /// // Output: "someFolder/Image.png"
    /// let path = getRelativeFilePath("Image.png", serverUrl: serverUrl, urlBase: urlBase, userId: userId)
    /// ```
    func getRelativeFilePath(_ fileName: String, serverUrl: String, urlBase: String, userId: String) -> String {
        let home = getHomeServer(urlBase: urlBase, userId: userId)
        var fileNamePath = serverUrl.replacingOccurrences(of: home, with: "") + "/" + fileName
        if fileNamePath.first == "/" {
            fileNamePath.removeFirst()
        }
        return fileNamePath
    }

    func fileProviderStorageExists(_ metadata: tableMetadata) -> Bool {
#if NC
        // The size in server metadata predates an unsynced local save.
        if NCPDFEditStore.pending(metadata) != nil { return true }
#endif
        let fileNamePath = getDirectoryProviderStorageOcId(metadata.ocId, fileName: metadata.fileName, userId: metadata.userId, urlBase: metadata.urlBase)
        let fileNameViewPath = getDirectoryProviderStorageOcId(metadata.ocId, fileName: metadata.fileNameView, userId: metadata.userId, urlBase: metadata.urlBase)
        do {
            let fileNameAttribute = try fileManager.attributesOfItem(atPath: fileNamePath)
            let fileNameSize: UInt64 = fileNameAttribute[FileAttributeKey.size] as? UInt64 ?? 0
            let fileNameViewAttribute = try fileManager.attributesOfItem(atPath: fileNameViewPath)
            let fileNameViewSize: UInt64 = fileNameViewAttribute[FileAttributeKey.size] as? UInt64 ?? 0
#if EXTENSION_FILE_PROVIDER_EXTENSION || EXTENSION_BACKGROUNDUPLOAD
            return (fileNameViewSize == metadata.size) && metadata.size > 0
#else
            if metadata.isDirectoryE2EE == true {
                if (fileNameSize == metadata.size || fileNameViewSize == metadata.size) && fileNameViewSize > 0 {
                    return true
                } else {
                    return false
                }
            } else {
                return (fileNameViewSize == metadata.size) && metadata.size > 0
            }
#endif
        } catch { print("Error: \(error)") }
        return false
    }

    /// Returns the file size for a path if the file exists and can be read.
    func fileSizeIfExists(_ metadata: tableMetadata) -> Bool {
        let path = getDirectoryProviderStorageOcId(metadata.ocId, fileName: metadata.fileNameView, userId: metadata.userId, urlBase: metadata.urlBase)
        do {
            let attributes = try fileManager.attributesOfItem(atPath: path)
            return attributes[.size] as? UInt64 ?? 0 > 0
        } catch {
            return false
        }
    }

    func fileProviderStorageSize(_ ocId: String, fileName: String, userId: String, urlBase: String) -> UInt64 {
        let fileNamePath = getDirectoryProviderStorageOcId(ocId, fileName: fileName, userId: userId, urlBase: urlBase)
        do {
            let fileNameAttribute = try fileManager.attributesOfItem(atPath: fileNamePath)
            let fileNameSize: UInt64 = fileNameAttribute[FileAttributeKey.size] as? UInt64 ?? 0
            return fileNameSize
        } catch { print("Error: \(error)") }
        return 0
    }

    func fileProviderStorageImageExists(_ ocId: String,
                                        etag: String,
                                        ext: String,
                                        userId: String,
                                        urlBase: String) -> Bool {
        let fileNamePath = getDirectoryProviderStorageImageOcId(
            ocId,
            etag: etag,
            ext: ext,
            userId: userId,
            urlBase: urlBase
        )

        guard let attributes = try? fileManager.attributesOfItem(atPath: fileNamePath) else {
            return false
        }

        let fileSize = attributes[.size] as? UInt64 ?? 0
        return fileSize > 0
    }

    /// Whether the preview of a file is stored: the 1024 px one from the server and the 512 and 256 px ones made from it.
    /// The small sizes (`NCGlobal.previewSmallSizes`) are left out on purpose: previews stored before they existed
    /// would count as missing and be downloaded again. `NCUtility.getImage` makes them from the 256 px one instead.
    func fileProviderStorageImageExists(_ ocId: String, etag: String, userId: String, urlBase: String) -> Bool {
        if fileProviderStorageImageExists(ocId, etag: etag, ext: NCGlobal.shared.previewExt1024, userId: userId, urlBase: urlBase),
           fileProviderStorageImageExists(ocId, etag: etag, ext: NCGlobal.shared.previewExt512, userId: userId, urlBase: urlBase),
           fileProviderStorageImageExists(ocId, etag: etag, ext: NCGlobal.shared.previewExt256, userId: userId, urlBase: urlBase) {
            return true
        }
        return false
    }

    // MARK: -

    @discardableResult
    func moveFile(atPath: String, toPath: String) -> Bool {
        if atPath == toPath {
            return true
        }

        do {
            if FileManager.default.fileExists(atPath: toPath) {
                try FileManager.default.removeItem(atPath: toPath)
            }
            try FileManager.default.moveItem(atPath: atPath, toPath: toPath)
        } catch {
            print(error)
            return false
        }
        return true
    }

    @discardableResult
    func copyFile(atPath: String, toPath: String) -> Bool {
        if atPath == toPath {
            return true
        }

        do {
            if FileManager.default.fileExists(atPath: toPath) {
                try FileManager.default.removeItem(atPath: toPath)
            }
            try FileManager.default.copyItem(atPath: atPath, toPath: toPath)
            return true
        } catch {
            print(error)
            return false
        }
    }

    func linkItem(atPath: String, toPath: String) {
        try? FileManager.default.removeItem(atPath: toPath)
        try? FileManager.default.linkItem(atPath: atPath, toPath: toPath)
    }

    // MARK: -

    /// Asynchronously returns the size (in bytes) of the file at the given path.
    /// - Parameter path: Full file system path as a String.
    /// - Returns: Size in bytes, or `0` if the file doesn't exist or can't be accessed.
    func fileSizeAsync(atPath path: String) async -> Int64 {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                do {
                    let attributes = try FileManager.default.attributesOfItem(atPath: path)
                    if let size = attributes[.size] as? NSNumber {
                        continuation.resume(returning: size.int64Value)
                    } else {
                        continuation.resume(returning: 0)
                    }
                } catch {
                    continuation.resume(returning: 0)
                }
            }
        }
    }

    /// Moves a file from one path to another, overwriting the destination if it exists.
    /// - Parameters:
    ///   - atPath: The source file path.
    ///   - toPath: The destination file path.
    func moveFileAsync(atPath: String, toPath: String) async {
        if atPath == toPath {
            return
        }

        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                do {
                    if FileManager.default.fileExists(atPath: toPath) {
                        try FileManager.default.removeItem(atPath: toPath)
                    }
                    try FileManager.default.moveItem(atPath: atPath, toPath: toPath)
                } catch {
                    print("Error moving \(atPath) -> \(toPath): \(error)")
                }
                continuation.resume()
            }
        }
    }

    func removeFile(atPath path: String) {
        fileIO.async {
            do {
                try FileManager.default.removeItem(atPath: path)
            } catch {
                print(error)
            }
        }
    }

    /// Evicts cached data while keeping zero-byte files at the paths used by the File Provider.
    func removeCachedFilesAsync(fileNamesByOcId: [String: Set<String>], userId: String, urlBase: String, progress: (@MainActor @Sendable (Double) -> Void)?) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            fileIO.async {
                self.removeCachedFiles(fileNamesByOcId: fileNamesByOcId, userId: userId, urlBase: urlBase, progress: progress)
                continuation.resume()
            }
        }
    }

    private func removeCachedFiles(fileNamesByOcId: [String: Set<String>], userId: String, urlBase: String, progress: (@MainActor @Sendable (Double) -> Void)?) {
        let storage = getDocumentStorage(userId: userId, urlBase: urlBase)
        guard !storage.isEmpty else { return }
        let storageURL = URL(fileURLWithPath: storage, isDirectory: true)

        let total = fileNamesByOcId.count
        let progressStep = max(1, (total + 99) / 100)
        for (index, entry) in fileNamesByOcId.enumerated() {
#if NC
            if NCPDFEditStore.protects(entry.key, in: storageURL) { continue }
#endif
            let directory = storageURL.appendingPathComponent(entry.key, isDirectory: true)
            do {
                try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
                for fileName in entry.value {
                    let fileURL = directory.appendingPathComponent(fileName, isDirectory: false)
                    try Data().write(to: fileURL, options: .atomic)
                }

                let cachedItems = try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                for item in cachedItems where !entry.value.contains(item.lastPathComponent) {
                    try fileManager.removeItem(at: item)
                }
            } catch {
                print(error)
            }

            let completed = index + 1
            if let progress, completed % progressStep == 0 || completed == total {
                let fraction = Double(completed) / Double(total)
                DispatchQueue.main.async { progress(fraction) }
            }
        }
    }

    func replaceExtension(fileName: String, with newExtension: String) -> String {
        URL(fileURLWithPath: fileName)
            .deletingPathExtension()
            .appendingPathExtension(newExtension)
            .lastPathComponent
    }

    func replaceExtension(fileNamePath: String, with newExtension: String) -> String {
        let url = URL(fileURLWithPath: fileNamePath)
            .deletingPathExtension()
            .appendingPathExtension(newExtension)
        return url.path
    }

    func getFileCreationDate(filePath: String) -> NSDate? {
        do {
            let attributes = try fileManager.attributesOfItem(atPath: filePath)
            return attributes[FileAttributeKey.creationDate] as? NSDate
        } catch {
            print(error)
        }
        return nil
    }

    func getFileSize(filePath: String) -> Int64 {
        guard FileManager.default.fileExists(atPath: filePath)
        else {
            return 0
        }

        do {
            let attributes = try fileManager.attributesOfItem(atPath: filePath)
            return attributes[FileAttributeKey.size] as? Int64 ?? 0
        } catch {
            print(error)
            return 0
        }
    }

    func getFileModificationDate(filePath: String) -> NSDate? {
        do {
            let attributes = try fileManager.attributesOfItem(atPath: filePath)
            return attributes[FileAttributeKey.modificationDate] as? NSDate
        } catch {
            print(error)
        }
        return nil
    }

    func createDirectoryStandard() {
        guard let directoryGroup = fileManager.containerURL(forSecurityApplicationGroupIdentifier: NCBrandOptions.shared.capabilitiesGroup)?.path else { return }
        if !fileManager.fileExists(atPath: directoryDocuments) { try? fileManager.createDirectory(atPath: directoryDocuments, withIntermediateDirectories: true) }
        let appDatabaseNextcloud = directoryGroup + "/" + NCGlobal.shared.appDatabaseNextcloud
        if !fileManager.fileExists(atPath: appDatabaseNextcloud) { try? fileManager.createDirectory(atPath: appDatabaseNextcloud, withIntermediateDirectories: true) }
        if !fileManager.fileExists(atPath: directoryUserData) { try? fileManager.createDirectory(atPath: directoryUserData, withIntermediateDirectories: true) }
        let appScan = directoryGroup + "/" + NCGlobal.shared.appScan
        if !fileManager.fileExists(atPath: appScan) { try? fileManager.createDirectory(atPath: appScan, withIntermediateDirectories: true) }
        if !fileManager.fileExists(atPath: NSTemporaryDirectory()) { try? fileManager.createDirectory(atPath: NSTemporaryDirectory(), withIntermediateDirectories: true) }
        // Keep downloaded and offline files out of iCloud Backup: they can be downloaded
        // again from the server. The database and account data stay in the backup, so a
        // restored device keeps its accounts.
        excludeFromBackup(path: directoryDocuments)
        excludeFromBackup(path: getDirectoryProviderStorage())
        excludeFromBackup(path: appScan)
    }

    /// Excludes a directory and everything inside it from iCloud and device backups.
    @discardableResult
    func excludeFromBackup(path: String) -> Bool {
        guard !path.isEmpty else { return false }
        var url = URL(fileURLWithPath: path, isDirectory: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        do {
            try url.setResourceValues(values)
            return true
        } catch {
            nkLog(error: "Unable to exclude \(url.lastPathComponent) from backup: \(error)")
            return false
        }
    }

    func removeGroupApplicationSupport() {
        let path = directoryGroup + "/" + NCGlobal.shared.appApplicationSupport
        try? fileManager.removeItem(atPath: path)
    }

    func removeGroupLibraryDirectory() {
        try? fileManager.removeItem(atPath: directoryScan)
        try? fileManager.removeItem(atPath: directoryUserData)
    }

    func removeGroupDirectoryProviderStorage() {
        let path = getDirectoryProviderStorage()
        try? fileManager.removeItem(atPath: path)
    }

    func removeDocumentsDirectory() {
        do {
            let contents = try fileManager.contentsOfDirectory(atPath: directoryDocuments)

            for file in contents {
                let fullPath = (directoryDocuments as NSString).appendingPathComponent(file)
                try fileManager.removeItem(atPath: fullPath)
            }
        } catch {
            nkLog(error: "Unable to empty the Documents directory: \(error)")
        }
    }

    func removeTemporaryDirectory() {
        try? fileManager.removeItem(atPath: NSTemporaryDirectory())
    }

    func emptyTemporaryDirectory() {
        do {
            let files = try fileManager.contentsOfDirectory(atPath: NSTemporaryDirectory())
            for file in files {
                do {
                    try fileManager.removeItem(atPath: NSTemporaryDirectory() + "/" + file)
                } catch { print("Error: \(error)") }
            }
        } catch { print("Error: \(error)") }
    }

    func serverDirectoryUp(serverUrl: String, home: String) -> String? {
        var returnString: String?
        if home == serverUrl {
            return serverUrl
        }

        if let serverUrl = serverUrl.urlEncoded, let url = URL(string: serverUrl) {
            if let path = url.deletingLastPathComponent().absoluteString.removingPercentEncoding {
                if path.last == "/" {
                    returnString = String(path.dropLast())
                } else {
                    returnString = path
                }
            }
        }
        return returnString
    }

    func createFileName(_ fileName: String, fileDate: Date, fileType: PHAssetMediaType, notUseMask: Bool = false) -> String {
        var fileName = fileName
        let keychain = NCPreferences()
        var addFileNameType: Bool = keychain.fileNameType
        let useFileNameOriginal: Bool = keychain.fileNameOriginal
        var numberFileName: String = ""
        var fileNameType = ""
        let fileNameExt = (fileName as NSString).pathExtension.lowercased()

        /// Original FileName
        if useFileNameOriginal {
            addFileNameType = false
            if !notUseMask {
                return fileName
            }
        }

        /// Get counter
        if let range = fileName.range(of: "\\d+", options: .regularExpression) {
            let numericPart = String(fileName[range])
            numberFileName = numericPart
        } else {
            numberFileName = keychain.incrementalNumber
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yy-MM-dd HH-mm-ss"
        let fileNameDate = formatter.string(from: fileDate)

        switch fileType {
        case .image:
            fileNameType = NSLocalizedString("_photo_", comment: "")
        case .video:
            fileNameType = NSLocalizedString("_video_", comment: "")
        case .audio:
            fileNameType = NSLocalizedString("_audio_", comment: "")
        case .unknown:
            fileNameType = NSLocalizedString("_unknown_", comment: "")
        default:
            fileNameType = NSLocalizedString("_unknown_", comment: "")
        }

        if !keychain.fileNameMask.isEmpty, !notUseMask {
            fileName = keychain.fileNameMask
            if !fileName.isEmpty {
                formatter.dateFormat = "dd"
                let dayNumber = formatter.string(from: fileDate)
                formatter.dateFormat = "MMM"
                let month = formatter.string(from: fileDate)
                formatter.dateFormat = "MM"
                let monthNumber = formatter.string(from: fileDate)
                formatter.dateFormat = "yyyy"
                let year = formatter.string(from: fileDate)
                formatter.dateFormat = "yy"
                let yearNumber = formatter.string(from: fileDate)
                formatter.dateFormat = "HH"
                let hour24 = formatter.string(from: fileDate)
                formatter.dateFormat = "hh"
                let hour12 = formatter.string(from: fileDate)
                formatter.dateFormat = "mm"
                let minute = formatter.string(from: fileDate)
                formatter.dateFormat = "ss"
                let second = formatter.string(from: fileDate)
                formatter.dateFormat = "a"
                let ampm = formatter.string(from: fileDate)

                // Replace string with date
                fileName = fileName.replacingOccurrences(of: "DD", with: dayNumber)
                fileName = fileName.replacingOccurrences(of: "MMM", with: month)
                fileName = fileName.replacingOccurrences(of: "MM", with: monthNumber)
                fileName = fileName.replacingOccurrences(of: "YYYY", with: year)
                fileName = fileName.replacingOccurrences(of: "YY", with: yearNumber)
                fileName = fileName.replacingOccurrences(of: "HH", with: hour24)
                fileName = fileName.replacingOccurrences(of: "hh", with: hour12)
                fileName = fileName.replacingOccurrences(of: "mm", with: minute)
                fileName = fileName.replacingOccurrences(of: "ss", with: second)
                fileName = fileName.replacingOccurrences(of: "ampm", with: ampm)

                if addFileNameType {
                    fileName = "\(fileNameType)\(fileName)\(numberFileName).\(fileNameExt)"
                } else {
                    fileName = "\(fileName)\(numberFileName).\(fileNameExt)"
                }
                fileName = fileName.trimmingCharacters(in: .whitespacesAndNewlines)
                return fileName
            }
        }
        if addFileNameType {
            fileName = "\(fileNameType) \(fileNameDate) \(numberFileName).\(fileNameExt)"
        } else {
            fileName = "\(fileNameDate) \(numberFileName).\(fileNameExt)"
        }
        return fileName
    }

    func createFileNameDate(_ fileName: String, ext: String) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yy-MM-dd HH-mm-ss"
        let fileNameDate = formatter.string(from: Date())

        if fileName.isEmpty, !ext.isEmpty {
            return fileNameDate + "." + ext
        } else if !fileName.isEmpty, ext.isEmpty {
            return fileName + " " + fileNameDate
        } else if fileName.isEmpty, ext.isEmpty {
            return fileNameDate
        } else {
            return fileName + " " + fileNameDate + "." + ext
        }
    }

    func transformedSize(_ bytes: Int64) -> String {
        let formatter: ByteCountFormatter = ByteCountFormatter()
        formatter.countStyle = .binary
        return formatter.string(fromByteCount: bytes)
    }

    /// Returns the disk space taken by the files that Clear cache removes.
    func cacheSizeAsync() async -> Int64 {
        let directories = [getDirectoryProviderStorage(), directoryScan, directoryUserData, directoryDocuments, NSTemporaryDirectory()]
        var size: Int64 = 0
        for directory in directories {
            let urls = await enumerateFilesAsync(at: URL(fileURLWithPath: directory), includingPropertiesForKeys: [.totalFileAllocatedSizeKey])
            for url in urls {
                size += Int64((try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0)
            }
        }
        return size
    }

    private func enumerateFilesAsync(at url: URL, includingPropertiesForKeys keys: [URLResourceKey]? = nil) async -> [URL] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                var urls: [URL] = []
                if let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys, options: []) {
                    for case let fileURL as URL in enumerator {
                        urls.append(fileURL)
                    }
                }
                continuation.resume(returning: urls)
            }
        }
    }

    func clearCacheDirectory(_ directory: String) {
        if let cacheURL = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first {
            do {
                let directoryURL = cacheURL.appendingPathComponent(directory, isDirectory: true)
                let directoryContents = try fileManager.contentsOfDirectory(at: directoryURL, includingPropertiesForKeys: nil, options: [])
                for file in directoryContents {
                    do {
                        try fileManager.removeItem(at: file)
                    } catch let error as NSError {
                        debugPrint("Ooops! Something went wrong: \(error)")
                    }
                }
            } catch let error as NSError {
                print(error.localizedDescription)
            }
        }
    }

    func isDirectoryE2EE(serverUrl: String, urlBase: String, userId: String, account: String) -> Bool {
        guard serverUrl != getHomeServer(urlBase: urlBase, userId: userId) else {
            return false
        }
        if let metadata = NCManageDatabase.shared.getMetadataDirectory(serverUrl: serverUrl, account: account) {
            return metadata.e2eEncrypted
        }
        return false
    }

    func isDirectoryE2EEAsync(serverUrl: String, urlBase: String, userId: String, account: String) async -> Bool {
        guard serverUrl != getHomeServer(urlBase: urlBase, userId: userId) else {
            return false
        }
        if let metadata = await NCManageDatabase.shared.getMetadataDirectoryAsync(serverUrl: serverUrl, account: account) {
            return metadata.e2eEncrypted
        }
        return false
    }
    /// Traverses up the directory hierarchy from the given URL and returns the topmost directory
    /// that is marked as end-to-end encrypted (`e2eEncrypted == true`).
    /// The search stops when a non-encrypted parent is found or when the root is reached.
    /// - Parameters:
    ///   - serverUrl: The full URL of the starting directory (may include trailing slash).
    ///   - account: The account identifier used to query metadata.
    /// - Returns: The topmost `tableMetadata` that is end-to-end encrypted, or `nil` if none is found.
    func getMetadataE2EETopAsync(serverUrl: String, session: NCSession.Session) async -> tableMetadata? {
        let homeServer = getHomeServer(session: session)
        guard var url = URL(string: serverUrl) else {
            return nil
        }
        var top: tableMetadata?

        while true {
            var urlString = url.absoluteString

            // Remove trailing slash if present to conform to metadata key format
            if urlString.hasSuffix("/") {
                urlString.removeLast()
            }
            // Decode the URL to match Realm keys
            guard let decodedUrlString = urlString.removingPercentEncoding else {
                return top
            }

            // Query metadata for current directory
            if let metadata = NCManageDatabase.shared.getMetadataDirectory(serverUrl: decodedUrlString, account: session.account) {
                if metadata.e2eEncrypted {
                    top = metadata
                } else {
                    return top
                }
            } else {
                return top
            }

            // Move to the parent directory
            let parent = url.deletingLastPathComponent()

            // Check if we reached the homeServer (decoded too)
            let normalizedParent = parent.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard let decodedParent = normalizedParent.removingPercentEncoding else {
                break
            }
            if decodedParent == homeServer {
                break
            }

            url = parent
        }

        return top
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

    func cleanUpAsync() async {
        let days = TimeInterval(NCPreferences().cleanUpDay)
        guard days > 0 else {
            return
        }

        let database = NCManageDatabase.shared
        let minimumDate = Date().addingTimeInterval(-days * 24 * 60 * 60)
        let storageURL = URL(fileURLWithPath: getDirectoryProviderStorage())
        let manager = FileManager.default
        var protectedOcIds = Set<String>()

        let directories = await database.getTablesDirectoryAsync(
            predicate: NSPredicate(format: "offline == true"),
            sorted: "serverUrl",
            ascending: true
        )

        for directory in directories {
            let serverUrl = directory.serverUrl.hasSuffix("/")
                ? String(directory.serverUrl.dropLast())
                : directory.serverUrl
            let metadatas: [tableMetadata] = await database.getMetadatasAsync(
                predicate: NSPredicate(
                    format: "account == %@ AND directory == false AND (serverUrl == %@ OR serverUrl BEGINSWITH %@)",
                    directory.account,
                    serverUrl,
                    serverUrl + "/"
                )
            )

            protectedOcIds.insert(directory.ocId)
            protectedOcIds.formUnion(metadatas.map(\.ocId))
        }

        let localFiles = await database.getTableLocalFilesAsync(
            predicate: NSPredicate(format: "offline == false"),
            sorted: "lastOpeningDate",
            ascending: true
        )

        let localFilesByOcId = Dictionary(
            uniqueKeysWithValues: localFiles.map { ($0.ocId, $0) }
        )

        let fileURLs = await enumerateFilesAsync(
            at: storageURL,
            includingPropertiesForKeys: [.isRegularFileKey]
        )

        var processedOcIds = Set<String>()

        for fileURL in fileURLs {
            guard let attributes = try? manager.attributesOfItem(atPath: fileURL.path),
                  attributes[.type] as? FileAttributeType != .typeDirectory,
                  ((attributes[.size] as? NSNumber)?.uint64Value ?? 0) > 0 else {
                continue
            }
            let directoryURL = fileURL.deletingLastPathComponent()
            let ocId = directoryURL.lastPathComponent

            if protectedOcIds.contains(ocId) {
                continue
            }

            if let modificationDate = attributes[.modificationDate] as? Date,
               modificationDate < minimumDate {
                let fileName = fileURL.lastPathComponent

                if NCGlobal.shared.previewExtAll.contains(where: { fileName.hasSuffix($0) }) {
                    try? manager.removeItem(at: fileURL)
                    continue
                }
            }

            guard !processedOcIds.contains(ocId),
                  let localFile = localFilesByOcId[ocId],
                  (localFile.lastOpeningDate as Date) < minimumDate else {
                continue
            }

#if NC
            if NCPDFEditStore.protects(ocId, in: directoryURL.deletingLastPathComponent()) { continue }
#endif
            processedOcIds.insert(ocId)

            guard let directoryContents = try? manager.contentsOfDirectory(
                at: directoryURL,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: []
            ) else {
                continue
            }

            for itemURL in directoryContents {
                guard let itemAttributes = try? manager.attributesOfItem(atPath: itemURL.path),
                      itemAttributes[.type] as? FileAttributeType != .typeDirectory,
                      ((itemAttributes[.size] as? NSNumber)?.uint64Value ?? 0) > 0 else {
                    continue
                }

                try? manager.removeItem(at: itemURL)
                manager.createFile(
                    atPath: itemURL.path,
                    contents: nil,
                    attributes: nil
                )
            }

            await database.deleteLocalFileAsync(id: ocId)
        }
    }

    func createGranularityPath(asset: PHAsset? = nil, serverUrlBase: String? = nil, granularity: Int? = nil) -> String {
        let selectedGranularity = granularity ?? NCManageDatabase.shared.getAccountAutoUploadSubfolderGranularity()
        let dateFormatter = DateFormatter()
        let date = asset?.creationDate ?? Date()
        var path = ""

        dateFormatter.dateFormat = "yyyy"
        let year = dateFormatter.string(from: date)

        dateFormatter.dateFormat = "MM"
        let month = dateFormatter.string(from: date)

        dateFormatter.dateFormat = "dd"
        let day = dateFormatter.string(from: date)

        if selectedGranularity == NCGlobal.shared.subfolderGranularityYearly {
            path = year
        } else if selectedGranularity == NCGlobal.shared.subfolderGranularityDaily {
            path = "\(year)/\(month)/\(day)"
        } else {
            path = "\(year)/\(month)"
        }

        if let serverUrlBase {
            return serverUrlBase + "/" + path
        }

        return path
    }

    func extractFileIdFromFPath(from urlString: String?) -> String? {
        guard let urlString,
              var url = URL(string: urlString) else {
            return nil
        }
        if url.lastPathComponent.isEmpty {
            url.deleteLastPathComponent()
        }
        let id = url.lastPathComponent
        let parent = url.deletingLastPathComponent().lastPathComponent
        return parent == "f" ? id : nil
    }

    /// Extracts the numeric fileId prefix from a Nextcloud ocId.
    ///
    /// - Parameter ocId: Nextcloud ocId, usually composed by a numeric fileId prefix and an instance suffix.
    /// - Returns: Numeric fileId string if available.
    func extractFileId(from ocId: String) -> String? {
        let prefix = ocId.prefix { character in
            character.isNumber
        }

        guard !prefix.isEmpty else {
            return nil
        }

        return String(Int(prefix) ?? 0)
    }
}
