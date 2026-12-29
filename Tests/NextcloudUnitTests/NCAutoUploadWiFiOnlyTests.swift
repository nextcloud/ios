// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NextcloudKit
import RealmSwift
import Testing
@testable import Nextcloud

@Suite("Auto upload Wi-Fi only")
struct NCAutoUploadWiFiOnlyTests {
    private let sessionCellular = NextcloudKit.shared.nkCommonInstance.identifierSessionUploadBackground
    private let sessionWiFi = NextcloudKit.shared.nkCommonInstance.identifierSessionUploadBackgroundWWan

    private func makeRealm() throws -> Realm {
        try Realm(configuration: Realm.Configuration(
            inMemoryIdentifier: UUID().uuidString,
            objectTypes: [tableMetadata.self, tableMetadataTag.self, NCKeyValue.self]
        ))
    }

    private func makeUpload(_ ocId: String,
                            account: String = "account",
                            classFile: NKTypeClassFile = .image,
                            selector: String = NCGlobal.shared.selectorUploadAutoUpload,
                            status: Int = NCGlobal.shared.metadataStatusWaitUpload,
                            livePhotoFile: String = "",
                            session: String) -> tableMetadata {
        let metadata = tableMetadata()
        metadata.ocId = ocId
        metadata.account = account
        metadata.classFile = classFile.rawValue
        metadata.sessionSelector = selector
        metadata.status = status
        metadata.livePhotoFile = livePhotoFile
        metadata.session = session
        return metadata
    }

    @Test("The video of a Live Photo follows the Photos setting, not the Videos one")
    func livePhotoVideo() throws {
        let realm = try makeRealm()
        try realm.write {
            realm.add([
                makeUpload("image", livePhotoFile: "IMG.MOV", session: sessionWiFi),
                makeUpload("pairedVideo", classFile: .video, livePhotoFile: "IMG.HEIC", session: sessionWiFi),
                makeUpload("video", classFile: .video, session: sessionWiFi)
            ])
            NCManageDatabase.setAutoUploadWaitingSession(in: realm, account: "account", classFile: NKTypeClassFile.video.rawValue, wifiOnly: false)
        }

        func session(_ ocId: String) -> String? {
            realm.object(ofType: tableMetadata.self, forPrimaryKey: ocId)?.session
        }
        #expect(session("video") == sessionCellular)
        #expect(session("pairedVideo") == sessionWiFi)

        try realm.write {
            NCManageDatabase.setAutoUploadWaitingSession(in: realm, account: "account", classFile: NKTypeClassFile.image.rawValue, wifiOnly: false)
        }
        #expect(session("image") == sessionCellular)
        #expect(session("pairedVideo") == sessionCellular)
    }

    @Test("Turning Wi-Fi only on moves only waiting auto uploads of that media type and account")
    func wifiOnlyOn() throws {
        let realm = try makeRealm()
        try realm.write {
            realm.add([
                makeUpload("waiting", session: sessionCellular),
                makeUpload("video", classFile: .video, session: sessionCellular),
                makeUpload("otherAccount", account: "other", session: sessionCellular),
                makeUpload("manual", selector: NCGlobal.shared.selectorUploadFile, session: sessionCellular),
                makeUpload("uploading", status: NCGlobal.shared.metadataStatusUploading, session: sessionCellular)
            ])
            NCManageDatabase.setAutoUploadWaitingSession(in: realm, account: "account", classFile: NKTypeClassFile.image.rawValue, wifiOnly: true)
        }

        func session(_ ocId: String) -> String? {
            realm.object(ofType: tableMetadata.self, forPrimaryKey: ocId)?.session
        }
        #expect(session("waiting") == sessionWiFi)
        #expect(session("video") == sessionCellular)
        #expect(session("otherAccount") == sessionCellular)
        #expect(session("manual") == sessionCellular)
        #expect(session("uploading") == sessionCellular)
    }

    @Test("Turning Wi-Fi only off lets waiting auto uploads use cellular data")
    func wifiOnlyOff() throws {
        let realm = try makeRealm()
        try realm.write {
            realm.add(makeUpload("waiting", classFile: .video, session: sessionWiFi))
            NCManageDatabase.setAutoUploadWaitingSession(in: realm, account: "account", classFile: NKTypeClassFile.video.rawValue, wifiOnly: false)
        }

        #expect(realm.object(ofType: tableMetadata.self, forPrimaryKey: "waiting")?.session == sessionCellular)
    }
}
