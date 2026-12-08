// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import Nextcloud

@Suite("Client certificate challenges")
struct NCNetworkingClientCertificateTests {
    @Test("A client certificate challenge that reaches the app continues without a certificate")
    func continuesWithoutCertificate() {
        let challenge = AuthenticationChallengeSenderStub.challenge(host: "cloud.example.com", authenticationMethod: NSURLAuthenticationMethodClientCertificate)
        var result: (disposition: URLSession.AuthChallengeDisposition, credential: URLCredential?) = (.cancelAuthenticationChallenge, nil)

        NCNetworking().authenticationChallenge(URLSession.shared, didReceive: challenge) { disposition, credential in
            result = (disposition, credential)
        }

        #expect(result.disposition == .performDefaultHandling)
        #expect(result.credential == nil)
    }
}
