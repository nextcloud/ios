// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 zouxianxian
// SPDX-License-Identifier: GPL-3.0-or-later

import FileProvider
import Foundation
import Testing
@testable import Nextcloud

@Suite("Files working-set sync anchors")
struct FileProviderWorkingSetChangesTests {
    @Test("Only the same account can reuse an anchor during one extension launch")
    func accountAnchors() {
        let changes = FileProviderWorkingSetChanges()
        let original = changes.anchor(for: "first")
        #expect(changes.anchor(for: "first") == original)
        #expect(changes.anchor(for: "second") != original)
    }

    @Test("A new extension launch invalidates both previous and legacy anchors")
    func coldStart() {
        let previous = FileProviderWorkingSetChanges().anchor(for: "account")
        let current = FileProviderWorkingSetChanges().anchor(for: "account")
        #expect(current != previous)
        #expect(current != NSFileProviderSyncAnchor(Data("0".utf8)))
    }
}
