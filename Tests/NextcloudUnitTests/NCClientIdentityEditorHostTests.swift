// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import Nextcloud

@Suite("Client certificate editor hosts")
struct NCClientIdentityEditorHostTests {
    private let urlBase = "https://cloud.example.com"

    @Test("An editor on the account's host needs no extra host", arguments: [
        "https://cloud.example.com/index.php/apps/richdocuments/direct/token",
        "https://CLOUD.example.com/index.php/apps/files/directEditing/token",
        "https://cloud.example.com:443/index.php/apps/text/token"
    ])
    func accountHost(link: String) throws {
        let url = try #require(URL(string: link))

        #expect(NCClientIdentity.editorHosts(for: [url], urlBase: urlBase).isEmpty)
    }

    @Test("A subpath install shares its host")
    func subpath() throws {
        let url = try #require(URL(string: "https://cloud.example.com/nextcloud/index.php/apps/files/directEditing/token"))

        #expect(NCClientIdentity.editorHosts(for: [url], urlBase: "https://cloud.example.com/nextcloud").isEmpty)
    }

    @Test("An editor on another host or port is allowed", arguments: [
        "https://office.example.com/browser/cool.html",
        "https://cloud.example.com:8443/index.php/apps/richdocuments/direct/token",
        "http://cloud.example.com/index.php/apps/richdocuments/direct/token"
    ])
    func otherHost(link: String) throws {
        let url = try #require(URL(string: link))

        #expect(NCClientIdentity.editorHosts(for: [url], urlBase: urlBase) == [url])
    }

    @Test("A Collabora server on its own host is allowed next to a link on the account's host")
    func documentServerHost() throws {
        let link = try #require(URL(string: "https://cloud.example.com/index.php/apps/richdocuments/direct/token"))
        let documentServer = try #require(URL(string: "https://office.example.com"))

        #expect(NCClientIdentity.editorHosts(for: [link, documentServer], urlBase: urlBase) == [documentServer])
    }

    @Test("The richdocuments capabilities name the Collabora servers")
    func documentServers() throws {
        let capabilities = Data("""
            {"ocs": {"data": {"capabilities": {"richdocuments": {"config": {
                "public_wopi_url": "https://office.example.com",
                "wopi_url": "http://collabora:9980",
                "timeout": 15
            }}}}}}
            """.utf8)
        let publicServer = try #require(URL(string: "https://office.example.com"))
        let internalServer = try #require(URL(string: "http://collabora:9980"))

        #expect(NCClientIdentity.documentServers(inCapabilities: capabilities) == [publicServer, internalServer])
    }

    @Test("A server without Collabora names none", arguments: [
        #"{"ocs": {"data": {"capabilities": {}}}}"#,
        #"{"ocs": {"data": {"capabilities": {"richdocuments": {"config": {"public_wopi_url": "", "wopi_url": ""}}}}}}"#,
        "not json"
    ])
    func noDocumentServers(json: String) {
        #expect(NCClientIdentity.documentServers(inCapabilities: Data(json.utf8)).isEmpty)
    }
}
