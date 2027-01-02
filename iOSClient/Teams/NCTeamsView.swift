// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import NextcloudKit

struct NCTeamsView: View {
    @State private var model: NCTeamsModel

    init(model: NCTeamsModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        NCTeamLoadStateView(state: model.state, retry: model.retry) { _ in
            teamsList
        }
        .task {
            await model.load()
        }
        .sheet(isPresented: $model.isCreatingTeam) {
            NCCreateTeamView(model: model)
        }
    }

    private var teamsList: some View {
        let sections = model.visibleSections

        return List {
            Section {
                NCTeamsSearchField(text: $model.searchText, prompt: "_teams_search_hint_")
                    .listRowSeparator(.hidden)
            }

            if !sections.invitations.isEmpty {
                Section("_teams_invitations_") {
                    ForEach(sections.invitations) { team in
                        NCTeamInvitationRow(team: team, session: model.session, isResponding: model.respondingTeamIds.contains(team.id)) { accept in
                            Task {
                                await model.respond(to: team, accept: accept)
                            }
                        }
                    }
                }
            }

            if !sections.myTeams.isEmpty {
                Section("_teams_my_teams_") {
                    ForEach(sections.myTeams) { team in
                        Button {
                            model.openTeam?(team)
                        } label: {
                            NCTeamRow(team: team, session: model.session)
                        }
                        .foregroundStyle(.primary)
                    }
                }
            }
        }
        .overlay {
            if sections.isEmpty {
                ContentUnavailableView(emptyTitle, systemImage: "person.3")
                    .allowsHitTesting(false)
            }
        }
        .refreshable {
            await model.load()
        }
    }

    private var emptyTitle: LocalizedStringKey {
        model.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "_teams_empty_" : "_teams_search_no_results_"
    }
}
