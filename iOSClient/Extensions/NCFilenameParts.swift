// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// A file name split into the basename and extension that `NCFilenameLabel` displays.
struct NCFilenameParts: Equatable, Sendable {
    /// The basename, or the whole name when it is not split.
    let title: String

    /// The extension with its leading dot, or `nil` when the name is not split.
    let fileExtension: String?

    var displayName: String {
        title + (fileExtension ?? "")
    }

    /// Splits on the real extension (`NSString.pathExtension`); directories, dotfiles and names without one stay whole.
    init(_ filename: String, isDirectory: Bool) {
        let name = filename as NSString
        let ext = name.pathExtension
        let base = name.deletingPathExtension

        if isDirectory || ext.isEmpty || base.isEmpty {
            title = Self.removingBidiControls(filename)
            fileExtension = nil
        } else {
            title = Self.removingBidiControls(base)
            fileExtension = "." + Self.removingBidiControls(ext)
        }
    }

    /// Drops ALM, LRM, RLM and every embedding, override and isolate control.
    static func removingBidiControls(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: \.properties.isBidiControl) else { return text }

        var scalars = String.UnicodeScalarView()

        scalars.append(contentsOf: text.unicodeScalars.filter { !$0.properties.isBidiControl })

        return String(scalars)
    }
}
