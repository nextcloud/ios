// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import NextcloudKit

/// The photos of the account that look the same and were taken at the same moment,
/// one row per picture. Found on the device; only the photos whose preview is already saved
/// are compared. A row opens its copies, where each can be looked at and deleted; swiping it shows "Merge", which keeps
/// the best copy of a picture and deletes the others, as the Duplicates album of Photos does.
struct MediaDuplicatesScreen: View {
    let account: String
    let onGroupClicked: (_ title: String, _ photos: [AlbumPhoto]) -> Void

    /// The copies of each picture, the newest picture first.
    @State private var groups: [[AlbumPhoto]] = []
    @State private var isLoading = true
    @State private var done = 0
    @State private var total = 0
    /// The picture whose copies are about to be merged, while the confirmation is shown.
    @State private var groupToMerge: [AlbumPhoto]?
    @State private var mergeError: String?

    var body: some View {
        content
            .task { await load() }
            // Back from a group: the copies deleted there are gone.
            .onAppear { Task { await removeDeleted() } }
            .confirmationDialog(NSLocalizedString("_media_duplicates_merge_message_", comment: ""),
                                isPresented: Binding(get: { groupToMerge != nil }, set: { if !$0 { groupToMerge = nil } }),
                                titleVisibility: .visible,
                                presenting: groupToMerge) { group in
                Button(String.localizedStringWithFormat(NSLocalizedString("_media_duplicates_delete_copies_", comment: ""), group.count - 1), role: .destructive) {
                    Task { await merge(group) }
                }
            }
            .alert(NSLocalizedString("_error_", comment: ""),
                   isPresented: Binding(get: { mergeError != nil }, set: { if !$0 { mergeError = nil } })) {
                Button(NSLocalizedString("_ok_", comment: ""), role: .cancel) { }
            } message: {
                Text(mergeError ?? "")
            }
    }

    @ViewBuilder
    private var content: some View {
        if isLoading && groups.isEmpty {
            ContentUnavailableView {
                Label {
                    Text(NSLocalizedString("_media_labels_analyzing_", comment: ""))
                } icon: {
                    Image(systemName: "square.on.square")
                        .foregroundStyle(.tint)
                }
            } description: {
                if total > 0, done < total {
                    ProgressView(value: Double(done), total: Double(total)) {
                        Text("\(done) / \(total)")
                    }
                    .padding(.horizontal, 40)
                } else {
                    // Reading the photos before the count, saving and comparing after it: the work goes on.
                    ProgressView()
                }
            }
        } else if groups.isEmpty {
            ContentUnavailableView {
                Label {
                    Text(NSLocalizedString("_media_duplicates_empty_", comment: ""))
                } icon: {
                    Image(systemName: "square.on.square")
                        .foregroundStyle(.tint)
                }
            } description: {
                Text(NSLocalizedString("_media_duplicates_empty_desc_", comment: ""))
            }
        } else {
            List {
                // The photos are being compared again behind the pictures already known.
                if isLoading {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(total > 0 && done < total
                             ? "\(NSLocalizedString("_media_labels_analyzing_", comment: "")) \(done) / \(total)"
                             : NSLocalizedString("_media_labels_analyzing_", comment: ""))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                Section {
                    ForEach(groups, id: \.first?.id) { group in
                        Button {
                            onGroupClicked(title(group), group)
                        } label: {
                            row(group)
                        }
                        // Not a full swipe: merging deletes files, so it takes the tap on the action and the confirmation.
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button {
                                groupToMerge = group
                            } label: {
                                Label(NSLocalizedString("_media_duplicates_merge_", comment: ""), systemImage: "arrow.triangle.merge")
                            }
                            .tint(.accentColor)
                        }
                    }
                } footer: {
                    Text(NSLocalizedString("_media_duplicates_footer_", comment: ""))
                }
            }
        }
    }

    private func row(_ group: [AlbumPhoto]) -> some View {
        HStack(spacing: 8) {
            // The first copies side by side, to see at a glance that they are the same picture.
            ForEach(group.prefix(3)) { photo in
                PhotoGridItemView(photo: photo, showsMediaTypeIcon: false)
                    .frame(width: 64, height: 64)
                    .clipped()
                    .cornerRadius(6)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title(group))
                    .foregroundStyle(.primary)
                Text(String.localizedStringWithFormat(NSLocalizedString("_media_duplicates_copies_", comment: ""), group.count))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
    }

    /// When the picture was taken, which is what its copies have in common. With the seconds:
    /// shots taken one after the other look the same and are told apart by them.
    private func title(_ group: [AlbumPhoto]) -> String {
        guard let first = group.first else { return "" }
        return (first.metadata.datePhotosOriginal as Date).formatted(date: .abbreviated, time: .standard)
    }

    private func load() async {
        isLoading = true
        done = 0
        total = 0
        defer { isLoading = false }

        // What was found the last time is shown at once: only its photos are read from the database.
        if groups.isEmpty {
            let saved = await NCMediaDuplicateIndex.shared.saved(account: account)
            let ocIds = Array(saved.joined())
            if !ocIds.isEmpty {
                let known = await NCManageDatabase.shared.getMetadatasAsync(predicate: NSPredicate(format: "account == %@ AND ocId IN %@", account, ocIds))
                show(saved, metadatas: known)
            }
        }

        // Behind it, every photo of the account is read and compared again.
        let metadatas = await NCManageDatabase.shared.getMetadatasAsync(
            // Images only, so the movie of a Live Photo is never compared with its own image.
            predicate: NSPredicate(format: "account == %@ AND classFile == %@ AND hasPreview == true", account, NKTypeClassFile.image.rawValue)
        )
        guard let first = metadatas.first, !Task.isCancelled else { return }
        // Built by hand: the file system helper would create a folder for every photo.
        let storage = NCUtilityFileSystem().getDocumentStorage(userId: first.userId, urlBase: first.urlBase)
        let photos = metadatas.map {
            NCMediaDuplicateIndex.Photo(ocId: $0.ocId, etag: $0.etag, date: $0.datePhotosOriginal as Date,
                                        previewPath: "\(storage)/\($0.ocId)/\($0.etag)\(NCGlobal.shared.previewExt512)")
        }
        let result = await NCMediaDuplicateIndex.shared.update(photos: photos, account: account) { done, total in
            Task { @MainActor in
                self.done = done
                self.total = total
            }
        }
        guard !Task.isCancelled else { return }
        show(result, metadatas: metadatas)
    }

    /// Turns the ids of each picture's copies into photos; a picture left with one copy is not a duplicate.
    private func show(_ result: [[String]], metadatas: [tableMetadata]) {
        let byOcId = Dictionary(metadatas.map { ($0.ocId, $0) }, uniquingKeysWith: { first, _ in first })
        groups = result
            .map { ocIds in ocIds.compactMap { byOcId[$0] }.map { AlbumPhoto(metadata: $0) } }
            .filter { $0.count > 1 }
    }

    /// The copy "Merge" keeps: a Live Photo before a still one, as it also has its movie, then the
    /// largest file, which is the one with the most detail. Deleting a Live Photo deletes its movie
    /// with it, so the movie of the kept copy is safe and the others leave nothing behind.
    static func copyToKeep(_ group: [AlbumPhoto]) -> AlbumPhoto? {
        group.max {
            ($0.metadata.isLivePhoto ? 1 : 0, $0.metadata.size, $1.metadata.ocId) < ($1.metadata.isLivePhoto ? 1 : 0, $1.metadata.size, $0.metadata.ocId)
        }
    }

    /// Deletes every copy but the one to keep, the way a selection of Media is deleted.
    private func merge(_ group: [AlbumPhoto]) async {
        guard let kept = Self.copyToKeep(group) else { return }
        let others = group.filter { $0.metadata.ocId != kept.metadata.ocId }.map(\.metadata)
        let error = await NCNetworking.shared.setStatusWaitDelete(metadatas: others)
        guard error == .success else {
            mergeError = NSLocalizedString(error.errorDescription, comment: "")
            return
        }
        groups.removeAll { $0.first?.id == group.first?.id }
    }

    /// Leaves out the copies that are no longer in the database, and the pictures left with one copy.
    private func removeDeleted() async {
        let ocIds = groups.joined().map(\.metadata.ocId)
        guard !ocIds.isEmpty else { return }
        let existing = Set(await NCManageDatabase.shared.getMetadatasAsync(
            predicate: NSPredicate(format: "account == %@ AND ocId IN %@", account, ocIds)
        ).map(\.ocId))
        guard existing.count != ocIds.count else { return }
        groups = groups.map { $0.filter { existing.contains($0.metadata.ocId) } }.filter { $0.count > 1 }
    }
}
