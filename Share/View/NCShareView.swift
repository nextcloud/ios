// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

@MainActor
struct NCShareView: View {
    @ObservedObject var model: NCShareViewModel
    @State private var fileActions: String?

    private var canShowContent: Bool { model.rootFolder != nil && model.isAuthenticated }

    var body: some View {
        let title = String(format: NSLocalizedString("_share_save_to_", comment: "Share title; %@ is the cloud brand name"), NCBrandOptions.shared.brand)
        NavigationStack {
            VStack(spacing: 0) {
                statusView
                    .frame(maxWidth: .infinity)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal, 16)
                if canShowContent {
                    GeometryReader { geometry in
                        let sideBySide = UIDevice.current.userInterfaceIdiom == .phone && geometry.size.width > geometry.size.height
                        VStack(spacing: 0) {
                            if sideBySide {
                                createFolderHeader
                                    .padding(.horizontal, 16)
                                HStack(spacing: 10) {
                                    folderList(showHeader: false, horizontalInset: 0)
                                        .frame(maxWidth: .infinity)
                                    fileList(fillsHeight: true, horizontalInset: 0)
                                        .frame(width: min(320, geometry.size.width * 0.38))
                                }
                                .padding(.horizontal, 16)
                            } else {
                                folderList()
                            }
                            VStack(spacing: 10) {
                                if !sideBySide {
                                    fileList()
                                }
                                uploadButton
                            }
                            .padding(.top, 10)
                            .padding(.bottom, 16)
                            .background(Color(uiColor: .systemGroupedBackground))
                        }
                    }
                } else {
                    Spacer(minLength: 0)
                }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .dynamicTypeSize(.xSmall ... .accessibility2)
            .background(Color(uiColor: .systemBackground))
            .sheet(isPresented: $model.isShowingUploadConfirmation, onDismiss: model.uploadConfirmationDismissed) {
                if let confirmation = model.pendingUploadConfirmation?.plan {
                    NCShareUploadConflictView(confirmation: confirmation, resolve: model.resolveUploadConfirmation)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .toolbarBackground(.hidden, for: .navigationBar)
            .complexModifier { content in
                if #available(iOS 27.0.1, *) {
                    content.toolbarMinimizationBehavior(.never, for: .navigationBar)
                } else {
                    content
                }
            }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(verbatim: title)
                        .cappedFont(.headline, maxDynamicType: .accessibility2)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .accessibilityAddTraits(.isHeader)
                }
                if canShowContent {
                    let account = ToolbarItem(placement: .topBarLeading) {
                        NCShareAccountMenu(model: model)
                            .disabled(model.isPreparingUpload || model.isSwitchingAccount || model.isLoadingAccounts)
                    }
                    if #available(iOS 27.1, *) {
                        account.axisBehavior(.horizontalOnly)
                            .visibilityPriority(.high)
                    } else {
                        account
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(NSLocalizedString("_cancel_", comment: "")) { model.cancel() }
                }
            }
        }
        .truncationMode(.middle)
    }

    // Show one message at a time in the dedicated top area, in priority order.
    // Folder and attachment rows remain content-only even when a request fails.
    @ViewBuilder
    private var statusView: some View {
        if !model.alertMessage.isEmpty {
            statusError(model.alertMessage) { model.acknowledgeAlert() }
        } else if !canShowContent {
            ProgressView(NSLocalizedString("_request_in_progress_", comment: ""))
                .cappedFont(.subheadline, maxDynamicType: .accessibility2)
                .padding()
        } else if !model.inputErrorMessage.isEmpty && !model.isLoadingAccounts {
            statusError(model.inputErrorMessage) { model.acknowledgeInputError() }
        } else if model.isOffline {
            VStack(spacing: 8) {
                Label(NSLocalizedString("_share_online_required_", comment: ""), systemImage: "wifi.slash")
                    .cappedFont(.subheadline, maxDynamicType: .accessibility2)
                    .multilineTextAlignment(.center)
                Button(NSLocalizedString("_share_capabilities_retry_", comment: ""), action: model.retryConnection)
            }
            .padding()
        } else if !model.capabilitiesErrorMessage.isEmpty {
            VStack(spacing: 8) {
                Text(verbatim: model.capabilitiesErrorMessage)
                    .cappedFont(.subheadline, maxDynamicType: .accessibility2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(NSLocalizedString("_share_capabilities_retry_", comment: ""), action: model.retryCapabilities)
                    .disabled(model.isSwitchingAccount)
            }
            .padding()
        } else if let row = model.visibleFolderRows.first(where: { model.folderLoadErrors[$0.folder.serverUrl] != nil }),
                  let error = model.folderLoadErrors[row.folder.serverUrl] {
            VStack(spacing: 8) {
                Text(verbatim: error)
                    .cappedFont(.subheadline, maxDynamicType: .accessibility2)
                    .multilineTextAlignment(.center)
                Button(NSLocalizedString("_share_retry_folder_", comment: "")) { model.retryFolder(row.folder) }
            }
            .padding()

        } else if model.isPreparingInput {
            ProgressView(NSLocalizedString("_share_import_preparing_", comment: ""))
                .padding()
        }
    }

    private func statusError(_ message: String, acknowledge: @escaping () -> Void) -> some View {
        VStack(spacing: 8) {
            Text(verbatim: message)
                .cappedFont(.subheadline, maxDynamicType: .accessibility2)
                .multilineTextAlignment(.center)
            Button(NSLocalizedString("_ok_", comment: ""), action: acknowledge)
        }
        .padding()
    }

    private func folderList(showHeader: Bool = true, horizontalInset: CGFloat = 16) -> some View {
        VStack(spacing: 0) {
            if showHeader {
                createFolderHeader
                    .padding(.horizontal, horizontalInset)
            }
            ScrollViewReader { proxy in
                List {
                    Section {
                        if !model.recentFolders.isEmpty {
                            folderListTitle("_share_recent_folders_")
                            ForEach(model.recentFolders) { folder in
                                folderRow(folder, depth: nil, isRecent: true)
                            }
                        }
                        folderListTitle(model.isShowingFavoriteFolders ? "_share_favorite_folders_" : "_share_all_folders_") {
                            if !model.favoriteFolders.isEmpty {
                                favoritesToggle
                            }
                        }
                        if model.isShowingFavoriteFolders {
                            ForEach(model.favoriteFolders) { folder in
                                folderRow(folder, depth: nil)
                            }
                        } else {
                            ForEach(model.visibleFolderRows) { row in
                                folderRow(row.folder, depth: row.depth)
                                    .id(row.folder.serverUrl)
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .contentMargins(.vertical, 0, for: .scrollContent)
                .scrollContentBackground(.hidden)
                .environment(\.defaultMinListRowHeight, 0)
                .background(Color(uiColor: .secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, horizontalInset)
                .onChange(of: model.folderScrollTarget) { _, target in
                    guard let target else { return }
                    withAnimation { proxy.scrollTo(target, anchor: .center) }
                    model.folderScrollTarget = nil
                }
            }
        }
        .frame(maxHeight: .infinity)
        .clipped()
        .background(Color(uiColor: .systemGroupedBackground))
        .opacity(model.isSwitchingAccount ? 0.45 : 1)
        .disabled(model.isSwitchingAccount)
    }

    private func folderListTitle<Accessory: View>(_ key: String, @ViewBuilder accessory: () -> Accessory = { EmptyView() }) -> some View {
        HStack {
            Text(NSLocalizedString(key, comment: ""))
                .cappedFont(.caption, maxDynamicType: .accessibility2)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            accessory()
        }
        .padding(.top, 8)
        .padding(.bottom, 2)
        .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 12))
        .listRowSeparator(.hidden)
        .listRowBackground(Color(uiColor: .secondarySystemGroupedBackground))
    }

    /// Switches the folder list between the tree and the favorite folders.
    private var favoritesToggle: some View {
        Toggle(isOn: Binding(get: { model.showsFavoriteFolders }, set: { model.setShowsFavoriteFolders($0) })) {
            HStack(spacing: 4) {
                Image(systemName: model.showsFavoriteFolders ? "star.fill" : "star")
                    .accessibilityHidden(true)
                Text(NSLocalizedString("_favorites_", comment: ""))
            }
            .cappedFont(.caption, maxDynamicType: .accessibility2)
            .foregroundStyle(Color(uiColor: NCBrandColor.shared.yellowFavorite))
        }
        .toggleStyle(.button)
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .controlSize(.small)
        .tint(Color(uiColor: NCBrandColor.shared.yellowFavorite))
        .disabled(!model.canUseFolderBrowser)
    }

    private var createFolderHeader: some View {
        HStack {
            Spacer()
            Button(action: model.createFolder) {
                HStack(spacing: 8) {
                    Text(NSLocalizedString("_create_folder_", comment: ""))
                    Image(systemName: "folder.badge.plus")
                }
                .cappedFont(.subheadline, maxDynamicType: .accessibility2)
                .frame(minHeight: 50)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .tint(.blue)
            .disabled(!model.canUseUploadDestination)
        }
        .textCase(nil)
        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
    }

    /// depth is nil for the flat recent and favorite lists, which show the path under the name.
    private func folderRow(_ folder: NCShareFolderItem, depth: Int?, isRecent: Bool = false) -> some View {
        let isSelected = model.selectedFolder?.serverUrl == folder.serverUrl && model.isRecentFolderSelected == isRecent
        let isPending = model.pendingFolderSelection?.serverUrl == folder.serverUrl &&
            model.pendingFolderSelection?.fromRecents == isRecent
        let highlightOpacity: Double = isSelected ? 0.1 : (isPending ? 0.05 : 0)
        return HStack(spacing: 4) {
            if let depth {
                Button {
                    model.toggleFolder(folder)
                } label: {
                    Image(systemName: model.expandedFolderURLs.contains(folder.serverUrl) ? "chevron.down" : "chevron.right")
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 50, height: 50)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(String(format: NSLocalizedString(
                    model.expandedFolderURLs.contains(folder.serverUrl) ? "_share_collapse_folder_" : "_share_expand_folder_", comment: ""), folder.name))
                .padding(.leading, CGFloat(min(depth, 8)) * 16)
            } else {
                // Favorite rows keep the space so their folders line up with the recents.
                Image(systemName: "clock")
                    .cappedFont(.subheadline, maxDynamicType: .accessibility2)
                    .foregroundStyle(.secondary)
                    .opacity(isRecent ? 1 : 0)
                    .frame(width: 50, height: 50)
                    .accessibilityHidden(true)
            }
            Button {
                model.selectFolder(folder, fromRecents: isRecent)
            } label: {
                HStack(spacing: 8) {
                    if let image = folder.image {
                        Image(uiImage: image)
                            .renderingMode(.original)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 26, height: 26)
                            .overlay(alignment: .topTrailing) {
                                if folder.isFavorite {
                                    Image(systemName: "star.fill")
                                        .resizable()
                                        .scaledToFit()
                                        .foregroundStyle(Color(uiColor: NCBrandColor.shared.yellowFavorite))
                                        .frame(width: 10, height: 10)
                                        .background {
                                            Image(systemName: "star")
                                                .resizable()
                                                .scaledToFit()
                                                .fontWeight(.thin)
                                                .foregroundStyle(Color(uiColor: .systemBackground))
                                                .frame(width: 12, height: 12)
                                        }
                                        .offset(x: 3, y: -3)
                                        .accessibilityLabel(NSLocalizedString("_share_favorite_folder_", comment: ""))
                                }
                            }
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: folder.name)
                            .cappedFont(.body, maxDynamicType: .accessibility2)
                            .foregroundStyle(Color(uiColor: .label))
                            // Deep rows leave little width: wrap instead of cutting the name in the middle.
                            .lineLimit(2)
                        if depth == nil {
                            Text(verbatim: folder.path)
                                .cappedFont(.caption2, maxDynamicType: .accessibility2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "checkmark")
                        .foregroundStyle(Color.accentColor)
                        // The whole row is the tap target, so the checkmark only needs its own width.
                        .frame(width: 24, height: 50)
                        .padding(.trailing, 8)
                        .opacity(isSelected ? 1 : 0)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 50)
                .contentShape(Rectangle())
            }
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        }
        .buttonStyle(FolderRowButtonStyle())
        .disabled(!model.canUseFolderBrowser)
        .background {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.accentColor.opacity(highlightOpacity))
                .padding(.horizontal, 5)
        }
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 0, leading: 2, bottom: 0, trailing: 2))
        .listRowBackground(Color(uiColor: .secondarySystemGroupedBackground))
    }

    private struct FolderRowButtonStyle: ButtonStyle {
        @Environment(\.isEnabled) private var isEnabled

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .opacity(isEnabled ? 1 : 0.55)
        }
    }

    private func fileList(fillsHeight: Bool = false, horizontalInset: CGFloat = 16) -> some View {
        List(model.fileNames, id: \.self) { fileName in
            Button {
                fileActions = fileName
            } label: {
                HStack {
                    Label {
                        NCShareFilenameView(name: fileName)
                    } icon: {
                        Group {
                            if let thumbnail = model.fileThumbnails[fileName] {
                                Image(uiImage: thumbnail)
                                    .resizable()
                                    .scaledToFill()
                            } else {
                                Image(systemName: model.fileIcon(named: fileName))
                            }
                        }
                        .frame(width: 36, height: 36)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .accessibilityHidden(true)
                        .task(id: fileName) { model.loadThumbnail(named: fileName) }
                    }
                    .foregroundStyle(.primary)
                    Spacer(minLength: 0)
                    Image(systemName: "ellipsis")
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 50, height: 50)
                        .accessibilityHidden(true)
                }
                .cappedFont(.body, maxDynamicType: .accessibility2)
                .frame(maxWidth: .infinity, minHeight: 50)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .confirmationDialog(Text(verbatim: NCShareFilenameView.displayName(fileName)), isPresented: Binding(
                get: { fileActions == fileName },
                set: { if !$0 { fileActions = nil } }
            ), titleVisibility: .visible) {
                Button(NSLocalizedString("_rename_file_", comment: "")) {
                    model.showRenameFileDialog(named: fileName)
                }
                Button(NSLocalizedString("_remove_file_", comment: ""), role: .destructive) {
                    model.removeFile(named: fileName)
                }
                Button(NSLocalizedString("_cancel_", comment: ""), role: .cancel) { }
            }
            .listRowInsets(EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 2))
            .listRowSeparator(.hidden)
            .listRowBackground(Color(uiColor: .secondarySystemGroupedBackground))
        }
        .listStyle(.plain)
        .contentMargins(.vertical, 0, for: .scrollContent)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 50)
        .frame(height: fillsHeight ? nil : CGFloat(min(max(model.fileNames.count, 1), 3)) * 50)
        .frame(maxHeight: fillsHeight ? .infinity : nil)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, horizontalInset)
        .opacity(model.isSwitchingAccount ? 0.45 : 1)
        .disabled(model.isPreparingUpload || model.isPreparingInput || !model.isAccountReady || !model.inputErrorMessage.isEmpty)
    }

    private var uploadButton: some View {
        NCShareUploadButton(fileCount: model.fileNames.count, isPreparing: model.isPreparingUpload, folderName: model.selectedFolder?.name, action: model.upload)
            .disabled(!model.canUpload)
    }

}

#if DEBUG && SHARE_PREVIEWS
#Preview("Share") {
    NCShareView(model: .preview())
        .environment(\.locale, Locale(identifier: "en_US"))
        .allowsHitTesting(false)
}

#Preview("No folders") {
    let model = NCShareViewModel.preview()
    model.folderChildren = [:]
    model.recentFolders = []
    if let rootFolder = model.rootFolder {
        model.loadedFolderURLs = [rootFolder.serverUrl]
    }
    return NCShareView(model: model)
        .environment(\.locale, Locale(identifier: "en_US"))
        .allowsHitTesting(false)
}

#Preview("Preparing files") {
    let model = NCShareViewModel.preview()
    model.fileNames = []
    model.isPreparingInput = true
    return NCShareView(model: model)
        .environment(\.locale, Locale(identifier: "en_US"))
        .allowsHitTesting(false)
}
#Preview("Capabilities unavailable") {
    let model = NCShareViewModel.preview()
    model.serverCapabilities = nil
    model.capabilitiesErrorMessage = NSLocalizedString("_share_capabilities_unavailable_", comment: "")
    return NCShareView(model: model)
        .environment(\.locale, Locale(identifier: "en_US"))
        .allowsHitTesting(false)
}

#Preview("Loading capabilities") {
    let model = NCShareViewModel.preview()
    model.serverCapabilities = nil
    model.isLoadingCapabilities = true
    return NCShareView(model: model)
        .environment(\.locale, Locale(identifier: "en_US"))
        .allowsHitTesting(false)
}
#endif
