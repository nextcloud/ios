// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NextcloudKit

/// A sharee that can be added to a team.
struct NCTeamMemberSuggestion: Identifiable {
    let label: String
    let member: NKTeamNewMember

    var id: String {
        "\(member.type.rawValue):\(member.id)"
    }

    var systemImage: String {
        switch member.type {
        case .user:
            return "person"
        case .group:
            return "person.2"
        case .mail:
            return "envelope"
        case .contact:
            return "person.crop.square"
        case .circle:
            return "person.3"
        }
    }

    /// `nil` for sharees a team cannot hold, such as federated users.
    init?(sharee: NKSharee) {
        guard let type = NKTeamMemberType(shareType: sharee.shareType), !sharee.shareWith.isEmpty else { return nil }

        label = sharee.label.isEmpty ? sharee.shareWith : sharee.label
        member = NKTeamNewMember(id: sharee.shareWith, type: type)
    }
}
