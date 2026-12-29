// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import Nextcloud

@Suite("Open file link")
struct NCOpenFileLinkTests {
    private let urlBase = "https://cloud.example.com"

    @Test("The widget link without index.php is accepted")
    func linkWithoutIndexPhp() throws {
        let link = try #require(URL(string: "https://cloud.example.com/f/123"))
        #expect(SceneDelegate.isFileLink(link, urlBase: urlBase, fileId: "123"))
    }

    @Test("The Talk link with index.php is accepted")
    func linkWithIndexPhp() throws {
        let link = try #require(URL(string: "https://cloud.example.com/index.php/f/123"))
        #expect(SceneDelegate.isFileLink(link, urlBase: urlBase, fileId: "123"))
    }

    @Test("A server in a subfolder is accepted in both forms")
    func serverInSubfolder() throws {
        let urlBase = "https://example.com/nextcloud"
        let plain = try #require(URL(string: "https://example.com/nextcloud/f/7"))
        let indexPhp = try #require(URL(string: "https://example.com/nextcloud/index.php/f/7"))
        #expect(SceneDelegate.isFileLink(plain, urlBase: urlBase, fileId: "7"))
        #expect(SceneDelegate.isFileLink(indexPhp, urlBase: urlBase, fileId: "7"))
    }

    @Test("A link to another server or another path is rejected")
    func otherServerOrPath() throws {
        let otherServer = try #require(URL(string: "https://evil.example.com/index.php/f/123"))
        let otherPath = try #require(URL(string: "https://cloud.example.com/apps/f/123"))
        #expect(!SceneDelegate.isFileLink(otherServer, urlBase: urlBase, fileId: "123"))
        #expect(!SceneDelegate.isFileLink(otherPath, urlBase: urlBase, fileId: "123"))
    }
}
