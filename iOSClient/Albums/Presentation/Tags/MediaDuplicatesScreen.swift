// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import NextcloudKit

/// The photos of the account that look the same and were taken at the same moment or have files of the same size,
/// one row per picture. Found on the device; only the photos whose preview is already saved
/// are compared. A row opens its copies, where each can be looked at and deleted; swiping it shows "Merge", which keeps
/// the best copy of a picture and deletes the others, as the Duplicates album of Photos does.
struct MediaDuplicatesScreen: View {
    let account: String
    /// The width of the window, which the tab bar is centered in; 0 when it is not known.
    let windowWidth: () -> CGFloat
    let onGroupClicked: (_ title: String, _ photos: [AlbumPhoto]) -> Void

    /// The copies of each picture, the newest picture first.
    @State private var groups: [[AlbumPhoto]] = []
    @State private var isLoading = true
    @State private var done = 0
    @State private var total = 0
    /// The pictures whose copies are about to be merged, while the confirmation is shown.
    @State private var groupsToMerge: [[AlbumPhoto]]?
    /// Selecting pictures to merge many at once; a picture is known by its first copy.
    @State private var editMode = EditMode.inactive
    @State private var selection = Set<String>()
    @State private var mergeError: String?
    /// Whether the app is in front, from UIKit: this screen is hosted in a UIKit navigation
    /// controller, where the scene phase of SwiftUI is not to be trusted.
    @State private var isActive = UIApplication.shared.applicationState != .background
    /// Whether the photos were read and compared since the screen was opened. Coming back from a
    /// picture's copies does not do it again: it reads every photo of the account, while the copies
    /// deleted there are left out by `removeDeleted`.
    @State private var isCompared = false

    var body: some View {
        content
            // Only while the app is in front: behind it Vision fails, and the photos would be tried again and again.
            .task(id: isActive) { await load() }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in isActive = false }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in isActive = true }
            // Back from a group: the copies deleted there are gone.
            .onAppear { Task { await removeDeleted() } }
            // An alert, not a confirmation dialog: on a wide window that one is a popover, which has
            // nothing to point at when the selection is merged and no way to say "Cancel".
            .alert(NSLocalizedString("_media_duplicates_merge_title_", comment: ""),
                   isPresented: Binding(get: { groupsToMerge != nil }, set: { if !$0 { groupsToMerge = nil } }),
                   presenting: groupsToMerge) { groups in
                // Not "Delete", which reads as losing the photo: what stays and what goes is in the message.
                Button(NSLocalizedString("_media_duplicates_merge_", comment: "")) {
                    Task { await merge(groups) }
                }
                Button(NSLocalizedString("_cancel_", comment: ""), role: .cancel) { }
            } message: { groups in
                // "No photo is lost" holds for copies of the same file only: similar photos can be two shots.
                Text(NSLocalizedString(groups.allSatisfy(Self.isIdentical) ? "_media_duplicates_merge_message_" : "_media_duplicates_merge_message_similar_", comment: ""))
            }
            .toolbar {
                if !groups.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(NSLocalizedString(editMode.isEditing ? "_done_" : "_select_", comment: "")) {
                            withAnimation {
                                selection = []
                                editMode = editMode.isEditing ? .inactive : .active
                            }
                        }
                    }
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
            List(selection: $selection) {
                Section {
                    ForEach(groups, id: \.first?.id) { group in
                        Group {
                            if editMode.isEditing {
                                // A tap selects the row: it must not open the copies too.
                                row(group)
                            } else {
                                Button {
                                    onGroupClicked(title(group), group)
                                } label: {
                                    row(group)
                                }
                            }
                        }
                        .tag(Self.id(group))
                        // Not a full swipe: merging deletes files, so it takes the tap on the action and the confirmation.
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button {
                                groupsToMerge = [group]
                            } label: {
                                Label(NSLocalizedString("_media_duplicates_merge_", comment: ""), systemImage: "arrow.triangle.merge")
                            }
                            .tint(.accentColor)
                        }
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        // How many pictures were found and how many of them can be merged without a look.
                        Text(String.localizedStringWithFormat(NSLocalizedString("_media_duplicates_counters_", comment: ""),
                                                              groups.count,
                                                              groups.filter(Self.isIdentical).count))
                            .fontWeight(.semibold)
                            .monospacedDigit()
                        Text(NSLocalizedString("_media_duplicates_footer_", comment: ""))
                    }
                }
            }
            .environment(\.editMode, $editMode)
            .safeAreaInset(edge: .bottom) {
                if editMode.isEditing {
                    selectionBar
                }
            }
            // New photos are being analyzed behind the pictures already known, as in "Objects and scenes":
            // told only while there are photos to analyze, not for the reading and comparing of every time.
            .mediaAnalyzingBar(isShown: isLoading && total > 0 && done < total,
                               text: "\(NSLocalizedString("_media_labels_analyzing_", comment: "")) \(done) / \(total)",
                               windowWidth: windowWidth)
        }
    }

    /// What can be done with the selection: every picture, only those whose copies are the same file,
    /// which can be merged without looking at them, and the merge itself.
    private var selectionBar: some View {
        let all = Set(groups.map(Self.id))
        let identical = Set(groups.filter(Self.isIdentical).map(Self.id))
        let selected = groups.filter { selection.contains(Self.id($0)) }
        return HStack(spacing: 10) {
            selectionTile("_media_duplicates_select_all_", ids: all)
            selectionTile("_media_duplicates_select_identical_", ids: identical)
            Button {
                groupsToMerge = selected
            } label: {
                tile(NSLocalizedString("_media_duplicates_merge_", comment: ""), systemImage: "arrow.triangle.merge")
            }
            .disabled(selected.isEmpty)
            // Each tile as wide as its text, from the left: on a narrow screen the names stay whole.
            Spacer(minLength: 0)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    /// Selects the pictures of a kind; a second tap takes them out again, leaving the others as they are.
    private func selectionTile(_ key: String, ids: Set<String>) -> some View {
        let areSelected = !ids.isEmpty && ids.isSubset(of: selection)
        return Button {
            selection = areSelected ? selection.subtracting(ids) : selection.union(ids)
        } label: {
            tile(String.localizedStringWithFormat(NSLocalizedString(key, comment: ""), ids.count),
                 systemImage: areSelected ? "checkmark.circle.fill" : "checkmark.circle")
        }
        .disabled(ids.isEmpty)
    }

    /// A button as the tiles of the collections in Photos: a gray symbol and a name on a rounded plate.
    private func tile(_ title: String, systemImage: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .foregroundStyle(Color(.secondaryLabel))
            Text(title)
                .foregroundStyle(Color(.label))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
        .contentShape(RoundedRectangle(cornerRadius: 10))
    }

    /// The date, then every copy on as many lines as the width takes, then how many they are.
    private func row(_ group: [AlbumPhoto]) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 6) {
                // The label colors by name: inside a button, `.primary` is the tint.
                Text(title(group))
                    .foregroundStyle(Color(.label))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 64, maximum: 64), spacing: 8, alignment: .leading)], alignment: .leading, spacing: 8) {
                    thumbnails(group)
                }
                Text(subtitle(group))
                    .font(.footnote)
                    .foregroundStyle(Color(.secondaryLabel))
            }
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color(.tertiaryLabel))
        }
    }

    /// The copies side by side, to see at a glance that they are the same picture. A picture with
    /// more copies than a screen can hold counts the rest on the last one shown.
    private func thumbnails(_ group: [AlbumPhoto]) -> some View {
        let shown = Array(group.prefix(24))
        return ForEach(shown) { photo in
            PhotoGridItemView(photo: photo, showsMediaTypeIcon: false)
                .frame(width: 64, height: 64)
                .overlay {
                    if group.count > shown.count, photo.id == shown.last?.id {
                        Color.black.opacity(0.55)
                        Text("+\(group.count - shown.count)")
                            .font(.headline)
                            .foregroundStyle(.white)
                    }
                }
                .clipped()
                .cornerRadius(6)
        }
    }

    /// How many photos there are, and whether they are the same file or files that only look the same:
    /// "4 photos · identical" can be merged unseen, "4 photos · similar" may be two shots of a burst.
    private func subtitle(_ group: [AlbumPhoto]) -> String {
        let photos = String.localizedStringWithFormat(NSLocalizedString("_media_duplicates_copies_", comment: ""), group.count)
        // Told apart by their size in bytes; a size that is not known says nothing.
        guard !group.contains(where: { $0.metadata.size == 0 }) else { return photos }
        return photos + " · " + NSLocalizedString(Self.isIdentical(group) ? "_media_duplicates_identical_" : "_media_duplicates_similar_", comment: "")
    }

    /// When the picture was taken, which is what its copies have in common. With the seconds:
    /// shots taken one after the other look the same and are told apart by them.
    private func title(_ group: [AlbumPhoto]) -> String {
        guard let first = group.first else { return "" }
        return (first.metadata.datePhotosOriginal as Date).formatted(date: .abbreviated, time: .standard)
    }

    /// A merged copy stays in the database until the server has deleted it: it is no longer a
    /// duplicate to show, and merging it again would be refused as a file that is busy.
    private var waitDelete: Int { NCGlobal.shared.metadataStatusWaitDelete }

    private func load() async {
        guard isActive, !isCompared else { return }
        let start = Date()
        isLoading = true
        done = 0
        total = 0
        defer { isLoading = false }

        // What was found the last time is shown at once: only its photos are read from the database.
        if groups.isEmpty {
            let saved = await NCMediaDuplicateIndex.shared.saved(account: account)
            let ocIds = Array(saved.joined())
            if !ocIds.isEmpty {
                let known = await NCManageDatabase.shared.getMetadatasAsync(predicate: NSPredicate(format: "account == %@ AND ocId IN %@ AND status != %d", account, ocIds, waitDelete))
                show(saved, metadatas: known)
            }
        }

        // Behind it, every photo of the account is read and compared again.
        let shown = Date()
        let metadatas = await NCManageDatabase.shared.getMetadatasAsync(
            // Images only, so the movie of a Live Photo is never compared with its own image.
            predicate: NSPredicate(format: "account == %@ AND classFile == %@ AND hasPreview == true AND status != %d", account, NKTypeClassFile.image.rawValue, waitDelete)
        )
        guard let first = metadatas.first, !Task.isCancelled else { return }
        // Built by hand: the file system helper would create a folder for every photo.
        let storage = NCUtilityFileSystem().getDocumentStorage(userId: first.userId, urlBase: first.urlBase)
        let photos = metadatas.map {
            NCMediaDuplicateIndex.Photo(ocId: $0.ocId, etag: $0.etag, date: $0.datePhotosOriginal as Date, size: $0.size,
                                        previewPath: "\(storage)/\($0.ocId)/\($0.etag)\(NCGlobal.shared.previewExt512)")
        }
        let read = Date()
        let result = await NCMediaDuplicateIndex.shared.update(photos: photos, account: account) { done, total in
            Task { @MainActor in
                self.done = done
                self.total = total
            }
        }
        // Kept on purpose, not a leftover: the numbers and the seconds of each pass tell at once why
        // a library is slow to compare or why its photos are analyzed again.
        let summary = await NCMediaDuplicateIndex.shared.lastUpdate
        nkLog(debug: "Media duplicates: saved result \(String(format: "%.1f", shown.timeIntervalSince(start))) s, database \(String(format: "%.1f", read.timeIntervalSince(shown))) s, \(summary)\(Task.isCancelled ? ", stopped" : "")")
        guard !Task.isCancelled else { return }
        isCompared = true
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

    /// What a picture is selected by: the id of its first copy.
    static func id(_ group: [AlbumPhoto]) -> String {
        group.first?.metadata.ocId ?? ""
    }

    /// Whether the copies are the same file uploaded more than once, which their size in bytes tells:
    /// two shots of a burst look the same and share the second, but not the size.
    static func isIdentical(_ group: [AlbumPhoto]) -> Bool {
        guard let size = group.first?.metadata.size, size > 0 else { return false }
        return group.allSatisfy { $0.metadata.size == size }
    }

    /// Deletes every copy but the one to keep of each picture, the way a selection of Media is deleted.
    private func merge(_ merged: [[AlbumPhoto]]) async {
        let others = merged.flatMap { group in
            let kept = Self.copyToKeep(group)
            return group.filter { $0.metadata.ocId != kept?.metadata.ocId }.map(\.metadata)
        }
        let error = await NCNetworking.shared.setStatusWaitDelete(metadatas: others)
        guard error == .success else {
            mergeError = NSLocalizedString(error.errorDescription, comment: "")
            return
        }
        let ids = Set(merged.map(Self.id))
        groups.removeAll { ids.contains(Self.id($0)) }
        selection = []
        editMode = .inactive
    }

    /// Leaves out the copies that are no longer in the database, and the pictures left with one copy.
    private func removeDeleted() async {
        let ocIds = groups.joined().map(\.metadata.ocId)
        guard !ocIds.isEmpty else { return }
        let existing = Set(await NCManageDatabase.shared.getMetadatasAsync(
            predicate: NSPredicate(format: "account == %@ AND ocId IN %@ AND status != %d", account, ocIds, waitDelete)
        ).map(\.ocId))
        guard existing.count != ocIds.count else { return }
        groups = groups.map { $0.filter { existing.contains($0.metadata.ocId) } }.filter { $0.count > 1 }
    }
}
