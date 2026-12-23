// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2024 Marino Faggiana
// SPDX-FileCopyrightText: 2026 Rasmus Wøldike
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import NextcloudKit
import UniformTypeIdentifiers

struct NCUploadAssetsView: View {
    @ObservedObject var model: NCUploadAssetsModel

    @State private var showSelect = false
    @State private var showUploadConflict = false
    @State private var showQuickLook = false
    @State private var showRenameAlert = false
    @State private var renameError = ""
    @State private var renameFileName: String = ""
    @State private var renameIndex: Int = 0
    @State private var index: Int = 0

    let gridItems: [GridItem] = [GridItem()]
    let fileNamePath = NSTemporaryDirectory() + "Photo.jpg"
    let utilityFileSystem = NCUtilityFileSystem()

    @Environment(\.presentationMode) var presentationMode

    var body: some View {
        NavigationView {
            ZStack(alignment: .top) {
                List {
                    Section(footer: Text(NSLocalizedString("_modify_image_desc_", comment: "")).font(.footnote)) {
                        ScrollView(.horizontal) {
                            LazyHGrid(rows: gridItems, alignment: .center, spacing: 10) {
                                ForEach(0..<model.previewStore.count, id: \.self) { index in
                                    let item = model.previewStore[index]
                                    Menu {
                                        Button(action: {
                                            renameFileName = model.previewStore[index].fileName
                                            renameIndex = index
                                            showRenameAlert = true
                                        }) {
                                            Label(NSLocalizedString("_rename_", comment: ""), systemImage: "pencil")
                                        }
                                        if !NCBrandOptions.shared.disable_quicklook, item.asset?.type == .photo || item.asset?.type == .livePhoto {
                                            Button(action: {
                                                if model.presentedQuickLook(index: index, fileNamePath: fileNamePath) {
                                                    self.index = index
                                                    showQuickLook = true
                                                }
                                            }) {
                                                Label(NSLocalizedString("_modify_", comment: ""), systemImage: "pencil.tip.crop.circle")
                                            }
                                        }
                                        if item.data != nil {
                                            Button(action: {
                                                if let image = model.previewStore[index].asset?.fullResolutionImage?.resizeImage(size: CGSize(width: 240, height: 240), isAspectRation: true) {
                                                    model.previewStore[index].image = image
                                                    model.previewStore[index].data = nil
                                                    model.previewStore[index].assetType = model.previewStore[index].asset?.type ?? .photo
                                                }
                                            }) {
                                                Label(NSLocalizedString("_undo_modify_", comment: ""), systemImage: "arrow.uturn.backward.circle")
                                            }
                                        }
                                        if item.data == nil && item.asset?.type == .livePhoto && item.assetType == .livePhoto {
                                            Button(action: {
                                                model.previewStore[index].assetType = .photo
                                            }) {
                                                Label(NSLocalizedString("_disable_livephoto_", comment: ""), systemImage: "livephoto.slash")
                                            }
                                        } else if item.data == nil && item.asset?.type == .livePhoto && item.assetType == .photo {
                                            Button(action: {
                                                model.previewStore[index].assetType = .livePhoto
                                            }) {
                                                Label(NSLocalizedString("_enable_livephoto_", comment: ""), systemImage: "livephoto")
                                            }
                                        }
                                        if item.data == nil && (item.uti == UTType.heic.identifier || item.uti == UTType.heif.identifier) {
                                            if model.previewStore[index].nativeFormat {
                                                Button(action: {
                                                    model.previewStore[index].nativeFormat = false
                                                }) {
                                                    Label(NSLocalizedString("_upload_native_format_yes_", comment: ""), systemImage: "eye")
                                                }
                                            } else {
                                                Button(action: {
                                                    model.previewStore[index].nativeFormat = true
                                                }) {
                                                    Label(NSLocalizedString("_upload_native_format_no_", comment: ""), systemImage: "eye.slash")
                                                }
                                            }
                                        }
                                        Button(role: .destructive, action: {
                                            model.deleteAsset(index: index)
                                        }) {
                                            Label(NSLocalizedString("_remove_", comment: ""), systemImage: "trash")
                                        }
                                    } label: {
                                        ImageAsset(model: model, index: index)
                                            .alert(NSLocalizedString("_rename_", comment: ""), isPresented: $showRenameAlert) {
                                                TextField("", text: $renameFileName)
                                                    .autocapitalization(.none)
                                                    .autocorrectionDisabled()

                                                Button(NSLocalizedString("_rename_", comment: ""), action: {
                                                    if !renameError.isEmpty {
                                                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                                                            showRenameAlert = true
                                                        }
                                                    } else {
                                                        model.previewStore[renameIndex].fileName = renameFileName.trimmingCharacters(in: .whitespacesAndNewlines)
                                                    }
                                                })

                                                Button(NSLocalizedString("_cancel_", comment: ""), role: .cancel, action: {})
                                            } message: {
                                                Text(renameError)
                                                    .cappedFont(.body, maxDynamicType: .accessibility2)
                                            }
                                    }
                                    .onChange(of: renameFileName) { _, newValue in
                                        if let error = FileNameValidator.checkFileName(newValue, account: model.controller?.account, capabilities: model.capabilities) {
                                            renameError = error.errorDescription
                                        } else {
                                            renameError = ""
                                        }
                                    }
                                }
                            }
                        }
                    }

                    if !model.tempAssets.isEmpty, !NCBrandOptions.shared.disable_save_to_photo_library {
                        Section {
                            Toggle(NSLocalizedString("_save_to_camera_roll_", comment: ""), isOn: $model.saveToCameraRoll)
                                .font(.body)
                                .tint(Color(NCBrandColor.shared.getElement(account: model.session.account)))
                        }
                    }

                    Section {
                        if NCNetworking.shared.isOnline {
                            Toggle(isOn: $model.useAutoUploadFolder, label: {
                                Text(NSLocalizedString("_use_folder_auto_upload_", comment: ""))
                                    .cappedFont(.body, maxDynamicType: .accessibility2)
                            })
                            .cappedFont(.body, maxDynamicType: .accessibility2)
                            .onChange(of: model.useAutoUploadFolder) {
                                model.updateUseAutoUploadFolder()
                            }
                            .toggleStyle(SwitchToggleStyle(tint: Color(NCBrandColor.shared.getElement(account: model.session.account))))

                            if model.useAutoUploadFolder {
                                Toggle(isOn: $model.useAutoUploadSubFolder, label: {
                                    Text(NSLocalizedString("_autoupload_create_subfolder_", comment: ""))
                                        .cappedFont(.body, maxDynamicType: .accessibility2)
                                })
                                .cappedFont(.body, maxDynamicType: .accessibility2)
                                .onChange(of: model.useAutoUploadSubFolder) {
                                    model.updateUseAutoUploadSubFolder()
                                }
                                .toggleStyle(SwitchToggleStyle(tint: Color(NCBrandColor.shared.getElement(account: model.session.account))))
                            }
                        }

                        if !model.useAutoUploadFolder {
                            HStack {
                                Label {
                                    if utilityFileSystem.getHomeServer(session: model.session) == model.serverUrl {
                                        Text("/")
                                            .cappedFont(.body, maxDynamicType: .accessibility2)
                                            .frame(maxWidth: .infinity, alignment: .trailing)
                                    } else {
                                        Text(model.getTextServerUrl())
                                            .cappedFont(.body, maxDynamicType: .accessibility2)
                                            .frame(maxWidth: .infinity, alignment: .trailing)
                                    }
                                } icon: {
                                    Image(uiImage: NCImageCache.shared.getFolder(account: model.session.account))
                                        .resizable()
                                        .scaledToFit()
                                }
                            }
                            .contentShape(Rectangle())
                            .onTapGesture {
                                showSelect = true
                            }
                        }
                    }

                    Section {
                        Picker(NSLocalizedString("_upload_existing_files_", comment: ""), selection: $model.existingFilePolicy) {
                            ForEach(NCUploadExistingFilePolicy.allCases) { policy in
                                Text(NSLocalizedString(policy.titleKey, comment: ""))
                                    .tag(policy)
                            }
                        }
                        .cappedFont(.body, maxDynamicType: .accessibility2)
                        .tint(Color(NCBrandColor.shared.getElement(account: model.session.account)))
                        .onChange(of: model.existingFilePolicy) {
                            model.updateExistingFilePolicy()
                        }
                    }

                    Section {
                        Button(NSLocalizedString("_save_", comment: "")) {
                            // Saving reads the destination folder from the server first, which can take a moment.
                            model.showHUD = true
                            model.uploadInProgress.toggle()
                            model.save { metadatasNOConflict, metadatasUploadInConflict in
                                if !model.resolveConflicts(metadatasNOConflict: metadatasNOConflict, metadatasUploadInConflict: metadatasUploadInConflict) {
                                    model.metadatasNOConflict = metadatasNOConflict
                                    model.metadatasUploadInConflict = metadatasUploadInConflict
                                    showUploadConflict = true
                                }
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .buttonStyle(ButtonRounded(disabled: model.uploadInProgress, account: model.session.account))
                        .listRowBackground(Color(UIColor.systemGroupedBackground))
                        .disabled(model.uploadInProgress)
                        .hiddenConditionally(isHidden: model.hiddenSave)
                    }
                }
                NCHUDView(showHUD: $model.showHUD, textLabel: NSLocalizedString("_wait_", comment: ""), image: "doc.badge.arrow.up", color: NCBrandColor.shared.getElement(account: model.session.account))
                    .offset(y: model.showHUD ? 5 : -200)
                    .animation(.easeOut, value: model.showHUD)
            }
            .navigationTitle(NSLocalizedString("_upload_photos_videos_", comment: ""))
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarItems(trailing: Button(action: {
                model.dismissView = true
            }) {
                Image(systemName: "xmark")
                    .font(Font.system(.body).weight(.light))
                    .foregroundStyle(Color(NCBrandColor.shared.iconImageColor))
            })
        }
        .navigationViewStyle(StackNavigationViewStyle())
        .sheet(isPresented: $showSelect) {
            SelectView(serverUrl: $model.serverUrl, includeDirectoryE2EEncryption: true, session: model.session)
        }
        .sheet(isPresented: $showUploadConflict) {
            UploadConflictView(delegate: model, serverUrl: model.serverUrl, metadatasUploadInConflict: model.metadatasUploadInConflict, metadatasNOConflict: model.metadatasNOConflict)
        }
        .fullScreenCover(isPresented: $showQuickLook) {
            NCViewerQuickLookView(url: URL(fileURLWithPath: fileNamePath), index: $index, isPresentedQuickLook: $showQuickLook, model: model)
                .ignoresSafeArea()
        }
        .onReceive(model.$dismissView) { newValue in
            if newValue {
                presentationMode.wrappedValue.dismiss()
            }
        }
        .onDisappear {
            model.dismissView = true
        }
    }

    struct ImageAsset: View {
        @ObservedObject var model: NCUploadAssetsModel
        @State var index: Int

        var body: some View {
            ZStack(alignment: .bottomTrailing) {
                if index < model.previewStore.count {
                    let item = model.previewStore[index]
                    if let image = item.image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 80, height: 80, alignment: .center)
                            .cornerRadius(10)
                    } else {
                        Color(.lightGray)
                            .frame(width: 80, height: 80)
                            .cornerRadius(10)
                            .onAppear {
                                DispatchQueue.main.async {
                                    if let asset = item.asset?.phAsset,
                                       let image = model.lowResolutionImage(asset: asset) {
                                        model.previewStore[index].image = image
                                    }
                                }
                            }
                    }

                    if item.assetType == .livePhoto && item.data == nil {
                        Image(systemName: "livephoto")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 15, height: 15)
                            .foregroundColor(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 5)
                    } else if item.assetType == .video {
                        Image(systemName: "video.fill")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 15, height: 15)
                            .foregroundColor(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 5)
                    }
                }
            }
        }
    }
}
