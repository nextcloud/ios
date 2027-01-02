// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 zouxianxian
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NextcloudKit
import Testing
@testable import Nextcloud

@Suite
struct FileNameValidatorTests {
    @Test(arguments: ["Project\tNotes", "Project\t", "Project\nNotes", "Project\r\nNotes", "\u{0}Notes", "Project\u{1F}Notes"])
    func rejectsControlCharacters(_ name: String) {
        let error = FileNameValidator.checkFileName(name, account: nil, capabilities: NKCapabilities.Capabilities())
        #expect(error?.errorCode == NSURLErrorCannotCreateFile)
    }

    @Test
    func acceptsUnicodeAndConsecutiveSpaces() {
        #expect(FileNameValidator.checkFileName("Café  Αθήνα 项目", account: nil, capabilities: NKCapabilities.Capabilities()) == nil)
    }
}
