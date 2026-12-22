// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import Translation
import NextcloudKit

/// Prototype: translates the names of media labels from English with Apple's on-device
/// translation. Nothing is sent to a server; the first time, iOS may ask to download the language.
///
/// The names come back one at a time, in the order of `labels`, because a few hundred of them
/// take half a minute or more.
///
/// A modifier of its own because the Translation framework needs iOS 18 and the app still runs
/// on iOS 17, where the names stay in English.
@available(iOS 18, *)
struct MediaLabelTranslation: ViewModifier {
    /// The found labels, the first to translate first; empty when no translation is needed.
    let labels: [String]
    /// The names translated so far, by label.
    let names: [String: String]
    /// The language to translate into, as "it".
    let language: String
    let onTranslated: (_ label: String, _ name: String) -> Void

    @State private var configuration: TranslationSession.Configuration?
    /// The labels of the running translation. Kept apart from `names`, which changes with every
    /// translated name and must not start the translation again.
    @State private var pending: [String] = []

    func body(content: Content) -> some View {
        content
            .task(id: labels) {
                let missing = labels.filter { names[$0] == nil }
                guard !missing.isEmpty else { return }
                let source = Locale.Language(identifier: "en")
                let target = Locale.Language(identifier: language)
                let status = await LanguageAvailability().status(from: source, to: target)
                guard status != .unsupported else {
                    nkLog(info: "Media label names are not translated: English to \(language) is not supported on this device")
                    return
                }
                pending = missing
                if configuration == nil {
                    configuration = .init(source: source, target: target)
                } else {
                    // The same languages with new labels: run the translation again.
                    configuration?.invalidate()
                }
            }
            .translationTask(configuration) { session in
                let requests = pending.map {
                    TranslationSession.Request(sourceText: $0.replacingOccurrences(of: "_", with: " "), clientIdentifier: $0)
                }
                do {
                    for try await response in session.translate(batch: requests) {
                        if let label = response.clientIdentifier {
                            onTranslated(label, response.targetText)
                        }
                    }
                } catch {
                    nkLog(error: "Media label names could not be translated to \(language): \(error)")
                }
            }
    }
}

extension View {
    /// Translates label names on iOS 18 and later; does nothing before.
    @ViewBuilder
    func mediaLabelTranslation(labels: [String], names: [String: String], language: String, onTranslated: @escaping (_ label: String, _ name: String) -> Void) -> some View {
        if #available(iOS 18, *) {
            modifier(MediaLabelTranslation(labels: labels, names: names, language: language, onTranslated: onTranslated))
        } else {
            self
        }
    }
}
