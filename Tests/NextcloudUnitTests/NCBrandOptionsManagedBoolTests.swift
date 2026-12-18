// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import Nextcloud

/// MDM servers send booleans of the managed app configuration either as a Boolean or as a String.
@Suite("Managed configuration booleans")
struct NCBrandOptionsManagedBoolTests {
    @Test("A Boolean is read as it is")
    func boolean() {
        #expect(NCBrandOptions.managedBool(true) == true)
        #expect(NCBrandOptions.managedBool(false) == false)
    }

    @Test("A Boolean from a property list is read as it is")
    func propertyListBoolean() throws {
        let xml = "<plist version=\"1.0\"><dict><key>disable_log</key><true/></dict></plist>"
        let managed = try #require(try PropertyListSerialization.propertyList(from: Data(xml.utf8), format: nil) as? [String: Any])

        #expect(NCBrandOptions.managedBool(managed["disable_log"]) == true)
    }

    @Test("A String is read as a boolean", arguments: [("true", true), ("YES", true), ("1", true), ("false", false), ("0", false), ("", false)])
    func string(value: String, expected: Bool) {
        #expect(NCBrandOptions.managedBool(value) == expected)
    }

    @Test("A missing key or another type keeps the default")
    func noValue() {
        #expect(NCBrandOptions.managedBool(nil) == nil)
        #expect(NCBrandOptions.managedBool(["true"]) == nil)
        #expect(NCBrandOptions.managedBool(Date()) == nil)
    }
}
