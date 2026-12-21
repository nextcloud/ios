// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
import NextcloudKit
@testable import Nextcloud

@Suite("Teams lists")
struct NCTeamsListTests {

    private func member(_ id: String, name: String = "", userId: String? = nil, type: NKTeamMemberType = .user, level: Int = 1, status: String = "Member") -> NKTeamMember {
        NKTeamMember(singleId: id, userId: userId, displayName: name, userType: type.rawValue, level: level, status: status)
    }

    private func team(_ id: String, name: String, initiator: NKTeamMember?) -> NKTeam {
        NKTeam(id: id, name: name, displayName: name, initiator: initiator)
    }

    @Test("Splits invitations from my teams and drops teams I'm not in")
    func sections() {
        let invited = team("1", name: "Invited", initiator: member("m1", status: "Invited"))
        let joined = team("2", name: "Joined", initiator: member("m2"))
        let stranger = team("3", name: "Stranger", initiator: nil)

        let sections = NCTeamsSections(teams: [invited, joined, stranger])

        #expect(sections.invitations == [invited])
        #expect(sections.myTeams == [joined])
    }

    @Test("Search trims the query and ignores case")
    func search() {
        let design = team("1", name: "Design", initiator: member("m1"))
        let sales = team("2", name: "Sales", initiator: member("m2", status: "Invited"))
        let sections = NCTeamsSections(teams: [design, sales])

        #expect(sections.filtered(by: "  des ").myTeams == [design])
        #expect(sections.filtered(by: "  des ").invitations.isEmpty)
        #expect(sections.filtered(by: " ") == sections)
        #expect(sections.filtered(by: "zzz").isEmpty)
    }

    @Test("Team names need 3 to 127 UTF-8 bytes after trimming", arguments: [
        ("ab", false),
        ("  ab  ", false),
        ("abc", true),
        ("äb", true),
        (String(repeating: "a", count: 127), true),
        (String(repeating: "a", count: 128), false),
        (String(repeating: "ä", count: 64), false)
    ])
    func teamName(name: String, isValid: Bool) {
        #expect(NCTeamName.isValid(name) == isValid)
    }

    @Test("Members list non-users first, keeping server order")
    func memberOrder() {
        let alice = member("1", type: .user)
        let group = member("2", type: .group)
        let bob = member("3", type: .user)
        let circle = member("4", type: .circle)

        #expect(NCTeamMemberList.ordered([alice, group, bob, circle]) == [group, circle, alice, bob])
    }

    @Test("Members match on name or user id, and on the chosen access")
    func memberFilter() {
        let alice = member("1", name: "Alice Smith", userId: "asmith", level: 9)
        let bob = member("2", name: "Bob", userId: "bob", level: 1)
        let pending = member("3", name: "Carol", userId: "carol", level: 0)
        let members = [alice, bob, pending]

        #expect(NCTeamMemberList.filtered(members, query: " SMITH ", access: nil) == [alice])
        #expect(NCTeamMemberList.filtered(members, query: "bob", access: nil) == [bob])
        #expect(NCTeamMemberList.filtered(members, query: "", access: .owner) == [alice])
        #expect(NCTeamMemberList.filtered(members, query: "", access: .pending) == [pending])
        #expect(NCTeamMemberList.filtered(members, query: "alice", access: .member).isEmpty)
    }

    @Test("Access comes from the level, pending from level 0 or the status", arguments: [
        (0, "Member", NCTeamAccess.pending),
        (1, "Invited", NCTeamAccess.pending),
        (1, "Requesting", NCTeamAccess.pending),
        (1, "Member", NCTeamAccess.member),
        (4, "Member", NCTeamAccess.moderator),
        (8, "Member", NCTeamAccess.admin),
        (9, "Member", NCTeamAccess.owner)
    ])
    func access(level: Int, status: String, expected: NCTeamAccess) {
        #expect(NCTeamAccess(member: member("1", level: level, status: status)) == expected)
    }

    @Test("Sharees map to team member types; federated users are dropped")
    func suggestions() {
        func sharee(_ shareType: Int, _ shareWith: String, label: String = "") -> NKSharee {
            let sharee = NKSharee()
            sharee.shareType = shareType
            sharee.shareWith = shareWith
            sharee.label = label

            return sharee
        }

        #expect(NCTeamMemberSuggestion(sharee: sharee(0, "alice", label: "Alice"))?.member == NKTeamNewMember(id: "alice", type: .user))
        #expect(NCTeamMemberSuggestion(sharee: sharee(0, "alice", label: "Alice"))?.label == "Alice")
        #expect(NCTeamMemberSuggestion(sharee: sharee(1, "staff"))?.member.type == .group)
        #expect(NCTeamMemberSuggestion(sharee: sharee(1, "staff"))?.label == "staff")
        #expect(NCTeamMemberSuggestion(sharee: sharee(4, "a@example.com"))?.member.type == .mail)
        #expect(NCTeamMemberSuggestion(sharee: sharee(7, "teamid"))?.member.type == .circle)
        #expect(NCTeamMemberSuggestion(sharee: sharee(6, "bob@other.example.com")) == nil)
        #expect(NCTeamMemberSuggestion(sharee: sharee(0, "")) == nil)
    }

    @Test("Teams errors use the Teams messages for HTTP failures")
    func errors() {
        let notFound = NKError(statusCode: 404, fallbackDescription: "")
        let appDisabled = NKError(statusCode: 998, fallbackDescription: "")
        let tooMany = NKError(statusCode: 429, fallbackDescription: "")
        let server = NKError(statusCode: 500, fallbackDescription: "")

        #expect(NCTeamsError.loadTeams(notFound) == NSLocalizedString("_teams_error_not_available_", comment: ""))
        #expect(NCTeamsError.loadTeams(appDisabled) == NSLocalizedString("_teams_error_not_available_", comment: ""))
        #expect(NCTeamsError.createTeam(appDisabled) == NSLocalizedString("_teams_error_not_available_", comment: ""))
        #expect(NCTeamsError.loadTeams(server) == NSLocalizedString("_teams_load_failed_", comment: ""))
        #expect(NCTeamsError.createTeam(tooMany) == NSLocalizedString("_teams_error_too_many_requests_", comment: ""))
        #expect(NCTeamsError.loadTeam(notFound) == NSLocalizedString("_team_error_not_found_", comment: ""))
        #expect(NCTeamsError.addMember(NKError(statusCode: 403, fallbackDescription: "")) == NSLocalizedString("_team_error_add_member_not_allowed_", comment: ""))
        #expect(NCTeamsError.invitation(server, accept: false) == NSLocalizedString("_teams_invitation_decline_failed_", comment: ""))
    }

    @Test("Saving an account's teams replaces them in order and leaves other accounts alone")
    func savedTeams() async {
        let database = NCManageDatabase.shared
        let account = UUID().uuidString
        let otherAccount = UUID().uuidString

        await database.setTeamsAsync(account: account, teams: [team("a", name: "A", initiator: nil), team("b", name: "B", initiator: nil)])
        await database.setTeamsAsync(account: otherAccount, teams: [team("a", name: "A", initiator: nil)])
        await database.setTeamsAsync(account: account, teams: [team("c", name: "C", initiator: nil), team("b", name: "B", initiator: nil)])

        let saved = await database.getTeamsAsync(account: account)
        let otherSaved = await database.getTeamsAsync(account: otherAccount)

        await database.setTeamsAsync(account: account, teams: [])
        await database.setTeamsAsync(account: otherAccount, teams: [])

        #expect(saved.map(\.id) == ["c", "b"])
        #expect(otherSaved.map(\.id) == ["a"])
    }
}
