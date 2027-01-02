// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NextcloudKit

@MainActor
@Observable
final class NCTeamAddMemberModel {
    var query = ""
    private(set) var suggestions: [NCTeamMemberSuggestion] = []
    private(set) var isAdding = false
    private(set) var errorMessage: String?

    @ObservationIgnored private let teamId: String
    @ObservationIgnored private let account: String
    /// Same "type:id" form as `NCTeamMemberSuggestion.id`.
    @ObservationIgnored private let memberKeys: Set<String>

    init(teamId: String, account: String, members: [NKTeamMember]) {
        self.teamId = teamId
        self.account = account
        self.memberKeys = Set(members.compactMap { member in
            member.userId.map { "\(member.userType):\($0)" }
        })
    }

    /// Run from `.task(id: query)`, which cancels the previous search while the user types.
    func search() async {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)

        errorMessage = nil

        guard !query.isEmpty else {
            suggestions = []
            return
        }

        try? await Task.sleep(for: .milliseconds(300))

        guard !Task.isCancelled else { return }

        let result = await NextcloudKit.shared.searchShareesAsync(search: query, page: 1, perPage: 20, account: account)

        guard !Task.isCancelled else { return }

        suggestions = (result.sharees ?? [])
            .compactMap(NCTeamMemberSuggestion.init(sharee:))
            .filter { !memberKeys.contains($0.id) }
    }

    func add(_ suggestion: NCTeamMemberSuggestion) async -> Bool {
        guard !isAdding else { return false }

        isAdding = true
        errorMessage = nil

        let result = await NextcloudKit.shared.addTeamMembers(teamId: teamId, members: [suggestion.member], account: account)

        isAdding = false

        guard result.error == .success else {
            errorMessage = NCTeamsError.addMember(result.error)
            return false
        }

        return true
    }
}
