// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2025 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import UIKit
import NextcloudKit
import Alamofire
import LucidBanner

extension NCNetworking {
#if !EXTENSION
    func networkReachabilityObserver(_ typeReachability: NKTypeReachability) {
        if typeReachability == NKTypeReachability.reachableCellular || typeReachability == NKTypeReachability.reachableEthernetOrWiFi {
            lastReachability = true
        } else {
            if lastReachability {
                let windowScenes = UIApplication.shared.connectedScenes
                    .compactMap { $0 as? UIWindowScene }
                    .filter { $0.activationState == .foregroundActive || $0.activationState == .foregroundInactive }
                Task {
                    for windowScene in windowScenes {
                        await showWarningBanner(windowScene: windowScene,
                                                subtitle: "_network_not_available_",
                                                systemImage: "wifi.exclamationmark.circle",
                                                imageAnimation: .bounce,
                                                errorCode: NSURLErrorNotConnectedToInternet)
                    }
                }
            }
            lastReachability = false
        }
        networkReachability = typeReachability
        NotificationCenter.default.postOnMainThread(name: self.global.notificationCenterNetworkReachability, userInfo: nil)
    }
#endif

    // MARK: - Download NextcloudKitDelegate

    func downloadComplete(fileName: String, serverUrl: String, allHeaderFields: [AnyHashable: Any]?, task: URLSessionTask, error: NKError) {
        Task {
            await progressQuantizer.clear(serverUrlFileName: serverUrl + "/" + fileName)

            let etag = nkComm.normalizedETag(nkComm.findHeader("oc-etag", allHeaderFields: allHeaderFields))

#if EXTENSION_FILE_PROVIDER_EXTENSION
            await FileProviderData.shared.downloadComplete(fileName: fileName,
                                                           serverUrl: serverUrl,
                                                           allHeaderFields: allHeaderFields,
                                                           task: task,
                                                           error: error)
#else
            guard let metadata = await NCManageDatabase.shared.getMetadataAsync(predicate: NSPredicate(format: "serverUrl == %@ AND fileName == %@", serverUrl, fileName)) else {
                return
            }
            if error == .success {
                if isInBackground() {
                    await downloadSuccess(withMetadata: metadata, etag: etag)
                } else {
#if !EXTENSION
                    // Stored and announced at the next flush, together with the other finished downloads.
                    await NCNetworking.shared.metadataDownloadTranfersSuccess.append(metadata: metadata, etag: etag)
#else
                    await downloadSuccess(withMetadata: metadata, etag: etag)
#endif
                }
            } else {
                await downloadError(withMetadata: metadata, error: error)
            }
#endif
        }
    }

    func downloadingFinish(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        var metadata: tableMetadata?
        if let httpResponse = (downloadTask.response as? HTTPURLResponse) {
            if httpResponse.statusCode >= 200 && httpResponse.statusCode < 300,
               let url = downloadTask.currentRequest?.url,
               var serverUrl = url.deletingLastPathComponent().absoluteString.removingPercentEncoding {
                let fileName = url.lastPathComponent
                if serverUrl.hasSuffix("/") { serverUrl = String(serverUrl.dropLast()) }
                metadata = NCManageDatabase.shared.getMetadata(predicate: NSPredicate(format: "serverUrl == %@ AND fileName == %@", serverUrl, fileName))
                if let metadata {
#if NC
                    if NCPDFEditStore.pending(metadata) != nil { return }
#endif
                    let destinationFilePath = utilityFileSystem.getDirectoryProviderStorageOcId(metadata.ocId, fileName: metadata.fileName, userId: metadata.userId, urlBase: metadata.urlBase)
                    do {
                        if FileManager.default.fileExists(atPath: destinationFilePath) {
                            try FileManager.default.removeItem(atPath: destinationFilePath)
                        }
                        try FileManager.default.copyItem(at: location, to: NSURL.fileURL(withPath: destinationFilePath))
                    } catch {
                        print(error)
                    }
                }
            }
        }
    }

    func downloadProgress(_ progress: Float,
                          totalBytes: Int64,
                          totalBytesExpected: Int64,
                          fileName: String,
                          serverUrl: String,
                          session: URLSession,
                          task: URLSessionTask) {
        Task {
            guard await progressQuantizer.shouldEmit(serverUrlFileName: serverUrl + "/" + fileName, fraction: Double(progress)) else {
                return
            }

            await self.transferDispatcher.notifyAllDelegates { delegate in
                delegate.transferProgressDidUpdate(progress: progress,
                                                   totalBytes: totalBytes,
                                                   totalBytesExpected: totalBytesExpected,
                                                   fileName: fileName,
                                                   serverUrl: serverUrl)
            }
        }
    }

    // MARK: - Upload NextcloudKitDelegate

    func uploadComplete(fileName: String, serverUrl: String, allHeaderFields: [AnyHashable: Any]?, task: URLSessionTask, error: NKError) {
        Task {
            await progressQuantizer.clear(serverUrlFileName: serverUrl + "/" + fileName)

            let ocId = nkComm.findHeader("oc-fileid", allHeaderFields: allHeaderFields)
            let etag = nkComm.normalizedETag(nkComm.findHeader("oc-etag", allHeaderFields: allHeaderFields))
            let date = nkComm.findHeader("date", allHeaderFields: allHeaderFields)?.parsedDate(using: "EEE, dd MMM y HH:mm:ss zzz")
            let ownerId = nkComm.findHeader("x-nc-ownerid", allHeaderFields: allHeaderFields)
            let permissions = nkComm.findHeader("x-nc-permissions", allHeaderFields: allHeaderFields)

#if EXTENSION_FILE_PROVIDER_EXTENSION
                await FileProviderData.shared.uploadComplete(fileName: fileName,
                                                             serverUrl: serverUrl,
                                                             ocId: ocId,
                                                             etag: etag,
                                                             date: date,
                                                             ownerId: ownerId,
                                                             permissions: permissions,
                                                             task: task,
                                                             error: error)

#else
            guard let metadata = await NCManageDatabase.shared.getMetadataAsync(predicate: NSPredicate(format: "serverUrl == %@ AND fileName == %@ AND sessionTaskIdentifier == %d", serverUrl, fileName, task.taskIdentifier)) else {
                // The transfer is gone (cancelled, or already completed): remove only leftover transfers with this name.
                // A file that is already on the server keeps its metadata, for example the one this upload would have replaced.
                await NCManageDatabase.shared.deleteMetadataAsync(predicate: NSPredicate(format: "fileName == %@ AND serverUrl == %@ AND status != %d", fileName, serverUrl, global.metadataStatusNormal))
                return
            }

            if error == .success {
                if let ocId {
                    if isInBackground() {
                        await self.uploadSuccess(withMetadata: metadata,
                                                 ocId: ocId,
                                                 etag: etag,
                                                 date: date,
                                                 ownerId: ownerId,
                                                 permissions: permissions)
                    } else {
#if !EXTENSION
                        var backgroundAutoUpload: Bool?
                        do {
                            // Confirm extension-owned resources before releasing their pending Realm metadata.
                            backgroundAutoUpload = try await NCLocalDatabase.shared.recordAutoUploadTransfer(metadata, uploaded: true)
                            await NCManageDatabase.shared.deleteMetadataAsync(ocId: metadata.ocId)
                            // Remove the uploaded copy now and not at the flush: nothing else would
                            // remove it if the app stops while the result is still in the cache.
                            utilityFileSystem.removeFile(atPath: utilityFileSystem.getDirectoryProviderStorageOcId(metadata.ocId,
                                                                                                                   userId: metadata.userId,
                                                                                                                   urlBase: metadata.urlBase))
                        } catch {
                            // Keep the transfer and cache the server response for a later persistence retry.
                            nkLog(error: "Unable to persist background upload completion: \(error)")
                        }
                        await NCNetworking.shared.metadataUploadTranfersSuccess.append(metadata: metadata,
                                                                                       ocId: ocId,
                                                                                       date: date,
                                                                                       etag: etag,
                                                                                       ownerId: ownerId,
                                                                                       permissions: permissions,
                                                                                       backgroundAutoUpload: backgroundAutoUpload)
#endif
                    }
                } else {
                    // Without a file id the result cannot be stored: remove this transfer only, not every file with its name.
                    await NCManageDatabase.shared.deleteMetadataAsync(ocId: metadata.ocId)
                }
            } else {
                await uploadError(withMetadata: metadata, error: error)
            }
#endif
        }
    }

    func uploadProgress(_ progress: Float,
                        totalBytes: Int64,
                        totalBytesExpected: Int64,
                        fileName: String,
                        serverUrl: String,
                        session: URLSession,
                        task: URLSessionTask) {
        Task {
            guard await progressQuantizer.shouldEmit(serverUrlFileName: serverUrl + "/" + fileName, fraction: Double(progress)) else {
                return
            }

            await self.transferDispatcher.notifyAllDelegates { delegate in
                delegate.transferProgressDidUpdate(progress: progress,
                                                   totalBytes: totalBytes,
                                                   totalBytesExpected: totalBytesExpected,
                                                   fileName: fileName,
                                                   serverUrl: serverUrl)
            }
        }
    }
}
