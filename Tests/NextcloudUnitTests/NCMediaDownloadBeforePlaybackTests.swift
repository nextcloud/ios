// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import Nextcloud

/// Videos and audio stream only from servers AVPlayer and VLC can reach without the app's help.
@Suite("Download before playback")
struct NCMediaDownloadBeforePlaybackTests {
    private let urlBase = "https://cloud.example.com/nextcloud"
    private let directURL = URL(string: "https://cloud.example.com/nextcloud/s/direct/video.mp4")!
    private let otherHostURL = URL(string: "https://media.example.com/video.mp4")!

    @Test("A server without a client certificate or a manually trusted certificate streams")
    func streams() {
        #expect(!NCVideoURLResolver.requiresDownloadBeforePlayback(url: directURL, urlBase: urlBase, presentsClientCertificate: false, isUserTrusted: { _ in false }))
    }

    @Test("A client certificate needs the file downloaded first")
    func clientCertificateDownloadsFirst() {
        #expect(NCVideoURLResolver.requiresDownloadBeforePlayback(url: directURL, urlBase: urlBase, presentsClientCertificate: true, isUserTrusted: { _ in false }))
    }

    @Test("A manually trusted certificate on the file's host needs the file downloaded first")
    func trustedFileHostDownloadsFirst() {
        #expect(NCVideoURLResolver.requiresDownloadBeforePlayback(url: otherHostURL, urlBase: urlBase, presentsClientCertificate: false, isUserTrusted: { $0 == "media.example.com" }))
    }

    @Test("A manually trusted certificate on the account's server needs the file downloaded first, also when it's on another host")
    func trustedServerDownloadsFirst() {
        #expect(NCVideoURLResolver.requiresDownloadBeforePlayback(url: otherHostURL, urlBase: urlBase, presentsClientCertificate: false, isUserTrusted: { $0 == "cloud.example.com" }))
    }

    @Test("A manually trusted certificate on an unrelated host doesn't stop streaming")
    func unrelatedTrustedHostStreams() {
        #expect(!NCVideoURLResolver.requiresDownloadBeforePlayback(url: otherHostURL, urlBase: urlBase, presentsClientCertificate: false, isUserTrusted: { $0 == "other.example.com" }))
    }
}
