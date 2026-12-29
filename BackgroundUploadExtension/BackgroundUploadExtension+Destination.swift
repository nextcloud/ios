// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Photos
import NextcloudKit

extension BackgroundUploadExtension {
    /// Builds the authenticated WebDAV PUT request that PhotoKit uses as an upload destination.
    /// Applies network policy and asset timestamps, returning `nil` when URL or session data is invalid.
    func buildDestination(metadata: tableMetadata, asset: PHAsset) -> URLRequest? {
        guard let url = metadata.serverUrlFileName.encodedToUrl as? URL else {
            logError("Invalid destination URL: \(metadata.serverUrlFileName)")
            return nil
        }

        guard let nkSession = nkComm.nksessions.session(forAccount: metadata.account) else {
            logError("Session not found for account: \(metadata.account)")
            return nil
        }

        let wifiOnly = metadata.session == nkComm.identifierSessionUploadBackgroundWWan
        let loginString = "\(nkSession.user):\(nkSession.password)"
        var request = URLRequest(url: url)

        guard let loginData = loginString.data(using: .utf8) else {
            logError("Unable to encode credentials for account: \(metadata.account)")
            return nil
        }

        request.httpMethod = "PUT"
        request.allowsCellularAccess = !wifiOnly
        request.allowsExpensiveNetworkAccess = true
        request.setValue(nkSession.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("Basic \(loginData.base64EncodedString())", forHTTPHeaderField: "Authorization")
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        if database.getTableAccount(account: metadata.account)?.autoUploadForceReupload != true {
            request.setValue("*", forHTTPHeaderField: "If-None-Match")
        }
        // Let Nextcloud create missing auto-upload folders and identify PhotoKit-specific requests.
        request.setValue("1", forHTTPHeaderField: "X-NC-WebDAV-Auto-Mkcol")
        request.setValue("1", forHTTPHeaderField: "X-NC-PhotoKit-Upload")

        // Nextcloud rejects both headers for values of one day or less (`MtimeSanitizer`), after the
        // file is already written; omit them for such dates (e.g. a camera clock reset to 1970).
        let minimumAcceptedTimestamp: TimeInterval = 24 * 60 * 60

        if let creationDate = asset.creationDate,
           creationDate.timeIntervalSince1970 > minimumAcceptedTimestamp {
            request.setValue("\(creationDate.timeIntervalSince1970)", forHTTPHeaderField: "X-OC-CTime")
            // The capture date is the modification date too: Photos moves the asset's own on every
            // edit of its metadata, which would file an old photo under the day of that edit.
            request.setValue("\(creationDate.timeIntervalSince1970)", forHTTPHeaderField: "X-OC-MTime")
        }

        logInfo("Destination created for \(metadata.fileName) -> \(metadata.serverUrlFileName)")

        return request
    }
}
