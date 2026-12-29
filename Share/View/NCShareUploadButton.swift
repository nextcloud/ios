// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

@MainActor
struct NCShareUploadButton: View {
    let fileCount: Int
    var isPreparing = false
    var title: String?
    var folderName: String?
    var minimumLabelHeight: CGFloat?
    let action: @MainActor () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if isPreparing {
                    ProgressView()
                        .tint(.white)
                    Text(NSLocalizedString("_share_conflict_checking_", comment: ""))
                } else {
                    Text(title ?? defaultTitle)
                }
            }
            .lineLimit(2)
            .truncationMode(.middle)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: minimumLabelHeight)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.roundedRectangle(radius: 12))
        .padding(.horizontal, 16)
    }

    /// Names the destination, which may be out of sight in the folder list.
    private var defaultTitle: String {
        guard let folderName else {
            return String.localizedStringWithFormat(NSLocalizedString("_share_upload_to_", comment: ""), fileCount)
        }
        return String.localizedStringWithFormat(NSLocalizedString("_share_upload_to_folder_", comment: ""), fileCount, folderName)
    }
}
