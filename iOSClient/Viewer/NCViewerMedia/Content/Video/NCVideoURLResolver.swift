// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NextcloudKit

struct NCVideoURLResolver {
    private let utilityFileSystem = NCUtilityFileSystem()

    /// AVPlayer and VLC can present neither a certificate the user trusted manually nor a client certificate, so such files download first.
    static func requiresDownloadBeforePlayback(url: URL,
                                               urlBase: String,
                                               presentsClientCertificate: @autoclosure () -> Bool,
                                               isUserTrusted: (String) -> Bool = { NCNetworking.shared.requiresUserTrustedCertificate(for: $0) }) -> Bool {
        let hosts = [url.host, URL(string: urlBase)?.host].compactMap { $0 }

        if hosts.contains(where: isUserTrusted) {
            return true
        }

        return presentsClientCertificate()
    }

    func getVideoURL(metadata: NCMediaViewerItem, isLocal: Bool) async -> (url: URL?, autoplay: Bool, error: NKError) {
        if !metadata.url.isEmpty {
            if metadata.url.hasPrefix("/") {
                return (
                    url: URL(fileURLWithPath: metadata.url),
                    autoplay: true,
                    error: .success
                )
            } else {
                return (
                    url: URL(string: metadata.url),
                    autoplay: true,
                    error: .success
                )
            }
        }

        if isLocal {
            let localPath = utilityFileSystem.getDirectoryProviderStorageOcId(metadata.ocId, fileName: metadata.fileNameView, userId: metadata.userId, urlBase: metadata.urlBase)

            return (
                url: URL(fileURLWithPath: localPath),
                autoplay: true,
                error: .success
            )
        }

        return await getDirectDownloadURL(metadata: metadata)
    }

    private func getDirectDownloadURL(metadata: NCMediaViewerItem) async -> (url: URL?, autoplay: Bool, error: NKError) {
        await withCheckedContinuation { continuation in
            NextcloudKit.shared.getDirectDownload(fileId: metadata.fileId, account: metadata.account) { _ in
            } completion: { _, urlString, _, error in
                guard error == .success,
                      let urlString,
                      let url = URL(string: urlString) else {
                    continuation.resume(returning: (url: nil, autoplay: false, error: error))
                    return
                }

                continuation.resume(returning: (url: url, autoplay: true, error: error))
            }
        }
    }
}
