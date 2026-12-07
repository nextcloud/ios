// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import Nextcloud

@Suite("NCTalkLink")
struct NCTalkLinkTests {

    private func queryItems(_ url: URL?) -> [String: String] {
        let items = url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []

        return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
    }

    @Test("Builds a conversation link")
    func conversation() {
        let url = NCTalkLink.conversation(urlBase: "https://cloud.example.com/nc", userId: "alice", roomToken: "abc123")

        #expect(url?.scheme == "nextcloudtalk")
        #expect(url?.host == "open-conversation")
        #expect(queryItems(url) == ["server": "https://cloud.example.com/nc", "user": "alice", "withRoomToken": "abc123"])
    }

    @Test("Builds a one-to-one chat link")
    func chat() {
        let url = NCTalkLink.chat(urlBase: "https://cloud.example.com", userId: "alice", withUser: "bob")

        #expect(queryItems(url) == ["server": "https://cloud.example.com", "user": "alice", "withUser": "bob"])
    }

    @Test("Encodes reserved characters in values")
    func encoding() {
        let url = NCTalkLink.conversation(urlBase: "https://cloud.example.com", userId: "a+b&c=d e", roomToken: "x#y")

        #expect(url?.absoluteString.contains("user=a%2Bb%26c%3Dd%20e") == true)
        #expect(queryItems(url)["user"] == "a+b&c=d e")
        #expect(queryItems(url)["withRoomToken"] == "x#y")
    }
}
