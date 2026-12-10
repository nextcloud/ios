// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Sven Bär
// SPDX-License-Identifier: GPL-3.0-or-later

import Testing
@testable import Nextcloud

@Suite("FileProviderDomain display name")
struct FileProviderDomainDisplayNameTests {

    @Test("Prefers alias, then display name, then e-mail, then user", arguments: [
        ("Work", "Sven Bär", "sven@example.com", "4f1c2a9e-guid", "Work"),
        ("", "Sven Bär", "sven@example.com", "4f1c2a9e-guid", "Sven Bär"),
        ("", "", "sven@example.com", "4f1c2a9e-guid", "sven@example.com"),
        ("", "", "", "4f1c2a9e-guid", "4f1c2a9e-guid")
    ])
    func precedence(alias: String, displayName: String, email: String, user: String, expectedName: String) {
        let name = FileProviderDomain.domainDisplayName(alias: alias, displayName: displayName, email: email, user: user, host: "cloud.example.com")

        #expect(name == expectedName + " (cloud.example.com)")
    }

    @Test("Skips empty and whitespace-only values", arguments: [
        ("   ", "\n\t", " ", "user", "user"),
        (" ", "  Sven Bär  ", "", "user", "Sven Bär"),
        ("", "", "  sven@example.com\n", "user", "sven@example.com")
    ])
    func blankValues(alias: String, displayName: String, email: String, user: String, expectedName: String) {
        let name = FileProviderDomain.domainDisplayName(alias: alias, displayName: displayName, email: email, user: user, host: "cloud.example.com")

        #expect(name == expectedName + " (cloud.example.com)")
    }

    @Test("Formats the name as \"name (host)\"")
    func format() {
        let name = FileProviderDomain.domainDisplayName(alias: "", displayName: "Sven Bär", email: "", user: "sven", host: "nextcloud.example.org")

        #expect(name == "Sven Bär (nextcloud.example.org)")
    }
}
