// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NextcloudKit

/// The messages shown when a Teams request fails.
enum NCTeamsError {
    static func loadTeams(_ error: NKError) -> String {
        message(for: error, statusKeys: [404: "_teams_error_not_available_"], fallbackKey: "_teams_load_failed_")
    }

    static func createTeam(_ error: NKError) -> String {
        message(for: error,
                statusKeys: [400: "_teams_error_invalid_name_",
                             403: "_teams_error_create_not_allowed_",
                             404: "_teams_error_not_available_",
                             429: "_teams_error_too_many_requests_"],
                fallbackKey: "_teams_create_failed_")
    }

    static func invitation(_ error: NKError, accept: Bool) -> String {
        message(for: error, statusKeys: [:], fallbackKey: accept ? "_teams_invitation_accept_failed_" : "_teams_invitation_decline_failed_")
    }

    static func loadTeam(_ error: NKError) -> String {
        message(for: error, statusKeys: [404: "_team_error_not_found_"], fallbackKey: "_team_load_failed_")
    }

    static func addMember(_ error: NKError) -> String {
        message(for: error,
                statusKeys: [403: "_team_error_add_member_not_allowed_",
                             400: "_team_error_add_member_invalid_"],
                fallbackKey: "_team_add_member_failed_")
    }

    private static let connectionKinds: Set<NKError.Kind> = [.offline, .timeout, .serverUnreachable, .secureConnection, .unavailable]

    /// Connection problems and maintenance keep the app's generic text; HTTP failures get the Teams-specific one.
    private static func message(for error: NKError, statusKeys: [Int: String], fallbackKey: String) -> String {
        if let kind = error.kind,
           connectionKinds.contains(kind),
           let message = error.userFriendlyMessage() {
            return message
        }

        // A disabled Teams app answers HTTP 404 with OCS code 998, and NKError keeps the 998.
        let status = error.kind == .notFound ? 404 : error.errorCode

        return NSLocalizedString(statusKeys[status] ?? fallbackKey, comment: "")
    }
}
