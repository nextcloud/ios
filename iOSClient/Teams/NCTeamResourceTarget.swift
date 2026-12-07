// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NextcloudKit

/// Where a team resource opens: in Files, in Talk, or on the web.
enum NCTeamResourceTarget: Equatable {
    case file(fileId: String)
    case folder(serverUrl: String)
    /// A collective lives in the user's Collectives folder, which must be fetched first.
    case collective(name: String)
    case talk(URL)
    case web(URL)

    /// `nil` when the resource has nothing to open.
    init?(resource: NKTeamResource, homeServer: String, urlBase: String, userId: String) {
        let webURL = NCTeamDetailModel.absoluteURL(resource.url, urlBase: urlBase)

        switch resource.provider.kind {
        case .files:
            self = .file(fileId: resource.id)

        case .teamFolder:
            guard let serverUrl = Self.serverUrl(homeServer: homeServer, path: resource.label) else {
                guard let webURL else { return nil }

                self = .web(webURL)
                return
            }

            self = .folder(serverUrl: serverUrl)

        case .collectives:
            self = .collective(name: resource.label)

        case .talk:
            guard let talkURL = NCTalkLink.conversation(urlBase: urlBase, userId: userId, roomToken: resource.id) else { return nil }

            self = .talk(talkURL)

        case .deck, nil:
            guard let webURL else { return nil }

            self = .web(webURL)
        }
    }

    static func collectiveServerUrl(homeServer: String, userFolder: String, name: String) -> String? {
        serverUrl(homeServer: homeServer, path: userFolder + "/" + name)
    }

    /// Joins a path below the home folder; `nil` when the path is empty.
    private static func serverUrl(homeServer: String, path: String) -> String? {
        let components = path.split(separator: "/").map(String.init)

        guard !components.isEmpty else { return nil }

        return ([homeServer] + components).joined(separator: "/")
    }
}
