// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2024 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import UIKit
import RealmSwift
import NextcloudKit

extension NCManageDatabase {

    // MARK: - Realm Write

    /// Updates session-related fields for a given `tableMetadata` object, in an async-safe Realm write.
    ///
    /// - Parameters:
    ///   - ocId: Unique identifier of the metadata entry.
    ///   - newFileName: Optional new filename.
    ///   - session: Optional session identifier.
    ///   - sessionTaskIdentifier: Optional task ID.
    ///   - sessionError: Optional error string (clears error code and kind if empty).
    ///   - selector: Optional session selector.
    ///   - status: Optional metadata status (may reset sessionDate).
    ///   - etag: Optional ETag string.
    ///   - errorCode: Optional error code to persist.
    ///   - errorKind: Optional `NKError.Kind` raw value to persist.
    /// - Returns: A detached copy of the updated `tableMetadata` object, or `nil` if not found.
    func setMetadataSessionAsync(account: String? = nil,
                                 ocId: String? = nil,
                                 serverUrlFileName: String? = nil,
                                 newFileName: String? = nil,
                                 session: String? = nil,
                                 sessionTaskIdentifier: Int? = nil,
                                 sessionError: String? = nil,
                                 selector: String? = nil,
                                 status: Int? = nil,
                                 etag: String? = nil,
                                 errorCode: Int? = nil,
                                 errorKind: String? = nil) async {
        var query: NSPredicate = NSPredicate()
        if let ocId {
            query = NSPredicate(format: "ocId == %@", ocId)
        } else if let account, let serverUrlFileName {
            query = NSPredicate(format: "account == %@ AND serverUrlFileName == %@", account, serverUrlFileName)
        } else {
            return
        }

        await core.performRealmWriteAsync { realm in
            guard let metadata = realm.objects(tableMetadata.self)
                .filter(query)
                .first else {
                    return
            }

            metadata.sessionDate = Date()

            if let name = newFileName {
                metadata.fileName = name
                metadata.fileNameView = name
            }

            if let session {
                metadata.session = session
            }

            if let sessionTaskIdentifier {
                metadata.sessionTaskIdentifier = sessionTaskIdentifier
            }

            if let sessionError {
                metadata.sessionError = sessionError
                if sessionError.isEmpty {
                    metadata.errorCode = 0
                    metadata.errorKind = ""
                }
            }

            if let selector {
                metadata.sessionSelector = selector
            }

            if let status {
                metadata.status = status
                switch status {
                case NCGlobal.shared.metadataStatusWaitDownload,
                     NCGlobal.shared.metadataStatusWaitUpload:
                    metadata.sessionDate = Date()
                case NCGlobal.shared.metadataStatusNormal:
                    metadata.sessionDate = nil
                default: break
                }
            }

            if let etag {
                metadata.etag = etag
            }

            if let errorCode {
                metadata.errorCode = errorCode
            }

            if let errorKind {
                metadata.errorKind = errorKind
            }
        }
    }

    /// Moves the auto uploads of one media type that have not started yet to the session that matches
    /// the "Wi-Fi only" setting, so changing it while auto upload is active also applies to the queue.
    /// Uploads already in progress keep their session.
    func setAutoUploadWaitingSessionAsync(account: String, classFile: String, wifiOnly: Bool) async {
        await core.performRealmWriteAsync { realm in
            Self.setAutoUploadWaitingSession(in: realm, account: account, classFile: classFile, wifiOnly: wifiOnly)
        }
    }

    /// Updates the waiting auto uploads in `realm`; must be called inside a write transaction.
    static func setAutoUploadWaitingSession(in realm: Realm, account: String, classFile: String, wifiOnly: Bool) {
        let sessionCellular = NextcloudKit.shared.nkCommonInstance.identifierSessionUploadBackground
        let sessionWiFi = NextcloudKit.shared.nkCommonInstance.identifierSessionUploadBackgroundWWan
        let oldSession = wifiOnly ? sessionCellular : sessionWiFi
        let newSession = wifiOnly ? sessionWiFi : sessionCellular

        // A Live Photo is a photo: its video waits with the session of the Photos setting, not the Videos one.
        let isImage = classFile == NKTypeClassFile.image.rawValue
        let mediaType = isImage
            ? "(classFile == %@ OR (classFile == '\(NKTypeClassFile.video.rawValue)' AND livePhotoFile != ''))"
            : "(classFile == %@ AND livePhotoFile == '')"
        let metadatas = realm.objects(tableMetadata.self)
            .filter("account == %@ AND \(mediaType) AND sessionSelector == %@ AND status == %d AND session == %@",
                    account,
                    classFile,
                    NCGlobal.shared.selectorUploadAutoUpload,
                    NCGlobal.shared.metadataStatusWaitUpload,
                    oldSession)

        for metadata in metadatas {
            metadata.session = newSession
        }
    }

    /// Returns false if a file is busy, or nil if the transaction could not be committed.
    func setMetadataStatusWaitDeleteAsync(ocIds: Set<String>) async -> Bool? {
        let normalStatus = NCGlobal.shared.metadataStatusNormal
        let waitDeleteStatus = NCGlobal.shared.metadataStatusWaitDelete

        return await core.performRealmWriteWithResultAsync { realm in
            let metadatas = ocIds.compactMap { realm.object(ofType: tableMetadata.self, forPrimaryKey: $0) }
            guard metadatas.allSatisfy({ $0.status == normalStatus }) else { return false }

            let sessionDate = Date()
            for metadata in metadatas {
                metadata.status = waitDeleteStatus
                metadata.sessionDate = sessionDate
            }
            return true
        }
    }

    /// Asynchronously sets a metadata record into "wait download" state.
    /// - Parameters:
    ///   - ocId: The object ID of the metadata.
    ///   - session: The session name to associate.
    ///   - selector: The selector name to track the download.
    ///   - sceneIdentifier: Optional scene ID.
    /// - Returns: An unmanaged copy of the updated metadata, or nil if not found.
    @discardableResult
    func setMetadataSessionInWaitDownloadAsync(ocId: String,
                                               session: String,
                                               selector: String,
                                               sceneIdentifier: String? = nil) async -> tableMetadata? {
        await core.performRealmWriteAsync { realm in
            guard let metadata = realm.objects(tableMetadata.self)
                .filter("ocId == %@", ocId)
                .first else {
                return
            }

            metadata.sessionDate = Date()
            metadata.sceneIdentifier = sceneIdentifier
            metadata.session = session
            metadata.sessionTaskIdentifier = 0
            metadata.sessionError = ""
            metadata.errorKind = ""
            metadata.sessionSelector = selector
            metadata.status = NCGlobal.shared.metadataStatusWaitDownload
        }

        return await core.performRealmReadAsync { realm in
            realm.objects(tableMetadata.self)
                .filter("ocId == %@", ocId)
                .first?
                .detachedCopy()
        }
    }

    /// Asynchronously clears session-related metadata for a list of `tableMetadata` entries.
    /// - Parameter metadatas: An array of `tableMetadata` objects to be cleared and updated.
    func clearMetadatasSessionAsync(metadatas: [tableMetadata]) async {
        guard !metadatas.isEmpty else {
            return
        }

        // Detach objects before modifying
        var detachedMetadatas = metadatas.map { $0.detachedCopy() }

        // Apply modifications
        detachedMetadatas = detachedMetadatas.map { metadata in
            metadata.sessionDate = nil
            metadata.sceneIdentifier = nil
            metadata.session = ""
            metadata.sessionTaskIdentifier = 0
            metadata.sessionError = ""
            metadata.errorKind = ""
            metadata.sessionSelector = ""
            metadata.status = NCGlobal.shared.metadataStatusNormal
            return metadata
        }

        // Write to Realm asynchronously
        await core.performRealmWriteAsync { realm in
            detachedMetadatas.forEach { metadata in
                realm.add(metadata, update: .all)
            }
        }
    }

    func clearMetadatasSessionAsync(ocId: String) async {
        await core.performRealmWriteAsync { realm in
            guard let object = realm.object(ofType: tableMetadata.self, forPrimaryKey: ocId) else { return }

            object.session = ""
            object.sessionError = ""
            object.errorKind = ""
            object.sessionTaskIdentifier = 0
            object.status = NCGlobal.shared.metadataStatusNormal
        }
    }
}
