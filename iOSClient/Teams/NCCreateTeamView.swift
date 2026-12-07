// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

struct NCCreateTeamView: View {
    let model: NCTeamsModel

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var isSubmitting = false
    @State private var errorMessage: String?
    @FocusState private var isNameFocused: Bool

    private var showsLengthHint: Bool {
        !NCTeamName.trimmed(name).isEmpty && !NCTeamName.isValid(name)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("_teams_name_hint_", text: $name)
                        .focused($isNameFocused)
                        .disabled(isSubmitting)
                        .submitLabel(.done)
                        .onSubmit(create)
                        .onChange(of: name) {
                            errorMessage = nil
                        }
                } footer: {
                    footer
                }
            }
            .navigationTitle("_teams_create_")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("_cancel_") {
                        dismiss()
                    }
                }

                ToolbarItem(placement: .confirmationAction) {
                    if isSubmitting {
                        ProgressView()
                    } else {
                        Button("_create_", action: create)
                            .disabled(!NCTeamName.isValid(name))
                    }
                }
            }
            .interactiveDismissDisabled(isSubmitting)
            .onAppear {
                isNameFocused = true
            }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private var footer: some View {
        if let errorMessage {
            Text(errorMessage)
                .foregroundStyle(.red)
        } else if showsLengthHint {
            Text(String.localizedStringWithFormat(NSLocalizedString("_teams_name_length_", comment: ""), NCTeamName.minimumLength, NCTeamName.maximumLength))
        }
    }

    private func create() {
        guard NCTeamName.isValid(name), !isSubmitting else { return }

        isSubmitting = true

        Task {
            errorMessage = await model.createTeam(name: name)
            isSubmitting = false

            if errorMessage == nil {
                dismiss()
            }
        }
    }
}
