// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// A file name split into the basename and extension that `NCFilenameUILabel` displays.
struct NCFilenameParts: Equatable, Sendable {
    /// The basename, or the whole name when it is not split.
    let title: String

    /// The extension with its leading dot, or `nil` when the name is not split.
    let fileExtension: String?

    var displayName: String {
        title + (fileExtension ?? "")
    }

    /// Splits on the real extension (`NSString.pathExtension`); directories, dotfiles and names without one stay whole.
    /// The text is kept as stored, bidi controls included, like the web interface shows it.
    init(_ filename: String, isDirectory: Bool) {
        let name = filename as NSString
        let ext = name.pathExtension
        let base = name.deletingPathExtension

        if isDirectory || ext.isEmpty || base.isEmpty {
            title = filename
            fileExtension = nil
        } else {
            title = base
            fileExtension = "." + ext
        }
    }
}
