// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// The server counts a team name's length in UTF-8 bytes.
enum NCTeamName {
    static let minimumLength = 3
    static let maximumLength = 127

    static func trimmed(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func isValid(_ name: String) -> Bool {
        (minimumLength...maximumLength).contains(trimmed(name).utf8.count)
    }
}
