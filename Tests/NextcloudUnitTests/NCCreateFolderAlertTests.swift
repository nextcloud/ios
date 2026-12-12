// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 zouxianxian
// SPDX-License-Identifier: GPL-3.0-or-later

import NextcloudKit
import Testing
import UIKit
@testable import Nextcloud

@MainActor
struct NCCreateFolderAlertTests {
    @Test("Folders cannot be saved with spreadsheet separators", arguments: ["Project\tNotes", "Project\t", "Project\nNotes", "Project\r\nNotes"])
    func correctingPastedFolderName(_ name: String) throws {
        let session = NCSession.Session(account: UUID().uuidString, urlBase: "https://example.invalid", user: "user", userId: "user")
        let alert = UIAlertController.createFolderWith(serverUrl: session.urlBase, session: session, capabilities: NKCapabilities.Capabilities())
        let field = try #require(alert.textFields?.first)
        let save = try #require(alert.actions.first { $0.style == .default })

        field.text = name
        field.sendActions(for: .editingChanged)
        if name.contains("\t") || field.text == name {
            #expect(field.text == name)
            #expect(!save.isEnabled)
        } else {
            // Some UIKit versions replace pasted line breaks with spaces.
            #expect(field.text == "Project Notes")
            #expect(save.isEnabled)
        }

        field.text = "Café  Αθήνα 项目"
        field.sendActions(for: .editingChanged)
        #expect(save.isEnabled)
        #expect(field.text == "Café  Αθήνα 项目")
    }
}
