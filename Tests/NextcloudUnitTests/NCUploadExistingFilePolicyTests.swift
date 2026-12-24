// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Testing
@testable import Nextcloud

@Suite("Manual upload of files that already exist")
struct NCUploadExistingFilePolicyTests {
    @Test("The saved raw values keep their meaning")
    func rawValuesAreStable() {
        #expect(NCUploadExistingFilePolicy(rawValue: 0) == .ask)
        #expect(NCUploadExistingFilePolicy(rawValue: 1) == .skip)
        #expect(NCUploadExistingFilePolicy(rawValue: 2) == .keepBoth)
        #expect(NCUploadExistingFilePolicy(rawValue: 3) == nil)
    }

    @Test("Asking shows the dialog only when there are conflicts")
    func askNeedsConfirmationOnlyWithConflicts() {
        #expect(NCUploadExistingFilePolicy.ask.needsConfirmation(conflicts: 1000))
        #expect(!NCUploadExistingFilePolicy.ask.needsConfirmation(conflicts: 0))
    }

    @Test("A saved answer never shows the dialog", arguments: [NCUploadExistingFilePolicy.skip, .keepBoth])
    func savedAnswerNeverNeedsConfirmation(policy: NCUploadExistingFilePolicy) {
        #expect(!policy.needsConfirmation(conflicts: 1000))
        #expect(!policy.needsConfirmation(conflicts: 0))
    }
}
