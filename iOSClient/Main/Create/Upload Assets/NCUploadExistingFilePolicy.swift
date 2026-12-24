// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// What a manual photo or video upload does with files that already exist in the destination folder.
///
/// A file "already exists" when the folder holds a file with the same name; the content is not compared.
/// The raw values are saved in the preferences, so never renumber them.
enum NCUploadExistingFilePolicy: Int, CaseIterable, Identifiable, Sendable {
    /// Show the conflict dialog and let the user decide each time.
    case ask = 0
    /// Upload only the files that are not in the folder yet.
    case skip = 1
    /// Upload everything, giving the new copies a free name.
    case keepBoth = 2

    var id: Self { self }

    /// Key of the localized title shown in the picker.
    var titleKey: String {
        switch self {
        case .ask: return "_upload_existing_files_ask_"
        case .skip: return "_upload_existing_files_skip_"
        case .keepBoth: return "_keep_both_action_title_"
        }
    }

    /// Whether the user has to be asked: only when there are conflicts and no standing answer for them.
    func needsConfirmation(conflicts: Int) -> Bool {
        self == .ask && conflicts > 0
    }
}
