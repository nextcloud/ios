// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
import NextcloudKit
@testable import Nextcloud

@Suite("NCTeamResourceTarget")
struct NCTeamResourceTargetTests {
    private let home = "https://cloud.example.com/remote.php/dav/files/alice"
    private let urlBase = "https://cloud.example.com"

    private func resource(provider: String, id: String = "42", label: String = "Label", url: String = "") -> NKTeamResource {
        NKTeamResource(id: id, label: label, url: url, provider: NKTeamResourceProvider(id: provider, name: provider))
    }

    private func target(_ resource: NKTeamResource) -> NCTeamResourceTarget? {
        NCTeamResourceTarget(resource: resource, homeServer: home, urlBase: urlBase, userId: "alice")
    }

    @Test("Files open by file id")
    func file() {
        #expect(target(resource(provider: "files", id: "123")) == .file(fileId: "123"))
    }

    @Test("Team folders open at their mount point", arguments: [
        ("Marketing", "/Marketing"),
        ("/Marketing/", "/Marketing"),
        ("Projects/Launch", "/Projects/Launch")
    ])
    func teamFolder(label: String, path: String) {
        #expect(target(resource(provider: "groupfolders", label: label)) == .folder(serverUrl: home + path))
    }

    @Test("A team folder without a mount point falls back to its web page")
    func teamFolderWithoutLabel() {
        let url = "https://cloud.example.com/apps/files/?dir=/Marketing"

        #expect(target(resource(provider: "groupfolders", label: "", url: url)) == .web(URL(string: url)!))
        #expect(target(resource(provider: "groupfolders", label: "")) == nil)
    }

    @Test("Collectives wait for the Collectives folder")
    func collective() {
        #expect(target(resource(provider: "collectives", label: "Handbook")) == .collective(name: "Handbook"))
        #expect(NCTeamResourceTarget.collectiveServerUrl(homeServer: home, userFolder: "/Collectives/", name: "Handbook") == home + "/Collectives/Handbook")
    }

    @Test("Talk opens the conversation in the Talk app")
    func talk() {
        let expected = NCTalkLink.conversation(urlBase: urlBase, userId: "alice", roomToken: "room1")

        #expect(target(resource(provider: "talk", id: "room1")) == expected.map { NCTeamResourceTarget.talk($0) })
    }

    @Test("Deck and unknown providers open the web page, resolved against the server")
    func web() {
        #expect(target(resource(provider: "deck", url: "/apps/deck/#/board/1")) == .web(URL(string: "https://cloud.example.com/apps/deck/#/board/1")!))
        #expect(target(resource(provider: "polls", url: "https://cloud.example.com/apps/polls/1")) == .web(URL(string: "https://cloud.example.com/apps/polls/1")!))
        #expect(target(resource(provider: "polls")) == nil)
    }

    @Test("Links resolve against a server in a subfolder")
    func absoluteURL() {
        let urlBase = "https://cloud.example.com/nc"

        #expect(NCTeamDetailModel.absoluteURL("index.php/apps/contacts/circle/abc", urlBase: urlBase)?.absoluteString == "https://cloud.example.com/nc/index.php/apps/contacts/circle/abc")
        #expect(NCTeamDetailModel.absoluteURL("/nc/apps/contacts", urlBase: urlBase)?.absoluteString == "https://cloud.example.com/nc/apps/contacts")
        #expect(NCTeamDetailModel.absoluteURL("https://other.example.com/x", urlBase: urlBase)?.absoluteString == "https://other.example.com/x")
        #expect(NCTeamDetailModel.absoluteURL("  ", urlBase: urlBase) == nil)
    }

    @Test("Team folders come first, the rest keeps server order")
    func ordering() {
        let talk = resource(provider: "talk", id: "1")
        let folder = resource(provider: "groupfolders", id: "2")
        let deck = resource(provider: "deck", id: "3")

        #expect(NCTeamDetailModel.ordered([talk, folder, deck]) == [folder, talk, deck])
    }
}
