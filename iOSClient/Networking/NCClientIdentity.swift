// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NextcloudKit

/// The client certificates shared by the app and its extensions.
enum NCClientIdentity {
    // A nil access group is the entitlements' first one, which every target shares.
    static let store = NKClientIdentityStore(accessGroup: nil, groupIdentifier: NCBrandOptions.shared.capabilitiesGroup)

    /// Sets up NextcloudKit so that every session answers client certificate challenges from ``store``.
    static func setupNextcloudKit(delegate: NextcloudKitDelegate? = nil) {
        NextcloudKit.shared.setup(groupIdentifier: NCBrandOptions.shared.capabilitiesGroup,
                                  delegate: delegate,
                                  clientIdentityStore: store)
    }

    /// Whether the account may upload through PhotoKit jobs, which can't present a client certificate.
    static func allowsPhotoKitUpload(account: String, urlBase: String, store: NKClientIdentityStore = NCClientIdentity.store) -> Bool {
        guard let url = URL(string: urlBase) else { return true }

        return store.identity(for: url, account: account) == nil
    }

    /// Also presents the account's identity to the editor at `link` and to the document servers in the raw `capabilities`, when hosted elsewhere.
    static func allowEditorHosts(of link: URL, capabilities: Data?, account: String, urlBase: String) {
        let urls = [link] + documentServers(inCapabilities: capabilities)

        store.setAllowedHosts(editorHosts(for: urls, urlBase: urlBase), forAccount: account)
    }

    /// The Collabora Online servers that load the documents of the richdocuments app; NextcloudKit doesn't parse them.
    static func documentServers(inCapabilities data: Data?) -> [URL] {
        guard let data,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ocs = json["ocs"] as? [String: Any],
              let ocsData = ocs["data"] as? [String: Any],
              let capabilities = ocsData["capabilities"] as? [String: Any],
              let richdocuments = capabilities["richdocuments"] as? [String: Any],
              let config = richdocuments["config"] as? [String: Any] else {
            return []
        }

        return ["public_wopi_url", "wopi_url"].compactMap { (config[$0] as? String).flatMap(URL.init(string:)) }
    }

    /// The URLs on another host or port than the account's server.
    static func editorHosts(for urls: [URL], urlBase: String) -> [URL] {
        let server = URL(string: urlBase).flatMap(hostAndPort(of:))

        return urls.filter { url in
            guard let host = hostAndPort(of: url) else { return false }

            return host != server
        }
    }

    private static func hostAndPort(of url: URL) -> String? {
        guard let host = url.host?.lowercased(), !host.isEmpty else { return nil }

        let port = url.port ?? (url.scheme?.lowercased() == "http" ? 80 : 443)

        return "\(host):\(port)"
    }
}
