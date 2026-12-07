// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit
import NextcloudKit

/// Team and user avatars, kept in memory so list rows don't download them again.
@MainActor
final class NCTeamAvatarCache {
    static let shared = NCTeamAvatarCache()

    private var images: [String: UIImage] = [:]
    /// Teams without an avatar, e.g. on servers before Nextcloud 34.
    private var teamsWithoutAvatar: Set<String> = []
    private let utilityFileSystem = NCUtilityFileSystem()

    func image(for source: NCTeamAvatarSource, account: String, urlBase: String) async -> UIImage? {
        let key = "\(account)|\(source)"

        if let image = images[key] {
            return image
        }

        let image: UIImage?

        switch source {
        case .team(let id):
            guard !teamsWithoutAvatar.contains(key) else { return nil }

            let result = await teamAvatar(teamId: id, account: account)

            if result.isMissing {
                teamsWithoutAvatar.insert(key)
            }

            image = result.image

        case .user(let id):
            image = await userAvatar(userId: id, account: account, urlBase: urlBase)
        }

        images[key] = image

        return image
    }

    /// `isMissing` only when the server has no avatar, so connection errors are retried.
    private func teamAvatar(teamId: String, account: String) async -> (image: UIImage?, isMissing: Bool) {
        let result = await NextcloudKit.shared.downloadTeamAvatar(teamId: teamId, account: account)

        guard result.error == .success else {
            return (nil, result.error.kind == .notFound)
        }

        let image = result.data.flatMap(UIImage.init(data:))

        return (image, image == nil)
    }

    /// Same storage as the share cells: a file per user, refreshed by etag.
    private func userAvatar(userId: String, account: String, urlBase: String) async -> UIImage? {
        let fileName = NCSession.shared.getFileName(urlBase: urlBase, user: userId)
        let localPath = utilityFileSystem.createServerUrl(serverUrl: utilityFileSystem.directoryUserData, fileName: fileName)
        let etag = await NCManageDatabase.shared.getTableAvatarAsync(fileName: fileName)?.etag

        let result = await NextcloudKit.shared.downloadAvatarAsync(user: userId,
                                                                   fileNameLocalPath: localPath,
                                                                   sizeImage: NCGlobal.shared.avatarSize,
                                                                   avatarSizeRounded: NCGlobal.shared.avatarSizeRounded,
                                                                   etagResource: etag,
                                                                   account: account)

        if result.error == .success, let image = result.imageAvatar, let newEtag = result.etag, newEtag != etag {
            await NCManageDatabase.shared.addAvatarAsync(fileName: fileName, etag: newEtag)

            return image
        }

        return UIImage(contentsOfFile: localPath)
    }
}
