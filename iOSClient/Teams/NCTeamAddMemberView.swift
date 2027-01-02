// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

struct NCTeamAddMemberView: View {
    @State private var model: NCTeamAddMemberModel
    private let onAdded: () async -> Void

    @Environment(\.dismiss) private var dismiss

    init(model: NCTeamAddMemberModel, onAdded: @escaping () async -> Void) {
        _model = State(initialValue: model)
        self.onAdded = onAdded
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NCTeamsSearchField(text: $model.query, prompt: "_team_add_member_hint_")
                        .disabled(model.isAdding)
                } footer: {
                    if let errorMessage = model.errorMessage {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    ForEach(model.suggestions) { suggestion in
                        Button {
                            add(suggestion)
                        } label: {
                            Label(suggestion.label, systemImage: suggestion.systemImage)
                                .lineLimit(1)
                        }
                        .foregroundStyle(.primary)
                    }
                }
                .disabled(model.isAdding)
            }
            .navigationTitle("_team_add_member_")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("_cancel_") {
                        dismiss()
                    }
                }

                if model.isAdding {
                    ToolbarItem(placement: .confirmationAction) {
                        ProgressView()
                    }
                }
            }
            .interactiveDismissDisabled(model.isAdding)
            .task(id: model.query) {
                await model.search()
            }
        }
    }

    private func add(_ suggestion: NCTeamMemberSuggestion) {
        Task {
            guard await model.add(suggestion) else { return }

            dismiss()

            await onAdded()
        }
    }
}
