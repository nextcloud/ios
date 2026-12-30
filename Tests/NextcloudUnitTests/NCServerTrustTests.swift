// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Security
import Testing
@testable import Nextcloud

@Suite("Server certificate trust")
struct NCServerTrustTests {
    private let host = "cloud.example.com"

    // A self-signed certificate for cloud.example.com, which no system trusts.
    private let certificate = Data(base64Encoded: """
        MIIBrTCCAVOgAwIBAgIUIxvH3zYYHfp1r7E0KKt9A8OqorAwCgYIKoZIzj0EAwIwHDEaMBgGA1UEAwwRY2xvdWQuZXhhbXBsZS5jb20wIBcNMjYxMTI4MTIxMzEzWhgPMjEy\
        NjExMDQxMjEzMTNaMBwxGjAYBgNVBAMMEWNsb3VkLmV4YW1wbGUuY29tMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAERx1xMJgVhzzb13u/nezTkiD2Rco2OemclVp/4uki\
        bL24CFDODeYJcKMbKC6LnOsrRtHFSUPeyE35h25BLTTvSqNxMG8wHQYDVR0OBBYEFDV5c0NYdHiqS0VRC2K+OKl6fhfGMB8GA1UdIwQYMBaAFDV5c0NYdHiqS0VRC2K+OKl6\
        fhfGMA8GA1UdEwEB/wQFMAMBAf8wHAYDVR0RBBUwE4IRY2xvdWQuZXhhbXBsZS5jb20wCgYIKoZIzj0EAwIDSAAwRQIgEPcSONFEJdb7UF7cr0S8c1HfMjyG8/mPs0mUXQaH\
        3YwCIQCX80sy5tNpAOEIKbC1M89ZPhrAeTYlEQ3xsW6CLG2iIw==
        """)!

    private func makeTrust() throws -> SecTrust {
        let secCertificate = try #require(SecCertificateCreateWithData(nil, certificate as CFData))
        var trust: SecTrust?

        SecTrustCreateWithCertificates(secCertificate, SecPolicyCreateSSL(true, host as CFString), &trust)

        return try #require(trust)
    }

    /// A directory for saved certificates, removed after the test.
    private func withDirectory(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        defer {
            try? FileManager.default.removeItem(at: directory)
        }

        try body(directory)
    }

    @Test("A certificate the system doesn't trust is untrusted until the user trusted it")
    func untrusted() throws {
        let trust = try makeTrust()

        try withDirectory { directory in
            #expect(NCServerTrust.status(of: trust, host: host, directory: directory.path) == .untrusted)
        }
    }

    @Test("The certificate the user trusted for the host is trusted")
    func userTrusted() throws {
        let trust = try makeTrust()

        try withDirectory { directory in
            try certificate.write(to: directory.appendingPathComponent("\(host).der"))

            #expect(NCServerTrust.status(of: trust, host: host, directory: directory.path) == .userTrusted)
        }
    }

    @Test("Another certificate saved for the host, or this one saved for another host, isn't trusted")
    func otherSavedCertificate() throws {
        let trust = try makeTrust()

        try withDirectory { directory in
            try Data("other".utf8).write(to: directory.appendingPathComponent("\(host).der"))
            try certificate.write(to: directory.appendingPathComponent("other.example.com.der"))

            #expect(NCServerTrust.status(of: trust, host: host, directory: directory.path) == .untrusted)
        }
    }
}
