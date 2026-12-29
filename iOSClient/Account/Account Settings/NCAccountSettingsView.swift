// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2024 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import NextcloudKit
import NextcloudKitUI

struct NCAccountSettingsView: View {
    @ObservedObject var model: NCAccountSettingsModel

    @State private var isAdvancedExpanded: Bool = false
    @State private var showServerCertificate = false
    @State private var showPushCertificate = false
    @State private var showDeleteAccountAlert: Bool = false
    @State private var showAddAccount: Bool = false
    @State private var animation: Bool = false
    @State private var accountCardHeight: CGFloat = 170

    var capabilities: NKCapabilities.Capabilities {
        NCNetworking.shared.capabilities[model.controller?.account ?? ""] ?? NKCapabilities.Capabilities()
    }

    @Environment(\.presentationMode) var presentationMode

    var body: some View {
        NavigationView {
            Form {
                Section(content: {
                    TabView(selection: $model.indexActiveAccount) {
                        ForEach(0..<model.tblAccounts.count, id: \.self) { index in
                            let status = model.getUserStatus()
                            let avatar = NCUtility().loadUserImage(for: model.tblAccounts[index].user, displayName: model.tblAccounts[index].displayName, urlBase: model.tblAccounts[index].urlBase)

                            //
                            // User
                            VStack {
                                Image(uiImage: avatar)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(height: 65)
                                    .frame(maxWidth: .infinity)
                                if let statusImage = status.statusImage {
                                    ZStack {
                                        Circle()
                                            .fill(.white)
                                            .frame(width: 30, height: 30)
                                        Image(uiImage: statusImage)
                                            .renderingMode(.template)
                                            .resizable()
                                            .scaledToFit()
                                            .frame(width: 30, height: 30)
                                            .foregroundStyle(Color(uiColor: status.statusImageColor))
                                    }
                                    .offset(x: 30, y: -30)
                                }
                                Text(model.getUserName())
                                    .cappedFont(.subheadline, maxDynamicType: .xxxLarge)
                                    .font(.subheadline)
                                Spacer()
                                    .frame(height: 10)
                                Text(status.statusMessage)
                                    .cappedFont(.caption, maxDynamicType: .xxxLarge)
                                Spacer()
                                    .frame(height: 20)
                                //
                                // Personal data
                                if let tblAccount = model.tblAccount {
                                    if !tblAccount.email.isEmpty {
                                        HStack {
                                            Image(systemName: "mail")
                                                .font(.icon())
                                            Text(tblAccount.email)
                                                .cappedFont(.body, maxDynamicType: .xxxLarge)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                                .frame(maxWidth: .infinity, alignment: .leading)

                                        }
                                        .frame(maxWidth: .infinity, maxHeight: 30)
                                    }
                                    if !tblAccount.phone.isEmpty {
                                        HStack {
                                            Image(systemName: "phone")
                                                .font(.icon())
                                            Text(tblAccount.phone)
                                                .cappedFont(.body, maxDynamicType: .xxxLarge)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                        }
                                        .frame(maxWidth: .infinity, maxHeight: 30)
                                    }
                                    if !tblAccount.address.isEmpty {
                                        HStack {
                                            Image(systemName: "house")
                                                .font(.icon())
                                            Text(tblAccount.address)
                                                .cappedFont(.body, maxDynamicType: .xxxLarge)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                        }
                                        .frame(maxWidth: .infinity, maxHeight: 30)
                                    }
                                    if tblAccount.urlBase.isInsecureHTTPURL {
                                        VStack(spacing: 4) {
                                            HStack {
                                                Image(systemName: "lock.slash")
                                                    .font(.icon())
                                                    .foregroundStyle(.orange)
                                                Text(NSLocalizedString("_http_connection_unencrypted_", comment: ""))
                                                    .cappedFont(.body, maxDynamicType: .xxxLarge)
                                            }

                                            Text(NSLocalizedString("_http_connection_unencrypted_footer_", comment: ""))
                                                .cappedFont(.footnote, maxDynamicType: .xxxLarge)
                                                .foregroundStyle(.secondary)
                                        }
                                        .multilineTextAlignment(.center)
                                        .frame(maxWidth: .infinity)
                                        .padding(.top, 10)
                                    }
                                }
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            .onGeometryChange(for: CGFloat.self) { proxy in
                                proxy.size.height
                            } action: { height in
                                withAnimation(.easeIn(duration: 0.3)) {
                                    accountCardHeight = height
                                }
                            }
                        }
                    }
                    .cappedFont(.subheadline, maxDynamicType: .accessibility1)
                    .tabViewStyle(PageTabViewStyle(indexDisplayMode: .never))
                    // A paged TabView doesn't size to its content; it starts non-zero so a page gets laid out and measured.
                    .frame(height: accountCardHeight)
                    .animation(.easeIn(duration: 0.3), value: animation)
                    .onChange(of: model.indexActiveAccount) { _, index in
                        animation.toggle()
                        model.setAccount(account: model.tblAccounts[index].account)
                    }
                    //
                    // Change alias
                    VStack {
                        HStack {
                            Text(NSLocalizedString("_alias_", comment: "") + ":")
                                .cappedFont(.body, maxDynamicType: .accessibility2)
                            Spacer()
                            TextField(NSLocalizedString("_alias_placeholder_", comment: ""), text: $model.alias)
                                .cappedFont(.body, maxDynamicType: .accessibility2)
                                .multilineTextAlignment(.trailing)
                                .onChange(of: model.alias) { _, newValue in
                                    model.setAlias(newValue)
                                }
                        }
                        Text(NSLocalizedString("_alias_footer_", comment: ""))
                            .font(.footnote)
                            .foregroundStyle(Color(UIColor.lightGray))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    //
                    // User Status
                    if capabilities.userStatusEnabled {
                        if let account = model.tblAccount?.account {
                            NavigationLink(destination: NCUserStatusView(account: account, controller: model.controller)) {
                                HStack {
                                    Image(systemName: "moon")
                                        .font(.icon())
                                        .foregroundStyle(Color(NCBrandColor.shared.iconImageColor))
                                        .frame(width: 26)
                                    Text(NSLocalizedString("_set_user_status_", comment: ""))
                                        .cappedFont(.body, maxDynamicType: .accessibility2)
                                        .foregroundStyle(Color(NCBrandColor.shared.textColor))
                                }
                            }
                        }

                        if let account = model.tblAccount?.account {
                            NavigationLink(destination: NCStatusMessageView(account: account, controller: model.controller)) {
                                HStack {
                                    Image(systemName: "message")
                                        .font(.icon())
                                        .foregroundStyle(Color(NCBrandColor.shared.iconImageColor))
                                        .frame(width: 26)
                                    Text(NSLocalizedString("_set_user_status_message_", comment: ""))
                                        .cappedFont(.body, maxDynamicType: .accessibility2)
                                        .foregroundStyle(Color(NCBrandColor.shared.textColor))
                                }
                            }
                        }
                    }

                    //
                    // Advanced: certificates
                    DisclosureGroup(isExpanded: $isAdvancedExpanded) {
                        //
                        // Client certificate
                        if let tblAccount = model.tblAccount, let serverURL = URL(string: tblAccount.urlBase) {
                            NavigationLink(destination: Self.clientCertificateSettings(account: tblAccount.account, serverURL: serverURL, onRemove: {
                                presentationMode.wrappedValue.dismiss()
                            })) {
                                HStack {
                                    Image(systemName: "person.badge.key")
                                        .font(.icon())
                                        .foregroundStyle(Color(NCBrandColor.shared.iconImageColor))
                                        .frame(width: 26)
                                    Text(NSLocalizedString("_client_certificate_", comment: ""))
                                        .cappedFont(.body, maxDynamicType: .accessibility2)
                                        .foregroundStyle(Color(NCBrandColor.shared.textColor))
                                }
                            }
                        }

                        //
                        // Certificate server
                        if model.isAdminGroup() {
                            Button(action: {
                                showServerCertificate.toggle()
                            }, label: {
                                HStack {
                                    Image(systemName: "network.badge.shield.half.filled")
                                        .font(.icon())
                                        .foregroundStyle(Color(NCBrandColor.shared.iconImageColor))
                                        .frame(width: 26)
                                    Text(NSLocalizedString("_certificate_details_", comment: ""))
                                        .cappedFont(.body, maxDynamicType: .accessibility2)
                                        .foregroundStyle(Color(NCBrandColor.shared.textColor))
                                }
                                .font(.subheadline)
                            })
                            .sheet(isPresented: $showServerCertificate) {
                                if let url = URL(string: model.tblAccount?.urlBase), let host = url.host {
                                    certificateDetailsView(privateKeyString: "", host: host, title: NSLocalizedString("_certificate_view_", comment: ""))
                                }
                            }
                            //
                            // Certificate push
                            Button(action: {
                                showPushCertificate.toggle()
                            }, label: {
                                HStack {
                                    Image(systemName: "network.badge.shield.half.filled")
                                        .font(.icon())
                                        .foregroundStyle(Color(NCBrandColor.shared.iconImageColor))
                                        .frame(width: 26)
                                    Text(NSLocalizedString("_certificate_pn_details_", comment: ""))
                                        .cappedFont(.body, maxDynamicType: .accessibility2)
                                        .foregroundStyle(Color(NCBrandColor.shared.textColor))
                                }
                                .font(.subheadline)
                            })
                            .sheet(isPresented: $showPushCertificate) {
                                Group {
                                    if let url = URL(string: NCBrandOptions.shared.pushNotificationServerProxy),
                                        let host = url.host {
                                        let privateKeyString: String = {
                                            if let account = model.tblAccount?.account,
                                               let privateKey = NCPreferences().getPushNotificationPrivateKey(account: account) {
                                                    let prefixData = Data(privateKey.prefix(8))
                                                    return prefixData.base64EncodedString()
                                                } else {
                                                    return ""
                                                }
                                            }()
                                        certificateDetailsView(privateKeyString: privateKeyString, host: host, title: NSLocalizedString("_certificate_pn_view_", comment: ""))
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack {
                            Image(systemName: "gearshape.2")
                                .font(.icon())
                                .foregroundStyle(Color(NCBrandColor.shared.iconImageColor))
                                .frame(width: 26)
                            Text(NSLocalizedString("_advanced_", comment: ""))
                                .cappedFont(.body, maxDynamicType: .accessibility2)
                                .foregroundStyle(Color(NCBrandColor.shared.textColor))
                        }
                    }
                })
                //
                // Delete account
                Section(content: {
                    Button(action: {
                        showDeleteAccountAlert.toggle()
                    }, label: {
                        HStack {
                            Image(systemName: "trash")
                                .font(.icon())
                                .foregroundStyle(.red)
                                .frame(width: 26)
                            Text(NSLocalizedString("_remove_local_account_", comment: ""))
                                .cappedFont(.body, maxDynamicType: .accessibility2)
                                .foregroundStyle(.red)
                        }
                        .font(.callout)
                    })
                    .alert(NSLocalizedString("_want_delete_account_", comment: ""), isPresented: $showDeleteAccountAlert) {
                        Button(NSLocalizedString("_remove_local_account_", comment: ""), role: .destructive) {
                            model.deleteAccount()
                        }
                        Button(NSLocalizedString("_cancel_", comment: ""), role: .cancel) { }
                    }
                })
            }
            .navigationBarTitle(NSLocalizedString("_account_settings_", comment: ""))
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarItems(trailing: Button(action: {
                presentationMode.wrappedValue.dismiss()
            }) {
                Image(systemName: "xmark")
                    .foregroundStyle(Color(NCBrandColor.shared.iconImageColor))
            })
        }
        .defaultViewModifier(model)
        .navigationViewStyle(StackNavigationViewStyle())
        .onReceive(model.$dismissView) { newValue in
            if newValue {
                presentationMode.wrappedValue.dismiss()
            }
        }
        // The certificate banner would cover these settings, so it waits until they close.
        .onAppear {
            NCClientCertificateBanner.shared.beginFix(windowScene: SceneManager.shared.getWindowScene(controller: model.controller))
        }
        .onDisappear {
            if let account = model.controller?.account {
                NCClientCertificateBanner.shared.endFix(windowScene: SceneManager.shared.getWindowScene(controller: model.controller), account: account)
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                model.delegate?.accountSettingsDidDismiss(tblAccount: model.tblAccount, controller: model.controller)
            }
        }
    }
}

extension NCAccountSettingsView {
    /// The client certificate page, also opened by the banner to replace a refused or missing certificate.
    static func clientCertificateSettings(account: String, serverURL: URL, onImport: (() -> Void)? = nil, onRemove: (() -> Void)? = nil) -> some View {
        ClientCertificateSettingsView(store: NCClientIdentity.store, account: account, serverURL: serverURL, onImport: onImport, onRemove: onRemove)
            .onDisappear {
                // Photos can upload only for an account without a client certificate.
                if #available(iOS 27, *) {
                    Task {
                        _ = await NCBackgroundUploadExtensionManager.shared.ensureEnabled()
                    }
                }
            }
    }
}

#Preview {
    NCAccountSettingsView(model: NCAccountSettingsModel(controller: nil, delegate: nil))
}
