// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Builds authentication challenges for tests that check the completion handler, so the sender ignores every answer.
final class AuthenticationChallengeSenderStub: NSObject, URLAuthenticationChallengeSender {
    static func challenge(host: String, port: Int = 443, authenticationMethod: String) -> URLAuthenticationChallenge {
        let protectionSpace = URLProtectionSpace(host: host, port: port, protocol: NSURLProtectionSpaceHTTPS, realm: nil, authenticationMethod: authenticationMethod)

        return URLAuthenticationChallenge(protectionSpace: protectionSpace,
                                          proposedCredential: nil,
                                          previousFailureCount: 0,
                                          failureResponse: nil,
                                          error: nil,
                                          sender: AuthenticationChallengeSenderStub())
    }

    func use(_ credential: URLCredential, for challenge: URLAuthenticationChallenge) { }

    func continueWithoutCredential(for challenge: URLAuthenticationChallenge) { }

    func cancel(_ challenge: URLAuthenticationChallenge) { }
}
