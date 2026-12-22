// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import Translation

/// Prototype: translates the names of media labels from English with Apple's on-device
/// translation. Nothing is sent to a server; the first time, iOS may ask to download the language.
///
/// A modifier of its own because the Translation framework needs iOS 18 and the app still runs
/// on iOS 17, where the names stay in English.
@available(iOS 18, *)
struct MediaLabelTranslation: ViewModifier {
    /// The English text of each label that has no translation yet, by label.
    let texts: [String: String]
    /// The language to translate into, as "it".
    let language: String
    let onTranslated: ([String: String]) -> Void

    @State private var configuration: TranslationSession.Configuration?

    func body(content: Content) -> some View {
        content
            .task(id: texts.keys.sorted()) {
                guard !texts.isEmpty else { return }
                let source = Locale.Language(identifier: "en")
                let target = Locale.Language(identifier: language)
                guard await LanguageAvailability().status(from: source, to: target) != .unsupported else { return }
                if configuration == nil {
                    configuration = .init(source: source, target: target)
                } else {
                    // The same languages with new labels: run the translation again.
                    configuration?.invalidate()
                }
            }
            .translationTask(configuration) { session in
                let requests = texts.map { TranslationSession.Request(sourceText: $0.value, clientIdentifier: $0.key) }
                guard let responses = try? await session.translations(from: requests) else { return }
                var names: [String: String] = [:]
                for response in responses {
                    if let label = response.clientIdentifier {
                        names[label] = response.targetText
                    }
                }
                onTranslated(names)
            }
    }
}

extension View {
    /// Translates label names on iOS 18 and later; does nothing before.
    @ViewBuilder
    func mediaLabelTranslation(texts: [String: String], language: String, onTranslated: @escaping ([String: String]) -> Void) -> some View {
        if #available(iOS 18, *) {
            modifier(MediaLabelTranslation(texts: texts, language: language, onTranslated: onTranslated))
        } else {
            self
        }
    }
}
