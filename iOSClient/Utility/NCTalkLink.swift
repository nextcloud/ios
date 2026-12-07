// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Links that open a conversation in the Nextcloud Talk app.
enum NCTalkLink {
    static func conversation(urlBase: String, userId: String, roomToken: String) -> URL? {
        url(urlBase: urlBase, userId: userId, target: URLQueryItem(name: "withRoomToken", value: roomToken))
    }

    static func chat(urlBase: String, userId: String, withUser user: String) -> URL? {
        url(urlBase: urlBase, userId: userId, target: URLQueryItem(name: "withUser", value: user))
    }

    private static func url(urlBase: String, userId: String, target: URLQueryItem) -> URL? {
        var components = URLComponents()
        components.scheme = "nextcloudtalk"
        components.host = "open-conversation"
        components.queryItems = [
            URLQueryItem(name: "server", value: urlBase),
            URLQueryItem(name: "user", value: userId),
            target
        ]

        // URLComponents keeps "+", which Talk would read as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")

        return components.url
    }
}
