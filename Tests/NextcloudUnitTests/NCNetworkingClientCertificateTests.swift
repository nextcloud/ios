// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import Nextcloud

@Suite("Client certificate challenges")
struct NCNetworkingClientCertificateTests {
    /// A throwaway P-256 client certificate issued by "Test Intermediate CA", bundled with that intermediate; the password is "test".
    private static let pkcs12 = """
        MIIF3QIBAzCCBZsGCSqGSIb3DQEHAaCCBYwEggWIMIIFhDCCBE8GCSqGSIb3DQEHBqCCBEAwggQ8
        AgEAMIIENQYJKoZIhvcNAQcBMBwGCiqGSIb3DQEMAQMwDgQIymW7CzVWj98CAggAgIIECPWx0A0D
        5vgm8OIAPUUbktUcKqNdPW5RfwoO1r4OnFrsMiTtDf/5R44jgL4QTVmE8qWWWzHmUHaJnOglOcxk
        OWwv2CZCK9FWUlZ+zeVE0nKB6avqsf5s4t4gZHUB2McLWNdeHqCHksLRi8kjb3OWGBGK9cl3hJfO
        frQUh0i/rRa+N0UWzVsi7emYH2lTcSxipNkRjjlmSD8zYRYIJL3rDlbb8sUblzaR9GbZhUPyTnot
        txNxR86tSAiOfpfmuKhtzhv6yZh5vA3eqCmCFsW/cCMsTTD4bGDwW4NvZNGEZEK9NI6gz72DTT3q
        Oz0GWL4DEKSnpuzKrlv/7UsIb1ffp995VwOhWR9v3F8LAgxAoiK01aKSmf0nUU2DOjP3qBxPM4B4
        +kEQtfTsQMNeUExqgwtQGfbacIHmWucihEXuHstFThctr9+HiGLWDKr8MEtv+DGRgt8YiS1XUSuh
        ONSAjpuSIyRHCBDkAkMD24+iHRjrYJmcvfAzt0GFS3cPfN6MA8OpaSUht3aV1lB7DJOUuBifnz1F
        AX7Fgo3X+DRveejkCvjafR7NwW9gzupNis8MDMzByoDCzRTpOfiTUzAl8CJDE57RNbJosHbOXvbk
        nK8g3mPHEYnfl0CSCs64e6qrbKWZh62hcMhdrPJWU4gP0b31moMth136005yevKcGsPikj8LafZ3
        HVlGNGvcPjD7BsRHqUYHqP5l9QmdHpcJ7PlMKhdtmAT6tgWxuALM2hSq/n+7xykhn72z5hu81JK8
        kjnNNPH6K4tkVJQ3eN+vm1nyrxSP6a6/7AspfLIwFwgEFXKImSqjbVmzF8oFrGGdMi7kelUBcWIf
        Rf6oItYbEVNvmmaw3GyfzEyx68Wvj+dLefn9QNv05/AKQcacXNopf1NZfu2Ur3LZmhJSpBB2fNb4
        qlzm3vb4KsOz+2WcOJbhFTFX3jREEyqo/Q+OvcR7pJKyw97aVg7MPdxR/o3wQ/uTvWKjeQDw6Ku6
        ENWwmA2xxdqSzRs8nzSmpb5whdBKATsQCWX+t+Lm0bksbMklRx+BHyesNfab7gksaw09KXdzcln0
        lRb/2dnCAKogq/nEavTHbLQHBv8z7Ldk7VzCsxp61rXMDYVu/2sTYb/9iEAoGltNiiVBEmBXTO2M
        c1m3AdoXG+em16Bmi3f+geZAlnQ+6KLQJCwJFYf1a6VRuUys4qW2qna57xi+A2mA5joxVJLdSw/t
        ulAYxF8Aq0zsTF+LVaD2sf7BnMg5vqR1HU76zP8LiQKFRt/IQqgFUdaDONkG2EedD7J5e6GA13/b
        8KHUiJ+3BUTDNQCIFyQxonnnWo0pH0nQXN8QxmKRMqk5+7caph/4rOYI2Xv1xl6DZ2pxptn1pIWr
        FjCCAS0GCSqGSIb3DQEHAaCCAR4EggEaMIIBFjCCARIGCyqGSIb3DQEMCgECoIG0MIGxMBwGCiqG
        SIb3DQEMAQMwDgQIoSE9FXO78/8CAggABIGQMC4D1m5/hJeRoVwIBkFHZUW1FrOhV+tQj0DuUqVN
        NCv2jaNspoqI8+oI8nFtWpzywvytstnxtaX3AOL1OMjYWWXuwes359I9jGSJi29pqF03mbAbQVfY
        mVKF8tzPK9hT6KYe1zI2SfhANS+ImfkR7qDmP8tIKKWRFPMXnGCidHri83oXiMaCKQ5Kd8eOJxqr
        MUwwIwYJKoZIhvcNAQkVMRYEFB1eKh/etCDFBt/1BPU7UAT7SkbRMCUGCSqGSIb3DQEJFDEYHhYA
        VABlAHMAdAAgAEMAbABpAGUAbgB0MDkwITAJBgUrDgMCGgUABBQaykk73SHeraGTqIA5uOS9IVj8
        6AQQYuHSME4kwk3VjPm/J5SQZwICCAA=
        """

    @Test("Without a stored certificate the handshake continues without one")
    func noCertificate() {
        let (disposition, credential) = answer(NCNetworking(), host: "cloud.example.com")

        #expect(disposition == .performDefaultHandling)
        #expect(credential == nil)
    }

    @Test("Hosts that asked for a client certificate are remembered, ignoring case")
    func remembersHosts() {
        let networking = NCNetworking()

        _ = answer(networking, host: "Cloud.Example.com")

        #expect(networking.didRequestClientCertificate(host: "cloud.example.com"))
        #expect(networking.didRequestClientCertificate(host: "CLOUD.EXAMPLE.COM"))
        #expect(!networking.didRequestClientCertificate(host: "other.example.com"))
        #expect(!networking.didRequestClientCertificate(host: ""))
    }

    @Test("The stored certificate is only offered to its account's server, with its intermediate")
    func storedCertificate() throws {
        let account = "client-certificate-\(UUID().uuidString)"
        let preferences = NCPreferences()
        let networking = NCNetworking()
        defer {
            preferences.setClientCertificate(account: account, p12Data: nil, p12Password: nil)
        }

        let p12Data = try #require(Data(base64Encoded: Self.pkcs12, options: .ignoreUnknownCharacters))

        preferences.setClientCertificate(account: account, p12Data: p12Data, p12Password: "test")
        networking.activeAccountCertificate(account: account, urlBase: "https://Cloud.Example.com/nextcloud")

        let (disposition, credential) = answer(networking, host: "cloud.example.com")

        #expect(disposition == .useCredential)
        #expect(credential?.identity != nil)
        #expect(credential?.certificates.count == 1)
        #expect(answer(networking, host: "other.example.com").disposition == .performDefaultHandling)
    }

    @Test("A wrong password continues the handshake without the certificate")
    func wrongPassword() throws {
        let account = "client-certificate-\(UUID().uuidString)"
        let preferences = NCPreferences()
        let networking = NCNetworking()
        defer {
            preferences.setClientCertificate(account: account, p12Data: nil, p12Password: nil)
        }

        let p12Data = try #require(Data(base64Encoded: Self.pkcs12, options: .ignoreUnknownCharacters))

        preferences.setClientCertificate(account: account, p12Data: p12Data, p12Password: "wrong")
        networking.activeAccountCertificate(account: account, urlBase: "https://cloud.example.com")

        #expect(answer(networking, host: "cloud.example.com").disposition == .performDefaultHandling)
    }

    private func answer(_ networking: NCNetworking, host: String) -> (disposition: URLSession.AuthChallengeDisposition, credential: URLCredential?) {
        let challenge = AuthenticationChallengeSenderStub.challenge(host: host, authenticationMethod: NSURLAuthenticationMethodClientCertificate)
        var result: (disposition: URLSession.AuthChallengeDisposition, credential: URLCredential?) = (.cancelAuthenticationChallenge, nil)

        networking.authenticationChallenge(URLSession.shared, didReceive: challenge) { disposition, credential in
            result = (disposition, credential)
        }

        return result
    }
}
